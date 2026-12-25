import Foundation

/// Turns impacts and swings into rallies.
///
/// A hit is a sound and a swing at the same moment. Hits that follow each other in a playing rhythm form a rally.
/// Weaker cues never start a rally, but they can show that a rally was still going between two clear hits.
struct RallyBuilder {
    enum Cue: Int, Sendable {
        /// The near player swings and nothing is heard: a soft touch, or a practice swing.
        case silentSwing = 1
        /// A swing with a faint sound.
        case softHit
        /// A hit-like sound without a swing: the player on the far side, or somebody on the next court.
        case farHit
        /// A hit-like sound when there is no usable picture to check it against.
        case loudHit
        /// Sound and swing together.
        case hit
    }

    struct Event: Sendable, Equatable {
        var time: Double
        var cue: Cue
        var strength: Float
        var travel: Float

        var isClear: Bool { cue == .hit || cue == .loudHit }
        var showsSwing: Bool { cue == .silentSwing || cue == .softHit || travel >= 1 }
    }

    // MARK: Tuning. Checked against two hand-labelled videos; results barely move when any value changes by a fifth.

    /// Two clear hits this close together always belong to one rally.
    var alwaysJoin = 5.5
    /// A slow, steady feeding rhythm may stretch that limit, up to `neverJoin`.
    var rhythmStretch = 1.5
    var neverJoin = 8.0
    /// Longest silence between neighbouring cues when weak cues bridge two clear hits, and the longest total bridge.
    var bridgeStep = 4.5
    var bridgeRhythmStretch = 1.25
    var longestBridge = 12.0
    /// Room kept before the first and after the last hit.
    var leadIn = 2.0
    var leadOut = 2.5

    /// Set when the camera angle hides the near player. Sounds then have to speak for themselves.
    var soundOnly = false

    static func soundsLikeHit(_ impact: Impact) -> Bool { impact.strength >= 8 || impact.low >= 16 }

    /// Without a picture every hit-like sound counts, whoever made it.
    func events(impacts: [Impact]) -> [Event] {
        thinned(impacts.filter(Self.soundsLikeHit).map { Event(time: $0.time, cue: .loudHit, strength: $0.strength, travel: 0) })
    }

    func events(impacts: [Impact], swings: SwingTrack) -> [Event] {
        var events = impacts.compactMap { impact -> Event? in
            let travel = swings.travel(around: impact.time)
            let cue: Cue
            if impact.strength >= 6, travel >= 1.25 { cue = .hit }
            else if impact.strength >= 9 || impact.low >= 12 { cue = .farHit }
            else if travel >= 1 { cue = .softHit }
            else { return nil }
            return Event(time: impact.time, cue: cue, strength: impact.strength, travel: travel)
        }
        let hits = events.filter { $0.cue == .hit }.map(\.time)
        for peak in swings.peaks(atLeast: 1.4) where !hits.contains(where: { abs($0 - peak.time) < 0.7 }) {
            events.append(Event(time: peak.time, cue: .silentSwing, strength: 0, travel: peak.travel))
        }
        return thinned(events.sorted { ($0.time, $0.cue.rawValue) < ($1.time, $1.cue.rawValue) })
    }

    /// Nobody hits twice within half a second: keep the best cue of each cluster.
    private func thinned(_ events: [Event]) -> [Event] {
        var kept: [Event] = []
        for event in events {
            if let last = kept.last, event.time - last.time < 0.55 {
                if (event.cue.rawValue, event.strength) > (last.cue.rawValue, last.strength) { kept[kept.count - 1] = event }
            } else {
                kept.append(event)
            }
        }
        return kept
    }

    func rallies(from events: [Event], duration: Double) -> [Rally] {
        let clear = events.filter(\.isClear)
        let weak = events.filter { !$0.isClear }
        guard let first = clear.first else { return [] }

        var groups = [[first]]
        let gaps = zip(clear.dropFirst(), clear).map { $0.time - $1.time }
        for i in gaps.indices {
            if belongTogether(clear[i], clear[i + 1], gap: gaps[i], rhythm: rhythm(around: i, gaps: gaps), weak: weak) {
                groups[groups.count - 1].append(clear[i + 1])
            } else {
                groups.append([clear[i + 1]])
            }
        }

        let played = groups.filter(isPlay)
        let ends = [-Double.infinity] + played.map { $0.last!.time }
        var rallies = played.indices.map { rally(id: $0 + 1, clear: played[$0], after: ends[$0], weak: weak, duration: duration) }
        for i in rallies.indices.dropFirst() where rallies[i].start < rallies[i - 1].end {
            // Two rallies with less than a breath between them share the border instead of repeating footage.
            let border = (rallies[i].start + rallies[i - 1].end) / 2
            rallies[i - 1].end = border
            rallies[i].start = border
        }
        return rallies
    }

