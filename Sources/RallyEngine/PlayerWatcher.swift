import AVFoundation
import simd

/// Where the near player usually is and how big they look.
struct PlayerHome: Sendable, Equatable {
    var centre: SIMD2<Float>
    var torso: Float
}

/// Follows the near player through chosen parts of the video.
struct PlayerWatcher: Sendable {
    let source: VideoSource

    /// Looks at a few moments, normally the loudest hits, and settles on the player closest to the camera.
    func findHome(at times: [Double]) throws -> PlayerHome? {
        let shortSide = min(source.size.x, source.size.y)
        for fraction: [Float] in [[0.9, 0.5], [0.3]] {
            let patches = fraction.flatMap { Patch.grid(height: shortSide * $0, in: source.size) }
            let rough = try look(at: times, needed: (times.count + 1) / 2) { finder, buffer, time in
                try patches.compactMap { try finder.nearestPlayer(in: buffer, of: source, patch: $0, time: time) }.max { $0.torso < $1.torso }
            }
            guard let size = median(rough.map(\.torso)) else { continue }
            // Look again at the right zoom: sizes read from a loose patch are off by a few percent.
            let sharp = try look(at: times) { finder, buffer, time in
                guard let first = rough.first(where: { $0.time == time }) else { return nil }
                return try finder.nearestPlayer(in: buffer, of: source, patch: .around(first.centre, torso: size, in: source.size), time: time)
            }
            let found = sharp.count * 2 >= rough.count ? sharp : rough
            return PlayerHome(
                centre: [median(found.map(\.centre.x))!, median(found.map(\.centre.y))!],
                torso: median(found.map(\.torso))!
            )
        }
        return nil
    }

    /// - Parameter needed: Finds nothing unless the player shows up this many times, and stops as soon as that is out of reach.
    private func look(at times: [Double], needed: Int = 0, _ body: (BodyFinder, CVPixelBuffer, Double) throws -> BodyFrame?) throws -> [BodyFrame] {
        let finder = BodyFinder()
        var found: [BodyFrame] = []
        for (i, time) in times.enumerated() {
            guard found.count + times.count - i >= needed else { return [] }
            try Task.checkCancellation()
            try autoreleasepool {
                let (reader, output) = try source.reader(from: time, to: min(source.duration, time + 0.2))
                defer { reader.cancelReading() }
                guard let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
                if let frame = try body(finder, buffer, time) { found.append(frame) }
            }
        }
        return found.count >= needed ? found : []
    }

    /// Follows the player from `start` to `end`, about fifteen looks per second.
    /// - Parameter progress: Is told before each look how many seconds have been watched.
    func follow(from start: Double, to end: Double, home: PlayerHome, progress: (Double) -> Void) throws -> [BodyFrame] {
        let finder = BodyFinder()
        let (reader, output) = try source.reader(from: start, to: end)
        defer { reader.cancelReading() }
        var frames: [BodyFrame] = []
        var patch = Patch.around(home.centre, torso: home.torso, in: source.size)
        var lastSeen = start
        var next = (start * SwingTrack.rate).rounded(.up)

        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time * SwingTrack.rate >= next - 0.25, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            next = max(next + 1, (time * SwingTrack.rate).rounded() + 1)
            try Task.checkCancellation()
            progress(time - start)
            try autoreleasepool {
                let previous = frames.last.flatMap { time - $0.time < 0.5 ? $0 : nil }
                let seen = try finder.nearestPlayer(in: buffer, of: source, patch: patch, time: time, previous: previous)
                if let seen, seen.torso >= home.torso * 0.4 {
                    frames.append(seen)
                    lastSeen = time
                    let drift = simd_abs(seen.centre - patch.centre) / home.torso
                    if drift.x > 1.5 || drift.y > 0.8 { patch = .around(seen.centre, torso: home.torso, in: source.size) }
                } else if time - lastSeen > 1 {
                    // Lost: sweep across the width at the usual height until the player walks back in.
                    let sweep = Patch.grid(height: patch.size.y, in: [source.size.x, patch.size.y])
                    let x = sweep[Int(next) % sweep.count].centre.x
                    patch = .around([x, home.centre.y], torso: home.torso, in: source.size)
                }
            }
        }
        if reader.status == .failed { throw reader.error ?? MatchError.unreadable }
        return frames
    }
}
