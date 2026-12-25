import Foundation
import simd

/// What the near player's body looked like in one sampled frame. Positions are upright pixels, y pointing down.
struct BodyFrame: Sendable, Equatable {
    var time: Double
    /// Shoulder line to hip line. Everything else is measured in this unit so distance to the camera does not matter.
    var torso: Float
    /// Middle of the torso, used to follow the player.
    var centre: SIMD2<Float>
    /// 1 when standing straight, around 0 when bent over to pick up a ball.
    var uprightness: Float
    var shoulders: SIMD2<Float>?
    var wrists: [SIMD2<Float>?]
}

/// How far the near player's hands travelled at each moment, in torso lengths.
///
/// A stroke carries a wrist well over one torso length in under half a second. Walking, talking and picking up balls do not.
/// Every direction counts: filmed from behind most strokes cross the picture sideways, but filmed from the side a serve goes up and down.
struct SwingTrack: Sendable {
    static let rate = 15.0

    private(set) var travel: [Float]

    /// Uses values measured earlier, `rate` per second.
    init(travel: [Float]) { self.travel = travel }

    init(frames: [BodyFrame], duration: Double, referenceTorso: Float) {
        let count = max(1, Int((duration * Self.rate).rounded(.up)) + 1)
        var torso = [Float](repeating: .nan, count: count)
        let unseen = SIMD2<Float>(.nan, .nan)
        var reach = [[SIMD2<Float>]](repeating: [SIMD2<Float>](repeating: unseen, count: count), count: 2)
        for frame in frames {
            let i = Int((frame.time * Self.rate).rounded())
            guard i >= 0, i < count, torso[i].isNaN else { continue }
            torso[i] = frame.torso
            // Arms dangling from a bent back cover a lot of ground without hitting anything.
            guard let shoulders = frame.shoulders, frame.uprightness >= 0.5 else { continue }
            for hand in 0..<2 { if let wrist = frame.wrists[hand] { reach[hand][i] = wrist - shoulders } }
        }

        // Body size over about a second. A much smaller body is somebody on the far side, not the near player.
        let size = (0..<count).map { i -> Float in
            let value = median(Array(torso[max(0, i - 8)...min(count - 1, i + 8)])) ?? .nan
            return value >= referenceTorso * 0.4 ? value : .nan
        }

        var best = [Float](repeating: 0, count: count)
        for hand in 0..<2 {
            let raw = zip(reach[hand], size).map { $0 / $1 }
            var steady = raw
            for i in 1..<max(1, count - 1) {
                let near = raw[i - 1...i + 1]
                steady[i] = [median(near.map(\.x)) ?? .nan, median(near.map(\.y)) ?? .nan]
            }
            for i in 0..<count {
                let window = max(0, i - 5)...min(count - 1, i + 5)
                for a in window where !steady[a].x.isNaN {
                    for b in a + 1..<max(a + 2, min(window.upperBound, a + 6) + 1) where b <= window.upperBound {
                        // Comparisons with an unseen hand are false, so gaps never count.
                        let distance = simd_distance(steady[a], steady[b])
                        if distance > best[i] { best[i] = distance }
                    }
                }
            }
        }
        travel = best
    }

    /// Strongest swing from just before a sound to the end of its follow-through.
    func travel(around time: Double) -> Float {
        let i = Int((time * Self.rate).rounded())
        let first = max(0, i - 3), last = min(travel.count - 1, i + 6)
        // Sound can run a little longer than the picture.
        return first <= last ? travel[first...last].max()! : 0
    }

    /// Moments where the hands travelled at least `minimum` and further than anywhere within 0.8 s.
    /// One stroke can yield a few neighbouring moments with the same value.
    func peaks(atLeast minimum: Float) -> [(time: Double, travel: Float)] {
        travel.indices.compactMap { i in
            guard travel[i] >= minimum, travel[i] == travel[max(0, i - 12)...min(travel.count - 1, i + 12)].max() else { return nil }
            return (Double(i) / Self.rate, travel[i])
        }
    }
}
