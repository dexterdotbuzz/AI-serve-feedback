import XCTest

final class ServeScopeUITests: XCTestCase {
    /// For the slowest machine, see AGENTS.md. Waiting ends as soon as the thing is there, so everywhere else this costs nothing.
    private let patience: TimeInterval = 60

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }
    func app(_ flags: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"] + flags
        app.launch()
        return app
    }
    private func openServeAnalysis(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["analysisTab"].waitForExistence(timeout: patience))
        app.buttons["analysisTab"].tap()
        XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: patience))
    }
    private func openHistory(in app: XCUIApplication) {
        openServeAnalysis(in: app)
        app.segmentedControls["servePages"].buttons["練習紀錄"].tap()
    }
    func testAutoCutIsTheFirstPageAndServeAnalysisTheSecond() {
        let app = app()
        XCTAssertTrue(app.buttons["pickVideo"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["cutTab"].isSelected)
        XCTAssertFalse(app.buttons["importPhotos"].exists)
        attach("cut-home", app)
        openServeAnalysis(in: app)
        XCTAssertFalse(app.buttons["pickVideo"].exists)
        app.buttons["cutTab"].tap()
        XCTAssertTrue(app.buttons["pickVideo"].waitForExistence(timeout: patience))
    }
    /// One tap on a real file, with the real detector and writer. The clip is drawn, so on every device only sound can be used.
    private func cutTheFixture(_ flags: String...) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--cut-fixture"] + flags
        let clip = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "RallyFixture", withExtension: "mp4"))
        app.launchEnvironment["SERVESCOPE_UI_CLIP"] = try Data(contentsOf: clip).base64EncodedString()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "還沒剪")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: patience))
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        attach("cut-list-synthetic", app)
        row.tap()
        XCTAssertTrue(app.buttons["startCut"].waitForExistence(timeout: patience))
        attach("cut-ready-synthetic", app)
        app.buttons["startCut"].tap()
        XCTAssertTrue(app.buttons["saveCut"].waitForExistence(timeout: patience))
        return app
    }
    func testTheLargestTextLeavesRoomToReviewRallies() throws {
        let app = try cutTheFixture("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        attach("cut-review-largest-text", app)
        let last = app.buttons["toggleRally-3"]
        let list = app.collectionViews["rallies"]
        // The list goes on below the save bar. An ordinary swipe would start on the button, and a covered row still counts as hittable.
        func isInView() -> Bool { last.exists && last.frame.maxY <= app.buttons["saveCut"].frame.minY }
        for _ in 0..<8 where !isInView() {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)))
        }
        XCTAssertTrue(isInView())
        attach("cut-review-largest-text-end", app)
        last.tap()
        XCTAssertEqual(last.label, "放回")
        XCTAssertTrue(app.buttons["saveCut"].isHittable)
        XCTAssertTrue(app.buttons["playCut"].isHittable)
    }
    func testCutReviewSaveAndDeleteAVideo() throws {
        XCUIApplication().resetAuthorizationStatus(for: .photos)
        let app = try cutTheFixture()
        XCTAssertTrue(app.buttons["rally-1"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["rally-1"].label.contains("4 拍"))
        XCTAssertTrue(app.buttons["rally-2"].label.contains("6 拍"))
        attach("cut-review-synthetic", app)

        app.buttons["toggleRally-2"].tap()
        XCTAssertTrue(app.buttons["toggleRally-2"].label == "放回")
        XCTAssertTrue(app.buttons["rally-2"].label.contains("已移除"))
        app.segmentedControls["cutVersion"].buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["rally-1"].waitForExistence(timeout: patience))
        XCTAssertFalse(app.buttons["rally-2"].exists, "A removed rally is in neither version")
        app.segmentedControls["cutVersion"].buttons.element(boundBy: 0).tap()
        app.buttons["editMenu"].tap()
        app.buttons["重新剪輯"].tap()
        XCTAssertTrue(app.staticTexts["移除的 1 個回合會放回來。"].waitForExistence(timeout: patience), "Starting over loses the choices made so far")
        attach("cut-again-question", app)
        dismissDialog(in: app)
        XCTAssertTrue(app.buttons["rally-2"].label.contains("已移除"))
        app.buttons["toggleRally-2"].tap()
        XCTAssertTrue(app.buttons["toggleRally-2"].label == "移除")
        app.buttons["playCut"].tap()
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "暫停"), object: app.buttons["playCut"])
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: patience), .completed)
        app.buttons["playCut"].tap()

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["saveCut"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["saveCut"].isHittable)
        XCTAssertTrue(app.buttons["playCut"].isHittable)
        attach("cut-review-landscape-synthetic", XCUIScreen.main)
        XCUIDevice.shared.orientation = .portrait

        let bar = app.navigationBars.firstMatch.buttons
        let before = bar.count
        app.buttons["saveCut"].tap()
        // The system asks whether the app may add to the photo library. The second button allows it in every language.
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: patience))
        XCTAssertEqual(bar.count, before - 1, "Nobody can go back and delete the video while it is being saved")
        question.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["cutSaved"].waitForExistence(timeout: patience))
        attach("cut-saved-synthetic", app)

        app.buttons["editMenu"].tap()
        app.buttons["刪除這筆剪輯"].tap()
        app.buttons["刪除剪輯和 App 裡的影片"].tap()
        XCTAssertTrue(app.buttons["pickVideo"].waitForExistence(timeout: patience))
        XCTAssertFalse(app.staticTexts["剪過的影片"].exists)
    }
    /// Newer systems show the choices in a bubble without a cancel button.
    private func dismissDialog(in app: XCUIApplication) {
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap() }
    }
    func testHomeAndHandAndCameraAngleSettings() {
        let app = app()
        openServeAnalysis(in: app)
        app.segmentedControls["hand"].buttons["左手"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
        app.segmentedControls["angle"].buttons["後方"].tap()
        XCTAssertTrue(app.staticTexts["後方可看伸展高度；膝角、肘角建議會略過。"].exists)
        attach("home", app)
    }
    func testHistoryEmptyAndReturnToAnalysis() {
        let app = app()
        openHistory(in: app)
        XCTAssertTrue(app.staticTexts["你的第一份紀錄，從一段影片開始。"].waitForExistence(timeout: patience))
        attach("history-empty", app)
        app.buttons["開始分析"].tap()
        XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: patience))
    }
    func testAboutAndPrivacy() {
        let app = app()
        app.buttons["about"].tap()
        XCTAssertTrue(app.staticTexts["你的資料，由你掌握。"].waitForExistence(timeout: patience))
        attach("privacy", app)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["pickVideo"].waitForExistence(timeout: patience))
    }
    func testPhotoPickerCanBeCancelledAndOpenedAgain() {
        let app = app()
        openServeAnalysis(in: app)
        cancelPickerTwice(openedBy: "importPhotos", in: app)
    }
    func testVideoPickerForCuttingCanBeCancelledAndOpenedAgain() {
        cancelPickerTwice(openedBy: "pickVideo", in: app())
    }
    private func cancelPickerTwice(openedBy button: String, in app: XCUIApplication) {
        revealHomeControl(app.buttons[button], in: app)
        for _ in 0..<2 {
            app.buttons[button].tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: patience))
            cancel.tap()
            // On iPad the page stays visible behind the picker, so only this tells that the picker has gone.
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: cancel)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: patience), .completed)
            XCTAssertTrue(app.buttons[button].waitForExistence(timeout: patience))
        }
    }
    func testSimulatorCameraErrorIsRecoverable() {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .camera)
        app.launchArguments = ["--uitesting"]
        app.launch()
        openServeAnalysis(in: app)
        revealHomeControl(app.buttons["record"], in: app)
        app.buttons["record"].tap()
        // Newer simulators have a camera and ask for it first. Refusing it leads to the same recoverable message as having none.
        // The others never ask, so this is the one wait that has to end soon.
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 3) { question.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(app.alerts["請再試一次"].waitForExistence(timeout: patience))
        app.alerts.buttons["知道了"].tap()
        XCTAssertTrue(app.buttons["record"].exists)
        #endif
    }
    func testLandscapeSettingsRemainUsable() {
        let app = app()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        openServeAnalysis(in: app)
        revealHomeControl(app.segmentedControls["hand"], in: app)
        app.segmentedControls["hand"].buttons["左手"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
        attach("landscape", app)
    }
    func testEvidenceReportAndExport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--report-fixture"]
        let clip = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ReplayFixture", withExtension: "mp4"))
        app.launchEnvironment["SERVESCOPE_UI_REPLAY"] = try Data(contentsOf: clip).base64EncodedString()
        app.launch()
        openHistory(in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["reportQuality"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.staticTexts["初步觀察・再錄幾球更完整"].exists)
        XCTAssertTrue(app.staticTexts["讓持拍手向上有空間"].exists)
        XCTAssertTrue(app.staticTexts["下一球口令 · 拋穩，往上伸。"].exists)
        XCTAssertTrue(app.staticTexts["reportServe-1"].exists)
        XCTAssertFalse(app.segmentedControls["reportPages"].exists)
        attach("report-first-serve-synthetic", app)
        let stages = app.buttons["serveStages-1"]
        let ready = app.staticTexts["準備 · 0.20 秒"]
        XCTAssertFalse(ready.exists)
        stages.tap()
        XCTAssertTrue(ready.waitForExistence(timeout: patience))
        stages.tap()
        let second = app.buttons["playServe-2"]
        for _ in 0..<6 where !second.isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["reportServe-2"].exists)
        XCTAssertTrue(app.staticTexts["向上伸展的畫面裡，持拍手肘看起來仍偏彎。"].exists)
        XCTAssertTrue(second.isHittable)
        second.tap()
        let replay = app.navigationBars["第 2 球原片"]
        XCTAssertTrue(replay.waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["從頭重播"].waitForExistence(timeout: patience))
        let slow = app.buttons["以 0.25 倍速度播放"]
        XCTAssertTrue(slow.exists)
        slow.tap()
        app.buttons["暫停"].tap()
        app.buttons["從頭重播"].tap()
        attach("report-second-serve-replay-synthetic", app)
        replay.buttons["完成"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: patience))
        app.buttons["exportReport"].tap()
        XCTAssertTrue(app.navigationBars["UIActivityContentView"].waitForExistence(timeout: patience) || app.buttons["Close"].exists || app.buttons["關閉"].exists || app.otherElements["ActivityListView"].exists)
        let close = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN[c] %@", "header.closeButton", ["Close", "關閉", "Cancel", "取消"])).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: patience))
        close.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: patience), .completed)
        for _ in 0..<6 where !app.buttons["reportRetest"].isHittable { app.swipeUp() }
        app.buttons["reportRetest"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
    }
    func testAthleteReferenceFollowsTheSelectedServe() {
        let app = app("--report-fixture")
        openHistory(in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()

        let first = app.buttons["compareServe-1"]
        for _ in 0..<6 where !first.isHittable { app.swipeUp() }
        XCTAssertTrue(first.isHittable)
        first.tap()
        let firstComparison = app.navigationBars["第 1 球 · 真人對照"]
        XCTAssertTrue(firstComparison.waitForExistence(timeout: patience))
        XCTAssertTrue(app.staticTexts["獎盃蓄力 · 0.80 秒"].exists)
        XCTAssertTrue(app.images["reference-pegula-trophy"].exists)
        firstComparison.buttons["完成"].tap()

        let second = app.buttons["compareServe-2"]
        for _ in 0..<6 where !second.isHittable { app.swipeUp() }
        XCTAssertTrue(second.isHittable)
        second.tap()

        let comparison = app.navigationBars["第 2 球 · 真人對照"]
        XCTAssertTrue(comparison.waitForExistence(timeout: patience))
        XCTAssertTrue(app.staticTexts["向上伸展 · 4.20 秒"].exists)
        XCTAssertTrue(app.staticTexts["左手持拍 · 持拍側面"].exists)
        XCTAssertTrue(app.staticTexts["右手持拍 · 高位斜側"].exists)
        XCTAssertTrue(app.images["reference-pegula-reach"].exists)
        attach("athlete-pegula-comparison-synthetic-user", app)

        app.buttons["playAthleteReference"].tap()
        let replay = app.navigationBars["Jessica Pegula 發球示範"]
        XCTAssertTrue(replay.waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["從頭重播"].waitForExistence(timeout: patience))
        app.buttons["以 0.25 倍速度播放"].tap()
        replay.buttons["完成"].tap()
        XCTAssertTrue(comparison.waitForExistence(timeout: patience))

        app.segmentedControls["referenceAthlete"].buttons["Guillaume Rufin"].tap()
        XCTAssertTrue(app.images["reference-rufin-reach"].waitForExistence(timeout: patience))
        XCTAssertFalse(app.buttons["playAthleteReference"].exists)
        app.buttons["referenceStage"].tap()
        app.buttons["準備"].tap()
        XCTAssertTrue(app.staticTexts["準備 · 3.20 秒"].exists)
        XCTAssertTrue(app.staticTexts["Rufin 的連拍從蓄力開始。準備動作可切換到 Pegula。"].exists)
        app.segmentedControls["referenceAthlete"].buttons["Jessica Pegula"].tap()
        XCTAssertTrue(app.images["reference-pegula-ready"].waitForExistence(timeout: patience))
        comparison.buttons["完成"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: patience))
    }
    func testDeleteHistoryRequiresConfirmationAndRemovesSession() {
        let app = app("--report-fixture")
        openHistory(in: app)
        app.buttons["刪除這次練習"].tap()
        app.buttons["刪除裝置上的練習資料"].tap()
        XCTAssertTrue(app.staticTexts["你的第一份紀錄，從一段影片開始。"].waitForExistence(timeout: patience))
    }
    func testNoServeResultExplainsRetake() {
        let app = app("--empty-report-fixture")
        openHistory(in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["這次先調整拍攝方式"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.staticTexts["還沒有足夠的發球證據"].exists)
        XCTAssertTrue(app.buttons["reportRetest"].exists)
        XCTAssertFalse(app.staticTexts["reportServe-1"].exists)
        XCTAssertFalse(app.buttons["compareServe-1"].exists)
        attach("no-serve", app)
    }
    private func attach(_ name: String, _ source: XCUIScreenshotProviding) {
        let attachment = XCTAttachment(screenshot: source.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func revealHomeControl(_ target: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(target.waitForExistence(timeout: patience))
        let scroll = app.scrollViews.firstMatch
        let top: CGFloat = app.frame.height > app.frame.width ? 72 : 12
        for _ in 0..<12 {
            let bottom = app.buttons["analysisTab"].frame.minY - 8
            if target.frame.minY >= top && target.frame.maxY <= bottom { return }
            let offset: CGFloat = target.frame.maxY > bottom
                ? -min(120, max(40, target.frame.maxY - bottom + 16))
                : min(120, max(40, top - target.frame.minY + 16))
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)))
        }
        XCTFail("Control never became visible inside the scroll viewport")
    }
}
