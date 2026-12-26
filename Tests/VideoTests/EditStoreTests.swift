import AVFoundation
import XCTest
@testable import ServeScope

@MainActor
final class EditStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: directory) }

    private func contents(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path) }

    func testAnEditSurvivesARelaunchAndDeletingItRemovesTheVideo() async throws {
        let root = directory.appendingPathComponent("edits")
        let store = EditStore(root: root)
        let picked = try RallyFixture.copy(to: directory)
        let edit = try await store.add(picked, assetID: "library-1")
        XCTAssertEqual(edit.duration, 50, accuracy: 0.2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: picked.path), "The file is taken over, not copied a second time")

        store.update(edit.id) { $0.report = RallyFixture.report; $0.removed = [2] }
        let relaunched = EditStore(root: root)
        XCTAssertEqual(relaunched.edits.map(\.id), [edit.id])
        XCTAssertEqual(relaunched.edits.first?.kept.map(\.id), [1, 3])
        XCTAssertTrue(FileManager.default.fileExists(atPath: relaunched.video(of: edit).path))
        XCTAssertEqual(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        relaunched.remove(edit.id)
        XCTAssertTrue(relaunched.edits.isEmpty)
        XCTAssertEqual(try contents(root), [])
    }

    func testPickingTheSameVideoAgainFindsTheEarlierEdit() async throws {
        let store = EditStore(root: directory.appendingPathComponent("edits"))
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: "library-1")
        XCTAssertEqual(store.edit(of: "library-1")?.id, edit.id)
        XCTAssertNil(store.edit(of: "library-2"))
        XCTAssertNil(store.edit(of: nil), "Without an identifier nothing can be recognised")
    }

    /// Early in the morning in Taiwan it is still the day before in London.
    func testFilesAreNamedAfterTheDayWhereTheUserIs() throws {
        let early = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-24T22:30:00Z"))
        let edit = Edit(id: UUID(), assetID: nil, addedAt: early.addingTimeInterval(90_000), recordedAt: early, duration: 60, videoName: "video.mov")
        XCTAssertEqual(edit.day(in: try XCTUnwrap(TimeZone(identifier: "Asia/Taipei"))), "2026-12-25")
        XCTAssertEqual(edit.day(in: try XCTUnwrap(TimeZone(identifier: "Europe/London"))), "2026-12-24")
        XCTAssertEqual(edit.day(), edit.day(in: .current))
    }

    func testAFileWithoutPicturesIsRefusedAndLeavesNothingBehind() async throws {
        let root = directory.appendingPathComponent("edits")
        let store = EditStore(root: root)
        let broken = directory.appendingPathComponent("broken.mov")
        try Data("not a video".utf8).write(to: broken)
        do {
            _ = try await store.add(broken, assetID: nil)
            XCTFail("A file without pictures must not become an edit")
        } catch {}
        XCTAssertTrue(store.edits.isEmpty)
        XCTAssertEqual(try contents(root), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: broken.path))
    }

    /// The picker is done by then, but the length of the video still has to be read from the file.
    func testAnImportCancelledWhileTheVideoIsOpenedLeavesNothingBehind() async throws {
        let root = directory.appendingPathComponent("edits")
        let store = EditStore(root: root)
        for turns in 0...8 {
            let picked = try RallyFixture.copy(to: directory)
            let adding = Task { try await store.add(picked, assetID: nil) }
            // Other threads go on while this one, the main thread, is busy. So the import is cancelled at every point where it has to come back here.
            for _ in 0..<turns {
                await Task.yield()
                usleep(20_000)
            }
            // On a quick machine the import may be complete by now.
            if let edit = store.edits.first { store.remove(edit.id); continue }
            adding.cancel()
            do {
                _ = try await adding.value
                XCTFail("Kept although it was cancelled after \(turns) turns")
            } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            XCTAssertTrue(store.edits.isEmpty)
            XCTAssertEqual(try contents(root), [])
            XCTAssertFalse(FileManager.default.fileExists(atPath: picked.path))
        }
    }

    func testAnInterruptedImportIsClearedAndADamagedRecordHidesNoOther() async throws {
        let root = directory.appendingPathComponent("edits")
        let store = EditStore(root: root)
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        let interrupted = root.appendingPathComponent(UUID().uuidString)
        let damaged = root.appendingPathComponent(UUID().uuidString)
        for folder in [interrupted, damaged] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("half a video".utf8).write(to: interrupted.appendingPathComponent("video.mov"))
        try Data("not a record".utf8).write(to: damaged.appendingPathComponent("edit.json"))

        let relaunched = EditStore(root: root)
        XCTAssertEqual(relaunched.edits.map(\.id), [edit.id])
        XCTAssertNotNil(relaunched.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: interrupted.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.path), "Only unfinished imports are cleared")
    }

    func testLeftoversOfAnInterruptedImportOrSaveAreClearedAndOtherFilesStay() throws {
        let temporary = FileManager.default.temporaryDirectory
        let leftovers = [TemporaryVideos.file(), TemporaryVideos.folder()]
        let unrelated = temporary.appendingPathComponent("ServeScope-unrelated-\(UUID().uuidString).mov")
        try Data("half a video".utf8).write(to: leftovers[0])
        try FileManager.default.createDirectory(at: leftovers[1], withIntermediateDirectories: true)
        try Data("keep this".utf8).write(to: unrelated)
        defer { try? FileManager.default.removeItem(at: unrelated) }
        _ = EditStore(root: directory.appendingPathComponent("edits"))
        for leftover in leftovers { XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    // MARK: Camera

    /// Names as the camera page of iOS 27.2 gives them.
    private func recording() throws -> (video: URL, picture: URL) {
        let name = FileManager.default.temporaryDirectory.appendingPathComponent("81995321111__\(UUID().uuidString)")
        let files = (video: name.appendingPathExtension("MOV"), picture: name.appendingPathExtension("largeThumbnail"))
        try Data("a serve".utf8).write(to: files.video)
        try Data("a small picture".utf8).write(to: files.picture)
        return files
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    /// The small picture always stays behind, and the recording as well when the app ends before the camera page is closed.
    func testWhatTheCameraLeftBehindIsClearedAtTheNextLaunch() throws {
        let (video, picture) = try recording()
        _ = EditStore(root: directory.appendingPathComponent("edits"))
        XCTAssertFalse(exists(video))
        XCTAssertFalse(exists(picture))
    }

    func testClosingTheCameraClearsNothingElse() throws {
        let (video, picture) = try recording()
        let folder = FileManager.default.temporaryDirectory
        let others = [
            TemporaryVideos.file(), folder.appendingPathComponent("81995321111__notes.txt"),
            folder.appendingPathComponent("\(UUID().uuidString).MOV"), folder.appendingPathComponent("mine__\(UUID().uuidString).MOV"),
        ]
        for file in others { try Data("in use".utf8).write(to: file) }
        defer { for file in others { try? FileManager.default.removeItem(at: file) } }
        TemporaryVideos.clearCamera()
        XCTAssertFalse(exists(video))
        XCTAssertFalse(exists(picture))
        for file in others { XCTAssertTrue(exists(file), file.lastPathComponent) }
    }

    /// The camera page is closed while the recording is still being analysed.
    func testARecordingIsKeptWhenTheCameraIsClosed() throws {
        let (video, picture) = try recording()
        var received: URL?
        let camera = CameraRecorder { received = $0 }.makeCoordinator()
        camera.imagePickerController(UIImagePickerController(), didFinishPickingMediaWithInfo: [.mediaURL: video])
        TemporaryVideos.clearCamera()
        let kept = try XCTUnwrap(received)
        XCTAssertEqual(try? Data(contentsOf: kept), Data("a serve".utf8))
        XCTAssertFalse(exists(video))
        XCTAssertFalse(exists(picture))

        _ = EditStore(root: directory.appendingPathComponent("edits"))
        XCTAssertFalse(exists(kept), "The app was closed during the analysis")
    }
}

/// Fifty seconds of a drawn court with hiss and twelve knocks: rallies of four, six and two hits. No real play and no person.
enum RallyFixture {
    static let report = MatchReport(duration: 50, rallies: [
        Rally(id: 1, start: 2, end: 12.5, shots: [4, 6, 8, 10], isUncertain: false),
        Rally(id: 2, start: 19, end: 34.5, shots: [21, 23.2, 25.4, 27.6, 29.8, 32], isUncertain: false),
        Rally(id: 3, start: 41, end: 47.5, shots: [43, 45], isUncertain: true),
    ], usedPicture: false)

    private static func original() throws -> URL {
        try XCTUnwrap(Bundle(for: EditStoreTests.self).url(forResource: "RallyFixture", withExtension: "mp4"))
    }

    static func copy(to directory: URL) throws -> URL {
        let copy = directory.appendingPathComponent("picked-\(UUID().uuidString).mp4")
        try FileManager.default.copyItem(at: try original(), to: copy)
        return copy
    }

    /// The same pictures without any sound.
    static func silentCopy(to directory: URL) async throws -> URL {
        let source = AVURLAsset(url: try original())
        let pictures = try await source.loadTracks(withMediaType: .video)[0]
        let silent = AVMutableComposition()
        let track = try XCTUnwrap(silent.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(try await pictures.load(.timeRange), of: pictures, at: .zero)
        let copy = directory.appendingPathComponent("silent-\(UUID().uuidString).mov")
        let export = try XCTUnwrap(AVAssetExportSession(asset: silent, presetName: AVAssetExportPresetPassthrough))
        export.outputURL = copy
        export.outputFileType = .mov
        await export.export()
        if let error = export.error { throw error }
        return copy
    }
}
