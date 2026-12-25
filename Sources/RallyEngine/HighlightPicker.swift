import Foundation

/// A piece of the original video that goes into an edited one.
struct Clip: Sendable, Hashable {
    /// The rally it shows.
    var rally: Int
    var start: Double
    var end: Double
    /// The first hit it should show. Cuts may move a little, but never past this.
    var firstHit: Double?

    var duration: Double { end - start }
}

extension Rally {
    /// The whole rally.
    var clip: Clip { Clip(rally: id, start: start, end: end, firstHit: shots.first) }

    /// How the rally ended: at most `seconds` long, opening shortly before a hit rather than halfway through a swing.
    func closing(_ seconds: Double) -> Clip {
        guard duration > seconds else { return clip }
        let windUp = 1.2
        let earliest = end - seconds
        let firstHit = shots.first { $0 - windUp >= earliest }
        return Clip(rally: id, start: firstHit.map { $0 - windUp } ?? earliest, end: end, firstHit: firstHit)
    }
}

/// Chooses the rallies with the most shots until about a minute is filled.
enum HighlightPicker {
    /// - Parameter longest: The most one rally may take, so that a single endless rally does not use up the whole minute.
    static func pick(from rallies: [Rally], target: Double = 60, longest: Double = 20) -> [Clip] {
        let ranked = rallies.sorted { ($0.shots.count, $0.duration) > ($1.shots.count, $1.duration) }
        var chosen: [Clip] = []
        var total = 0.0
        for clip in ranked.map({ $0.closing(longest) }) where total + clip.duration <= target * 1.2 {
            chosen.append(clip)
            total += clip.duration
            if total >= target * 0.85 { break }
        }
        return chosen.sorted { $0.start < $1.start }
    }
}
