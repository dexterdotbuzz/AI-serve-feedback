import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreImage
import Vision

enum AnalysisError: LocalizedError {
    case invalidVideo, tooLong, noCamera, permission, unreadable, poseUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidVideo: return "這個檔案沒有可讀的影片畫面。請改選 MOV 或 MP4 影片。"
        case .tooLong: return "請先將影片裁成 3 分鐘以內，保留約 8–10 次發球。"
        case .noCamera: return "這台裝置沒有可用相機，請從照片或檔案匯入影片。"
        case .permission: return "尚未允許使用相機。請到「設定」開啟相機權限，或改用匯入影片。"
        case .unreadable: return "影片讀取未完成。請確認檔案已下載到裝置，再重試一次。"
        case .poseUnavailable:
            #if targetEnvironment(simulator)
            return "這個模擬器沒有提供人體姿態模型。請改用實體 iPhone 或 iPad 進行影片分析。"
            #else
            return "目前無法啟動裝置內的人體姿態分析。請重新啟動 App 後再試一次。"
            #endif
        }
    }
}

enum VideoAnalyzer {
    static let jointNames: [(String, VNHumanBodyPoseObservation.JointName)] = [
        ("nose", .nose), ("leftShoulder", .leftShoulder), ("rightShoulder", .rightShoulder),
        ("leftElbow", .leftElbow), ("rightElbow", .rightElbow), ("leftWrist", .leftWrist), ("rightWrist", .rightWrist),
        ("leftHip", .leftHip), ("rightHip", .rightHip), ("leftKnee", .leftKnee), ("rightKnee", .rightKnee),
        ("leftAnkle", .leftAnkle), ("rightAnkle", .rightAnkle)
    ]

