import AVFoundation
import XCTest
@testable import ServeScope

/// From a picked video to two finished ones, with the real detector and the real writer.
@MainActor
final class AutoCutTests: XCTestCase {
    private var directory: URL!
    private var store: EditStore!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = EditStore(root: directory.appendingPathComponent("edits"))
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: directory) }

    private func wait(for reason: String, seconds: Double = 60, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out waiting for \(reason)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func finishedEdit() async throws -> Edit {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        store.update(edit.id) { $0.report = RallyFixture.report }
        return try XCTUnwrap(store.edit(edit.id))
    }

    private func temporaryVideos() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("ServeScope-video-") }
    }

    // MARK: Cutting

    func testOneTapFindsEveryRallyAndKeepsTheResult() async throws {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        let job = CutJob()
        job.start(edit, in: store)
        XCTAssertTrue(job.isRunning)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "The screen must stay on while cutting")
        try await wait(for: "the cut") { !job.isRunning }

        XCTAssertNil(job.problem)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        let found = try XCTUnwrap(store.edit(edit.id)?.report)
        XCTAssertEqual(found.rallies.map(\.shots.count), [4, 6, 2])
        for (rally, expected) in zip(found.rallies, RallyFixture.report.rallies) {
            XCTAssertEqual(rally.start, expected.start, accuracy: 0.5)
            XCTAssertEqual(rally.end, expected.end, accuracy: 0.5)
        }
        XCTAssertFalse(found.usedPicture, "Nobody is in the picture, so only sound can have been used")
        XCTAssertEqual(EditStore(root: directory.appendingPathComponent("edits")).edit(edit.id)?.report, found)
    }

    func testCancellingLeavesTheVideoUncutAndReadyToStartAgain() async throws {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        let job = CutJob()
        job.start(edit, in: store)
        job.cancel()
        try await wait(for: "the cancellation", seconds: 5) { !job.isRunning }
        XCTAssertNil(store.edit(edit.id)?.report)
        XCTAssertNil(job.problem, "Stopping on purpose is not a problem")
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        job.start(edit, in: store)
        try await wait(for: "the second attempt") { !job.isRunning }
        XCTAssertEqual(store.edit(edit.id)?.report?.rallies.count, 3)
    }

    func testAVideoWithoutSoundSaysWhyItCannotBeCut() async throws {
        let edit = try await store.add(try await RallyFixture.silentCopy(to: directory), assetID: nil)
        let job = CutJob()
        job.start(edit, in: store)
        try await wait(for: "the refusal", seconds: 10) { !job.isRunning }
        XCTAssertEqual(job.problem, "這支影片沒有聲音，沒辦法找擊球。")
        XCTAssertNil(store.edit(edit.id)?.report)
    }

    // MARK: Reviewing

    func testARemovedRallyLeavesBothVersionsAndCanBePutBack() async throws {
        let edit = try await finishedEdit()
        let model = ReviewModel()
        await model.open(edit, in: store)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.length(.all), 32.5, accuracy: 1.5)
        XCTAssertEqual(model.montages[.highlight]?.parts.map(\.rally), [1, 2, 3])

        await model.toggle(2, of: edit, in: store)
        let without = try XCTUnwrap(store.edit(edit.id))
        XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 3])
        XCTAssertEqual(model.montages[.highlight]?.parts.map(\.rally), [1, 3])
        XCTAssertEqual(model.listed(without).map(\.id), [1, 2, 3], "It stays in the list, so that it can be put back")
        model.show(.highlight)
        XCTAssertEqual(model.listed(without).map(\.id), [1, 3])

        await model.toggle(2, of: without, in: store)
        XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 2, 3])
    }

    /// Rallies can be taken out faster than the player finds its place, and all of them can go.
    func testThePlayerEndsUpWhereItWasSentAlsoWhenTheVideoChangesInBetween() async throws {
        let editor = try await MontageEditor(asset: AVURLAsset(url: try RallyFixture.copy(to: directory)))
        let clips = RallyFixture.report.rallies.map(\.clip)
        let (all, two, none) = (try await editor.montage(of: clips), try await editor.montage(of: Array(clips.prefix(2))), try await editor.montage(of: []))
        let second = all.parts[1].start
        let screen = MontagePlayer()

        screen.show(all, from: second)
        screen.show(two, from: second)
        try await wait(for: "the second rally", seconds: 5) { abs(screen.player.currentTime().seconds - second) < 0.05 }

        screen.show(none, from: 0)
        XCTAssertNil(screen.currentPart)
        XCTAssertEqual(screen.clock.time, 0)
        screen.show(all, from: second)
        try await wait(for: "the second rally after an empty video", seconds: 5) { abs(screen.player.currentTime().seconds - second) < 0.05 }
        XCTAssertEqual(screen.currentPart?.rally, 2)
        XCTAssertEqual(screen.clock.time, second, accuracy: 0.1)
    }

    /// The full screen covers the page, which looks to SwiftUI as if the page had been left.
    func testPlayingGoesOnInFullScreenAndStopsWhenThePageIsLeft() async throws {
        let editor = try await MontageEditor(asset: AVURLAsset(url: try RallyFixture.copy(to: directory)))
        let screen = MontagePlayer()
        screen.show(try await editor.montage(of: RallyFixture.report.rallies.map(\.clip)), from: 0)
        screen.toggle()
        try await wait(for: "the player", seconds: 5) { screen.player.timeControlStatus == .playing }

        screen.watchFullScreen()
        func fullScreen() -> UIViewController? {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController?.presentedViewController
        }
        try await wait(for: "the full screen", seconds: 5) { fullScreen()?.isBeingPresented == false }
        screen.pageDisappeared()
        XCTAssertNotEqual(screen.player.timeControlStatus, .paused)

        fullScreen()?.dismiss(animated: false)
        try await wait(for: "the page", seconds: 5) { fullScreen() == nil }
        screen.pageDisappeared()
        XCTAssertEqual(screen.player.timeControlStatus, .paused)
    }

    func testSavingDeliversBothVideosWithPictureAndSoundAndLeavesNothingBehind() async throws {
        let edit = try await finishedEdit()
        let shelf = directory.appendingPathComponent("library")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        var names: [String] = []
        let model = ReviewModel { videos in
            for video in videos {
                names.append(video.name)
                try FileManager.default.moveItem(at: video.file, to: shelf.appendingPathComponent(video.name))
            }
        }
        await model.open(edit, in: store)
        await model.toggle(3, of: edit, in: store)
        let kept = try XCTUnwrap(store.edit(edit.id))
        await model.save(kept, in: store)

        XCTAssertNil(model.saveProblem)
        XCTAssertFalse(model.isSaving)
        XCTAssertEqual(names.map { $0.components(separatedBy: " ").last }, ["全部回合.mov", "精華.mov"])
        for (name, version) in zip(names, ReviewModel.Version.allCases) {
            let saved = AVURLAsset(url: shelf.appendingPathComponent(name))
            let duration = try await saved.load(.duration).seconds
            XCTAssertEqual(duration, model.length(version), accuracy: 0.2)
            XCTAssertEqual(duration, 26, accuracy: 1.5, "Two rallies of 10.5 and 15.5 seconds are left")
            let (pictures, sounds) = (try await saved.loadTracks(withMediaType: .video), try await saved.loadTracks(withMediaType: .audio))
            XCTAssertEqual(pictures.count, 1)
            XCTAssertEqual(sounds.count, 1)
        }
        XCTAssertEqual(try temporaryVideos(), [])
        XCTAssertEqual(store.edit(edit.id)?.isSaved, true)

        await model.toggle(1, of: try XCTUnwrap(store.edit(edit.id)), in: store)
        XCTAssertEqual(store.edit(edit.id)?.isSaved, false, "After another change the saved videos are out of date")
    }

    func testARefusedPermissionIsExplainedAndSavingCanBeRepeated() async throws {
        let edit = try await finishedEdit()
        var isAllowed = false
        let model = ReviewModel { _ in if !isAllowed { throw PhotoLibrary.NotAllowed() } }
        await model.open(edit, in: store)
        await model.save(edit, in: store)
        XCTAssertEqual(model.saveProblem, .noAccess)
        XCTAssertEqual(store.edit(edit.id)?.isSaved, false)
        XCTAssertEqual(try temporaryVideos(), [])

        isAllowed = true
        await model.save(edit, in: store)
        XCTAssertNil(model.saveProblem)
        XCTAssertEqual(store.edit(edit.id)?.isSaved, true)
    }
}
