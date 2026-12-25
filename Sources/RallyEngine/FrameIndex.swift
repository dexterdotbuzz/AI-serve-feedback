import AVFoundation

/// Knows where every compressed picture of a video is, and so where it can be cut without compressing it again.
struct FrameIndex {
    /// One stored picture. Pictures are listed in the order they are stored, which is not the order they are shown in.
    struct Frame {
        /// When it is shown, on the clock of the video as people watch it.
        var time: CMTime
        /// Its time stamp inside the file. Compressed pictures are always delivered with this one.
        var stamp: CMTime
        var duration: CMTime
        /// Decoding can start here.
        var isKey: Bool
    }

    let asset: AVAsset
    let track: AVAssetTrack
    let format: CMFormatDescription
    /// Ticks per second in the file.
    let timescale: CMTimeScale
    /// Time stamp inside the file minus the time people see. Recordings often start a few frames into the file.
    private let lead: CMTime

    /// Nil when pictures cannot simply be copied: files that were already edited may change format midway or play pictures at another speed.
    init?(asset: AVAsset, track: AVAssetTrack) async throws {
        let (formats, segments, timescale) = try await track.load(.formatDescriptions, .segments, .naturalTimeScale)
        let pieces = segments.filter { !$0.isEmpty }.map(\.timeMapping)
        guard asset is AVURLAsset, formats.count == 1, let format = formats.first,
              pieces.count == 1, let piece = pieces.first, piece.source.duration == piece.target.duration else { return nil }
        self.asset = asset
        self.track = track
        self.format = format
        self.timescale = timescale
        lead = piece.source.start - piece.target.start
    }

    /// The stored pictures needed to show `range`, including some just outside it.
    func frames(in range: CMTimeRange) throws -> [Frame] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderSampleReferenceOutput(track: track)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MatchError.unreadable }
        defer { reader.cancelReading() }

        var frames: [Frame] = []
        while let sample = output.copyNextSampleBuffer() {
            // The reader also hands out empty buffers that only mark a position.
            guard sample.numSamples > 0 else { continue }
            let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            for (i, timing) in try sample.sampleTimingInfos().enumerated() {
                let dependsOnOthers = notes?[i][kCMSampleAttachmentKey_NotSync] as? Bool ?? false
                let stamp = timing.presentationTimeStamp
                frames.append(Frame(time: stamp - lead, stamp: stamp, duration: timing.duration, isKey: !dependsOnOthers))
            }
        }
        if reader.status == .failed { throw reader.error ?? MatchError.unreadable }

        // A recording can begin partway through its first picture. That picture is on screen from the very start.
        if let first = frames.indices.filter({ frames[$0].time <= .zero }).max(by: { frames[$0].time < frames[$1].time }) { frames[first].time = .zero }
        return frames.filter { $0.time >= .zero }
    }

    /// The span closest to `clip` that can be copied: it starts on a keyframe and ends where nothing stored later is shown earlier.
    /// Nil when the video has no such place nearby.
    /// - Parameter limit: The latest moment it may end.
    func copyableRange(for clip: Clip, until limit: CMTime = .positiveInfinity) throws -> CMTimeRange? {
        guard let start = try keyframe(near: clip), let end = try clearEnd(near: clip.end, until: limit), start < end else { return nil }
        return CMTimeRange(start: start, end: end)
    }

    /// Phone cameras store a keyframe about every second, some other cameras every two.
    private func keyframe(near clip: Clip) throws -> CMTime? {
        let reach = 1.1
        let latest = max(clip.start, min(clip.start + reach, (clip.firstHit ?? .infinity) - 0.4))
        let keys = try frames(around: clip.start, reach: reach).filter { $0.isKey && $0.time.seconds <= latest + 0.001 }
        return closest(to: clip.start, among: keys.map(\.time), reach: reach)
    }

    private func clearEnd(near wanted: Double, until limit: CMTime) throws -> CMTime? {
        let time = min(wanted, limit.seconds)
        let frames = try frames(around: time, reach: 0.8)
        guard let last = frames.max(by: { $0.time < $1.time }) else { return nil }
        var ends = [last.time + last.duration]
        // For every position: is everything stored up to here shown before everything stored after it?
        let latestSoFar = frames.reduce(into: [CMTime]()) { $0.append(max($0.last ?? .negativeInfinity, $1.time)) }
        var earliestLater = CMTime.positiveInfinity
        for (frame, latest) in zip(frames, latestSoFar).reversed() {
            if earliestLater.isNumeric, latest < earliestLater { ends.append(earliestLater) }
            earliestLater = min(earliestLater, frame.time)
        }
        return closest(to: time, among: ends.filter { $0 <= limit }, reach: 0.5)
    }

    private func frames(around time: Double, reach: Double) throws -> [Frame] {
        try frames(in: CMTimeRange(
            start: CMTime(seconds: max(0, time - reach), preferredTimescale: timescale), end: CMTime(seconds: time + reach, preferredTimescale: timescale)
        ))
    }

    private func closest(to time: Double, among candidates: [CMTime], reach: Double) -> CMTime? {
        let best = candidates.min { abs($0.seconds - time) < abs($1.seconds - time) }
        return best.flatMap { abs($0.seconds - time) <= reach ? $0 : nil }
    }
}
