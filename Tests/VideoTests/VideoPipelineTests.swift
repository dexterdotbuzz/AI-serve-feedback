import AVFoundation
import UIKit
import XCTest
@testable import ServeScope

final class VideoPipelineTests: XCTestCase {
    var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testRealDecoderAndVisionPipelineRejectBlankVideoWithoutInventingServes() async throws {
        let video = try await makeBlankVideo()
        #if targetEnvironment(simulator)
        do {
            let report = try await VideoAnalyzer.analyze(url: video, folder: directory, hand: .right, angle: .side) { _ in }
            XCTAssertTrue(report.serves.isEmpty)
            XCTAssertEqual(report.readableFrames, 0)
        } catch AnalysisError.poseUnavailable {
            // This runtime has no cnn_human_pose.espresso.weights. Verify its honest failure state.
            XCTAssertTrue(AnalysisError.poseUnavailable.localizedDescription.contains("實體"))
        }
        #else
        let report = try await VideoAnalyzer.analyze(url: video, folder: directory, hand: .right, angle: .side) { _ in }
        XCTAssertEqual(report.duration, 1, accuracy: 0.1)
        XCTAssertGreaterThanOrEqual(report.analyzedFrames, 28)
        XCTAssertEqual(report.readableFrames, 0)
        XCTAssertTrue(report.serves.isEmpty)
        XCTAssertNil(report.medianElbow)
        XCTAssertNil(report.reachSpread)
        #endif
    }

    func testInvalidVideoIsRecoverableError() async throws {
        let invalid = directory.appendingPathComponent("broken.mp4")
        try Data("not a video".utf8).write(to: invalid)
        do {
            _ = try await VideoAnalyzer.analyze(url: invalid, folder: directory, hand: .right, angle: .side) { _ in }
            XCTFail("Invalid media must not produce a report")
        } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }

