import AVFoundation

enum MatchError: Error, Equatable {
    case noVideo
    case noSound
    case unreadable
}

/// What was found in one video.
struct MatchReport: Codable, Sendable, Equatable {
    var duration: Double
    var rallies: [Rally]
    /// False when the near player could not be made out and only sound was used.
    var usedPicture: Bool
}

/// Listens to the whole video, then watches only the parts where something was hit.
struct MatchAnalyzer: Sendable {
    enum Stage: Sendable { case listening, watching }

    struct Progress: Sendable {
        var stage: Stage
        /// 0…1 within the stage. Falls when something has to be done again.
        var fraction: Double
        /// When something that could be a hit was heard. Known once listening is over.
        var sounds: [Double]
    }

    /// Waits until the app may use the graphics chip and tells how often it has been interrupted so far.
    ///
    /// Work done across an interruption is thrown away and repeated. iOS does not always report an error for it: pictures drawn in the background just stay empty.
    var interruptions: @Sendable () async -> Int = { 0 }

    func analyze(_ asset: AVAsset, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> MatchReport {
        try await asset.unlessCancelled { try await trace(asset, progress: progress).report }
    }

    /// Everything the detector saw, for tuning on the Mac.
    struct Trace: Sendable {
        var report: MatchReport
        var impacts: [Impact]
        var events: [RallyBuilder.Event]
        var home: PlayerHome?
        var swings: SwingTrack?
        /// Seconds of video that had to be decoded and watched.
        var watched: Double

        var summary: String {
            let place = home.map { String(format: "near player at (%.0f, %.0f), torso %.0f px", $0.centre.x, $0.centre.y, $0.torso) } ?? "near player not found"
            return "\(impacts.count) impacts, \(place), watched \(Int(watched)) s, judged by \(report.usedPicture ? "sound and swings" : "sound alone")"
        }

        /// One line per cue: time, kind, strength, hand travel.
        var cueTable: String {
            events.map { String(format: "%.3f,%d,%.1f,%.2f", $0.time, $0.cue.rawValue, $0.strength, $0.travel) }.joined(separator: "\n")
        }

        var impactTable: String { impacts.map { String(format: "%.3f,%.2f,%.2f", $0.time, $0.strength, $0.low) }.joined(separator: "\n") }

        var travelTable: String { (swings?.travel ?? []).map { String(format: "%.3f", $0) }.joined(separator: "\n") }
    }

    func trace(_ asset: AVAsset, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> Trace {
        let source = try await VideoSource(asset: asset)
        let impacts = try await listen(to: asset, duration: source.duration) {
            progress(Progress(stage: .listening, fraction: $0, sounds: []))
        }
        let sounds = impacts.filter(Self.couldBeHit).map(\.time)
        progress(Progress(stage: .watching, fraction: 0, sounds: sounds))
        let watcher = PlayerWatcher(source: source)
        let parts = Self.partsWorthWatching(impacts: impacts, duration: source.duration)
        let landmarks = Self.landmarks(in: impacts, duration: source.duration)

        let home = try await persistently { try watcher.findHome(at: landmarks) } ?? nil
        var swings: SwingTrack?
        if let home {
            let frames = try await watch(parts, with: watcher, home: home) {
                progress(Progress(stage: .watching, fraction: $0, sounds: sounds))
            }
            swings = SwingTrack(frames: frames, duration: source.duration, referenceTorso: home.torso)
        }
        let (events, report) = Self.judge(impacts: impacts, swings: swings, duration: source.duration)
        let watched = home == nil ? 0 : parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return Trace(report: report, impacts: impacts, events: events, home: home, swings: swings, watched: watched)
    }

    /// Turns what was heard and seen into rallies. Falls back to sound alone when the picture is of no use.
    static func judge(impacts: [Impact], swings: SwingTrack?, duration: Double) -> (events: [RallyBuilder.Event], report: MatchReport) {
        var builder = RallyBuilder()
        if let swings {
            let events = builder.events(impacts: impacts, swings: swings)
            let rallies = builder.rallies(from: events, duration: duration)
            // Next to busy courts most loud sounds belong to others, and sound alone would keep the whole video.
            if pictureAgrees(with: impacts, swings: swings) || (isCrowded(impacts) && !rallies.isEmpty) {
                return (events, MatchReport(duration: duration, rallies: rallies, usedPicture: true))
            }
        }
        builder.soundOnly = true
        let events = builder.events(impacts: impacts)
        return (events, MatchReport(duration: duration, rallies: builder.rallies(from: events, duration: duration), usedPicture: false))
    }

    /// The loudest hits should coincide with a swing. When most do not, the camera is somewhere this method cannot judge from.
    static func pictureAgrees(with impacts: [Impact], swings: SwingTrack) -> Bool {
        let loud = impacts.filter { $0.strength >= 15 }
        guard loud.count >= 8 else { return true }
        return loud.filter { swings.travel(around: $0.time) >= 1 }.count * 5 >= loud.count * 2
    }

    /// Whether hits often follow each other sooner than one ball can come back, so that several courts must be playing.
    static func isCrowded(_ impacts: [Impact]) -> Bool {
        let times = impacts.filter(RallyBuilder.soundsLikeHit).map(\.time)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 < 8 }
        return gaps.filter { $0 < 0.9 }.count * 3 > gaps.count
    }

    func listen(to asset: AVAsset, duration: Double, progress: (Double) -> Void) async throws -> [Impact] {
        guard let track = try await AudioReader.plainTrack(in: asset) else { throw MatchError.noSound }
        let reader = AudioReader(asset: asset, track: track)
        var detector = ImpactDetector()
        for start in stride(from: 0, to: duration, by: AudioReader.step) {
            try Task.checkCancellation()
            let end = min(duration, start + AudioReader.step)
            guard let sound = try await persistently({ try autoreleasepool { try reader.sound(from: start, to: end) } }) else { throw MatchError.unreadable }
            detector.append(sound)
            progress(end / duration)
        }
        return detector.impacts()
    }

    /// Repeats `work` when the system interrupted it. Nil when it keeps failing for another reason.
    func persistently<Result>(_ work: () throws -> Result) async throws -> Result? {
        for _ in 0..<3 {
            var isDisturbed = true
            while isDisturbed {
                try Task.checkCancellation()
                let before = await interruptions()
                let result = Swift.Result(catching: work)
                if case .failure(let error) = result, error is CancellationError { throw error }
                isDisturbed = await interruptions() != before
                if !isDisturbed, case .success(let value) = result { return value }
            }
        }
        return nil
    }

    /// Several parts at once, because the decoder, the graphics chip and the neural engine can overlap their work.
    func watch(_ parts: [ClosedRange<Double>], with watcher: PlayerWatcher, home: PlayerHome, progress: @escaping @Sendable (Double) -> Void) async throws -> [BodyFrame] {
        let watched = SharedProgress(total: parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound }, tell: progress)
        let frames = try await withThrowingTaskGroup(of: [BodyFrame]?.self) { group in
            var waiting = parts.enumerated().makeIterator()
            func startNext() {
                guard let (number, part) = waiting.next() else { return }
                group.addTask(priority: .userInitiated) {
                    let frames = try await persistently {
                        watched.startOver(number)
                        return try watcher.follow(from: part.lowerBound, to: part.upperBound, home: home) { watched.reached($0, in: number) }
                    }
                    watched.reached(part.upperBound - part.lowerBound, in: number)
                    return frames
                }
            }
            for _ in 0..<Self.partsAtOnce(cores: ProcessInfo.processInfo.activeProcessorCount) { startNext() }
            var frames: [BodyFrame] = []
            var unreadable = 0
            for try await found in group {
                if let found { frames += found } else { unreadable += 1 }
                // One damaged spot should not cost the whole video, but a video that is mostly damaged is an error.
                if unreadable * 2 > parts.count { throw MatchError.unreadable }
                startNext()
            }
            return frames.sorted { $0.time < $1.time }
        }
        progress(1)
        return frames
    }

