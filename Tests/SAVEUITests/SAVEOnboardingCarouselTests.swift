import XCTest

final class SAVEOnboardingCarouselTests: SAVEUITestCase {
    @MainActor
    func testExampleKeepsOnePlaceAcrossThreeStates() {
        let app = launchOnboardingApp(language: "en")
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(primary.label, "Try this example")
        XCTAssertFalse(app.descendants(matching: .any)["onboarding.clueEditor"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.companionAvatar"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.wall.exampleHeader"].exists)
        XCTAssertTrue(app.buttons["onboarding.wall.tile.tpe-beef-noodle"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.wordSwap"].exists)
        assertActionVisible(primary, in: app)
        attach(app, name: "selected-a-en-source")

        primary.tap()
        XCTAssertTrue(app.buttons["onboarding.backlog.large"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "Confirm & build my wall")
        attach(app, name: "selected-a-en-review")

        primary.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.starterCount"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "Continue to create your map")
        attach(app, name: "selected-a-en-stamp")
    }

    @MainActor
    func testTraditionalChineseExampleAndOptionalLanguage() {
        let app = launchOnboardingApp(language: "en")
        XCTAssertTrue(app.buttons["onboarding.language"].waitForExistence(timeout: launchTimeout))
        app.buttons["onboarding.language"].tap()
        app.buttons["onboarding.language.zh-Hant"].tap()
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "用這個範例試試")
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.companionAvatar"].exists)
        assertActionVisible(primary, in: app)
        attach(app, name: "selected-a-zh-source")

        primary.tap()
        XCTAssertTrue(app.buttons["onboarding.backlog.medium"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "確認並生成我的地圖牆")
        attach(app, name: "selected-a-zh-review")

        primary.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.starterCount"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "繼續建立你的地圖")
        attach(app, name: "selected-a-zh-stamp")
    }

    @MainActor
    func testRejectBackAndSkipDoNotRequireConfirmation() {
        let app = launchOnboardingApp(language: "en")
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: launchTimeout))
        primary.tap()
        XCTAssertTrue(app.buttons["onboarding.reject"].waitForExistence(timeout: stepTimeout))
        app.buttons["onboarding.reject"].tap()
        XCTAssertTrue(app.buttons["onboarding.backToExample"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "selected-a-reject")
        app.buttons["onboarding.backToExample"].tap()
        XCTAssertTrue(app.buttons["onboarding.back"].waitForExistence(timeout: stepTimeout))
        app.buttons["onboarding.back"].tap()
        XCTAssertEqual(primary.label, "Try this example")
        let skip = app.buttons["onboarding.skip"]
        assertActionVisible(skip, in: app)
    }

    @MainActor
    func testOwnClueBypassesFictionalResult() {
        let app = launchOnboardingApp(language: "en")
        let own = app.buttons["onboarding.ownClue"]
        XCTAssertTrue(own.waitForExistence(timeout: launchTimeout))
        own.tap()
        let editor = app.textFields["onboarding.clueEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: stepTimeout))
        let next = app.buttons["onboarding.continueClue"]
        XCTAssertFalse(next.isEnabled)
        typeText("A quiet cafe in Taipei", into: editor)
        XCTAssertTrue(next.isEnabled)
        assertActionVisible(next, in: app)
        attach(app, name: "selected-a-own-clue")
        app.buttons["onboarding.cancelInput"].tap()
        XCTAssertTrue(app.buttons["onboarding.primary"].waitForExistence(timeout: stepTimeout))
    }

    @MainActor
    func testLargeTypeKeepsPrimaryAndSkipReachable() {
        let app = launchOnboardingApp(
            language: "en",
            extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: launchTimeout))
        assertActionVisible(primary, in: app)
        assertActionVisible(app.buttons["onboarding.skip"], in: app)
        assertActionVisible(app.buttons["onboarding.ownClue"], in: app)
        attach(app, name: "selected-a-large-type")
    }

    @MainActor
    private func launchOnboardingApp(language: String, extra: [String] = []) -> XCUIApplication {
        let app = makeApp(launchArguments: [
            "--qa-onboarding",
            "--uitest-skip-opening",
            "--qa-lang=\(language)"
        ] + extra, launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString.lowercased()])
        launch(app)
        return app
    }

    @MainActor
    private func assertActionVisible(_ element: XCUIElement, in app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitUntilHittable(element), file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.minX, app.frame.minX, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.minY, app.frame.minY, file: file, line: line)
        XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX, file: file, line: line)
        XCTAssertLessThanOrEqual(element.frame.maxY, app.frame.maxY, file: file, line: line)
    }
}