    @MainActor func testStoreRoundTripAndDeleteRemoveVideoEvidenceAndReport() throws {
        let store = CoachStore(root: directory)
        var report = SessionReport(hand: .left, cameraAngle: .side, duration: 10, analyzedFrames: 300, readableFrames: 0, multiplePersonFrames: 0, serves: [])
        report.videoFileName = "video.mp4"
        let folder = store.folder(for: report)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("private test bytes".utf8).write(to: folder.appendingPathComponent("video.mp4"))
        try JSONEncoder().encode(report).write(to: folder.appendingPathComponent("report.json"))
        let reloaded = CoachStore(root: directory)
        XCTAssertEqual(reloaded.reports.map(\.id), [report.id])
        let exported = try ReportExporter.export(report, folder: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.path))
        reloaded.delete(report)
        XCTAssertTrue(reloaded.reports.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: exported.path))
        XCTAssertTrue(CoachStore(root: directory).reports.isEmpty)
    }

    @MainActor func testInterruptedSessionIsReclaimedAndCorruptReportDoesNotHideValidHistory() throws {
        let interrupted = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: interrupted, withIntermediateDirectories: true)
        try Data("unfinished video".utf8).write(to: interrupted.appendingPathComponent("video.mp4"))
        let corrupt = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        try Data("broken json".utf8).write(to: corrupt.appendingPathComponent("report.json"))
        let valid = SessionReport(hand: .right, cameraAngle: .side, duration: 10, analyzedFrames: 300, readableFrames: 0, multiplePersonFrames: 0, serves: [])
        let validFolder = directory.appendingPathComponent(valid.id.uuidString)
        try FileManager.default.createDirectory(at: validFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(valid).write(to: validFolder.appendingPathComponent("report.json"))
        let store = CoachStore(root: directory)
        XCTAssertNotNil(store.error)
        XCTAssertEqual(store.reports.map(\.id), [valid.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: interrupted.path))
    }

    @MainActor func testCancellationCleansOwnedSourceAndUnfinishedSession() async throws {
        let video = try await makeBlankVideo()
        let root = directory.appendingPathComponent("sessions")
        let store = CoachStore(root: root)
        store.analyze(video, removeSource: true)
        XCTAssertTrue(store.isAnalyzing)
        store.cancel()
        for _ in 0..<300 where store.isAnalyzing { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(store.isAnalyzing)
        XCTAssertTrue(store.reports.isEmpty)
        XCTAssertNil(store.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @MainActor func testSharingPreservesEvidencePixelDimensions() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 240), format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.85)).write(to: directory.appendingPathComponent("evidence.jpg"))
        let frame = PoseFrame(time: 0, width: 320, height: 240, joints: [:])
        var serve = ServeEvidence(ready: frame, trophy: frame, contact: frame, finish: frame, elbowAngle: nil, kneeAngle: nil, reachHeight: 0, confidence: 1)
        serve.imageNames = Array(repeating: "evidence.jpg", count: 4)
        let report = SessionReport(hand: .right, cameraAngle: .rear, duration: 1, analyzedFrames: 30, readableFrames: 30, multiplePersonFrames: 0, serves: [serve])
        let url = try ReportExporter.export(report, folder: directory)
        defer { try? FileManager.default.removeItem(at: url) }
        let html = try String(contentsOf: url, encoding: .utf8)
        let encoded = try XCTUnwrap(html.components(separatedBy: "data:image/jpeg;base64,").dropFirst().first).prefix { $0 != "'" }
        let data = try XCTUnwrap(Data(base64Encoded: String(encoded)))
        let embedded = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(embedded.width, 320)
        XCTAssertEqual(embedded.height, 240)
    }

    @MainActor func testSharedCoachingPointsToTheBallThatTriggeredTheTip() throws {
        let first = PoseFrame(time: 1, width: 320, height: 240, joints: [:])
        let second = PoseFrame(time: 4, width: 320, height: 240, joints: [:])
        let normal = ServeEvidence(ready: first, trophy: first, contact: first, finish: first,
                                   elbowAngle: 172, kneeAngle: 145, reachHeight: 1.9, confidence: 0.88)
        let bent = ServeEvidence(ready: second, trophy: second, contact: second, finish: second,
                                 elbowAngle: 145, kneeAngle: 145, reachHeight: 1.9, confidence: 0.6)
        let third = PoseFrame(time: 7, width: 320, height: 240, joints: [:])
        let alsoBent = ServeEvidence(ready: third, trophy: third, contact: third, finish: third,
                                     elbowAngle: 151, kneeAngle: 145, reachHeight: 1.9, confidence: 0.6)
        let report = SessionReport(hand: .left, cameraAngle: .side, duration: 8, analyzedFrames: 30,
                                   readableFrames: 30, multiplePersonFrames: 0, serves: [normal, bent, alsoBent])
        let url = try ReportExporter.export(report, folder: directory)
        defer { try? TemporaryReportFiles.remove(url) }
        let html = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(html.contains("片段提示・待確認"))
        XCTAssertTrue(html.contains("href='#evidence-reach-2'>第 2 球 · 4.00 秒"))
        XCTAssertTrue(html.contains("id='evidence-reach-2'"))
        XCTAssertTrue(html.contains("href='#evidence-reach-3'>第 3 球 · 7.00 秒"))
        XCTAssertTrue(html.contains("<details id='evidence-reach-3' open>"))
        XCTAssertFalse(html.contains("href='#evidence-reach-1'"))
        XCTAssertTrue(html.contains("教學階段 · 尚無自動定位"))
    }

    @MainActor func testStartupReclaimsAbandonedShareAndPreservesUnrelatedFiles() throws {
        let report = SessionReport(hand: .right, cameraAngle: .side, duration: 1, analyzedFrames: 30, readableFrames: 0, multiplePersonFrames: 0, serves: [])
        let export = try ReportExporter.export(report, folder: directory)
        let unrelated = FileManager.default.temporaryDirectory.appendingPathComponent("ServeScope-unrelated-\(UUID().uuidString).html")
        try Data("keep this".utf8).write(to: unrelated)
        defer {
            try? FileManager.default.removeItem(at: export)
            try? FileManager.default.removeItem(at: unrelated)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.path))
        _ = CoachStore(root: directory.appendingPathComponent("new-session-store"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func makeBlankVideo() async throws -> URL {
        let url = directory.appendingPathComponent("blank.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixel = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), 0, CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error! }
        return url
    }
}
