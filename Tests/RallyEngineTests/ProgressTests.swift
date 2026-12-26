import AVFoundation
import os
import Testing
import XCTest
@testable import RallyEngine

/// These are XCTests because nothing else runs beside those. Each part that is being watched keeps a Swift thread, and there are only as many as cores.
final class WatchingProgressTests: XCTestCase {
    /// Nobody is in the picture, but the watcher looks just as often.
    private let home = PlayerHome(centre: [192, 108], torso: 40)

    private func told(watching parts: [ClosedRange<Double>], by analyzer: MatchAnalyzer = MatchAnalyzer()) async throws -> [Double] {
        let movie = try await NumberedMovie(seconds: 4, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let watcher = PlayerWatcher(source: try await VideoSource(asset: AVURLAsset(url: movie.url)))
        let told = OSAllocatedUnfairLock(initialState: [Double]())
        _ = try await analyzer.watch(parts, with: watcher, home: home) { fraction in told.withLock { $0.append(fraction) } }
        return told.withLock { $0 }
    }

    /// A part can be forty seconds long. Telling only that one is finished says too little about how long the others will take.
    func testIsToldWhilePartsAreStillBeingWatched() async throws {
        let fractions = try await told(watching: [0...2, 1...3.8])
        XCTAssertEqual(fractions, fractions.sorted())
        for (before, after) in zip([0] + fractions, fractions) { XCTAssertLessThan(after - before, 0.1) }
        XCTAssertEqual(fractions.last, 1)
    }

    func testAPartThatIsRepeatedCountsFromTheBeginning() async throws {
        let interruptions = OSAllocatedUnfairLock(initialState: [0, 1])
        var analyzer = MatchAnalyzer()
        analyzer.interruptions = { interruptions.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] } }
        let fractions = try await told(watching: [0...3], by: analyzer)
        let falls = zip(fractions, fractions.dropFirst()).filter { $0 > $1 }
        XCTAssertEqual(falls.count, 1)
        let fall = try XCTUnwrap(falls.first)
        XCTAssertGreaterThan(fall.0, 0.9)
        XCTAssertLessThan(fall.1, 0.1)
        XCTAssertEqual(fractions.max(), 1)
        XCTAssertEqual(fractions.last, 1)
    }
}

struct TimeLeftTests {
    /// How far an iPhone 17 Pro was after how many seconds with a real video. The first moment is when it began to look for the near player.
    struct Run: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var told: [(time: Double, fraction: Double)]
        var finished: Double
    }

    static let play = Run(testDescription: "play", told: [
        (1.41, 0), (3.94, 0.011), (4.30, 0.022), (4.55, 0.033), (4.87, 0.044), (5.24, 0.055), (5.50, 0.066), (5.80, 0.077), (6.17, 0.088),
        (7.68, 0.143), (9.28, 0.198), (10.83, 0.252), (12.34, 0.307), (13.87, 0.361), (15.43, 0.418), (17.01, 0.474), (18.57, 0.528),
        (20.17, 0.584), (21.79, 0.639), (23.34, 0.695), (25.05, 0.750), (26.57, 0.806), (28.19, 0.860), (29.73, 0.916), (31.34, 0.970),
    ], finished: 32.5)
    static let lesson = Run(testDescription: "lesson", told: [
        (2.78, 0), (5.34, 0.010), (5.69, 0.021), (5.96, 0.031), (6.31, 0.041), (6.65, 0.051), (6.92, 0.061), (7.29, 0.071), (7.61, 0.082),
        (9.30, 0.133), (11.11, 0.185), (12.77, 0.236), (14.35, 0.287), (16.17, 0.339), (17.97, 0.390), (19.71, 0.441), (21.40, 0.492),
        (23.03, 0.543), (24.80, 0.596), (26.61, 0.648), (28.50, 0.701), (30.24, 0.752), (31.83, 0.803), (33.53, 0.856), (35.27, 0.907), (36.84, 0.958),
    ], finished: 38.4)

    private func after(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    @Test(arguments: [play, lesson]) func saysWhatIsReallyLeftFromTheStart(_ run: Run) {
        var left = TimeLeft()
        for (time, fraction) in run.told {
            left.update(fraction, at: after(time))
            if fraction > 0.05 { #expect(left.seconds != nil) }
            if let seconds = left.seconds { #expect(abs(seconds - (run.finished - time)) < 3, "at \(time) s") }
        }
    }

    /// One percent a second, then ten minutes in another app.
    private func leftAfterABreak() -> TimeLeft {
        var left = TimeLeft()
        for i in 1...40 { left.update(Double(i) / 100, at: after(Double(i))) }
        left.restart()
        return left
    }

    @Test func aBreakDoesNotCount() throws {
        var left = leftAfterABreak()
        for i in 41...50 { left.update(Double(i) / 100, at: after(600 + Double(i))) }
        #expect(abs(try #require(left.seconds) - 50) < 0.01)
    }

    /// iOS spoils what is under way when the app leaves the screen. All of that starts over, one part after the other.
    @Test func whatHasToBeRepeatedDoesNotLookLikeSlowness() throws {
        var left = leftAfterABreak()
        for fraction in [0.4, 0.35, 0.3, 0.25] { left.update(fraction, at: after(640)) }
        #expect(abs(try #require(left.seconds) - 60) < 0.01, "The last answer is still the best one")
        for i in 1...4 { left.update(0.25 + Double(i) / 100, at: after(640 + Double(i))) }
        #expect(abs(try #require(left.seconds) - 71) < 0.01)
    }
}
