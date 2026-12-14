import CoreMedia
import XCTest
@testable import ServeAnalysisCore

final class ServeAnalysisTests: XCTestCase {
    func testIndividualReportRetainsSingleServeObservationWithoutARecurringFinding() {
        let frame = PoseFrame(time: 0, width: 100, height: 100, joints: [:])
        let normal = ServeEvidence(ready: frame, trophy: frame, contact: frame, finish: frame,
                                   elbowAngle: 173, kneeAngle: 145, reachHeight: 1.9, confidence: 0.9)
        let contact = PoseFrame(time: 4, width: 100, height: 100, joints: [:])
        let bent = ServeEvidence(ready: frame, trophy: frame, contact: contact, finish: contact,
                                 elbowAngle: 151, kneeAngle: 145, reachHeight: 1.9, confidence: 0.9)
        let report = SessionReport(hand: .right, cameraAngle: .side, duration: 8, analyzedFrames: 60,
                                   readableFrames: 45, multiplePersonFrames: 0, serves: [normal, bent, normal])
        let coaching = ReportCoaching(report: report)
        XCTAssertTrue(report.hasRepeatableEvidence)
        XCTAssertNil(coaching.focus)
        XCTAssertTrue(coaching.tips(at: 0).isEmpty)
        XCTAssertEqual(coaching.tips(at: 1).map(\.id), ["extension"])
        XCTAssertTrue(coaching.tips(at: 2).isEmpty)
    }

    func testReplaySegmentUsesExactRetainedFrameTimes() throws {
        let ready = PoseFrame(time: 0.36, width: 100, height: 100, joints: [:], timestampValue: 220, timestampTimescale: 600)
        let finish = PoseFrame(time: 1.3, width: 100, height: 100, joints: [:], timestampValue: 800, timestampTimescale: 600)
        let serve = ServeEvidence(ready: ready, trophy: ready, contact: ready, finish: finish,
                                  elbowAngle: nil, kneeAngle: nil, reachHeight: 1.8, confidence: 0.8)
        let segment = try XCTUnwrap(ServeReplaySegment(serve: serve))
        XCTAssertEqual(segment.start, CMTime(value: 220, timescale: 600))
        XCTAssertEqual(segment.end, CMTime(value: 800, timescale: 600))

        let invalid = ServeEvidence(ready: finish, trophy: finish, contact: finish, finish: ready,
                                    elbowAngle: nil, kneeAngle: nil, reachHeight: 1.8, confidence: 0.8)
        XCTAssertNil(ServeReplaySegment(serve: invalid))
    }

    func testThreePointAngleAndDegeneratePoints() {
        XCTAssertEqual(PoseFrame.angle(.init(x: 0, y: 0), .init(x: 1, y: 0), .init(x: 2, y: 0))!, 180, accuracy: 0.001)
        XCTAssertEqual(PoseFrame.angle(.init(x: 0, y: 1), .init(x: 0, y: 0), .init(x: 1, y: 0))!, 90, accuracy: 0.001)
        XCTAssertNil(PoseFrame.angle(.init(x: 0, y: 0), .init(x: 0, y: 0), .init(x: 1, y: 0)))
    }

    func testGeometryRestoresAspectRatio() {
        let square = PoseFrame(time: 0, width: 1000, height: 1000, joints: ["a": .init(x: 0.2, y: 0.2), "b": .init(x: 0.4, y: 0.4), "c": .init(x: 0.6, y: 0.2)])
        let wide = PoseFrame(time: 0, width: 2000, height: 1000, joints: ["a": .init(x: 0.1, y: 0.2), "b": .init(x: 0.2, y: 0.4), "c": .init(x: 0.3, y: 0.2)])
        XCTAssertEqual(square.angle("a", "b", "c")!, wide.angle("a", "b", "c")!, accuracy: 0.001)
    }

    func testMissingAndLowConfidenceAreUnavailable() {
        let frame = PoseFrame(time: 0, width: 100, height: 100, joints: ["rightWrist": .init(x: 0.5, y: 0.9, confidence: 0.1)])
        XCTAssertNil(frame.point("rightWrist"))
        XCTAssertNil(frame.elbow(.right))
        XCTAssertNil(frame.reach(.right))
    }

    func testFullCycleProducesOneEventAndFourOrderedEvidenceFrames() {
        let results = ServeDetector.detect(frames: makeCycle(), hand: .right, cameraAngle: .side)
        XCTAssertEqual(results.count, 1)
        guard let serve = results.first else { return }
        XCTAssertLessThan(serve.ready.time, serve.trophy.time)
        XCTAssertLessThan(serve.trophy.time, serve.contact.time)
        XCTAssertLessThan(serve.contact.time, serve.finish.time)
        XCTAssertGreaterThan(serve.elbowAngle!, 165)
    }

