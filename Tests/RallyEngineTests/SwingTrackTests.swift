import simd
import Testing
@testable import RallyEngine

struct SwingTrackTests {
    /// Ten seconds of a standing player whose right wrist follows `path` sideways and `height` up and down, in torso lengths from the shoulders. Down is positive.
    private func track(torso: Float = 80, uprightness: Float = 1, height: (Double) -> Float = { _ in 0.4 }, path: (Double) -> Float = { _ in 0.2 }) -> SwingTrack {
        let frames = (0..<150).map { i -> BodyFrame in
            let time = Double(i) / 15, shoulders = SIMD2<Float>(500, 900)
            return BodyFrame(time: time, torso: torso, centre: [500, 940], uprightness: uprightness, shoulders: shoulders, wrists: [nil, shoulders + [path(time) * torso, height(time) * torso]])
        }
        return SwingTrack(frames: frames, duration: 10, referenceTorso: 80)
    }

    private func forehand(_ time: Double) -> Float { time < 5 ? -0.8 : time > 5.3 ? 0.9 : -0.8 + 1.7 * Float((time - 5) / 0.3) }

    @Test func seesAForehand() {
        let track = track(path: forehand)
        #expect(track.travel(around: 5.1) > 1.5)
        #expect(track.travel(around: 2) < 0.1)
        #expect(!track.peaks(atLeast: 1.4).isEmpty)
    }

    @Test func seesAServeFilmedFromTheSide() {
        let track = track(height: { $0 < 5 ? -1.3 : $0 > 5.3 ? 0.7 : -1.3 + 2 * Float(($0 - 5) / 0.3) })
        #expect(track.travel(around: 5.1) > 1.5)
        #expect(track.travel(around: 2) < 0.1)
    }

    @Test func bouncingTheBallBeforeAServeIsNotAStroke() {
        #expect(track(height: { 0.9 + Float(0.4 * sin($0 * 4 * .pi)) }).travel(around: 5) < 1)
    }

    @Test func distanceToTheCameraDoesNotMatter() {
        #expect(abs(track(torso: 80, path: forehand).travel(around: 5.1) - track(torso: 50, path: forehand).travel(around: 5.1)) < 0.05)
    }

    @Test func swingingArmsWhileWalkingAreNotAStroke() {
        #expect(track(path: { Float(0.35 * sin($0 * 2 * .pi)) }).travel(around: 5) < 1)
    }

    @Test func bendingDownForABallIsNotAStroke() {
        #expect(track(uprightness: 0.2, path: forehand).travel(around: 5.1) == 0)
    }

    @Test func somebodyFarAwayIsNotTheNearPlayer() {
        #expect(track(torso: 25, path: forehand).travel(around: 5.1) == 0)
    }

    @Test func timesOutsideTheVideoAreHarmless() {
        #expect(track(path: forehand).travel(around: 500) == 0)
        #expect(SwingTrack(frames: [], duration: 0, referenceTorso: 80).travel(around: 0) == 0)
    }
}
