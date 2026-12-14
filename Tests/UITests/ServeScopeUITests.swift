import XCTest

final class ServeScopeUITests: XCTestCase {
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
    func testHomeAndHandAndCameraAngleSettings() {
        let app = app()
        XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: 5))
        app.segmentedControls["hand"].buttons["左手"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
        app.segmentedControls["angle"].buttons["後方"].tap()
        XCTAssertTrue(app.staticTexts["後方可看伸展高度；膝角、肘角建議會略過。"].exists)
        attach("home", app)
    }
    func testHistoryEmptyAndReturnToAnalysis() {
        let app = app()
        app.buttons["historyTab"].tap()
        XCTAssertTrue(app.staticTexts["你的第一份紀錄，從一段影片開始。"].waitForExistence(timeout: 3))
        attach("history-empty", app)
        app.buttons["開始分析"].tap()
        XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: 3))
    }
    func testAboutAndPrivacy() {
        let app = app()
        app.buttons["about"].tap()
        XCTAssertTrue(app.staticTexts["你的資料，由你掌握。"].waitForExistence(timeout: 3))
        attach("privacy", app)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: 3))
    }
    func testPhotoPickerCanBeCancelledAndOpenedAgain() {
        let app = app()
        revealHomeControl(app.buttons["importPhotos"], in: app)
        for _ in 0..<2 {
            app.buttons["importPhotos"].tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            cancel.tap()
            XCTAssertTrue(app.buttons["importPhotos"].waitForExistence(timeout: 3))
        }
    }
    func testSimulatorCameraErrorIsRecoverable() {
        #if targetEnvironment(simulator)
        let app = app()
        revealHomeControl(app.buttons["record"], in: app)
        app.buttons["record"].tap()
        XCTAssertTrue(app.alerts["請再試一次"].waitForExistence(timeout: 3))
        app.alerts.buttons["知道了"].tap()
        XCTAssertTrue(app.buttons["record"].exists)
        #endif
    }
    func testLandscapeSettingsRemainUsable() {
        let app = app()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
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
        app.buttons["historyTab"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["reportQuality"].waitForExistence(timeout: 3))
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
        XCTAssertTrue(ready.waitForExistence(timeout: 3))
        stages.tap()
        let second = app.buttons["playServe-2"]
        for _ in 0..<6 where !second.isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["reportServe-2"].exists)
        XCTAssertTrue(app.staticTexts["向上伸展的畫面裡，持拍手肘看起來仍偏彎。"].exists)
        XCTAssertTrue(second.isHittable)
        second.tap()
        let replay = app.navigationBars["第 2 球原片"]
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["從頭重播"].waitForExistence(timeout: 8))
        let slow = app.buttons["以 0.25 倍速度播放"]
        XCTAssertTrue(slow.exists)
        slow.tap()
        app.buttons["暫停"].tap()
        app.buttons["從頭重播"].tap()
        attach("report-second-serve-replay-synthetic", app)
        replay.buttons["完成"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 3))
        app.buttons["exportReport"].tap()
        XCTAssertTrue(app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 3) || app.buttons["Close"].exists || app.buttons["關閉"].exists || app.otherElements["ActivityListView"].exists)
        let close = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN[c] %@", "header.closeButton", ["Close", "關閉", "Cancel", "取消"])).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 3), .completed)
        for _ in 0..<6 where !app.buttons["reportRetest"].isHittable { app.swipeUp() }
        app.buttons["reportRetest"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
    }
    func testAthleteReferenceFollowsTheSelectedServe() {
        let app = app("--report-fixture")
        app.buttons["historyTab"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()

        let first = app.buttons["compareServe-1"]
        for _ in 0..<6 where !first.isHittable { app.swipeUp() }
        XCTAssertTrue(first.isHittable)
        first.tap()
        let firstComparison = app.navigationBars["第 1 球 · 真人對照"]
        XCTAssertTrue(firstComparison.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["獎盃蓄力 · 0.80 秒"].exists)
        XCTAssertTrue(app.images["reference-pegula-trophy"].exists)
        firstComparison.buttons["完成"].tap()

        let second = app.buttons["compareServe-2"]
        for _ in 0..<6 where !second.isHittable { app.swipeUp() }
        XCTAssertTrue(second.isHittable)
        second.tap()

        let comparison = app.navigationBars["第 2 球 · 真人對照"]
        XCTAssertTrue(comparison.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["向上伸展 · 4.20 秒"].exists)
        XCTAssertTrue(app.staticTexts["左手持拍 · 持拍側面"].exists)
        XCTAssertTrue(app.staticTexts["右手持拍 · 高位斜側"].exists)
        XCTAssertTrue(app.images["reference-pegula-reach"].exists)
        attach("athlete-pegula-comparison-synthetic-user", app)

        app.buttons["playAthleteReference"].tap()
        let replay = app.navigationBars["Jessica Pegula 發球示範"]
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["從頭重播"].waitForExistence(timeout: 8))
        app.buttons["以 0.25 倍速度播放"].tap()
        replay.buttons["完成"].tap()
        XCTAssertTrue(comparison.waitForExistence(timeout: 3))

        app.segmentedControls["referenceAthlete"].buttons["Guillaume Rufin"].tap()
        XCTAssertTrue(app.images["reference-rufin-reach"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["playAthleteReference"].exists)
        app.buttons["referenceStage"].tap()
        app.buttons["準備"].tap()
        XCTAssertTrue(app.staticTexts["準備 · 3.20 秒"].exists)
        XCTAssertTrue(app.staticTexts["Rufin 的連拍從蓄力開始。準備動作可切換到 Pegula。"].exists)
        app.segmentedControls["referenceAthlete"].buttons["Jessica Pegula"].tap()
        XCTAssertTrue(app.images["reference-pegula-ready"].waitForExistence(timeout: 3))
        comparison.buttons["完成"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 3))
    }
    func testDeleteHistoryRequiresConfirmationAndRemovesSession() {
        let app = app("--report-fixture")
        app.buttons["historyTab"].tap()
        app.buttons["刪除這次練習"].tap()
        app.buttons["刪除裝置上的練習資料"].tap()
        XCTAssertTrue(app.staticTexts["你的第一份紀錄，從一段影片開始。"].waitForExistence(timeout: 3))
    }
    func testNoServeResultExplainsRetake() {
        let app = app("--empty-report-fixture")
        app.buttons["historyTab"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["這次先調整拍攝方式"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["還沒有足夠的發球證據"].exists)
        XCTAssertTrue(app.buttons["reportRetest"].exists)
        XCTAssertFalse(app.staticTexts["reportServe-1"].exists)
        XCTAssertFalse(app.buttons["compareServe-1"].exists)
        attach("no-serve", app)
    }
    private func attach(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func revealHomeControl(_ target: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(target.waitForExistence(timeout: 5))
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