    /// Typical time between nearby hits, ignoring the gap being judged and real pauses.
    private func rhythm(around i: Int, gaps: [Double]) -> Double {
        let near = (gaps[max(0, i - 3)..<i] + gaps[(i + 1)..<max(i + 1, min(gaps.count, i + 4))]).filter { $0 < neverJoin }.sorted()
        guard !near.isEmpty else { return 0 }
        let half = near.count / 2
        return near.count.isMultiple(of: 2) ? (near[half - 1] + near[half]) / 2 : near[half]
    }

    private func belongTogether(_ a: Event, _ b: Event, gap: Double, rhythm: Double, weak: [Event]) -> Bool {
        if gap <= min(neverJoin, max(alwaysJoin, rhythmStretch * rhythm)) { return true }
        guard gap <= longestBridge else { return false }
        let between = weak.filter { $0.time > a.time + 0.6 && $0.time < b.time - 0.6 }
        guard between.contains(where: \.showsSwing) else { return false }
        let times = [a.time] + between.map(\.time) + [b.time]
        let longest = zip(times.dropFirst(), times).map { $0 - $1 }.max()!
        return longest <= max(bridgeStep, bridgeRhythmStretch * rhythm)
    }

    /// Rejects lone bumps: a rally needs one convincing hit or full swing, or three ordinary hits.
    private func isPlay(_ clear: [Event]) -> Bool {
        if soundOnly { return clear.count >= 2 && clear.contains { $0.strength >= 13 } }
        let hits = clear.filter { $0.cue == .hit }
        return hits.count >= 3 || hits.contains { $0.travel >= 1.8 || ($0.strength >= 11 && $0.travel >= 1.3) }
    }

    /// - Parameter after: The last clear hit of the rally before this one. Whatever came earlier belongs to that one.
    private func rally(id: Int, clear: [Event], after: Double, weak: [Event], duration: Double) -> Rally {
        let firstClear = clear.first!.time, lastClear = clear.last!.time
        var events = clear + weak.filter { $0.time > firstClear && $0.time < lastClear }

        // The other player's serve or feed, and possibly our own soft one before that, happen just before the first clear hit.
        let far = weak.filter { $0.cue == .farHit && $0.time > after }
        for _ in 0..<2 {
            let earliest = events.map(\.time).min()!
            if let lead = far.last(where: { (0.6...($0.travel >= 1 ? 4 : 3)).contains(earliest - $0.time) }) { events.append(lead) }
        }
        if let reply = far.first(where: { (0.6...2.6).contains($0.time - lastClear) }) { events.append(reply) }

        let shots = nearShots(in: events)
        let hits = clear.filter { $0.cue == .hit }
        return Rally(
            id: id,
            start: max(0, events.map(\.time).min()! - leadIn),
            end: min(duration, events.map(\.time).max()! + leadOut),
            shots: shots,
            isUncertain: soundOnly ? clear.count < 4 : hits.count < 2 || !hits.contains { $0.strength >= 13 && $0.travel >= 1.3 }
        )
    }

    /// The near player's own hits. Certain cues claim their moment first; the rest must leave time for the ball to come back.
    /// That includes very loud sounds: the camera may have missed the swing, but the other player can be just as loud.
    private func nearShots(in events: [Event]) -> [Double] {
        var shots: [Double] = []
        for event in events.sorted(by: { ($0.cue.rawValue, $0.strength) > ($1.cue.rawValue, $1.strength) }) {
            guard event.isClear || event.strength >= 15 || (event.showsSwing && (event.cue != .silentSwing || event.travel >= 1.5)) else { continue }
            let room = event.isClear ? 1.2 : 2.0
            if shots.allSatisfy({ abs($0 - event.time) >= room }) { shots.append(event.time) }
        }
        return shots.sorted()
    }
}