    func testMirroredLeftHandHasEquivalentMeasurements() {
        let right = makeCycle()
        let left = right.map { frame in
            let joints = Dictionary(uniqueKeysWithValues: frame.joints.map { key, p in
                let mirrored = key.hasPrefix("right") ? key.replacingOccurrences(of: "right", with: "left") : key.replacingOccurrences(of: "left", with: "right")
                return (mirrored, PosePoint(x: 1 - p.x, y: p.y, confidence: p.confidence))
            })
            return PoseFrame(time: frame.time, width: frame.width, height: frame.height, joints: joints)
        }
        let r = ServeDetector.detect(frames: right, hand: .right, cameraAngle: .side)
        let l = ServeDetector.detect(frames: left, hand: .left, cameraAngle: .side)
        XCTAssertEqual(l.count, 1)
        XCTAssertEqual(r.first?.reachHeight, l.first?.reachHeight)
        XCTAssertEqual(r.first?.elbowAngle, l.first?.elbowAngle)
        XCTAssertTrue(ServeDetector.detect(frames: left, hand: .right, cameraAngle: .side).isEmpty)
    }

    func testStaticHandRaiseAndUnfinishedMotionDoNotCount() {
        let cycle = makeCycle()
        let raised = cycle[45]
        let stationary = (0..<120).map { PoseFrame(time: Double($0) / 30, width: raised.width, height: raised.height, joints: raised.joints) }
        XCTAssertTrue(ServeDetector.detect(frames: stationary, hand: .right, cameraAngle: .side).isEmpty)
        XCTAssertTrue(ServeDetector.detect(frames: Array(cycle.prefix(47)), hand: .right, cameraAngle: .side).isEmpty)
        XCTAssertTrue(ServeDetector.detect(frames: [], hand: .right, cameraAngle: .side).isEmpty)
    }

    func testCutAndOcclusionBreakCycleInsteadOfInventingJoints() {
        let frames = makeCycle()
        let cut = frames.enumerated().filter { !(30...36).contains($0.offset) }.map(\.element)
        XCTAssertTrue(ServeDetector.detect(frames: cut, hand: .right, cameraAngle: .side).isEmpty)
        let missing = frames.enumerated().map { index, frame in
            (30...40).contains(index) ? PoseFrame(time: frame.time, width: frame.width, height: frame.height, joints: [:]) : frame
        }
        XCTAssertTrue(ServeDetector.detect(frames: missing, hand: .right, cameraAngle: .side).isEmpty)
    }

