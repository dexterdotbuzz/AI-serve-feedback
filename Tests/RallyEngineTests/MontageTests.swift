import Accelerate
import AVFoundation
import os
import Testing
@testable import RallyEngine

/// One at a time, like in the app. Whoever waits for a picture keeps one of Swift's threads, and the system stands still once none is left.
@Suite(.serialized) struct MontageTests {
    /// Writes the clips and checks every picture and every stretch of sound against the original.
    private func check(_ movie: NumberedMovie, _ clips: [Clip], copied: Bool) async throws {
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: clips)
        #expect(montage.isCopyable == copied)
        #expect(montage.parts.map(\.rally) == clips.map(\.rally))
        let nextStarts = montage.parts.dropFirst().map(\.source.start.seconds) + [.infinity]
        for (part, (clip, next)) in zip(montage.parts, zip(clips, nextStarts)) {
            #expect(abs(part.source.start.seconds - clip.start) < (clip.start == 0 ? 1.1 : 0.6))
            #expect(part.source.end.seconds < next + 0.001, "rally \(part.rally) shows a moment that the next one shows again")
            #expect(abs(part.source.end.seconds - min(clip.end, next)) < 0.2)
        }

        let file = FileManager.default.temporaryDirectory.appending(path: "montage-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: file) }
        try await editor.write(montage, to: file)
        let written = AVURLAsset(url: file)
        #expect(abs(try await written.load(.duration).seconds - montage.duration) < 0.03)

        let pictures = try await NumberedMovie.pictures(in: file)
        for part in montage.parts {
            let shown = pictures.filter { $0.time >= part.start - 0.001 && $0.time < part.end - 0.001 }
            let expected = shown.map { movie.number(at: $0.time - part.start + part.source.start.seconds) }
            #expect(shown.map(\.number) == expected)
            #expect(abs(Double(shown.count) - part.source.duration.seconds * Double(NumberedMovie.fps)) <= 1.1, "rally \(part.rally)")
        }

        let track = try #require(try await AudioReader.plainTrack(in: written))
        let sound = try AudioReader(asset: written, track: track).sound(from: 0, to: montage.duration)
        for part in montage.parts {
            #expect(delay(of: sound, startingAt: part.start, comparedTo: movie.noise, startingAt: part.source.start.seconds) == 0)
        }
    }

    /// How many samples late the sound is, judged from one second in the middle of the first few.
    private func delay(of sound: [Float], startingAt a: Double, comparedTo original: [Float], startingAt b: Double) -> Int? {
        let from = AudioReader.position(a + 0.5), source = AudioReader.position(b + 0.5)
        return (-300...300).max { likeness($0) < likeness($1) }
        func likeness(_ shift: Int) -> Float {
            vDSP.dot(sound[(from + shift)...].prefix(24_000), original[source...].prefix(24_000))
        }
    }

