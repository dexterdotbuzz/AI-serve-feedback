import AVFoundation
import CoreImage
import Vision
import simd

extension AVAsset {
    /// Does work that begins with loading facts from this video. Once the task is cancelled, loading ends at once and nothing but the cancellation is reported.
    func unlessCancelled<Result>(_ work: () async throws -> Result) async throws -> Result {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            do { return try await work() } catch {
                // AVFoundation reports an error of its own after `cancelLoading`.
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            cancelLoading()
        }
    }
}

/// The video track facts needed to look at upright frames.
struct VideoSource: @unchecked Sendable {
    let asset: AVAsset
    let track: AVAssetTrack
    let orientation: CGImagePropertyOrientation
    /// Upright size in pixels as delivered by `reader`.
    let size: SIMD2<Float>
    let duration: Double
    private let decodedWidth: Int
    private let decodedHeight: Int
    private let isTenBit: Bool

    init(asset: AVAsset) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MatchError.noVideo }
        let (natural, transform, formats) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions)
        self.asset = asset
        self.track = track
        duration = try await asset.load(.duration).seconds

        // 1080p is plenty to see a wrist move; decoding 4K at full size would cost four times the memory.
        let shrink = min(1, 1080 / min(natural.width, natural.height))
        decodedWidth = Int((natural.width * shrink / 2).rounded()) * 2
        decodedHeight = Int((natural.height * shrink / 2).rounded()) * 2

        let quarterTurns = Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded() + 4) % 4
        orientation = [.up, .right, .down, .left][quarterTurns]
        let width = Float(decodedWidth), height = Float(decodedHeight)
        size = quarterTurns.isMultiple(of: 2) ? [width, height] : [height, width]

        // Asking for the native depth lets the hardware decoder skip a conversion.
        let depth = formats.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int }
        isTenBit = depth == 10
    }

    func reader(from start: Double, to end: Double) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: isTenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: decodedWidth,
            kCVPixelBufferHeightKey as String: decodedHeight,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MatchError.unreadable }
        return (reader, output)
    }
}

/// An upright rectangle of the frame, y pointing down.
struct Patch: Sendable, Equatable {
    var origin: SIMD2<Float>
    var size: SIMD2<Float>

    var centre: SIMD2<Float> { origin + size / 2 }

    /// A patch around a player: wide enough for a sprint, tall enough for a serve, small enough that the body stays large.
    static func around(_ centre: SIMD2<Float>, torso: Float, in frame: SIMD2<Float>) -> Patch {
        let size = simd_min([torso * 14, torso * 7], frame)
        return Patch(origin: simd_clamp(centre - size / 2, .zero, frame - size), size: size)
    }

    /// Patches of one height that cover the whole frame with half of each overlapping the next.
    static func grid(height: Float, in frame: SIMD2<Float>) -> [Patch] {
        let size = simd_min([height * 2, height], frame)
        func offsets(_ whole: Float, _ part: Float) -> [Float] {
            let steps = Int(((whole - part) / (part / 2)).rounded(.up))
            return steps <= 0 ? [0] : (0...steps).map { (whole - part) * Float($0) / Float(steps) }
        }
        return offsets(frame.y, size.y).flatMap { y in offsets(frame.x, size.x).map { Patch(origin: [$0, y], size: size) } }
    }
}

/// Runs the body-pose request on one patch at a time. Handing Vision the whole frame loses a third of the players.
final class BodyFinder {
    private static let joints: [VNHumanBodyPoseObservation.JointName] = [
        .leftShoulder, .rightShoulder, .root, .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle, .leftWrist, .rightWrist,
    ]

    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    private let request = VNDetectHumanBodyPoseRequest()
    private var pools: [SIMD2<Int>: CVPixelBufferPool] = [:]

    /// The largest, lowest person in the patch: the one standing closest to the camera.
    ///
    /// `previous` breaks near-ties. Two people chatting at the net look the same size, and hopping between them would look like a swing.
    func nearestPlayer(in buffer: CVPixelBuffer, of source: VideoSource, patch: Patch, time: Double, previous: BodyFrame? = nil) throws -> BodyFrame? {
        let picture = try cut(patch, from: buffer, of: source)
        try VNImageRequestHandler(cvPixelBuffer: picture).perform([request])
        func score(_ body: (frame: BodyFrame, nearness: Float)) -> Float {
            guard let previous else { return body.nearness }
            return body.nearness - 0.5 * min(previous.torso, simd_distance(body.frame.centre, previous.centre))
        }
        return (request.results ?? []).compactMap { body(from: $0, patch: patch, time: time) }.max { score($0) < score($1) }?.frame
    }

    private func cut(_ patch: Patch, from buffer: CVPixelBuffer, of source: VideoSource) throws -> CVPixelBuffer {
        let scale = 720 / patch.size.x
        let width = 720, height = max(2, Int((patch.size.y * scale / 2).rounded()) * 2)
        let bottom = source.size.y - patch.origin.y - patch.size.y
        let image = CIImage(cvPixelBuffer: buffer).oriented(source.orientation)
            .transformed(by: CGAffineTransform(translationX: CGFloat(-patch.origin.x), y: CGFloat(-bottom)))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try pool(width: width, height: height), &output)
        guard let output else { throw MatchError.unreadable }
        context.render(image, to: output, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        return output
    }

    private func pool(width: Int, height: Int) throws -> CVPixelBufferPool {
        if let pool = pools[[width, height]] { return pool }
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ] as CFDictionary, &pool)
        guard let pool else { throw MatchError.unreadable }
        pools[[width, height]] = pool
        return pool
    }

    private func body(from observation: VNHumanBodyPoseObservation, patch: Patch, time: Double) -> (frame: BodyFrame, nearness: Float)? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        func position(_ index: Int, atLeast confidence: Float) -> SIMD2<Float>? {
            guard let point = points[Self.joints[index]], point.confidence >= confidence else { return nil }
            return patch.origin + SIMD2(Float(point.location.x), 1 - Float(point.location.y)) * patch.size
        }
        func middle(_ range: Range<Int>, atLeast confidence: Float) -> SIMD2<Float>? {
            let found = range.compactMap { position($0, atLeast: confidence) }
            return found.isEmpty ? nil : found.reduce(.zero, +) / Float(found.count)
        }
        guard let shoulders = middle(0..<2, atLeast: 0.15), let hips = middle(2..<5, atLeast: 0.15) else { return nil }
        let torso = simd_distance(shoulders, hips)
        let lowest = (5..<9).compactMap { position($0, atLeast: 0.15)?.y }.max() ?? hips.y
        let frame = BodyFrame(
            time: time, torso: torso, centre: (shoulders + hips) / 2, uprightness: (hips.y - shoulders.y) / max(torso, 1),
            shoulders: middle(0..<2, atLeast: 0.2),
            wrists: [position(9, atLeast: 0.2), position(10, atLeast: 0.2)]
        )
        return (frame, torso + 0.4 * lowest)
    }
}