    func testBriefMissingSampleDoesNotDuplicateServeOrInventCoordinates() {
        let frames = makeCycle().enumerated().map { index, frame in
            index == 37 ? PoseFrame(time: frame.time, width: frame.width, height: frame.height, joints: [:]) : frame
        }
        let events = ServeDetector.detect(frames: frames, hand: .right, cameraAngle: .side)
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].phases.allSatisfy { !$0.joints.isEmpty })
        let ambiguous = makeCycle().enumerated().map { index, frame -> PoseFrame in
            var frame = frame
            frame.multiplePeople = index == 37
            return frame
        }
        XCTAssertTrue(ServeDetector.detect(frames: ambiguous, hand: .right, cameraAngle: .side).isEmpty)
    }

    func testPreparationOcclusionBreaksCycle() {
        let frames = makeCycle().enumerated().map { index, frame in
            (15...29).contains(index) ? PoseFrame(time: frame.time, width: frame.width, height: frame.height, joints: [:]) : frame
        }
        XCTAssertTrue(ServeDetector.detect(frames: frames, hand: .right, cameraAngle: .side).isEmpty)
    }

    func testConfidenceIncludesTorsoTossAndMeasuredLegs() {
        for weakJoints in [["leftShoulder", "leftHip", "leftWrist"], ["leftKnee", "leftAnkle", "rightKnee", "rightAnkle"]] {
            let frames = makeCycle().map { frame in
                var joints = frame.joints
                for key in weakJoints { joints[key]?.confidence = 0.51 }
                return PoseFrame(time: frame.time, width: frame.width, height: frame.height, joints: joints)
            }
            let events = ServeDetector.detect(frames: frames, hand: .right, cameraAngle: .side)
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events[0].confidence, 0.51, accuracy: 0.001)
            XCTAssertFalse(makeReport(events + events + events).hasRepeatableEvidence)
        }
    }

    func testMultipleCyclesAreNotDuplicatedAndRearViewOmitsAngles() {
        let frames = (0..<3).flatMap { makeCycle(offset: Double($0) * 3) }
        let serves = ServeDetector.detect(frames: frames, hand: .right, cameraAngle: .rear)
        XCTAssertEqual(serves.count, 3)
        XCTAssertTrue(serves.allSatisfy { $0.elbowAngle == nil && $0.kneeAngle == nil })
        let report = makeReport(serves)
        XCTAssertTrue(report.hasRepeatableEvidence)
        XCTAssertNotNil(report.reachSpread)
        XCTAssertTrue(report.tips.allSatisfy { $0.id != "extension" && $0.id != "loading" })
    }

    func testSmallSamplesCannotClaimConsistency() {
        let serves = ServeDetector.detect(frames: makeCycle(), hand: .right, cameraAngle: .side)
        let report = makeReport(serves)
        XCTAssertFalse(report.hasRepeatableEvidence)
        XCTAssertNil(report.reachSpread)
        XCTAssertTrue(report.limitations.contains { $0.contains("至少需要 3") })
    }

    func testLowEvidenceCoverageDoesNotBecomeRecurringFaultsJustByRepetition() {
        let good = ServeDetector.detect(frames: makeCycle(), hand: .right, cameraAngle: .side)[0]
        let weak = ServeEvidence(ready: good.ready, trophy: good.trophy, contact: good.contact, finish: good.finish,
                                elbowAngle: good.elbowAngle, kneeAngle: good.kneeAngle, reachHeight: good.reachHeight, confidence: 0.4)
        let report = makeReport([weak, weak, weak, weak])
        XCTAssertFalse(report.hasRepeatableEvidence)
        XCTAssertNil(report.reachSpread)
    }

    func testReportRoundTripPreservesEvidence() throws {
        let report = makeReport(ServeDetector.detect(frames: makeCycle(), hand: .right, cameraAngle: .side))
        let copy = try JSONDecoder().decode(SessionReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(copy.id, report.id)
        XCTAssertEqual(copy.serves.count, 1)
        XCTAssertEqual(copy.serves.first?.contact.time, report.serves.first?.contact.time)
    }

    func testExactVideoTimestampSurvivesPersistenceAndLegacySeekNeverTruncates() throws {
        let exact = PoseFrame(time: 11.0 / 30, width: 320, height: 240, joints: [:], timestampValue: 220, timestampTimescale: 600)
        let copy = try JSONDecoder().decode(PoseFrame.self, from: JSONEncoder().encode(exact))
        XCTAssertEqual(copy.presentationTime.value, 220)
        XCTAssertEqual(copy.presentationTime.timescale, 600)
        for index in 1..<100 {
            let legacy = PoseFrame(time: Double(index) / 30, width: 320, height: 240, joints: [:])
            XCTAssertGreaterThanOrEqual(legacy.presentationTime.seconds, Double(index) / 30)
        }
    }

    func makeReport(_ serves: [ServeEvidence]) -> SessionReport {
        SessionReport(hand: .right, cameraAngle: .rear, duration: 9, analyzedFrames: 270, readableFrames: 250, multiplePersonFrames: 0, serves: serves)
    }

    func makeCycle(offset: Double = 0) -> [PoseFrame] {
        let keys: [(Double, Double, Double, Double, Double, Double)] = [
            (0, 0.62, 0.48, 0.64, 0.57, 0.48),
            (0.4, 0.62, 0.48, 0.64, 0.57, 0.48),
            (1.0, 0.72, 0.78, 0.72, 0.65, 0.94),
            (1.2, 0.72, 0.78, 0.72, 0.65, 0.94),
            (1.5, 0.6, 0.98, 0.6, 0.815, 0.65),
            (1.85, 0.35, 0.46, 0.53, 0.59, 0.48),
            (2.5, 0.62, 0.48, 0.64, 0.57, 0.48)
        ]
        return (0...75).map { index in
            let t = Double(index) / 30
            let end = keys.firstIndex(where: { $0.0 >= t }) ?? keys.count - 1
            let a = keys[max(0, end - 1)], b = keys[end]
            let fraction = b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0
            func lerp(_ x: Double, _ y: Double) -> Double { x + (y - x) * fraction }
            let joints: [String: PosePoint] = [
                "rightShoulder": .init(x: 0.6, y: 0.65), "leftShoulder": .init(x: 0.45, y: 0.65),
                "rightHip": .init(x: 0.6, y: 0.4), "leftHip": .init(x: 0.45, y: 0.4),
                "rightElbow": .init(x: lerp(a.3, b.3), y: lerp(a.4, b.4)),
                "rightWrist": .init(x: lerp(a.1, b.1), y: lerp(a.2, b.2)),
                "leftElbow": .init(x: 0.4, y: 0.75), "leftWrist": .init(x: 0.4, y: lerp(a.5, b.5)),
                "leftKnee": .init(x: 0.4, y: 0.25), "leftAnkle": .init(x: 0.45, y: 0.1),
                "rightKnee": .init(x: 0.55, y: 0.25), "rightAnkle": .init(x: 0.6, y: 0.1)
            ]
            return PoseFrame(time: t + offset, width: 1000, height: 1000, joints: joints)
        }
    }
}
