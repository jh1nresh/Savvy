import XCTest

final class SAVEOnboardingCarouselTests: SAVEUITestCase {
    @MainActor
    func testDemoLandsAutomaticallyWithoutCityOrRealSave() {
        let app = launchOnboardingApp(language: "en")
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(primary.label, "Organize my saves")
        assertNoPasteEntry(app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.companionAvatar"].exists)
        XCTAssertFalse(app.buttons["onboarding.wall.tile.tpe-beef-noodle"].exists)
        assertActionVisible(primary, in: app)
        attach(app, name: "welcome-en")
        primary.tap()
        XCTAssertEqual(primary.label, "Continue")
        assertNoPasteEntry(app)
        let pin = app.descendants(matching: .any)["onboarding.example.pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(pin.label.contains("Art museum"))
        XCTAssertFalse(app.descendants(matching: .any)["onboarding.collectionWall"].exists)
        XCTAssertFalse(app.staticTexts["Yongkang Beef Noodle"].exists)
        attach(app, name: "map-en")
        primary.tap()
        XCTAssertTrue(app.buttons["onboarding.source.instagram"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["onboarding.source.instagram"].isSelected)
        XCTAssertEqual(primary.label, "Sign in to start my map")
        XCTAssertTrue(primary.isEnabled)
        assertNoPasteEntry(app)
    }

    @MainActor
    func testTraditionalChineseExampleAndOptionalLanguage() {
        let app = launchOnboardingApp(language: "en")
        XCTAssertTrue(app.buttons["onboarding.language"].waitForExistence(timeout: launchTimeout))
        app.buttons["onboarding.language"].tap()
        app.buttons["onboarding.language.zh-Hant"].tap()
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(waitUntilHittable(primary))
        XCTAssertEqual(primary.label, "開始整理我的收藏")
        assertActionVisible(primary, in: app)
        primary.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.example.pin"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(primary.label, "繼續")
        primary.tap()
        let photo = app.buttons["onboarding.source.screenshots"]
        XCTAssertTrue(waitUntilHittable(photo))
        photo.tap()
        let maps = app.buttons["onboarding.source.maps"]
        maps.tap()
        XCTAssertTrue(photo.isSelected)
        XCTAssertTrue(maps.isSelected)
        XCTAssertTrue(photo.label.contains("截圖"))
        XCTAssertTrue(maps.label.contains("分享地點"))
        XCTAssertEqual(primary.label, "登入並建立我的地圖")
    }

    @MainActor
    func testBackPreservesSelectionAndSkipDoesNotRequireConfirmation() {
        let app = launchOnboardingApp(language: "en")
        let primary = app.buttons["onboarding.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: launchTimeout))
        primary.tap()
        XCTAssertTrue(app.buttons["onboarding.skip"].isHittable)
        primary.tap()
        let source = app.buttons["onboarding.source.threads"]
        XCTAssertTrue(waitUntilHittable(source))
        source.tap()
        XCTAssertTrue(source.label.contains("Share"))
        app.buttons["onboarding.back"].tap()
        XCTAssertEqual(primary.label, "Continue")
        primary.tap()
        XCTAssertTrue(waitUntilHittable(source))
        XCTAssertTrue(source.isSelected)
        source.tap()
        XCTAssertFalse(source.isSelected)
        app.buttons["onboarding.back"].tap()
        app.buttons["onboarding.back"].tap()
        XCTAssertEqual(primary.label, "Organize my saves")
        assertActionVisible(app.buttons["onboarding.skip"], in: app)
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
        assertNoPasteEntry(app)
        attach(app, name: "selected-a-large-type")
    }

    @MainActor
    private func assertNoPasteEntry(_ app: XCUIApplication) {
        for id in ["onboarding.backlog.medium", "onboarding.starterCount", "onboarding.ownClue", "onboarding.clueEditor", "onboarding.continueClue"] {
            XCTAssertFalse(app.descendants(matching: .any)[id].firstMatch.exists, id)
        }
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
