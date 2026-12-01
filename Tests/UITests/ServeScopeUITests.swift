import XCTest

final class ServeScopeUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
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
        XCTAssertTrue(app.buttons["importPhotos"].exists)
    }
    func testAboutAndPrivacy() {
        let app = app()
        app.buttons["about"].tap()
        XCTAssertTrue(app.staticTexts["你的資料，由你掌握。"].waitForExistence(timeout: 3))
        attach("privacy", app)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["importPhotos"].exists)
    }
    func testPhotoPickerCanBeCancelledAndOpenedAgain() {
        let app = app()
        app.scrollViews.firstMatch.swipeUp()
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
        app.scrollViews.firstMatch.swipeUp()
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
        for _ in 0..<4 where !app.segmentedControls["hand"].isHittable { app.swipeUp() }
        app.segmentedControls["hand"].buttons["左手"].tap()
        XCTAssertTrue(app.segmentedControls["hand"].buttons["左手"].isSelected)
        attach("landscape", app)
    }
    func testEvidenceReportAndExport() {
        let app = app("--report-fixture")
        app.buttons["historyTab"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "次可讀發球")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["reportQuality"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["初步觀察・再錄幾球更完整"].exists)
        app.swipeUp()
        attach("evidence-synthetic", app)
        for _ in 0..<8 where !app.buttons["exportReport"].isHittable { app.swipeUp() }
        app.buttons["exportReport"].tap()
        XCTAssertTrue(app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 3) || app.buttons["Close"].exists || app.buttons["關閉"].exists || app.otherElements["ActivityListView"].exists)
        app.swipeDown()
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
        attach("no-serve", app)
    }
    private func attach(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
