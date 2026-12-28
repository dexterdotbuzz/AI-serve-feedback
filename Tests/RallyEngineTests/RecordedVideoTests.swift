import Foundation
import Testing
@testable import RallyEngine

/// Cues measured from two real videos, compared with rallies marked by hand while watching them.
/// The fixtures hold numbers only: impact time, strength, low-band strength, and hand travel fifteen times a second. `find-rallies VIDEO --trace` writes them.
struct RecordedVideoTests {
    struct Video: Sendable, CustomTestStringConvertible {
        var name: String
        var duration: Double
        var truth: [ClosedRange<Double>]
        var isFromPhone = false
        var testDescription: String { isFromPhone ? "\(name), measured on an iPhone" : name }

        /// The same video on an iPhone 17 Pro. It hears exactly the same, but sees the hands a little differently.
        var onPhone: Video {
            var video = self
            video.isFromPhone = true
            return video
        }
    }

    static let play = Video(name: "play", duration: 528.3, truth: [
        0...29, 71...120.5, 153...158, 162.3...166.5, 170.5...193, 219.5...231.5, 234...251.5, 292.5...334, 351.5...401, 404.5...411.5, 443.5...497,
    ])
    static let lesson = Video(name: "lesson", duration: 1144.5, truth: [
        0.5...11.5, 60.8...68, 76.5...86.5, 93...106, 152...167.5, 185...205.5, 239...254, 261...273, 318...335, 355...383, 546...548, 557...589,
        620.5...627.5, 685.5...703.5, 723...738, 801.5...803.5, 835...850.5, 862...901, 966.5...1009, 1081...1127,
    ])
    static let videos = [play, lesson, play.onPhone, lesson.onPhone]

    private func numbers(_ file: String) throws -> [[Float]] {
        let url = try #require(Bundle.module.url(forResource: file, withExtension: "csv", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { $0.split(separator: ",").compactMap { Float($0) } }
    }

    private func cues(_ video: Video) throws -> (impacts: [Impact], swings: SwingTrack) {
        (try numbers("\(video.name)-impacts").map { Impact(time: Double($0[0]), strength: $0[1], low: $0[2]) },
         SwingTrack(travel: try numbers("\(video.name)-travel" + (video.isFromPhone ? "-iphone" : "")).map { $0[0] }))
    }

    private func overlap(_ a: Rally, _ b: ClosedRange<Double>) -> Double { min(a.end, b.upperBound) - max(a.start, b.lowerBound) }

    @Test(arguments: videos) func findsEveryRallyAndNothingElse(_ video: Video) throws {
        let (impacts, swings) = try cues(video)
        let report = MatchAnalyzer.judge(impacts: impacts, swings: swings, duration: video.duration).report
        #expect(report.usedPicture)
        let found = report.rallies

        for rally in video.truth {
            let covered = found.reduce(0) { $0 + max(0, overlap($1, rally)) }
            #expect(covered >= 0.9 * (rally.upperBound - rally.lowerBound), "missed footage in \(rally)")
        }
        for rally in found { #expect(video.truth.contains { overlap(rally, $0) > 0 }, "false rally at \(rally.start)") }
        #expect(found.count == video.truth.count)
    }

    @Test(arguments: [play, lesson]) func soundAloneStillFindsNearlyEverything(_ video: Video) throws {
        let report = MatchAnalyzer.judge(impacts: try cues(video).impacts, swings: nil, duration: video.duration).report
        #expect(!report.usedPicture)
        let found = report.rallies
        #expect(video.truth.filter { rally in !found.contains { overlap($0, rally) > 0 } }.count <= 1)
        #expect(found.filter { rally in !video.truth.contains { overlap(rally, $0) > 0 } }.count <= 2)
    }

    /// Made-up hits from the courts next door, at random moments and often as loud as our own. Two busy courts make about eighty a minute.
    private func neighbours(perMinute: Double, duration: Double) -> [Impact] {
        var dice = Dice()
        return (0..<Int(perMinute * duration / 60)).map { _ in
            let strength = Float.random(in: 6...22, using: &dice)
            return Impact(time: .random(in: 0..<duration, using: &dice), strength: strength, low: strength)
        }
    }

    @Test(arguments: videos) func stillCutsWhenTheNeighboursArePlaying(_ video: Video) throws {
        let (impacts, swings) = try cues(video)
        func judge(_ impacts: [Impact]) -> MatchReport { MatchAnalyzer.judge(impacts: impacts, swings: swings, duration: video.duration).report }
        func kept(_ report: MatchReport) -> Double { report.rallies.reduce(0) { $0 + $1.end - $1.start } }

        let noisy = judge((impacts + neighbours(perMinute: 80, duration: video.duration)).sorted { $0.time < $1.time })
        #expect(noisy.usedPicture)
        for rally in video.truth { #expect(noisy.rallies.contains { overlap($0, rally) > 0 }, "lost \(rally)") }
        #expect(kept(noisy) < 1.35 * kept(judge(impacts)))
    }

    /// Swings that never match the sound belong to somebody else, or the camera cannot see the strokes.
    @Test func ignoresAPictureThatDoesNotMatchTheSound() throws {
        let (impacts, swings) = try cues(Self.lesson)
        let report = MatchAnalyzer.judge(impacts: impacts, swings: SwingTrack(travel: swings.travel.reversed()), duration: Self.lesson.duration).report
        #expect(!report.usedPicture)
        #expect(!report.rallies.isEmpty)
    }
}

/// The same throws every time, so a test cannot fail by bad luck.
private struct Dice: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
