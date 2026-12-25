import AVFoundation
import VideoToolbox
@testable import RallyEngine

/// A small video whose every picture shows its own number as black and white bars, with noise as sound.
/// Like a phone recording it uses pictures that depend on later ones, and it starts a little way into the file.
struct NumberedMovie {
    static let fps = 30
    private static let width = 384, height = 216, bars = 12

    let url: URL
    /// The sound from the first moment on, one channel.
    let noise: [Float]
    private let lead: CMTime

    /// - Parameter soundSeconds: How long the sound lasts, when it should stop before the picture.
    init(seconds: Int, soundSeconds: Int? = nil, keyframeEvery: Int, lead: CMTime = CMTime(value: 69, timescale: 600)) async throws {
        url = FileManager.default.temporaryDirectory.appending(path: "numbered-\(UUID().uuidString).mov")
        self.lead = lead
        var random = SystemRandomNumberGenerator()
        let noise = (0..<seconds * 48_000).map { _ in Float.random(in: -0.4...0.4, using: &random) }
        self.noise = noise

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: 1_500_000, AVVideoMaxKeyFrameIntervalKey: keyframeEvery, AVVideoAllowFrameReorderingKey: true]
        let hevc = Self.abilities(of: kCMVideoCodecType_HEVC)
        // Asking an encoder for something it does not know raises an exception.
        if hevc?[kVTCompressionPropertyKey_AllowOpenGOP as String] != nil { compression[kVTCompressionPropertyKey_AllowOpenGOP as String] = true }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc == nil ? AVVideoCodecType.h264 : .hevc, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: compression,
        ])
        video.mediaTimeScale = 600
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Self.width, kCVPixelBufferHeightKey as String: Self.height,
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 192_000,
        ])
        writer.add(video)
        writer.add(audio)
        writer.startWriting()
        writer.startSession(atSourceTime: lead)

        let format = try CMAudioFormatDescription(audioStreamBasicDescription: AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        ))
        // The writer holds back whichever kind is ahead, so both have to be fed at the same time.
        nonisolated(unsafe) let (videoInput, audioInput, pictures, movie) = (video, audio, pixels, writer)
        /// A writer that gave up, for lack of an encoder for example, never asks for more.
        @Sendable func wait(for isReady: () -> Bool) async throws {
            while !isReady() {
                if movie.status != .writing { throw movie.error ?? MatchError.unreadable }
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for number in 0..<seconds * Self.fps {
                    try await wait { videoInput.isReadyForMoreMediaData }
                    let picture = try Self.picture(number, from: pictures.pixelBufferPool!)
                    pictures.append(picture, withPresentationTime: CMTime(value: Int64(number * 20), timescale: 600))
                }
                videoInput.markAsFinished()
            }
            group.addTask {
                for second in 0..<(soundSeconds ?? seconds) {
                    try await wait { audioInput.isReadyForMoreMediaData }
                    let block = try CMBlockBuffer(length: 48_000 * 4, flags: .assureMemoryNow)
                    try noise[second * 48_000..<(second + 1) * 48_000].withUnsafeBytes { try block.replaceDataBytes(with: $0) }
                    audioInput.append(try CMSampleBuffer(
                        dataBuffer: block, formatDescription: format, numSamples: 48_000,
                        presentationTimeStamp: lead + CMTime(value: Int64(second), timescale: 1), packetDescriptions: []
                    ))
                }
                audioInput.markAsFinished()
            }
            for try await _ in group {}
        }
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    /// What this Mac can do in a video format, or nil when it cannot write it. Virtual machines may lack the encoder phones have.
    private static func abilities(of codec: CMVideoCodecType) -> [String: Any]? {
        var properties: CFDictionary?
        let status = VTCopySupportedPropertyDictionaryForEncoder(
            width: Int32(width), height: Int32(height), codecType: codec, encoderSpecification: nil, encoderIDOut: nil, supportedPropertiesOut: &properties
        )
        return status == noErr ? properties as? [String: Any] : nil
    }

    /// The number of the picture on screen at a given time.
    func number(at time: Double) -> Int { Int(((time + lead.seconds) * Double(Self.fps) + 0.001).rounded(.down)) }

    /// Every picture of a video file: when it is shown and which number it carries.
    static func pictures(in url: URL) async throws -> [(time: Double, number: Int)] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        reader.startReading()
        var pictures: [(Double, Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let picture = sample.imageBuffer else { continue }
            pictures.append((sample.presentationTimeStamp.seconds, number(on: picture)))
        }
        if let error = reader.error { throw error }
        return pictures
    }

    private static func picture(_ number: Int, from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let picture = made else { throw MatchError.unreadable }
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let luma = CVPixelBufferGetBaseAddressOfPlane(picture, 0)!, stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
        for y in 0..<height {
            for bar in 0..<bars { memset(luma + y * stride + bar * width / bars, number >> bar & 1 == 1 ? 220 : 30, width / bars) }
        }
        memset(CVPixelBufferGetBaseAddressOfPlane(picture, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(picture, 1) * height / 2)
        return picture
    }

    private static func number(on picture: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        let middle = CVPixelBufferGetBaseAddressOfPlane(picture, 0)!.assumingMemoryBound(to: UInt8.self) + height / 2 * CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
        return (0..<bars).reduce(0) { $0 | (middle[$1 * width / bars + width / bars / 2] > 125 ? 1 << $1 : 0) }
    }
}
