import Accelerate
import Foundation

/// A sudden broadband sound, such as strings meeting a ball.
struct Impact: Codable, Sendable, Equatable {
    /// Seconds from the start of the video.
    var time: Double
    /// How far the sound jumped above both the last few hundredths of a second and the background, in dB.
    var strength: Float
    /// The same jump between 500 and 2500 Hz only. Far-away hits keep this part and lose the rest.
    var low: Float
}

/// Finds impacts in a mono 48 kHz stream. Feed it chunks of any size; it stores six numbers per 5 ms, not the audio.
struct ImpactDetector {
    static let sampleRate = 48_000.0
    static let weakest: Float = 5

    private static let window = 512
    private static let hop = 240
    private static let step = Double(hop) / sampleRate
    /// 150–500, 500–1200, 1200–2500, 2500–5000, 5000–9000 and 9000–14000 Hz as FFT bins of 93.75 Hz.
    private static let bands: [Range<Int>] = [2..<6, 6..<13, 13..<27, 27..<54, 54..<96, 96..<150]

    private let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let taper: [Float] = (0..<window).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(window - 1)) }
    private var pending: [Float] = []
    /// Band levels in dB, six per step.
    private var levels: [Float] = []

    private var real = [Float](repeating: 0, count: window / 2)
    private var imaginary = [Float](repeating: 0, count: window / 2)
    private var power = [Float](repeating: 0, count: window / 2)
    private var tapered = [Float](repeating: 0, count: window)

    mutating func append(_ samples: UnsafeBufferPointer<Float>) {
        pending.append(contentsOf: samples)
        var start = 0
        while start + Self.window <= pending.count {
            measure(at: start)
            start += Self.hop
        }
        pending.removeFirst(start)
    }

    mutating func append(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { append($0) }
    }

    private mutating func measure(at start: Int) {
        pending.withUnsafeBufferPointer { source in
            vDSP.multiply(UnsafeBufferPointer(rebasing: source[start..<start + Self.window]), taper, result: &tapered)
        }
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                tapered.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(Self.window / 2))
                }
                fft.forward(input: split, output: &split)
                vDSP.squareMagnitudes(split, result: &power)
            }
        }
        for band in Self.bands {
            // The packed real FFT returns doubled amplitudes, hence the quarter.
            let mean = vDSP.mean(power[band]) / 4
            levels.append(10 * log10(mean + 1e-10))
        }
    }

    /// Call once after the last chunk. `offset` is the time of the first sample.
    func impacts(offset: Double = 0) -> [Impact] {
        let bandCount = Self.bands.count
        let count = levels.count / bandCount
        guard count > 14 else { return [] }
        let floors = backgroundLevels(count: count)
        let perBlock = Int((1 / Self.step).rounded())

        var strength = [Float](repeating: 0, count: count)
        var low = [Float](repeating: 0, count: count)
        var jumps = [Float](repeating: 0, count: bandCount)
        for i in 4..<count {
            let block = min(i / perBlock, floors.count / bandCount - 1)
            for band in 0..<bandCount {
                let now = levels[i * bandCount + band]
                var before = -Float.greatestFiniteMagnitude
                for back in 4...13 where i - back >= 0 { before = max(before, levels[(i - back) * bandCount + band]) }
                jumps[band] = min(now - before, now - floors[block * bandCount + band])
            }
            low[i] = (jumps[1] + jumps[2]) / 2
            // Ignore the best and the worst band: a whistle lives in one band, a hit in nearly all of them.
            strength[i] = (jumps.reduce(0, +) - jumps.min()! - jumps.max()!) / Float(bandCount - 2)
        }

        let reach = Int((0.12 / Self.step).rounded())
        let centre = Double(Self.window) / 2 / Self.sampleRate
        return (4..<count).compactMap { i in
            let value = strength[i]
            guard value > Self.weakest, value == strength[max(0, i - reach)...min(count - 1, i + reach)].max() else { return nil }
            return Impact(time: offset + Double(i) * Self.step + centre, strength: value, low: low[i])
        }
    }

    /// Typical level of every band around each second: the median of the one-second medians within ten seconds.
    private func backgroundLevels(count: Int) -> [Float] {
        let bandCount = Self.bands.count
        let perBlock = Int((1 / Self.step).rounded())
        let blocks = max(1, count / perBlock)
        var medians = [Float](repeating: 0, count: blocks * bandCount)
        for block in 0..<blocks {
            let steps = block * perBlock..<min(count, (block + 1) * perBlock)
            for band in 0..<bandCount { medians[block * bandCount + band] = median(steps.map { levels[$0 * bandCount + band] })! }
        }
        var floors = medians
        for block in 0..<blocks {
            let near = max(0, block - 10)...min(blocks - 1, block + 10)
            for band in 0..<bandCount { floors[block * bandCount + band] = median(near.map { medians[$0 * bandCount + band] })! }
        }
        return floors
    }
}

/// Middle value, or the mean of the two middle values. NaNs are ignored; nil when nothing is left.
func median(_ values: [Float]) -> Float? {
    let sorted = values.filter { !$0.isNaN }.sorted()
    guard !sorted.isEmpty else { return nil }
    let half = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[half - 1] + sorted[half]) / 2 : sorted[half]
}
