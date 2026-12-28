import Testing
@testable import RallyEngine

struct RallyBuilderTests {
    private typealias Event = RallyBuilder.Event
    private let builder = RallyBuilder()

    private func hit(_ time: Double) -> Event { Event(time: time, cue: .hit, strength: 20, travel: 1.8) }
    private func far(_ time: Double) -> Event { Event(time: time, cue: .farHit, strength: 11, travel: 0.3) }
    private func silent(_ time: Double) -> Event { Event(time: time, cue: .silentSwing, strength: 0, travel: 1.7) }
    private func build(_ events: [Event], duration: Double = 1_000) -> [Rally] { builder.rallies(from: events.sorted { $0.time < $1.time }, duration: duration) }

    /// Rallies from equally loud sounds, of which only some come with a swing.
    private func build(sounds: [Double], swings: [Double]) -> [Rally] {
        var travel = [Float](repeating: 0, count: 1_500)
        for swing in swings { for i in 0..<5 { travel[Int(swing * SwingTrack.rate) + i] = 1.8 } }
        let impacts = sounds.map { Impact(time: $0, strength: 20, low: 20) }
        return builder.rallies(from: builder.events(impacts: impacts, swings: SwingTrack(travel: travel)), duration: 100)
    }

    @Test func steadyHitsMakeOneRally() {
        let rallies = build([10, 13.5, 17, 20.8].map(hit))
        #expect(rallies.count == 1)
        #expect(rallies[0].start == 8)
        #expect(rallies[0].end == 23.3)
        #expect(rallies[0].shots.count == 4)
    }

    @Test func aPauseStartsANewRally() {
        #expect(build([10, 13, 16, 24, 27, 30].map(hit)).map(\.shots.count) == [3, 3])
    }

    @Test func aSoftTouchKeepsTheRallyAlive() {
        #expect(build([hit(10), hit(13), silent(16.6), hit(20.4)]).count == 1)
    }

    @Test func farSoundsAloneDoNotBridgeAPause() {
        #expect(build([hit(10), hit(13), far(15), far(17), hit(20.4), hit(23)]).count == 2)
    }

    @Test func slowFeedingRhythmStaysTogether() {
        #expect(build([10, 15.6, 21, 27.8, 33.2].map(hit)).count == 1)
    }

    @Test func aLoneBumpIsNotARally() {
        #expect(build([Event(time: 50, cue: .hit, strength: 7, travel: 1.3)]).isEmpty)
        #expect(build([Event(time: 50, cue: .loudHit, strength: 30, travel: 0)]).isEmpty)
    }

    @Test func aFullSwingCountsHoweverQuietItSounds() {
        #expect(build([Event(time: 50, cue: .hit, strength: 7, travel: 2)]).count == 1)
    }

    @Test func loudNeighboursDoNotStretchARally() {
        let rallies = build(sounds: [10, 13, 16] + stride(from: 20, through: 80, by: 4), swings: [10, 13, 16])
        #expect(rallies.map(\.end) == [18.5])
    }

    /// The camera sometimes misses a swing. The opponent can be just as loud, but hits right in between.
    @Test func aLoudSoundIsAShotOnlyWhereOneIsMissing() {
        #expect(build(sounds: [10, 13, 15.5, 18, 19.5], swings: [10, 13, 18]).map(\.shots) == [[10, 13, 15.5, 18]])
    }

    @Test func aSingleCleanHitIsKeptButFlagged() {
        let rallies = build([hit(50)])
        #expect(rallies.count == 1)
        #expect(rallies[0].isUncertain)
    }

    @Test func theServeFromTheOtherSideIsIncluded() {
        #expect(abs(build([far(8.2), hit(10), hit(13)])[0].start - 6.2) < 0.001)
    }

    /// The other side hits just before our last ball, then feeds the next one. Nothing between them can be cut out, so it is one rally.
    @Test func ralliesThatTouchAreOne() {
        let struck = Event(time: 108.9, cue: .farHit, strength: 11, travel: 1.1)
        let rallies = build([hit(104), hit(107), struck, hit(110), far(112.7), hit(115.6), hit(118)])
        #expect(rallies.map(\.id) == [1])
        #expect(rallies.map(\.start) == [102])
        #expect(rallies.map(\.end) == [120.5])
        #expect(rallies.map(\.shots) == [[104, 107, 110, 115.6, 118]])
    }

    /// After a cut of a quarter of a second the same rally seems to go on. Such a cut saves nothing and looks like a mistake.
    @Test(arguments: [(19.2, 1), (19.5, 2)]) func aCutTakesOutAtLeastHalfASecond(next: Double, rallies: Int) {
        // The first rally is shown until 16.9 and the next one from two seconds before its first hit.
        #expect(build([hit(10), hit(13), far(14.4), hit(next), hit(22)]).count == rallies)
    }

    /// A hit that would not make a rally on its own is part of the one around it.
    @Test func whatHappensBetweenJoinedRalliesCounts() {
        let bump = Event(time: 18.6, cue: .hit, strength: 7, travel: 1.3)
        let rallies = build([hit(10), hit(13), far(15), bump, far(19.2), far(21.2), hit(24.2), hit(27)])
        #expect(rallies.map(\.shots) == [[10, 13, 18.6, 24.2, 27]])
    }

    @Test func clipsStayInsideTheVideoAndNeverOverlap() {
        let rallies = build([hit(1), hit(4), hit(10.2), hit(13)], duration: 14)
        #expect(rallies.first?.start == 0)
        #expect(rallies.last?.end == 14)
        for (a, b) in zip(rallies, rallies.dropFirst()) { #expect(a.end <= b.start) }
    }

    @Test func nothingHeardMeansNoRallies() {
        #expect(build([]).isEmpty)
        #expect(build([far(5), silent(9)]).isEmpty)
    }
}

struct HighlightPickerTests {
    private func rally(_ id: Int, seconds: Double, shots: Int) -> Rally {
        let start = Double(id) * 1_000, space = (seconds - 4) / Double(max(1, shots - 1))
        return Rally(id: id, start: start, end: start + seconds, shots: (0..<shots).map { start + 2 + Double($0) * space }, isUncertain: false)
    }

    @Test func prefersTheMostShotsAndKeepsTheirOrder() {
        let rallies = [rally(1, seconds: 20, shots: 6), rally(2, seconds: 8, shots: 2), rally(3, seconds: 19, shots: 9), rally(4, seconds: 18, shots: 7)]
        #expect(HighlightPicker.pick(from: rallies).map(\.rally) == [1, 3, 4])
    }

    @Test func staysAroundAMinute() {
        let picked = HighlightPicker.pick(from: (1...40).map { rally($0, seconds: 9, shots: $0 % 7 + 2) })
        #expect((48...72).contains(picked.reduce(0) { $0 + $1.duration }))
    }

    @Test func aLongRallyShowsOnlyHowItEnded() throws {
        let long = rally(1, seconds: 140, shots: 40)
        let picked = HighlightPicker.pick(from: [long, rally(2, seconds: 10, shots: 3)])
        #expect(picked.map(\.rally) == [1, 2])
        let clip = try #require(picked.first)
        #expect(clip.end == long.end)
        #expect((15...20).contains(clip.duration))
        #expect(long.shots.contains { abs($0 - clip.start - 1.2) < 0.001 })
    }

    @Test func shortRalliesStayWhole() {
        #expect(HighlightPicker.pick(from: [rally(1, seconds: 12, shots: 4)]) == [rally(1, seconds: 12, shots: 4).clip])
    }

    @Test func emptyInEmptyOut() { #expect(HighlightPicker.pick(from: []).isEmpty) }
}
