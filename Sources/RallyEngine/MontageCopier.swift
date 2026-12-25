import AVFoundation

/// Writes a montage by copying the compressed pictures as they are. Only the sound is compressed again, so that it can be cut to the sample.
///
/// Apple's own pass-through export keeps leftover pictures in the file and hides them with an edit list, which players from other makers ignore.
/// The files written here contain exactly the pictures that are shown.
struct MontageCopier: @unchecked Sendable {
    let index: FrameIndex
    let audio: AVAssetTrack?
    let transform: CGAffineTransform

    func write(_ montage: Montage, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let pictures = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: index.format)
        pictures.expectsMediaDataInRealTime = false
        pictures.transform = transform
        pictures.mediaTimeScale = index.timescale
        writer.add(pictures)

        let sound = audio.map { _ in
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioReader.sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
            ])
        }
        if let sound {
            sound.expectsMediaDataInRealTime = false
            writer.add(sound)
        }
        guard writer.startWriting() else { throw writer.error ?? MatchError.unreadable }
        writer.startSession(atSourceTime: .zero)

        let session = Session(writer: writer, total: montage.duration, tracks: sound == nil ? 1 : 2, progress: progress)
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await copyPictures(of: montage, to: pictures, in: session) }
                if let sound, let audio { group.addTask { try await copySound(of: montage, from: audio, to: sound, in: session) } }
                // Unlike waitForAll, this stops at the first failure. The other task would wait forever for a writer that needs both.
                for try await _ in group {}
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        writer.endSession(atSourceTime: CMTime(seconds: montage.duration, preferredTimescale: 48_000))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MatchError.unreadable }
        progress(1)
    }

    // MARK: Pictures

    private func copyPictures(of montage: Montage, to input: AVAssetWriterInput, in session: Session) async throws {
        let shown = try montage.parts.map { part in try index.frames(in: part.source).filter { part.source.containsTime($0.time) } }
        // A picture has to be decoded before it is shown. This is the longest head start any of them needs.
        let headStart = shown.flatMap { frames in zip(frames.map(\.time).sorted(), frames).map { $0 - $1.time } }.max() ?? .zero

        var offset = CMTime.zero
        for (part, frames) in zip(montage.parts, shown) {
            let order = frames.map(\.time).sorted()
            var position = 0
            try await forEachPicture(in: part.source) { picture in
                guard position < frames.count, picture.presentationTimeStamp == frames[position].stamp else { return }
                let shift = offset - part.source.start
                let next = position + 1 < order.count ? order[position + 1] : part.source.end
                let timing = CMSampleTimingInfo(
                    duration: next - order[position],
                    presentationTimeStamp: frames[position].time + shift,
                    decodeTimeStamp: order[position] + shift - headStart
                )
                position += 1
                let sample = position == frames.count ? try endingSequence(picture) : picture
                try await session.append(try CMSampleBuffer(copying: sample, withNewTiming: [timing]), to: input)
            }
            guard position == frames.count else { throw MatchError.unreadable }
            offset = offset + part.source.duration
        }
        input.markAsFinished()
    }

    /// Hands over the compressed pictures needed for `range`, in the order they are stored.
    private func forEachPicture(in range: CMTimeRange, _ body: (CMSampleBuffer) async throws -> Void) async throws {
        let reader = try AVAssetReader(asset: index.asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: index.track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MatchError.unreadable }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            for picture in try sample.singleSampleBuffers() { try await body(picture) }
        }
        if reader.status == .failed { throw reader.error ?? MatchError.unreadable }
    }

    /// Adds an "end of sequence" mark after the last picture of a part.
    /// HEVC numbers its pictures, and without the mark a decoder would try to continue the numbering across the cut.
    private func endingSequence(_ picture: CMSampleBuffer) throws -> CMSampleBuffer {
        var lengthBytes: Int32 = 0
        let isHEVC = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
            index.format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil, nalUnitHeaderLengthOut: &lengthBytes
        ) == noErr
        guard isHEVC, let data = picture.dataBuffer else { return picture }
        let mark = [UInt8](repeating: 0, count: Int(lengthBytes) - 1) + [2, 36 << 1, 1]
        let longer = try data.dataBytes() + mark
        let result = try CMSampleBuffer(
            dataBuffer: longer.withUnsafeBytes(Self.block), formatDescription: picture.formatDescription, numSamples: 1,
            sampleTimings: picture.sampleTimingInfos(), sampleSizes: [longer.count]
        )
        for (key, value) in picture.sampleAttachments[0] { result.sampleAttachments[0][key] = value }
        return result
    }

    // MARK: Sound

    private func copySound(of montage: Montage, from track: AVAssetTrack, to input: AVAssetWriterInput, in session: Session) async throws {
        let reader = AudioReader(asset: index.asset, track: track, channels: 2)
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: AudioStreamBasicDescription(
            mSampleRate: AudioReader.sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        ))
        var written = 0
        for part in montage.parts {
            let steps = max(1, Int(((part.end - part.start) / AudioReader.step).rounded(.up)))
            for i in 0..<steps {
                let from = part.start + (part.end - part.start) * Double(i) / Double(steps)
                let to = part.start + (part.end - part.start) * Double(i + 1) / Double(steps)
                let shift = part.source.start.seconds - part.start
                var samples = try await Self.onAnotherThread { try reader.sound(from: from + shift, to: to + shift) }
                // Counting from the start of the montage keeps rounding from adding up over many parts.
                let wanted = (AudioReader.position(to) - written) * 2
                samples = Array(samples.prefix(wanted)) + [Float](repeating: 0, count: max(0, wanted - samples.count))
                if i == 0 { Self.fade(&samples, atEnd: false) }
                if i == steps - 1 { Self.fade(&samples, atEnd: true) }

                let time = CMTime(value: CMTimeValue(written), timescale: CMTimeScale(AudioReader.sampleRate))
                let data = try samples.withUnsafeBytes(Self.block)
                let sample = try CMSampleBuffer(dataBuffer: data, formatDescription: format, numSamples: samples.count / 2, presentationTimeStamp: time, packetDescriptions: [])
                try await session.append(sample, to: input)
                written += samples.count / 2
            }
        }
        input.markAsFinished()
    }

    /// Reading pictures already keeps one of Swift's threads waiting. If reading sound took a second one, a device with two cores would have none left
    /// for the system, which needs one to deliver either of them.
    private static func onAnotherThread<Value>(_ work: @escaping () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result(catching: work)) }
        }
    }

    /// Ten milliseconds of fading hide the click that two unrelated sounds make where they meet.
    static func fade(_ samples: inout [Float], atEnd: Bool) {
        let frames = min(480, samples.count / 2)
        for i in 0..<frames {
            let frame = atEnd ? samples.count / 2 - 1 - i : i
            samples[frame * 2] *= Float(i) / 480
            samples[frame * 2 + 1] *= Float(i) / 480
        }
    }

    // MARK: Writing

    private static func block(_ bytes: UnsafeRawBufferPointer) throws -> CMBlockBuffer {
        let block = try CMBlockBuffer(length: bytes.count, flags: .assureMemoryNow)
        try block.replaceDataBytes(with: bytes)
        return block
    }

    /// One file being written by two tasks.
    private final class Session: @unchecked Sendable {
        private let writer: AVAssetWriter
        private let total: Double
        private let tracks: Int
        private let progress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var reached: [ObjectIdentifier: Double] = [:]
        private var told = 0.0

        init(writer: AVAssetWriter, total: Double, tracks: Int, progress: @escaping @Sendable (Double) -> Void) {
            self.writer = writer
            self.total = max(total, 0.001)
            self.tracks = tracks
            self.progress = progress
        }

        func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput) async throws {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? MatchError.unreadable }
                try await Task.sleep(for: .milliseconds(3))
            }
            let time = max(0, sample.presentationTimeStamp.seconds)
            guard input.append(sample) else { throw writer.error ?? MatchError.unreadable }
            report(time, for: input)
        }

        /// Once for each percent. There can be a hundred thousand pictures, and whoever shows the progress draws a page again each time.
        private func report(_ time: Double, for input: AVAssetWriterInput) {
            lock.withLock {
                reached[ObjectIdentifier(input)] = time
                let fraction = min(1, reached.values.reduce(0, +) / (total * Double(tracks)))
                guard fraction >= told + 0.01 else { return }
                told = fraction
                progress(fraction)
            }
        }
    }
}
