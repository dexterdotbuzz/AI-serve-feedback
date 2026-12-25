import AVFoundation
import ImageIO
import XCTest
@testable import ServeAnalysisCore

final class NativeVideoTests: XCTestCase {
    func testPreCancelledAnalysisDoesNotStartLoadingAnAsset() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let task = Task.detached {
            // Ensure cancellation precedes the real analysis entry point, regardless of scheduling.
            while !Task.isCancelled { await Task.yield() }
            return try await VideoAnalyzer.analyze(url: directory.appendingPathComponent("missing.mov"), folder: directory, hand: .right, angle: .side) { _ in }
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled analysis must stop before attempting media loading")
        } catch {
            XCTAssertTrue(error is CancellationError, "Cancellation must not become a media-loading error: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testEvidenceUsesTheSameFrameRatherThanThePreviousFrame() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("alternating.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixel = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixel, [])
            let context = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: 320, height: 240,
                                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))
            context.setFillColor(gray: index % 2 == 0 ? 0.08 : 0.9, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: CMTimeValue(index * 20), timescale: 600)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let composition = AVMutableVideoComposition(propertiesOf: asset)
        func frame(_ index: Int) -> PoseFrame {
            PoseFrame(time: Double(index) / 30, width: 320, height: 240, joints: [:], timestampValue: Int64(index * 20), timestampTimescale: 600)
        }
        var serves = [ServeEvidence(ready: frame(0), trophy: frame(10), contact: frame(11), finish: frame(15), elbowAngle: nil, kneeAngle: nil, reachHeight: 0, confidence: 1)]
        try await VideoAnalyzer.writeEvidence(asset: asset, track: track, composition: composition, serves: &serves, folder: directory)
        let imageURL = directory.appendingPathComponent(serves[0].imageNames[2])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -160, y: -120, width: 320, height: 240))
        XCTAssertGreaterThan(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]), 500, "Frame 11 is bright; frame 10 is dark")
    }

    func testActualAVFoundationAndVisionDoNotFindServesInBlankVideo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("blank.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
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
        XCTAssertEqual(writer.status, .completed)
        let report = try await VideoAnalyzer.analyze(url: url, folder: directory, hand: .right, angle: .side) { _ in }
        XCTAssertGreaterThanOrEqual(report.analyzedFrames, 28)
        XCTAssertEqual(report.readableFrames, 0)
        XCTAssertTrue(report.serves.isEmpty)
        XCTAssertNil(report.medianElbow)
    }
}
