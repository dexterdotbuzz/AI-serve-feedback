import AVFoundation
import Testing
@testable import RallyEngine

struct MontageTests {
    /// Writes the clips and checks every picture and every stretch of sound against the original.
    private func check(_ movie: NumberedMovie, _ clips: [Clip], copied: Bool) async throws {
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: clips)
        #expect(montage.isCopyable == copied)
        #expect(montage.parts.map(\.rally) == clips.map(\.rally))
        for (part, clip) in zip(montage.parts, clips) {
            #expect(abs(part.source.start.seconds - clip.start) < (clip.start == 0 ? 1.1 : 0.6))
            #expect(abs(part.source.end.seconds - clip.end) < 0.2)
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
            stride(from: 0, to: 24_000, by: 1).reduce(Float(0)) { $0 + sound[from + $1 + shift] * original[source + $1] }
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

    @Test func cancellingLeavesNoFileBehind() async throws {
        let movie = try await NumberedMovie(seconds: 12, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: [Clip(rally: 1, start: 0, end: 12)])
        let file = FileManager.default.temporaryDirectory.appending(path: "cancelled-\(UUID().uuidString).mov")
        let work = Task { try await editor.write(montage, to: file) }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
