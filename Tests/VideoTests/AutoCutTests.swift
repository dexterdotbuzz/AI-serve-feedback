import AVFoundation
import PhotosUI
import SwiftUI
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

    /// One percent a second, and ten minutes in another app after the first forty.
    private func watch(_ job: CutJob, percent: Int, after seconds: Int, gate: ForegroundGate) {
        let progress = MatchAnalyzer.Progress(stage: .watching, fraction: Double(percent) / 100, sounds: [])
        job.show(progress, gate: gate, at: Date(timeIntervalSinceReferenceDate: Double(seconds)))
    }

    private func jobAtFortyPercent(of edit: Edit, gate: ForegroundGate) throws -> CutJob {
        // The first test can begin before the app is on the screen.
        gate.open()
        let job = CutJob()
        job.start(edit, in: store)
        for percent in 0...40 { watch(job, percent: percent, after: percent, gate: gate) }
        XCTAssertEqual(try XCTUnwrap(job.secondsLeft), 60, accuracy: 0.01)
        return job
    }

    /// iOS lets the app go on for a moment after it has left the screen. Then everything stands still until it is back.
    func testABreakDoesNotCountAsWork() async throws {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        let gate = ForegroundGate()
        let job = try jobAtFortyPercent(of: edit, gate: gate)
        gate.close()
        watch(job, percent: 41, after: 41, gate: gate)
        gate.open()
        for percent in 42...60 {
            watch(job, percent: percent, after: 600 + percent, gate: gate)
            XCTAssertEqual(try XCTUnwrap(job.secondsLeft), Double(100 - percent), accuracy: 20, "at \(percent) %")
        }
        XCTAssertEqual(try XCTUnwrap(job.secondsLeft), 40, accuracy: 0.01)
        job.cancel()
        try await wait(for: "the cancellation", seconds: 5) { !job.isRunning }
    }

    /// iOS spoils what is under way when the app leaves the screen, and that is watched again.
    func testABreakDoesNotTurnTheProgressBack() async throws {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: nil)
        let gate = ForegroundGate()
        let job = try jobAtFortyPercent(of: edit, gate: gate)
        let shown = job.fraction
        gate.close()
        gate.open()
        watch(job, percent: 30, after: 640, gate: gate)
        XCTAssertEqual(job.fraction, shown)
        XCTAssertEqual(try XCTUnwrap(job.secondsLeft), 60, accuracy: 0.01, "The last answer stays until there is a new one")
        for percent in 31...50 { watch(job, percent: percent, after: 610 + percent, gate: gate) }
        XCTAssertGreaterThan(job.fraction, shown)
        XCTAssertEqual(try XCTUnwrap(job.secondsLeft), 50, accuracy: 0.01)

        job.cancel()
        try await wait(for: "the cancellation", seconds: 5) { !job.isRunning }
        job.start(edit, in: store)
        XCTAssertEqual(job.fraction, 0)
        XCTAssertNil(job.secondsLeft, "What was left of the last attempt says nothing about this one")
        job.cancel()
        try await wait(for: "the second cancellation", seconds: 5) { !job.isRunning }
    }

    func testAVideoWithoutSoundSaysWhyItCannotBeCut() async throws {
        let edit = try await store.add(try await RallyFixture.silentCopy(to: directory), assetID: nil)
        let job = CutJob()
        job.start(edit, in: store)
        try await wait(for: "the refusal", seconds: 10) { !job.isRunning }
        XCTAssertEqual(job.problem, "這支影片沒有聲音，沒辦法找擊球。")
        XCTAssertNil(store.edit(edit.id)?.report)
    }

    // MARK: Picking

    /// The photo picker may stay silent after it was told to stop.
    func testACancelledImportReturnsAtOnceAndALateVideoIsDropped() async throws {
        var answer: ((Result<URL, Error>) -> Void)?
        var problem: Error?
        nonisolated(unsafe) var reports: [Double] = []
        let loading = Progress(totalUnitCount: 2)
        let reading = Task {
            do {
                _ = try await PhotoLibrary.read(progress: { reports.append($0) }) {
                    answer = $0
                    return loading
                }
            } catch { problem = error }
        }
        try await wait(for: "the request", seconds: 5) { answer != nil }
        // The progress may be followed only a moment later, so it moves until somebody notices.
        try await wait(for: "the progress", seconds: 5) {
            loading.completedUnitCount = 1 - loading.completedUnitCount
            return reports.last == 0.5
        }
        let heard = reports
        reading.cancel()
        try await wait(for: "the end", seconds: 5) { problem != nil }
        XCTAssertTrue(problem is CancellationError)
        XCTAssertTrue(loading.isCancelled)

        loading.completedUnitCount = 2
        XCTAssertEqual(reports, heard, "The next import must not be told about this one")
        let late = TemporaryVideos.file()
        try Data("late".utf8).write(to: late)
        answer?(.success(late))
        XCTAssertFalse(FileManager.default.fileExists(atPath: late.path))
    }

    /// It may have been trimmed in Photos since, so the old result is not simply opened.
    func testPickingAVideoAgainAsksWhatToDo() async throws {
        let edit = try await store.add(try RallyFixture.copy(to: directory), assetID: "library-1")
        let videoImport = VideoImport()
        let item = PhotosPickerItem(itemIdentifier: "library-1")
        var opened: [UUID] = []
        videoImport.start(item, into: store) { opened.append($0) }
        XCTAssertEqual(videoImport.repeated?.edit.id, edit.id)
        XCTAssertNil(videoImport.fraction)
        XCTAssertEqual(opened, [])

        videoImport.start(item, into: store, evenIfKnown: true) { opened.append($0) }
        XCTAssertEqual(videoImport.fraction, 0, "Now it is read again")
        videoImport.cancel()
        try await wait(for: "the cancellation", seconds: 5) { videoImport.fraction == nil }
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

    /// The list is there before the video is open.
    func testARallyRemovedWhileTheVideoIsBeingOpenedIsNotInThePreview() async throws {
        let edit = try await finishedEdit()
        let model = ReviewModel()
        let opening = Task { await model.open(edit, in: store) }
        await Task.yield()
        await model.toggle(2, of: edit, in: store)
        XCTAssertTrue(model.montages.isEmpty, "The video must still be on its way")
        await opening.value
        XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 3])
        XCTAssertEqual(model.montages[.highlight]?.parts.map(\.rally), [1, 3])
    }

    /// Whoever leaves the page, or changes the tab, stops the opening. The page can come back, and then it opens the video after all.
    func testLeavingWhileTheVideoIsBeingOpenedStopsItAndComingBackOpensIt() async throws {
        let edit = try await finishedEdit()
        for turns in 0...6 {
            let model = ReviewModel()
            let opening = Task { await model.open(edit, in: store) }
            // Other threads go on while this one, the main thread, is busy. So it is stopped at every point where it has to come back here.
            for _ in 0..<turns {
                await Task.yield()
                usleep(20_000)
            }
            opening.cancel()
            await opening.value
            if turns < 2 { XCTAssertTrue(model.montages.isEmpty, "Went on although it was stopped after \(turns) turns") }
            XCTAssertNil(model.problem, "Leaving says nothing about the video")
            await model.open(edit, in: store)
            XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 2, 3], "after \(turns) turns")
            XCTAssertEqual(model.montages[.highlight]?.parts.map(\.rally), [1, 2, 3], "after \(turns) turns")
        }
    }

    /// The page that comes back tries again.
    func testAVideoThatOpensAfterAllIsNoProblemAnyMore() async throws {
        let edit = try await finishedEdit()
        let video = store.video(of: edit), elsewhere = directory.appendingPathComponent("elsewhere.mp4")
        try FileManager.default.moveItem(at: video, to: elsewhere)
        let model = ReviewModel()
        await model.open(edit, in: store)
        XCTAssertEqual(model.problem, "這支影片讀不出來。")

        try FileManager.default.moveItem(at: elsewhere, to: video)
        await model.open(edit, in: store)
        XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 2, 3])
        XCTAssertNil(model.problem)
    }

    /// For tests of the system player. On a computer without a sound device it opens no video with sound, and the CI machine does not always have one.
    private func silentEditor() async throws -> MontageEditor {
        try await MontageEditor(asset: AVURLAsset(url: try await RallyFixture.silentCopy(to: directory)))
    }

    /// Rallies can be taken out faster than the player finds its place, and all of them can go.
    func testThePlayerEndsUpWhereItWasSentAlsoWhenTheVideoChangesInBetween() async throws {
        let editor = try await silentEditor()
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

    /// A player may never answer when it is sent to the very last moment, and then it would not go anywhere else either.
    func testThePlayerComesBackFromTheVeryEnd() async throws {
        let editor = try await silentEditor()
        let all = try await editor.montage(of: RallyFixture.report.rallies.map(\.clip))
        let screen = MontagePlayer()
        screen.show(all, from: 0)
        try await wait(for: "the video", seconds: 5) { screen.player.currentItem?.status == .readyToPlay }
        for end in [all.duration, all.duration + 5] {
            screen.seek(to: end)
            try await wait(for: "the end", seconds: 5) { screen.player.currentTime().seconds > all.duration - 0.2 }
            XCTAssertEqual(screen.currentPart?.rally, 3)
            screen.seek(to: 3)
            try await wait(for: "the third second", seconds: 5) { abs(screen.player.currentTime().seconds - 3) < 0.05 }
        }
    }

    /// Every video the app cuts has sound. Without a sound device the player opens not even the untouched clip, and nothing can be said about playing.
    func testACutWithSoundPlays() async throws {
        let clip = AVURLAsset(url: try RallyFixture.copy(to: directory))
        let all = try await MontageEditor(asset: clip).montage(of: RallyFixture.report.rallies.map(\.clip))
        XCTAssertEqual(all.composition.tracks(withMediaType: .audio).first?.timeRange.duration.seconds ?? 0, all.duration, accuracy: 0.1)

        let untouched = AVPlayer(playerItem: AVPlayerItem(asset: clip))
        let deadline = Date().addingTimeInterval(60)
        while untouched.currentItem?.status == .unknown, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        try XCTSkipUnless(untouched.currentItem?.status == .readyToPlay, "This computer has no sound device")

        let second = all.parts[1].start
        let screen = MontagePlayer()
        screen.show(all, from: second)
        try await wait(for: "the cut") { screen.player.currentItem?.status != .unknown }
        XCTAssertEqual(screen.player.currentItem?.status, .readyToPlay, "\(String(describing: screen.player.currentItem?.error))")
        screen.toggle()
        try await wait(for: "the second rally to play") { screen.player.currentTime().seconds > second + 0.3 }
    }

    private func fullScreen() -> UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController?.presentedViewController
    }

    /// Before the video is open, and when every rally was removed, it would only be black.
    func testFullScreenOpensOnlyWhenThereIsSomethingToSee() async throws {
        defer { fullScreen()?.dismiss(animated: false) }
        let screen = MontagePlayer()
        screen.watchFullScreen()
        XCTAssertNil(fullScreen(), "The video is not open yet")

        let editor = try await MontageEditor(asset: AVURLAsset(url: try RallyFixture.copy(to: directory)))
        screen.show(try await editor.montage(of: []), from: 0)
        screen.watchFullScreen()
        XCTAssertNil(fullScreen(), "Every rally was removed")
    }

    /// The full screen covers the page, which looks to SwiftUI as if the page had been left.
    func testPlayingGoesOnInFullScreenAndStopsWhenThePageIsLeft() async throws {
        let editor = try await silentEditor()
        let screen = MontagePlayer()
        screen.show(try await editor.montage(of: RallyFixture.report.rallies.map(\.clip)), from: 0)
        screen.toggle()
        try await wait(for: "the player", seconds: 5) { screen.player.timeControlStatus == .playing }

        screen.watchFullScreen()
        try await wait(for: "the full screen", seconds: 5) { self.fullScreen()?.isBeingPresented == false }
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

    /// The button can be tapped before the removal has reached the videos, or even the button itself.
    func testSavingRightAfterRemovingARallyLeavesItOut() async throws {
        let edit = try await finishedEdit()
        var lengths: [Double] = []
        let model = ReviewModel { videos in
            for video in videos { lengths.append(try await AVURLAsset(url: video.file).load(.duration).seconds) }
        }
        await model.open(edit, in: store)
        let removal = Task { await model.toggle(2, of: edit, in: store) }
        while store.edit(edit.id)?.removed.isEmpty == true { await Task.yield() }
        await model.save(edit, in: store)
        await removal.value

        XCTAssertEqual(lengths.count, 2)
        for length in lengths { XCTAssertEqual(length, 17, accuracy: 1.5, "The rallies of 10.5 and 6.5 seconds are left") }
        XCTAssertEqual(store.edit(edit.id)?.isSaved, true)
        XCTAssertEqual(model.montages[.all]?.parts.map(\.rally), [1, 3])
    }

    func testSavingCanBeStoppedAndStartedAgain() async throws {
        let edit = try await finishedEdit()
        var deliveries = 0
        let model = ReviewModel { _ in deliveries += 1 }
        await model.open(edit, in: store)
        // Two quick taps
        model.startSaving(edit, in: store)
        model.startSaving(edit, in: store)
        try await wait(for: "the start", seconds: 5) { model.isSaving }
        model.cancelSaving()
        try await wait(for: "the stop", seconds: 5) { !model.isSaving }
        XCTAssertEqual(deliveries, 0)
        XCTAssertNil(model.saveProblem, "Stopping on purpose is not a problem")
        XCTAssertEqual(store.edit(edit.id)?.isSaved, false)
        XCTAssertEqual(try temporaryVideos(), [])

        model.startSaving(edit, in: store)
        try await wait(for: "the second attempt") { store.edit(edit.id)?.isSaved == true }
        XCTAssertEqual(deliveries, 1)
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
