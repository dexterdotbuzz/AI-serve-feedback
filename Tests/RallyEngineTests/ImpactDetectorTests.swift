import Foundation
import Testing
@testable import RallyEngine

struct ImpactDetectorTests {
    /// Quiet hiss with whatever `add` puts on top.
    private func sound(seconds: Double, add: (inout [Float], Double) -> Void) -> [Float] {
        var generator = SystemRandomNumberGenerator()
        let rate = ImpactDetector.sampleRate
        var samples = (0..<Int(seconds * rate)).map { _ in Float.random(in: -0.002...0.002, using: &generator) }
        add(&samples, rate)
        return samples
    }

    private func click(_ samples: inout [Float], at time: Double, rate: Double, loudness: Float) {
        for i in 0..<Int(0.03 * rate) {
            samples[Int(time * rate) + i] += Float.random(in: -1...1) * loudness * exp(-Float(i) / Float(0.006 * rate))
        }
    }

    private func detect(_ samples: [Float], chunk: Int = 4_096) -> [Impact] {
        var detector = ImpactDetector()
        for start in stride(from: 0, to: samples.count, by: chunk) { detector.append(Array(samples[start..<min(samples.count, start + chunk)])) }
        return detector.impacts()
    }

    @Test func hearsEachHitAtTheRightTime() {
        let samples = sound(seconds: 12) { s, rate in for t in [2.0, 5.5, 8.25] { click(&s, at: t, rate: rate, loudness: 0.3) } }
        let hits = detect(samples).filter { $0.strength >= 15 }
        #expect(hits.count == 3)
        for (hit, expected) in zip(hits, [2.0, 5.5, 8.25]) { #expect(abs(hit.time - expected) < 0.015) }
    }

    @Test func ignoresAWhistle() {
        let samples = sound(seconds: 6) { s, rate in
            // Fades in and out like a real whistle. Cutting it off sharply would itself be a click.
            for i in 0..<Int(0.5 * rate) {
                let time = Double(i) / rate, fade = min(1, min(time, 0.5 - time) / 0.06)
                s[Int(3 * rate) + i] += 0.1 * Float(sin(2 * .pi * 3_000 * time) * (0.5 - 0.5 * cos(.pi * fade)))
            }
        }
        #expect(detect(samples).allSatisfy { $0.strength < 6 })
    }

    @Test func chunkSizeDoesNotMatter() {
        let samples = sound(seconds: 5) { s, rate in click(&s, at: 2, rate: rate, loudness: 0.2) }
        #expect(detect(samples, chunk: 1_000) == detect(samples, chunk: 7_777))
    }

    @Test func survivesAlmostNoSound() {
        #expect(detect([]).isEmpty)
        #expect(detect([Float](repeating: 0, count: 600)).isEmpty)
    }
}
