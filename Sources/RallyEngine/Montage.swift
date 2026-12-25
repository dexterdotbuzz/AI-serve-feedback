import AVFoundation

/// Pieces of one video, played back to back.
struct Montage: @unchecked Sendable {
    struct Part: Sendable, Equatable {
        let rally: Int
        /// Which stretch of the original it shows.
        let source: CMTimeRange
        /// Where it sits in the montage, in seconds.
        let start: Double
        let end: Double
    }

    let parts: [Part]
    /// Can be played right away; nothing has to be written first.
    let composition: AVComposition
    /// Width divided by height, as seen when playing.
    let shape: Double
    let estimatedBytes: Int64
    /// True when every cut lies where the pictures can be copied unchanged.
    let isCopyable: Bool

    var duration: Double { parts.last?.end ?? 0 }
}

/// Cuts one video into montages and writes them to files.
actor MontageEditor {
    private let asset: AVAsset
    private let video: AVAssetTrack
    private let audio: AVAssetTrack?
    private let transform: CGAffineTransform
    private let shape: Double
    private let duration: CMTime
    private let bytesPerSecond: Double
    /// Nil when this video can only be cut by compressing it again.
    private let index: FrameIndex?
    private var knownRanges: [Request: CMTimeRange] = [:]
    private struct Request: Hashable {
        let clip: Clip
        let limit: Double
    }

    init(asset: AVAsset) async throws {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MatchError.noVideo }
        self.asset = asset
        self.video = video
        audio = try await AudioReader.plainTrack(in: asset)
        duration = try await asset.load(.duration)
        let (transform, rate, size) = try await video.load(.preferredTransform, .estimatedDataRate, .naturalSize)
        self.transform = transform
        let upright = CGRect(origin: .zero, size: size).applying(transform)
        shape = upright.width / max(upright.height, 1)
        bytesPerSecond = Double(rate) / 8 + 24_000
        index = try await FrameIndex(asset: asset, track: video)
    }

    /// - Parameter clips: In the order of the video.
    func montage(of clips: [Clip]) throws -> Montage {
        let copyable = try copyableRanges(for: clips)
        let ranges = copyable ?? clips.map { clip in
            CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: 600), end: min(duration, CMTime(seconds: clip.end, preferredTimescale: 600)))
        }

        let composition = AVMutableComposition()
        let pictures = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        let sound = audio == nil ? nil : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        pictures?.preferredTransform = transform
        var parts: [Montage.Part] = []
        var end = CMTime.zero
        for (clip, range) in zip(clips, ranges) {
            try pictures?.insertTimeRange(range, of: video, at: end)
            if let audio { try sound?.insertTimeRange(range, of: audio, at: end) }
            parts.append(Montage.Part(rally: clip.rally, source: range, start: end.seconds, end: (end + range.duration).seconds))
            end = end + range.duration
        }
        return Montage(parts: parts, composition: composition, shape: shape, estimatedBytes: Int64(end.seconds * bytesPerSecond), isCopyable: copyable != nil)
    }

    private func copyableRanges(for clips: [Clip]) throws -> [CMTimeRange]? {
        var ranges: [CMTimeRange] = []
        for clip in clips.reversed() {
            guard var range = try copyableRange(for: clip, until: .positiveInfinity) else { return nil }
            // The next clip starts on a keyframe, often a little early. Stop before it, or the same moment would be shown twice.
            if let next = ranges.last, next.start < range.end {
                guard let shorter = try copyableRange(for: clip, until: next.start) else { return nil }
                range = shorter
            }
            ranges.append(range)
        }
        return ranges.reversed()
    }

    private func copyableRange(for clip: Clip, until limit: CMTime) throws -> CMTimeRange? {
        let request = Request(clip: clip, limit: limit.seconds)
        if knownRanges[request] == nil { knownRanges[request] = try index?.copyableRange(for: clip, until: limit) }
        return knownRanges[request]
    }

    /// Writes a QuickTime file. Pictures are copied when possible, which takes seconds and loses nothing; otherwise they are compressed again.
    func write(_ montage: Montage, to url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try? FileManager.default.removeItem(at: url)
        do {
            if montage.isCopyable, let index {
                do {
                    return try await MontageCopier(index: index, audio: audio, transform: transform).write(montage, to: url, progress: progress)
                } catch {
                    try Task.checkCancellation()
                    guard Self.isWorthCompressing(after: error) else { throw error }
                    try? FileManager.default.removeItem(at: url)
                }
            }
            try await compress(montage, to: url, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Copying fails when a video holds something unusual, and compressing gets around that. It cannot make up for a full disk or an interruption.
    static func isWorthCompressing(after error: Error) -> Bool {
        // Disk full, media services reset, decoder busy, encoder busy, operation interrupted. macOS has no names for some of them.
        let passing = [-11807, -11819, -11839, -11840, -11847]
        let error = error as NSError
        return error.domain != AVFoundationErrorDomain || !passing.contains(error.code)
    }

    private func compress(_ montage: Montage, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let modern = await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetHEVCHighestQuality, with: montage.composition, outputFileType: .mov)
        guard let session = AVAssetExportSession(asset: montage.composition, presetName: modern ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else {
            throw MatchError.unreadable
        }
        session.outputURL = url
        session.outputFileType = .mov
        nonisolated(unsafe) let shared = session
        let watcher = Task {
            while !Task.isCancelled {
                progress(Double(shared.progress))
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { watcher.cancel() }
        try Task.checkCancellation()
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            // Cancelling an export that has not begun yet makes the later start crash.
            Task {
                while shared.status == .unknown { try await Task.sleep(for: .milliseconds(20)) }
                shared.cancelExport()
            }
        }
        if session.status == .cancelled { throw CancellationError() }
        guard session.status == .completed else { throw session.error ?? MatchError.unreadable }
        progress(1)
    }
}
