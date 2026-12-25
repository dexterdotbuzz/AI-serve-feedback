import AVFoundation

/// Streams the sound of a video at 48 kHz and keeps every sample at its true time.
struct AudioReader {
    static let sampleRate = ImpactDetector.sampleRate
    /// Seconds read per step. Every step starts from the clock again, so small timing errors cannot add up over an hour.
    static let step = 15.0

    let asset: AVAsset
    let track: AVAssetTrack
    /// Channels handed out, interleaved.
    var channels = 1

    /// Exactly `end - start` seconds of sound.
    ///
    /// AVFoundation closes holes in a recording without saying so, which pulls everything after the hole forward.
    /// A piece that comes out short is therefore read again in halves until the hole is pinned down, then filled with silence.
    func sound(from start: Double, to end: Double) throws -> [Float] {
        let wanted = (Self.position(end) - Self.position(start)) * channels
        var sound = try decoded(from: start, to: end)
        if sound.isEmpty { return [Float](repeating: 0, count: wanted) }
        if wanted - sound.count > Self.position(0.05) * channels, end - start > 0.25 {
            let middle = (start + end) / 2
            return try self.sound(from: start, to: middle) + self.sound(from: middle, to: end)
        }
        if sound.count > wanted { sound.removeLast(sound.count - wanted) }
        return sound + [Float](repeating: 0, count: wanted - sound.count)
    }

    static func position(_ time: Double) -> Int { Int((time * sampleRate).rounded()) }

    private func decoded(from start: Double, to end: Double) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000), end: CMTime(seconds: end, preferredTimescale: 48_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MatchError.unreadable }
        defer { reader.cancelReading() }

        var sound: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            if sound.isEmpty {
                let late = CMSampleBufferGetPresentationTimeStamp(sample).seconds - start
                if late > 0 { sound = [Float](repeating: 0, count: Self.position(min(late, end - start)) * channels) }
            }
            try sample.withAudioBufferList { list, _ in
                for buffer in list {
                    guard let data = buffer.mData else { throw MatchError.unreadable }
                    sound += UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                }
            }
        }
        if reader.status == .failed { throw reader.error ?? MatchError.unreadable }
        return sound
    }

    /// iPhones may record a spatial track next to the ordinary stereo one. Prefer the ordinary one.
    static func plainTrack(in asset: AVAsset) async throws -> AVAssetTrack? {
        var best: (track: AVAssetTrack, channels: UInt32)?
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (formats, decodable) = try await track.load(.formatDescriptions, .isDecodable)
            guard decodable, let format = formats.first, let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) else { continue }
            let channels = description.pointee.mChannelsPerFrame
            if best == nil || channels < best!.channels { best = (track, channels) }
        }
        return best?.track
    }
}