    @Test func copiesExactlyThePicturesAndSoundBetweenTheCuts() async throws {
        let movie = try await NumberedMovie(seconds: 20, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        try await check(movie, [Clip(rally: 1, start: 0, end: 3.1), Clip(rally: 2, start: 6.4, end: 9.75), Clip(rally: 3, start: 9.9, end: 13), Clip(rally: 4, start: 16.2, end: 20)], copied: true)
    }

    @Test func startsWithTheVeryFirstPictureWhenDecodingCanBeginThere() async throws {
        let movie = try await NumberedMovie(seconds: 8, keyframeEvery: 32, lead: CMTime(value: 9, timescale: 600))
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let montage = try await MontageEditor(asset: AVURLAsset(url: movie.url)).montage(of: [Clip(rally: 1, start: 0, end: 3, firstHit: 0.2)])
        #expect(montage.parts.first?.source.start == .zero)
        try await check(movie, [Clip(rally: 1, start: 0, end: 3, firstHit: 0.2), Clip(rally: 2, start: 5, end: 7)], copied: true)
    }

    @Test func wouldRatherCompressAgainThanLoseTheFirstHit() async throws {
        let movie = try await NumberedMovie(seconds: 8, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        try await check(movie, [Clip(rally: 1, start: 0, end: 4, firstHit: 0.6)], copied: false)
    }

    @Test func compressesAgainWhenKeyframesAreTooFarApart() async throws {
        let movie = try await NumberedMovie(seconds: 12, keyframeEvery: 1_000)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        try await check(movie, [Clip(rally: 1, start: 2.5, end: 5), Clip(rally: 2, start: 7, end: 9.5)], copied: false)
    }

    /// Whoever shows the progress draws a page again each time, and an hour has more than a hundred thousand pictures.
    @Test func tellsItsProgressForEveryPercentAndNotForEveryPicture() async throws {
        let movie = try await NumberedMovie(seconds: 12, keyframeEvery: 32)
        let file = FileManager.default.temporaryDirectory.appending(path: "montage-\(UUID().uuidString).mov")
        defer { for url in [movie.url, file] { try? FileManager.default.removeItem(at: url) } }
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: [Clip(rally: 1, start: 0, end: 12)])
        let told = OSAllocatedUnfairLock(initialState: [Double]())
        try await editor.write(montage, to: file) { fraction in told.withLock { $0.append(fraction) } }
        let fractions = told.withLock { $0 }
        #expect(fractions == fractions.sorted())
        #expect((30...101).contains(fractions.count), "of \(12 * NumberedMovie.fps) pictures")
        #expect(fractions.last == 1)
    }

    /// Recordings may lose their sound before the picture ends. That must not cost the video.
    @Test func missingSoundAtTheEndBecomesSilence() async throws {
        let movie = try await NumberedMovie(seconds: 24, soundSeconds: 8, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let asset = AVURLAsset(url: movie.url)
        #expect(try await asset.load(.duration).seconds > 23)
        _ = try await MatchAnalyzer().listen(to: asset, duration: 24) { _ in }

        let editor = try await MontageEditor(asset: asset)
        let montage = try await editor.montage(of: [Clip(rally: 1, start: 5, end: 11), Clip(rally: 2, start: 16, end: 20)])
        let file = FileManager.default.temporaryDirectory.appending(path: "quiet-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: file) }
        try await editor.write(montage, to: file)
        let written = AVURLAsset(url: file)
        #expect(abs(try await written.load(.duration).seconds - montage.duration) < 0.03)
        let sound = try AudioReader(asset: written, track: try #require(try await AudioReader.plainTrack(in: written))).sound(from: 0, to: montage.duration)
        func loudness(_ range: Range<Double>) -> Float { sound[AudioReader.position(range.lowerBound)..<AudioReader.position(range.upperBound)].map(abs).max() ?? 0 }
        #expect(loudness(0.5..<2) > 0.1)
        #expect(loudness(4..<montage.duration - 0.1) < 0.01)
    }

    /// Compressing an hour of play takes long and costs quality, so it has to be able to help.
    @Test func onlyCompressesWhenThePicturesAreToBlame() {
        #expect(MontageEditor.isWorthCompressing(after: MatchError.unreadable))
        #expect(MontageEditor.isWorthCompressing(after: AVError(.unknown)))
        #expect(!MontageEditor.isWorthCompressing(after: AVError(.diskFull)))
        #expect(!MontageEditor.isWorthCompressing(after: NSError(domain: AVFoundationErrorDomain, code: -11847)), "interrupted by the system")
    }

    /// Without sound the writer has nothing to line the pictures up with and never makes them wait, so waiting must not be the only moment to notice.
    @Test(arguments: [12, 0]) func cancellingLeavesNoFileBehind(soundSeconds: Int) async throws {
        let movie = try await NumberedMovie(seconds: 12, soundSeconds: soundSeconds, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: [Clip(rally: 1, start: 0, end: 12)])
        let file = FileManager.default.temporaryDirectory.appending(path: "cancelled-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: file) }
        let work = Task {
            // Only begin once it is cancelled, whatever the scheduler does.
            while !Task.isCancelled { await Task.yield() }
            try await editor.write(montage, to: file)
        }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