    /// Whoever waits for a picture keeps one of Swift's threads, and there are only as many as cores.
    /// The system needs one as well: when all of them wait, no picture ever comes.
    static func partsAtOnce(cores: Int) -> Int { min(3, max(1, cores - 1)) }

    static func couldBeHit(_ impact: Impact) -> Bool { impact.strength >= 6 || impact.low >= 12 }

    /// Stretches with sounds that could be hits, cut into pieces of at most 40 seconds that overlap by one.
    static func partsWorthWatching(impacts: [Impact], duration: Double) -> [ClosedRange<Double>] {
        var stretches: [ClosedRange<Double>] = []
        for impact in impacts where impact.time <= duration && couldBeHit(impact) {
            let range = max(0, impact.time - 3)...min(duration, impact.time + 3)
            if let last = stretches.last, range.lowerBound - last.upperBound <= 6 {
                stretches[stretches.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                stretches.append(range)
            }
        }
        return stretches.flatMap { stretch -> [ClosedRange<Double>] in
            let length = stretch.upperBound - stretch.lowerBound
            let pieces = max(1, Int((length / 40).rounded(.up)))
            return (0..<pieces).map { i in
                let start = stretch.lowerBound + length * Double(i) / Double(pieces)
                let end = stretch.lowerBound + length * Double(i + 1) / Double(pieces)
                return max(0, start - (i > 0 ? 1 : 0))...min(duration, end)
            }
        }
    }

    /// The loudest impact of each of sixteen equal slices of the video: moments when somebody is most likely hitting a ball.
    static func landmarks(in impacts: [Impact], duration: Double) -> [Double] {
        let slices = 16
        var loudest = [Impact?](repeating: nil, count: slices)
        for impact in impacts {
            let slice = min(slices - 1, max(0, Int(impact.time / max(duration, 0.001) * Double(slices))))
            if impact.strength > loudest[slice]?.strength ?? 0 { loudest[slice] = impact }
        }
        return loudest.compactMap { $0?.time }.map { min($0, max(0, duration - 0.2)) }
    }
}
