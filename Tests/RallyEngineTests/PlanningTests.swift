import simd
import Testing
@testable import RallyEngine

struct PlanningTests {
    private func impact(_ time: Double, _ strength: Float = 20) -> Impact { Impact(time: time, strength: strength, low: 0) }

    @Test func watchesOnlyAroundPossibleHits() {
        let parts = MatchAnalyzer.partsWorthWatching(impacts: [impact(20), impact(28), impact(300)], duration: 600)
        #expect(parts == [17...31, 297...303])
    }

    @Test func longStretchesAreCutIntoOverlappingPieces() {
        let parts = MatchAnalyzer.partsWorthWatching(impacts: stride(from: 0.0, through: 3_600, by: 4).map { impact($0) }, duration: 3_600)
        #expect(parts.allSatisfy { $0.upperBound - $0.lowerBound <= 41.01 })
        #expect(parts.first?.lowerBound == 0)
        #expect(parts.last?.upperBound == 3_600)
        for (a, b) in zip(parts, parts.dropFirst()) { #expect(b.lowerBound < a.upperBound) }
    }

    @Test func quietSoundsAreSkipped() {
        #expect(MatchAnalyzer.partsWorthWatching(impacts: [impact(20, 5.5)], duration: 60).isEmpty)
    }

    /// With every thread waiting for a picture, none ever comes: the system needs a thread to deliver it.
    @Test func olderDevicesKeepAThreadFreeWhileWatching() {
        #expect([1, 2, 3, 4, 6, 10].map(MatchAnalyzer.partsAtOnce) == [1, 1, 2, 3, 3, 3])
    }

    @Test func landmarksSpreadOverTheVideo() {
        let times = MatchAnalyzer.landmarks(in: (0..<160).map { impact(Double($0) * 10, Float(10 + $0 % 5)) }, duration: 1_600)
        #expect(times.count == 16)
        #expect(times == times.sorted())
    }

    @Test(arguments: [SIMD2<Float>(1080, 1920), SIMD2<Float>(1920, 1080)]) func patchesStayInsideTheFrame(_ frame: SIMD2<Float>) {
        for centre in [SIMD2<Float>(0, 0), frame / 2, frame] {
            let patch = Patch.around(centre, torso: 80, in: frame)
            #expect(patch.origin.x >= 0 && patch.origin.y >= 0)
            #expect(patch.origin.x + patch.size.x <= frame.x && patch.origin.y + patch.size.y <= frame.y)
        }
        let grid = Patch.grid(height: 540, in: frame)
        #expect(grid.map { $0.origin.y + $0.size.y }.max() == frame.y)
        #expect(grid.map { $0.origin.x + $0.size.x }.max() == frame.x)
    }
}