    static func analyze(url: URL, folder: URL, hand: RacketHand, angle: CameraAngle,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> SessionReport {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0.5, let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw AnalysisError.invalidVideo
        }
        guard duration <= 180 else { throw AnalysisError.tooLong }
        let fps = try await track.load(.nominalFrameRate)
        let composition = AVMutableVideoComposition(propertiesOf: asset)
        let originalSize = composition.renderSize
        guard originalSize.width > 0, originalSize.height > 0 else { throw AnalysisError.invalidVideo }
        // Render the preferred transform before Vision, so geometry and exported evidence share one orientation.
        let scale = min(1, 960 / max(originalSize.width, originalSize.height))
        let size = CGSize(width: max(2, floor(originalSize.width * scale / 2) * 2),
                          height: max(2, floor(originalSize.height * scale / 2) * 2))
        if let instruction = composition.instructions.first as? AVMutableVideoCompositionInstruction,
           let layer = instruction.layerInstructions.first as? AVMutableVideoCompositionLayerInstruction {
            let preferred = try await track.load(.preferredTransform)
            let natural = try await track.load(.naturalSize)
            let bounds = CGRect(origin: .zero, size: natural).applying(preferred)
            let transform = preferred.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .concatenating(CGAffineTransform(scaleX: size.width / originalSize.width, y: size.height / originalSize.height))
            layer.setTransform(transform, at: .zero)
        }
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(15, min(60, fps.rounded()))))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AnalysisError.invalidVideo }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? AnalysisError.unreadable }
        defer { reader.cancelReading() }
        let request = VNDetectHumanBodyPoseRequest()
        let cropRequest = VNDetectHumanBodyPoseRequest()
        let imageContext = CIContext(options: [.cacheIntermediates: false])
        var frames: [PoseFrame] = []
        var readable = 0
        var multiple = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            try autoreleasepool {
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard let image = CMSampleBufferGetImageBuffer(sample), time.isFinite else { return }
                let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: .up, options: [:])
                do { try handler.perform([request]) }
                catch {
                    let failure = error as NSError
                    if failure.domain == VNErrorDomain && failure.code == 9 { throw AnalysisError.poseUnavailable }
                    throw error
                }
                let people = (request.results ?? []).filter { $0.confidence >= 0.3 }
                var ambiguous = people.count > 1
                var joints: [String: PosePoint] = [:]
                if people.count == 1, let person = people.first {
                    func record(_ observation: VNHumanBodyPoseObservation, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) throws {
                        for (name, key) in jointNames {
                            let point = try observation.recognizedPoint(key)
                            if point.confidence >= 0.5, Double(point.confidence) > (joints[name]?.confidence ?? 0) {
                                joints[name] = PosePoint(x: crop.minX + point.location.x * crop.width,
                                                         y: crop.minY + point.location.y * crop.height,
                                                         confidence: Double(point.confidence))
                            }
                        }
                    }
                    try record(person)
                    // Like the upstream player crop: give the pose model more of the player and less court.
                    // Map every refined point back into the original frame before any measurement or drawing.
                    let points = try person.recognizedPoints(.all).values.filter { $0.confidence >= 0.2 }
                    if let x0 = points.map({ $0.location.x }).min(), let x1 = points.map({ $0.location.x }).max(),
                       let y0 = points.map({ $0.location.y }).min(), let y1 = points.map({ $0.location.y }).max(), y1 - y0 > 0.15 {
                        let bodyHeight = (y1 - y0) * size.height
                        let paddingX = bodyHeight * 0.28 / size.width
                        let paddingY = bodyHeight * 0.18 / size.height
                        let crop = CGRect(x: x0 - paddingX, y: y0 - paddingY, width: x1 - x0 + paddingX * 2, height: y1 - y0 + paddingY * 2)
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                        if crop.width < 0.85, let cropped = imageContext.createCGImage(CIImage(cvPixelBuffer: image), from: CGRect(x: crop.minX * size.width, y: crop.minY * size.height, width: crop.width * size.width, height: crop.height * size.height).integral) {
                            // Use the actual integer crop extent for inverse coordinates, including clipped edges.
                            let pixelRect = CGRect(x: crop.minX * size.width, y: crop.minY * size.height, width: crop.width * size.width, height: crop.height * size.height).integral
                            let actualCrop = CGRect(x: pixelRect.minX / size.width, y: pixelRect.minY / size.height, width: pixelRect.width / size.width, height: pixelRect.height / size.height)
                            try VNImageRequestHandler(cgImage: cropped, orientation: .up, options: [:]).perform([cropRequest])
                            if let refined = cropRequest.results {
                                if refined.count == 1 { try record(refined[0], crop: actualCrop) }
                                else if refined.count > 1 { joints.removeAll(); ambiguous = true }
                            }
                        }
                    }
                }
                if ambiguous { multiple += 1 }
                let frame = PoseFrame(time: time, width: Double(CVPixelBufferGetWidth(image)),
                                      height: Double(CVPixelBufferGetHeight(image)), joints: joints, multiplePeople: ambiguous)
                if frame.reach(hand) != nil && frame.elbow(hand) != nil && frame.point(hand.other.joint("Wrist")) != nil { readable += 1 }
                frames.append(frame)
                if frames.count % 10 == 0 { progress(min(0.9, time / duration * 0.9)) }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? AnalysisError.unreadable }
        try Task.checkCancellation()
        var serves = ServeDetector.detect(frames: frames, hand: hand, cameraAngle: angle)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 120)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 120)
        for i in serves.indices {
            for (phase, frame) in serves[i].phases.enumerated() {
                try Task.checkCancellation()
                var actual = CMTime.zero
                let image = try generator.copyCGImage(at: CMTime(seconds: frame.time, preferredTimescale: 600), actualTime: &actual)
                // Never overlay a pose on a different instant just because a decoder sought to a keyframe.
                guard abs(actual.seconds - frame.time) <= 0.04 else { throw AnalysisError.unreadable }
                let imageData = CFDataCreateMutable(nil, 0)!
                guard let destination = CGImageDestinationCreateWithData(imageData, UTType.jpeg.identifier as CFString, 1, nil) else { throw AnalysisError.unreadable }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { throw AnalysisError.unreadable }
                let data = imageData as Data
                let name = "serve-\(i)-phase-\(phase).jpg"
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
                serves[i].imageNames.append(name)
            }
        }
        progress(1)
        return SessionReport(hand: hand, cameraAngle: angle, duration: duration, analyzedFrames: frames.count,
                             readableFrames: readable, multiplePersonFrames: multiple, serves: serves)
    }
}
