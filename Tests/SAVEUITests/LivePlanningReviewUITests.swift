#if DEBUG && targetEnvironment(simulator)
import XCTest
import UIKit

/// Actual ContentView/root/canonical modal rail; all input and screenshots are explicitly synthetic.
final class LivePlanningReviewUITests: SAVEUITestCase {

    @MainActor
    func testSavedToolsSeparateCaptureFiltersAndDisplay() {
        let app = launchGallery()
        let tools = app.buttons["live.library.add"]
        let filters = app.buttons["live.saved.glass.tools.filters"]
        let display = app.buttons["live.saved.glass.tools.display"]
        let back = app.buttons["live.tools.back"]
        let close = app.buttons["live.saved.dock.tools.expanded"]
        let add = app.buttons["live.saved.capture"]
        XCTAssertTrue(add.waitForExistence(timeout: launchTimeout))
        let circles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.library.byte."))
        if circles.firstMatch.exists {
            tap(tools, in: app)
            tap(display, in: app)
            tap(app.buttons["live.saved.viewMode.gallery"], in: app)
        }
        let pendingCard = reviewRows(app).firstMatch
        let confirmedCard = savedRows(app).firstMatch
        XCTAssertTrue(pendingCard.waitForExistence(timeout: stepTimeout), "Pending clues must appear directly in Saved")
        XCTAssertTrue(confirmedCard.waitForExistence(timeout: stepTimeout), "Confirmed places must appear alongside pending clues in Saved")
        attach(app, name: "saved-home")
        tap(tools, in: app)
        XCTAssertTrue(filters.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(display.isHittable)
        XCTAssertFalse(app.buttons["live.saved.glass.tools.review"].exists, "Pending clues must not be tucked inside Organize saves")
        XCTAssertFalse(app.buttons["live.saved.glass.capture.manual"].exists)
        XCTAssertFalse(app.buttons["live.saved.glass.city.all"].exists)
        XCTAssertFalse(app.buttons["live.saved.viewMode.gallery"].exists)
        XCTAssertFalse(app.buttons["live.saved.glass.tools.starterBundle"].exists)
        attach(app, name: "after-saved")
        tap(filters, in: app)
        XCTAssertFalse(display.exists)
        XCTAssertTrue(app.buttons["live.saved.glass.city.all"].isSelected)
        let pendingChip = app.buttons["live.saved.glass.status.pending"]
        XCTAssertTrue(pendingChip.waitForExistence(timeout: stepTimeout))
        attach(app, name: "saved-filters")
        tap(pendingChip, in: app)
        XCTAssertTrue(pendingChip.isSelected)
        tap(close, in: app)
        XCTAssertTrue(pendingCard.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(confirmedCard.exists, "Pending filter must show only pending clues")
        attach(app, name: "saved-pending-only")
        tap(tools, in: app)
        tap(filters, in: app)
        tap(app.buttons["live.saved.glass.city.taipei"], in: app)
        tap(app.buttons["live.saved.glass.status.want"], in: app)
        XCTAssertTrue(app.buttons["live.saved.glass.status.want"].isSelected)
        attach(app, name: "saved-filters-active")
        tap(back, in: app)
        XCTAssertTrue(filters.label.contains("台北") && filters.label.contains("想去"), filters.label)
        attach(app, name: "saved-summary")
        tap(filters, in: app)
        tap(app.buttons["live.saved.glass.tools.reset"], in: app)
        XCTAssertTrue(app.buttons["live.saved.glass.city.all"].isSelected)
        XCTAssertTrue(app.buttons["live.saved.glass.status.all"].isSelected)
        tap(back, in: app)
        tap(display, in: app)
        XCTAssertTrue(app.buttons["live.saved.viewMode.rolodex"].isHittable)
        attach(app, name: "saved-display")
        tap(app.buttons["live.saved.viewMode.bytes"], in: app)
        let byte = circles.firstMatch
        XCTAssertTrue(byte.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(byte.isHittable)
        let pendingByte = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.library.review.byte.")).firstMatch
        XCTAssertTrue(pendingByte.waitForExistence(timeout: stepTimeout), "Pending clues must also appear with distinct badge in Bytes mode")
        attach(app, name: "saved-bytes")
        tap(tools, in: app)
        XCTAssertTrue(display.label.contains("圓點海"))
        tap(display, in: app)
        tap(app.buttons["live.saved.viewMode.gallery"], in: app)
        tap(add, in: app)
        XCTAssertTrue(app.buttons["capture.mode.link"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["capture.mode.photo"].isHittable)
        XCTAssertFalse(filters.exists)
        XCTAssertFalse(display.exists)
        attach(app, name: "saved-add")
        tap(app.buttons["live.saved.dock.add.expanded"], in: app)
        tap(tools, in: app)
        XCTAssertTrue(filters.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["capture.mode.link"].exists)
    }

    @MainActor
    func testSavedToolsReopenAtOverviewAfterInterruptedNavigation() {
        let app = launchGallery()
        let tools = app.buttons["live.library.add"]
        let filters = app.buttons["live.saved.glass.tools.filters"]
        let display = app.buttons["live.saved.glass.tools.display"]
        let addMode = app.buttons["capture.mode.link"]
        let close = app.buttons["live.saved.dock.tools.expanded"]
        XCTAssertTrue(tools.waitForExistence(timeout: launchTimeout))

        tap(app.buttons["live.saved.capture"], in: app)
        XCTAssertTrue(addMode.waitForExistence(timeout: stepTimeout))
        // Dismiss from outside the panel, bypassing the dock's close action.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        tap(tools, in: app)
        XCTAssertFalse(addMode.exists, "The previous Add page leaked into Organize")
        XCTAssertTrue(filters.isHittable && display.isHittable)

        for (child, marker) in [(filters, "live.saved.glass.city.all"), (display, "live.saved.viewMode.gallery")] {
            tap(child, in: app)
            XCTAssertTrue(app.buttons[marker].waitForExistence(timeout: stepTimeout))
            tap(close, in: app)
            tap(tools, in: app)
            XCTAssertFalse(app.buttons[marker].exists, "Child page remained open after closing and reopening")
            XCTAssertTrue(filters.isHittable && display.isHittable)
        }
        tap(close, in: app)
        tap(app.buttons["demo.tab.trips"], in: app)
        tap(app.buttons["live.trips.dock.ai"], in: app)
        XCTAssertTrue(app.buttons["live.journey.menu.memories"].isHittable)
        XCTAssertFalse(filters.exists || display.exists || addMode.exists)
    }

    @MainActor
    func testMapToolsKeepQuickFiltersReachableAndResetAllOptions() {
        let app = launchGallery()
        tap(app.buttons["demo.tab.map"], in: app)
        let tools = app.buttons["live.map.dock.filter"]
        let savedOnly = app.buttons["live.map.glass.scope.saved"]
        let open = app.buttons["live.map.glass.fieldFilter.openNow"]
        let walk = app.buttons["live.map.glass.fieldFilter.walk10m"]
        let more = app.buttons["live.map.glass.more"]
        let multi = app.switches["live.map.glass.fieldFilter.multiSource"].firstMatch
        let heat = app.switches["live.map.glass.heatZones"].firstMatch
        let visited = app.buttons["live.map.glass.status.visited"]
        let back = app.buttons["live.tools.back"]
        XCTAssertTrue(tools.waitForExistence(timeout: stepTimeout))
        attach(app, name: "map-home")
        tap(tools, in: app)
        XCTAssertTrue(more.waitForExistence(timeout: stepTimeout))
        for button in [savedOnly, open, walk, more] {
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        XCTAssertTrue(savedOnly.isSelected)
        XCTAssertFalse(visited.exists)
        XCTAssertFalse(multi.exists)
        XCTAssertFalse(heat.exists)
        for id in ["live.map.glass.filter.paste", "live.map.glass.filter.add", "live.map.dock.quick.openNearby", "live.map.dock.quick.microRoute"] {
            XCTAssertFalse(app.buttons[id].exists)
        }
        attach(app, name: "after-map")
        tap(open, in: app)
        tap(walk, in: app)
        XCTAssertTrue(open.isSelected && walk.isSelected)
        attach(app, name: "map-quick-active")
        tap(more, in: app)
        XCTAssertTrue(visited.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(more.exists)
        XCTAssertTrue(multi.isHittable && heat.isHittable)
        attach(app, name: "map-more")
        tap(visited, in: app)
        tap(app.buttons["live.map.glass.cat.food"], in: app)
        // The text area and native switch must both be interactive.
        let label = multi.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -100, dy: 0))
        label.tap()
        XCTAssertEqual(multi.value as? String, "1")
        tap(multi, in: app)
        XCTAssertEqual(multi.value as? String, "0")
        tap(multi, in: app)
        XCTAssertEqual(heat.value as? String, "0")
        // Replay the missed hit one point inside the switch's upper-leading corner.
        heat.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 1, dy: 1)).tap()
        XCTAssertEqual(heat.value as? String, "1")
        heat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(heat.value as? String, "0")
        tap(heat, in: app)
        XCTAssertEqual(multi.value as? String, "1")
        XCTAssertEqual(heat.value as? String, "1")
        attach(app, name: "map-more-active")
        tap(back, in: app)
        XCTAssertTrue(more.label.contains("去過"), more.label)
        XCTAssertTrue(open.isSelected && walk.isSelected)
        attach(app, name: "map-more-summary")
        tap(more, in: app)
        tap(app.buttons["live.map.glass.filter.reset"], in: app)
        XCTAssertTrue(app.buttons["live.map.glass.status.all"].isSelected)
        XCTAssertTrue(app.buttons["live.map.glass.cat.all"].isSelected)
        XCTAssertEqual(multi.value as? String, "0")
        XCTAssertEqual(heat.value as? String, "0")
        tap(app.buttons["live.map.dock.filter.expanded"], in: app)
        tap(tools, in: app)
        XCTAssertTrue(more.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(open.isSelected || walk.isSelected || savedOnly.isSelected)
        attach(app, name: "map-clear")
        tap(savedOnly, in: app)
        XCTAssertTrue(savedOnly.isSelected)
    }

    @MainActor
    func testJourneyMenuGroupsCityAndMemoryWithoutStackingSheets() {
        let app = launchGallery()
        tap(app.buttons["demo.tab.trips"], in: app)
        let tools = app.buttons["live.trips.dock.ai"]
        let cities = app.buttons["live.journey.menu.cities"]
        let memories = app.buttons["live.journey.menu.memories"]
        let checkIn = app.buttons["live.journey.menu.checkIn"]
        let back = app.buttons["live.tools.back"]
        XCTAssertTrue(tools.waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-home")
        tap(tools, in: app)
        XCTAssertTrue(memories.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(cities.isHittable && checkIn.isHittable)
        XCTAssertFalse(app.buttons["live.journey.menu.add"].exists)
        XCTAssertFalse(app.buttons["live.journey.menu.calendar"].exists)
        attach(app, name: "after-trips")
        tap(cities, in: app)
        XCTAssertFalse(memories.exists)
        XCTAssertTrue(app.buttons["live.journey.menu.trips"].isHittable)
        XCTAssertTrue(app.buttons["live.journey.menu.add"].isHittable)
        XCTAssertTrue(app.buttons["live.saved.glass.tools.starterBundle"].isHittable)
        attach(app, name: "trips-cities")
        tap(back, in: app)
        tap(memories, in: app)
        XCTAssertFalse(cities.exists)
        for id in ["mosey", "calendar", "streak", "passport"] {
            XCTAssertTrue(app.buttons["live.journey.menu." + id].isHittable)
        }
        attach(app, name: "trips-memories")
        tap(app.buttons["live.journey.menu.calendar"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["live.mosey.calendar"].firstMatch.waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-calendar")
        tap(tools, in: app)
        tap(memories, in: app)
        XCTAssertTrue(app.buttons["live.journey.menu.calendar"].isSelected)
        tap(app.buttons["live.journey.menu.streak"], in: app)
        XCTAssertTrue(app.buttons["live.mosey.streak.openCalendar"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-streak")
        tap(tools, in: app)
        tap(memories, in: app)
        XCTAssertTrue(app.buttons["live.journey.menu.streak"].isSelected)
        tap(app.buttons["live.journey.menu.passport"], in: app)
        XCTAssertTrue(app.buttons["live.mosey.badges.backToWalk"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-passport")
        tap(tools, in: app)
        tap(memories, in: app)
        XCTAssertTrue(app.buttons["live.journey.menu.passport"].isSelected)
        XCTAssertFalse(app.buttons["live.journey.menu.streak"].isSelected)
        tap(app.buttons["live.journey.menu.mosey"], in: app)
        XCTAssertTrue(app.scrollViews["live.mosey.cards"].waitForExistence(timeout: stepTimeout))
        tap(tools, in: app)
        tap(checkIn, in: app)
        XCTAssertTrue(app.buttons["live.mosey.checkin.close"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-checkin")
        tap(app.buttons["live.mosey.checkin.close"], in: app)
        tap(tools, in: app)
        tap(cities, in: app)
        tap(app.buttons["live.journey.menu.trips"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["live.trips"].firstMatch.waitForExistence(timeout: stepTimeout))
        attach(app, name: "trips-itineraries")
    }

    @MainActor
    func testSavedSystemPaste() {
        verifySystemPaste(fromSaved: true, link: "https://www.instagram.com/reel/AbC_123/?igsh=YQ==")
    }

    @MainActor
    func testCaptureSystemPaste() {
        verifySystemPaste(fromSaved: false, link: "https://www.instagram.com/p/AbC_123/?img_index=1&igsh=YQ==")
    }

    @MainActor
    private func verifySystemPaste(fromSaved: Bool, link: String) {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--preview-tab-saved", "--map-mode-personal", "--uitest-location-denied", "-save.appLanguage", "en"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        UIPasteboard.general.setItems([["public.utf8-plain-text": link]], options: [.localOnly: true])
        launch(app)
        tap(app.buttons["live.saved.capture"], in: app)
        let id = "capture.clipboardURLPasteButton"
        let paste = app.buttons[id]
        guard waitUntilHittable(paste) else {
            XCTFail("Missing native paste button: \(id)\n\(app.debugDescription)")
            return
        }
        attach(app, name: id + "-before")
        paste.tap()
        let input = app.textViews["capture.input"]
        let filled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value BEGINSWITH 'https://'"),
            object: input
        )
        XCTAssertEqual(XCTWaiter.wait(for: [filled], timeout: stepTimeout), .completed)
        XCTAssertEqual(input.value as? String, link)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(input.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["capture.place.card"].firstMatch.exists)
        attach(app, name: id + "-after")
    }

    @MainActor
    func testBusinessCoverWithoutGoogleIDCanOpenDiscoveryMap() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved"], launchEnvironment: [
                "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_BUSINESS_COVER": "1",
                "SAVE_UI_TEST_UNVISITED_GALLERY": "1"
            ])
        launch(app)
        XCTAssertTrue(app.buttons["demo.tab.map"].waitForExistence(timeout: launchTimeout))
        app.buttons["demo.tab.map"].tap()
        let tools = app.buttons["live.map.dock.filter"]
        XCTAssertTrue(tools.waitForExistence(timeout: stepTimeout))
        tools.tap()
        XCTAssertTrue(app.buttons["live.map.glass.more"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "business-cover-map-no-google-id")
        tap(app.buttons["live.map.dock.filter.expanded"], in: app)
        tap(app.buttons["live.ai.open"], in: app)
        XCTAssertTrue(app.buttons["live.searchAI.quick.openNearby"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["live.searchAI.quick.microRoute"].exists)
    }

    @MainActor
    func testMemoryWalkFollowsCardsAndStopsWithoutChangingTabs() throws {
        try verifyMemoryWalk(reduceMotion: false)
    }

    @MainActor
    func testMemoryWalkReducedMotionKeepsStandingPose() throws {
        try verifyMemoryWalk(reduceMotion: true)
    }

    @MainActor
    private func verifyMemoryWalk(reduceMotion: Bool) throws {
        executionTimeAllowance = 240
        let original = UIAccessibility.isReduceMotionEnabled
        addTeardownBlock { @MainActor in
            if UIAccessibility.isReduceMotionEnabled != original { try self.setSystemReduceMotion(original) }
        }
        if original != reduceMotion { try setSystemReduceMotion(reduceMotion) }
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts"], launchEnvironment: [
                "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                "SAVE_UI_TEST_MEMORY_WALK": "1"
            ])
        launch(app)
        let walker = app.descendants(matching: .any)["live.mosey.walker"].firstMatch
        guard walker.waitForExistence(timeout: stepTimeout) else {
            print(app.debugDescription)
            XCTFail("The rendered walker must expose its image accessibility identifier")
            return
        }
        XCTAssertEqual(walker.value as? String, "Standing")
        let caption = app.buttons["live.mosey.caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: stepTimeout))
        let initialCaption = caption.label
        attach(app, name: reduceMotion ? "memory-reduced-idle" : "memory-walk-idle")
        let cards = app.scrollViews["live.mosey.cards"]
        XCTAssertTrue(cards.exists)
        cards.swipeLeft(velocity: .slow)
        cards.swipeLeft(velocity: .slow)
        XCTAssertTrue(caption.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(caption.isHittable, "Card drags must keep the Memory caption reachable")
        XCTAssertNotEqual(caption.label, initialCaption)
        XCTAssertEqual(walker.value as? String, "Standing")
        attach(app, name: reduceMotion ? "memory-reduced-scrolled" : "memory-walk-scrolled")
        cards.swipeRight(velocity: .slow)
        app.buttons["demo.tab.saved"].tap()
        app.buttons["demo.tab.trips"].tap()
        XCTAssertTrue(caption.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(walker.value as? String, "Standing")
    }


    @MainActor
    func testFivePlaceShareSelectionAndPartialRetry() throws {
        executionTimeAllowance = 150
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-share-five", "--uitest-share-partial-failure"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(app)
        let confirm = app.buttons["share.selection.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: launchTimeout))
        let fifth = app.buttons["share.selection.row.4"]
        for _ in 0..<4 where !fifth.isHittable { app.swipeUp() }
        XCTAssertTrue(fifth.isHittable, "The fifth venue must be reachable")
        fifth.tap()
        XCTAssertEqual(fifth.value as? String, "not selected")
        fifth.tap()
        XCTAssertEqual(fifth.value as? String, "selected")
        attach(app, name: "share-five-all-rows")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["share.selection.error"].waitForExistence(timeout: 5))
        let completed = app.staticTexts["share.selection.completed"]
        XCTAssertTrue(completed.label.contains("2"))
        attach(app, name: "share-five-partial-write")
        confirm.tap()
        XCTAssertFalse(confirm.isEnabled)
        XCTAssertTrue(completed.label.contains("3"))
        XCTAssertTrue(completed.label.contains("2"))
        XCTAssertFalse(app.staticTexts["share.selection.error"].exists)
        attach(app, name: "share-five-mixed-complete")
    }

    @MainActor
    func testSavedGalleryBookmarkRequiresSecondTapOnSamePlace() {
        executionTimeAllowance = 180
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--preview-tab-saved", "-save.appLanguage", "zh-Hant"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_GALLERY_COLLECTION": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"])
        launch(app)
        let visitedID = "00000000-0000-4000-8000-000000000001"
        let wantedID = "00000000-0000-4000-8000-000000000002"
        let visited = app.buttons["live.library.place.\(visitedID)"]
        let card = app.buttons["live.library.place.\(wantedID)"]
        let bookmark = app.buttons["live.library.bookmark.\(wantedID)"]
        let trash = app.buttons["live.library.trash.\(wantedID)"]
        let otherID = "00000000-0000-4000-8000-000000000004"
        let other = app.buttons["live.library.bookmark.\(otherID)"]
        let close = app.buttons["live.place.close"]
        XCTAssertTrue(card.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(bookmark.isHittable)
        XCTAssertFalse(app.buttons["live.library.bookmark.\(visitedID)"].exists)
        XCTAssertGreaterThanOrEqual(bookmark.frame.width, 44)
        XCTAssertGreaterThanOrEqual(bookmark.frame.height, 44)

        bookmark.tap()
        XCTAssertTrue(trash.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(card.exists)
        XCTAssertFalse(close.exists)
        attach(app, name: "saved-bookmark-trash")
        other.tap()
        XCTAssertTrue(app.buttons["live.library.trash.\(otherID)"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(bookmark.exists)
        XCTAssertFalse(trash.exists)

        card.tap()
        XCTAssertTrue(close.waitForExistence(timeout: stepTimeout))
        close.tap()
        XCTAssertTrue(other.waitForExistence(timeout: stepTimeout))
        bookmark.tap()
        XCTAssertTrue(trash.waitForExistence(timeout: stepTimeout))
        let vacatedFrame = card.frame
        let next = app.buttons["live.library.place.00000000-0000-4000-8000-000000000003"]
        trash.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: stepTimeout))
        XCTAssertEqual(next.frame.midX, vacatedFrame.midX, accuracy: 2)
        XCTAssertEqual(next.frame.midY, vacatedFrame.midY, accuracy: 2)
        XCTAssertFalse(trash.exists)
        XCTAssertTrue(visited.exists)
        XCTAssertTrue(other.exists)

        // Reopen the same local vault without seeding the deleted place again.
        app.launchEnvironment.removeValue(forKey: "SAVE_UI_TEST_GALLERY_COLLECTION")
        launch(app)
        XCTAssertTrue(visited.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(other.exists)
        XCTAssertFalse(card.exists)
        attach(app, name: "saved-bookmark-after-relaunch")
    }

    @MainActor
    func testReviewedVenueOriginalsFromSavedAndExplore() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SAVE_UI_TEST_LIVE_VENUE_ORIGINALS"] == "1",
                          "Explicit live test of the publisher frames in an isolated simulator fixture.")
        executionTimeAllowance = 210
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(app)
        let saved = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(saved.waitForExistence(timeout: launchTimeout))
        let initialState = saved.label
        XCTAssertTrue(saved.isHittable)
        saved.coordinate(withNormalizedOffset: .init(dx: 0.40, dy: 0.28)).tap()
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: 10),
                      "Tapping the Saved place name must open its detail")
        attach(app, name: "reviewed-venue-saved-entry")
        let section = app.descendants(matching: .any)["live.saved.venuePosts"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 12), "Saved place must load reviewed sources automatically")

        func open(_ id: String, caption: String) {
            let button = app.buttons["live.discovery.original.\(id)"]
            reveal(button, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 12))
            XCTAssertTrue(button.isHittable)
            tap(button, in: app)
            let web = app.webViews["live.sourcePost.web"].firstMatch
            XCTAssertTrue(web.waitForExistence(timeout: stepTimeout))
            let body = web.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", caption)).firstMatch
            XCTAssertTrue(body.waitForExistence(timeout: 18), "Expected the publisher caption for \(id)")
            for _ in 0..<3 where !web.frame.intersects(body.frame) { web.swipeUp() }
            XCTAssertTrue(web.frame.intersects(body.frame), "The publisher caption must be on screen for \(id)")
            XCTAssertTrue(app.buttons["live.sourcePost.original"].exists)
            attach(app, name: "reviewed-venue-\(id)")
            let done = app.buttons["live.sourcePost.close"]
            tap(done, in: app)
            XCTAssertTrue(done.waitForNonExistence(timeout: 6), "Done should close the original post sheet")
        }

        open("instagram:DEzpGLmtFWf", caption: "新春限時快閃")
        open("threads:DeZTko_k3-V", caption: "不用飛馬來西亞")
        tap(app.buttons["live.place.close"], in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(saved.label, initialState)

        tap(app.buttons["demo.tab.map"], in: app)
        let group = app.buttons["live.map.pin.group.public:apple_maps:FixtureCafe"]
        XCTAssertTrue(group.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(group.value as? String, "Includes a recent topic")
        tap(group, in: app)
        tap(app.buttons["Neighbor Fixture"], in: app)
        XCTAssertTrue(app.staticTexts["Neighbor Fixture"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.descendants(matching: .any)["live.discovery.recentTopic"].exists)
        tap(app.buttons["live.discovery.detail.close"], in: app)
        tap(group, in: app)
        tap(app.buttons["Café Fixture"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["live.discovery.recentTopic"].waitForExistence(timeout: stepTimeout))
        open("threads:DeZTko_k3-V", caption: "不用飛馬來西亞")

        let all = app.buttons["live.discovery.allPosts"]
        reveal(all, in: app)
        tap(all, in: app)
        let missing = app.buttons["live.discovery.original.threads:FixtureUnlistedSavvyB"]
        reveal(missing, in: app)
        tap(missing, in: app)
        let retry = app.buttons["live.sourcePost.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 22))
        tap(retry, in: app)
        XCTAssertTrue(app.buttons["live.sourcePost.original"].exists)
        tap(app.buttons["live.sourcePost.close"], in: app)
        tap(app.buttons["live.discovery.detail.close"], in: app)
        tap(app.buttons["demo.tab.saved"], in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(saved.label, initialState)
    }

    @MainActor
    func testAssistantCompanionSwitchesModeWithoutSubmitting() {
        executionTimeAllowance = 100
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-require-ai-consent", "--preview-tab-saved", "-save.appLanguage", "en"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_LANGUAGE": "en"])
        launch(app)
        tap(app.buttons["live.ai.open"], in: app)
        let field = app.textFields["live.searchAI.field"]
        XCTAssertTrue(field.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["live.searchAI.companion"].isHittable)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attach(app, name: "companion-welcome")
        for mode in ["Date", "Foodie", "Planner", "Explore"] {
            let item = app.buttons["live.searchAI.mode." + mode]
            tap(item, in: app)
            XCTAssertTrue(item.isSelected)
            XCTAssertFalse(app.buttons["aiConsent.agree"].exists)
            attach(app, name: "companion-" + mode)
        }
        tap(app.buttons["live.searchAI.fill"], in: app)
        XCTAssertTrue(app.buttons["live.searchAI.clear"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["aiConsent.agree"].exists)
        tap(app.buttons["live.searchAI.clear"], in: app)
        tap(app.buttons["live.searchAI.prompts"], in: app)
        XCTAssertTrue(app.buttons["live.searchAI.quick.microRoute"].waitForExistence(timeout: stepTimeout))
    }

    @MainActor
    func testFirstAskConsentResumesOriginalQuestionOnce() {
        verifyFirstAsk(declineFirst: false)
    }

    @MainActor
    func testDecliningFirstAskPreservesDraftAndAllowsRetry() {
        verifyFirstAsk(declineFirst: true)
    }

    @MainActor
    private func verifyFirstAsk(declineFirst: Bool) {
        executionTimeAllowance = 180
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-require-ai-consent", "--preview-tab-saved", "-save.appLanguage", "en"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_LANGUAGE": declineFirst ? "zh-Hant" : "en"])
        launch(app)
        let open = app.buttons["live.ai.open"]
        XCTAssertTrue(open.waitForExistence(timeout: launchTimeout))
        tap(open, in: app)
        let field = app.textFields["live.searchAI.field"]
        tap(field, in: app)
        let question = "what are good places to go to crested Butte"
        typeText(question, into: field)
        XCTAssertEqual(field.value as? String, question)
        attach(app, name: "first-ask-search")

        let agree = app.buttons["aiConsent.agree"]
        let turns = app.descendants(matching: .any).matching(identifier: "live.searchAI.turn.user")
        tap(app.buttons["live.searchAI.escalateRow"], in: app)
        XCTAssertTrue(agree.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(agree.isHittable)
        verifyCompactPermission(app, primary: agree, secondary: app.buttons["aiConsent.decline"])
        XCTAssertFalse(field.exists, "Consent replaces the search content in the existing sheet")
        XCTAssertTrue(app.descendants(matching: .any)["aiConsent.privacyLink"].firstMatch.isHittable)
        attach(app, name: "first-ask-consent")
        if declineFirst {
            tap(app.buttons["aiConsent.decline"], in: app)
            XCTAssertTrue(agree.waitForNonExistence(timeout: stepTimeout))
            XCTAssertEqual(turns.count, 0)
            XCTAssertEqual(field.value as? String, question)
            tap(app.buttons["live.searchAI.ask"], in: app)
        }
        tap(agree, in: app)
        XCTAssertTrue(agree.waitForNonExistence(timeout: stepTimeout))
        XCTAssertTrue(app.staticTexts["Offline request 1: \(question)"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(turns.firstMatch.label, question)
        let headerAvatar = app.buttons["live.searchAI.headerAvatar"]
        let restingFrame = headerAvatar.frame
        XCTAssertGreaterThanOrEqual(restingFrame.width, 44)
        XCTAssertGreaterThanOrEqual(restingFrame.height, 44)
        attach(app, name: "first-ask-auto-sent")
        if declineFirst { return }

        tap(field, in: app)
        typeText("more", into: field)
        for action in ["dismissKeyboard", "history", "switchToSearch", "newChat", "collapse"] {
            XCTAssertTrue(app.buttons["live.searchAI.\(action)"].isHittable, action)
        }
        XCTAssertEqual(headerAvatar.frame.midX, restingFrame.midX, accuracy: 1)
        XCTAssertEqual(headerAvatar.frame.midY, restingFrame.midY, accuracy: 1)
        let title = app.staticTexts["Savvy AI"].frame
        XCTAssertGreaterThan(title.width, title.height * 2, "The assistant title must stay on a single line")
        attach(app, name: "assistant-editing-follow-up")
        tap(headerAvatar, in: app)
        XCTAssertEqual(field.value as? String, "more")
        tap(app.buttons["live.searchAI.ask"], in: app)
        XCTAssertTrue(app.staticTexts["Offline request 2: more"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(agree.exists)
    }

    @MainActor
    private func verifyCompactPermission(_ app: XCUIApplication, primary: XCUIElement, secondary: XCUIElement) {
        XCTAssertTrue(waitUntilHittable(primary))
        XCTAssertTrue(secondary.isHittable)
        let scroll = app.scrollViews.containing(.button, identifier: primary.identifier).firstMatch
        XCTAssertTrue(scroll.exists)
        XCTAssertGreaterThan(scroll.frame.minY, app.frame.height * 0.30)
        XCTAssertLessThan(scroll.frame.minY, app.frame.height * 0.72)
        XCTAssertLessThanOrEqual(secondary.frame.maxY, app.frame.maxY)
    }

    @MainActor
    func testCompactNearbyAndLocationPermissionSheets() {
        executionTimeAllowance = 180
        for (kind, tab, action, cancel) in [
            ("nearby", "--preview-tab-saved", "nearby.permission.enable", "nearby.permission.decline"),
            ("location", "--preview-tab-map", "location.permission.settings", "location.permission.cancel")
        ] {
            let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
                "--uitest-reviewed-venue-posts", "--uitest-location-denied", tab], launchEnvironment: [
                    "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                    "SAVE_UI_TEST_LANGUAGE": "zh-Hant",
                    "SAVE_UI_TEST_PERMISSION": kind
                ])
            launch(app)
            let dismiss = app.buttons[cancel]
            XCTAssertTrue(dismiss.waitForExistence(timeout: launchTimeout))
            verifyCompactPermission(app, primary: app.buttons[action], secondary: dismiss)
            attach(app, name: "permission-\(kind)")
            dismiss.tap()
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: stepTimeout))
            terminate(app)
        }
    }

    @MainActor
    func testAssistantStaysAnchoredWhenEachToolMenuExpands() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline", "--preview-tab-saved"],
                          launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_LANGUAGE": "zh-Hant"])
        launch(app)
        let assistant = app.buttons["live.ai.open"]
        XCTAssertTrue(assistant.waitForExistence(timeout: launchTimeout))
        let anchor = assistant.frame
        XCTAssertEqual(anchor.width, 52, accuracy: 1)
        XCTAssertEqual(anchor.height, 52, accuracy: 1)
        for (tab, tools, expanded) in [
            ("saved", "live.library.add", "live.saved.dock.tools.expanded"),
            ("map", "live.map.dock.filter", "live.map.dock.filter.expanded"),
            ("trips", "live.trips.dock.ai", "live.trips.dock.ai.expanded")
        ] {
            if tab != "saved" { tap(app.buttons["demo.tab.\(tab)"], in: app) }
            tap(app.buttons[tools], in: app)
            XCTAssertTrue(waitUntilHittable(app.buttons[expanded]))
            XCTAssertTrue(assistant.isHittable)
            XCTAssertEqual(assistant.frame.midX, anchor.midX, accuracy: 1)
            XCTAssertEqual(assistant.frame.midY, anchor.midY, accuracy: 1)
            attach(app, name: "assistant-\(tab)-tools-expanded")
            tap(app.buttons[expanded], in: app)
            XCTAssertTrue(waitUntilHittable(app.buttons[tools]))
        }
        tap(assistant, in: app)
        XCTAssertTrue(app.textFields["live.searchAI.field"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "assistant-search-open")
    }

    @MainActor
    func testBottomNavigationAndCollapsedSavedSearch() throws {
        executionTimeAllowance = 90
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--preview-tab-saved", "-save.appLanguage", "en"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(app)
        let searchButton = app.buttons["live.ai.open"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: launchTimeout))
        let add = app.buttons["live.library.add"]
        XCTAssertTrue(add.waitForExistence(timeout: stepTimeout))
        for id in ["demo.tab.saved", "demo.tab.map", "demo.tab.trips", "live.ai.open"] {
            let tab = app.buttons[id]
            XCTAssertTrue(tab.isHittable, "Expected hittable bottom dock control: \(id)")
            XCTAssertEqual(tab.frame.midY, add.frame.midY, accuracy: 2)
        }
        XCTAssertFalse(app.textFields["live.searchAI.field"].exists)
        attach(app, name: "bottom-navigation-collapsed")
        tap(searchButton, in: app)
        let input = app.textFields["live.searchAI.field"]
        XCTAssertTrue(input.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["demo.tab.map"].isHittable)
        tap(input, in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: stepTimeout))
        typeText("no matching saved place", into: input)
        XCTAssertEqual(input.value as? String, "no matching saved place")
        attach(app, name: "bottom-navigation-search-expanded")
        let clearSearch = app.buttons["live.searchAI.clear"]
        XCTAssertTrue(clearSearch.waitForExistence(timeout: stepTimeout))
        tap(clearSearch, in: app)
        XCTAssertTrue(clearSearch.waitForNonExistence(timeout: stepTimeout), "Clear search resets the query")
        tap(app.buttons["live.searchAI.close"], in: app)
        XCTAssertTrue(searchButton.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(input.waitForNonExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["demo.tab.map"].isHittable)
        tap(app.buttons["demo.tab.map"], in: app)
        XCTAssertTrue(app.buttons["live.map.dock.filter"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(searchButton.isHittable)
        tap(app.buttons["demo.tab.saved"], in: app)
        XCTAssertTrue(add.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(searchButton.isHittable)
        XCTAssertFalse(input.exists)
    }

    @MainActor
    func testMemoryCardRemainsReadableAtAccessibilitySize() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(app)
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.mosey.card.")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(card.isHittable)
        let name = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.mosey.name.")).firstMatch
        XCTAssertTrue(name.exists)
        XCTAssertFalse(name.label.isEmpty)
        XCTAssertGreaterThanOrEqual(name.frame.minX, 0)
        XCTAssertLessThanOrEqual(name.frame.maxX, app.frame.maxX)
        XCTAssertLessThanOrEqual(name.frame.maxY, app.frame.maxY)
        let savedDate = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.mosey.savedDate.")).firstMatch
        XCTAssertTrue(savedDate.label.hasPrefix("Saved ") || savedDate.label.hasPrefix("收藏於 "),
                      "A saved timestamp must not be presented as a visit timestamp")
        attach(app, name: "memory-card-accessibility-size")
        card.tap()
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: stepTimeout))
    }

    @MainActor
    func testActualReviewRecoveryLight() throws { try verifyRecovery(dark: false) }

    @MainActor
    func testActualReviewRecoveryDark() throws { try verifyRecovery(dark: true) }

    @MainActor
    func testActualReviewRecoveryLargeType() throws { try verifyRecovery(dark: false, largeType: true) }

    @MainActor
    func testInvalidLaunchAndAccountActionsStayOutsideSharedDestinations() throws {
        let invalid = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-reset-account-gate"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(invalid)
        XCTAssertTrue(invalid.staticTexts["live.fixture.unavailable"].waitForExistence(timeout: launchTimeout))
        XCTAssertFalse(invalid.descendants(matching: .any)["live.library"].exists)
        terminate(invalid)

        let isolated = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--map-mode-personal", "--preview-account", "--uitest-force-light"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(isolated)
        let library = isolated.descendants(matching: .any)["live.library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: launchTimeout))
        let account = isolated.buttons["demo.tab.passport"]
        tap(account, in: isolated)
        let profileRow = isolated.buttons["live.settingsEar.profile"]
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"),
            object: profileRow
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: stepTimeout), .completed,
                       "Expected hittable settings ear profile row")
        profileRow.tap()
        XCTAssertTrue(library.exists)
        XCTAssertFalse(isolated.descendants(matching: .any)["live.passport"].exists,
                       "Profile must not introduce an intermediate Passport page")
        let accountReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"),
            object: account
        )
        XCTAssertEqual(XCTWaiter.wait(for: [accountReady], timeout: stepTimeout), .completed,
                       "Fixture account action must keep the read-only fixture visible")
        XCTAssertFalse(isolated.descendants(matching: .any)["live.fixture.accountUnavailable"].exists)
        attach(isolated, name: "synthetic-live-review-account-action-blocked")
    }

    @MainActor
    private func verifyRecovery(dark: Bool, largeType: Bool = false) throws {
        executionTimeAllowance = 210
        let theme = largeType ? "large-type" : (dark ? "dark" : "light")
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--preview-tab-saved", "--map-mode-personal", "--uitest-location-denied",
            dark ? "--uitest-force-dark" : "--uitest-force-light", "-save.appLanguage", "en"]
            + (largeType ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        addTeardownBlock { @MainActor in
            if (self.testRun?.failureCount ?? 0) > 0, app.state == .runningForeground {
                self.attach(app, name: "synthetic-live-review-\(theme)-failure")
            }
        }
        launch(app)
        let library = app.descendants(matching: .any)["live.library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: launchTimeout), "Exact fixture launch must reach the real Saved root")
        XCTAssertFalse(app.descendants(matching: .any)["live.fixture.unavailable"].exists)
        for id in ["demo.tab.saved", "demo.tab.map", "demo.tab.trips", "demo.tab.passport", "live.ai.open", "live.library.add"] {
            let control = app.buttons[id]
            XCTAssertTrue(control.exists, "Expected control: \(id)")
            XCTAssertGreaterThanOrEqual(control.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(control.frame.maxX, app.frame.maxX)
        }
        XCTAssertEqual(app.buttons["live.ai.open"].frame.midY,
                       app.buttons["live.library.add"].frame.midY, accuracy: 2)
        XCTAssertFalse(app.buttons["live.library.review.entry"].exists)
        XCTAssertFalse(app.buttons["live.library.review.disclosure"].exists)
        attach(app, name: "gallery-without-review-\(theme)")

        if largeType {
            tap(app.buttons["live.library.add"], in: app)
            let display = app.buttons["live.saved.glass.tools.display"]
            XCTAssertTrue(display.waitForExistence(timeout: stepTimeout))
            XCTAssertTrue(display.isHittable)
            attach(app, name: "large-saved")
            tap(app.buttons["live.saved.glass.tools.filters"], in: app)
            XCTAssertTrue(app.buttons["live.saved.glass.city.all"].waitForExistence(timeout: stepTimeout))
            attach(app, name: "large-saved-filters")
            tap(app.buttons["live.tools.back"], in: app)
            tap(app.buttons["live.saved.dock.tools.expanded"], in: app)
        }
        tap(app.buttons["live.saved.capture"], in: app)
        let input = app.textViews["capture.input"]
        XCTAssertTrue(input.waitForExistence(timeout: stepTimeout))
        typeText("1. Harbor Oven Pizza\nLos Angeles\n2. Fixture Tea House\nLos Angeles", into: input)
        let keyboardDone = app.buttons["capture.keyboardDone"]
        if keyboardDone.exists { tap(keyboardDone, in: app) }
        let submit = app.buttons["capture.analyze"]
        XCTAssertTrue(submit.waitForExistence(timeout: stepTimeout))
        if largeType {
            XCTAssertGreaterThanOrEqual(submit.frame.minY, input.frame.maxY)
        } else {
            XCTAssertLessThan(submit.frame.minY, input.frame.maxY)
            XCTAssertGreaterThan(submit.frame.maxY, input.frame.minY)
        }
        attach(app, name: "saved-draft-\(theme)")
        tap(submit, in: app)
        let card = app.descendants(matching: .any)["capture.place.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: timeout(20)))
        assertSavedAddDock(app)
        XCTAssertFalse(app.buttons["live.library.review.showAll"].exists)
        XCTAssertEqual(app.staticTexts["capture.place.title"].label, "Harbor Oven Pizza")
        XCTAssertEqual(savedRows(app).count, 0, "Showing a place card cannot save it")
        XCTAssertFalse(app.staticTexts["Earlier fixture clue"].exists, "Previous captures never enter these cards")
        attach(app, name: "capture-direct-place-card-\(theme)")
        tap(app.buttons["capture.results.next"], in: app)
        XCTAssertTrue(app.staticTexts["Fixture Tea House"].waitForExistence(timeout: stepTimeout))
        tap(app.buttons["capture.results.previous"], in: app)
        XCTAssertTrue(app.staticTexts["Harbor Oven Pizza"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(app.staticTexts["capture.place.title"].label, "Harbor Oven Pizza")
        tap(app.buttons["capture.place.save"], in: app)
        let search = app.descendants(matching: .any)["live.review.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: stepTimeout))
        let searchInput = app.textFields["map.search.input"]
        XCTAssertTrue(searchInput.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue((searchInput.value as? String)?.contains("Harbor Oven Pizza") == true)
        let result = app.buttons["map.search.candidate.review-map-result-fixture"]
        XCTAssertTrue(result.waitForExistence(timeout: stepTimeout))
        attach(app, name: "synthetic-live-review-\(theme)-canonical-search")
        tap(result, in: app)
        XCTAssertTrue(app.buttons["drawer.unsaved.primaryAction"].waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(app.staticTexts["drawer.unsaved.title"].label, "Harbor Oven Pizza — corrected branch")
        XCTAssertEqual(app.staticTexts["drawer.unsaved.state"].label, "Map search result · Not saved")
        XCTAssertFalse(app.staticTexts["Public discovery · Not saved yet"].exists,
                       "A map-search candidate is not a public social post")
        let saveAction = app.buttons["drawer.unsaved.primaryAction"]
        reveal(saveAction, in: app)
        XCTAssertTrue(saveAction.isHittable, "The unsaved result must retain a reachable Save action without saving")
        attach(app, name: "synthetic-live-review-\(theme)-unsaved-result")
        // Nil auth intentionally prevents a save-success claim. Exercise close/return only.
        let close = app.buttons["drawer.place.close"]
        XCTAssertTrue(close.waitForExistence(timeout: stepTimeout))
        XCTAssertGreaterThanOrEqual(close.frame.width, 44)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        tap(close, in: app)
        XCTAssertTrue(search.waitForExistence(timeout: stepTimeout), "Result close must restore its exact-search surface")
        XCTAssertTrue(searchInput.exists)
        tap(app.buttons["map.search.close"], in: app)
        XCTAssertTrue(library.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.descendants(matching: .any)["live.library.review"].firstMatch.exists)
        XCTAssertEqual(savedRows(app).count, 0, "Closing capture/search/result cannot create a saved place")
        attach(app, name: "capture-returned-gallery-no-save-\(theme)")
    }

    @MainActor
    private func reviewRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", #"^live\.library\.review\.[0-9A-Fa-f-]{36}$"#))
    }

    @MainActor
    private func savedRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", #"^live\.library\.place\.[0-9A-Fa-f-]{36}$"#))
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, upwards: Bool = true) {
        for _ in 0..<4 {
            if element.exists && element.isHittable { return }
            if upwards { app.swipeUp() } else { app.swipeDown() }
        }
    }

    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: stepTimeout))
        reveal(element, in: app)
        XCTAssertTrue(element.isHittable, "Expected a reachable native control: \(element.identifier)")
        element.tap()
    }

    @MainActor
    private func switchFriendSetting(_ toggle: XCUIElement, to value: String) {
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: stepTimeout), .completed)
    }

    @MainActor
    private func openFriendTools(_ app: XCUIApplication, enable: Bool = false) {
        tap(app.buttons["live.map.dock.filter"], in: app)
        tap(app.buttons["friends.map.open"], in: app)
        let toggle = app.switches["friends.overlay"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout))
        if enable {
            XCTAssertEqual(toggle.value as? String, "0")
            switchFriendSetting(toggle, to: "1")
        }
    }

    @MainActor
    func testFriendsMapGroupsFiltersAndReturnsToPersonalMap() {
        // The map accepts simulator taps only in the existing isolated venue fixture.
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-map", "--map-mode-personal", "-save.appLanguage", "zh-Hant"], launchEnvironment: [
            "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_GALLERY_COLLECTION": "1",
            "SAVE_UI_TEST_FRIENDS": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"
        ])
        launch(app)
        let prefix = "12345678-1234-4000-8000-00000000000"
        let first = app.buttons["friends.venue." + prefix + "1"]
        let visited = app.buttons["friends.venue." + prefix + "3"]
        let pin = app.buttons["live.map.pin.post:" + prefix + "1"]
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'live.map.pin.saved:'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: stepTimeout))
        let anchor = saved.frame.midX
        XCTAssertFalse(pin.exists)
        XCTAssertFalse(app.buttons["friends.map.open"].exists)
        attach(app, name: "personal-map")
        openFriendTools(app, enable: true)
        XCTAssertTrue(pin.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["live.map.pin.post:" + prefix + "3"].exists)
        XCTAssertTrue(app.segmentedControls["friends.filter"].buttons["推薦"].isSelected)
        tap(app.buttons["friends.filters.close"], in: app)
        XCTAssertEqual(saved.frame.midX, anchor, accuracy: 3)
        XCTAssertTrue(app.buttons["live.map.pickArea"].exists)
        attach(app, name: "friends-overlay")
        tap(pin, in: app)
        XCTAssertTrue(app.staticTexts["靠窗的位子很安靜。"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.staticTexts["想試手沖。"].exists)
        XCTAssertTrue(app.buttons["live.map.dock.filter"].exists)
        XCTAssertTrue(app.buttons["friends.reminders.open"].exists)
        attach(app, name: "friends-card")
        app.coordinate(withNormalizedOffset: .init(dx: 0.22, dy: 0.32)).tap()
        XCTAssertTrue(app.buttons["friends.detail.close"].waitForNonExistence(timeout: stepTimeout))
        openFriendTools(app)
        switchFriendSetting(app.switches["friends.overlay"].firstMatch, to: "0")
        XCTAssertTrue(pin.waitForNonExistence(timeout: stepTimeout))
        XCTAssertTrue(saved.exists)
        switchFriendSetting(app.switches["friends.overlay"].firstMatch, to: "1")
        tap(app.segmentedControls["friends.filter"].buttons["全部"], in: app)
        tap(app.buttons["friends.list"], in: app)
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(visited.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["friends.venue." + prefix + "2"].exists)
        attach(app, name: "friends-all")
        tap(first, in: app)
        XCTAssertTrue(app.staticTexts["靠窗的位子很安靜。"].waitForExistence(timeout: stepTimeout))
        tap(app.buttons["friends.more"], in: app)
        XCTAssertTrue(app.staticTexts["想試手沖。"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["friends.place.save"].isEnabled)
        attach(app, name: "friends-place")
        tap(app.buttons["friends.detail.close"], in: app)
        openFriendTools(app)
        tap(app.segmentedControls["friends.filter"].buttons["推薦"], in: app)
        tap(app.buttons["friends.list"], in: app)
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(visited.exists)
        tap(app.buttons["friends.showMap"], in: app)
        tap(app.buttons["friends.filters.close"], in: app)
        XCTAssertTrue(pin.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(pin.label.contains("米亞・去過・推薦"))
        XCTAssertFalse(app.buttons["live.map.pin.post:" + prefix + "3"].exists)
        attach(app, name: "friends-map")
        pin.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 1.23)).tap()
        XCTAssertTrue(app.staticTexts["靠窗的位子很安靜。"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.staticTexts["想試手沖。"].exists)
        tap(app.buttons["friends.reminders.open"], in: app)
        let reminder = app.switches["friends.reminders"].firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(reminder.value as? String, "0")
        attach(app, name: "friends-card-reminders")
        tap(app.buttons["friends.settings.close"], in: app)
        tap(app.buttons["friends.detail.close"], in: app)
    }

    @MainActor
    func testFriendAuthorAndVisitFilterAndExplicitNearbyOptIn() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-map", "-save.appLanguage", "zh-Hant"], launchEnvironment: [
            "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_FRIENDS": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"
        ])
        launch(app)
        openFriendTools(app, enable: true)
        let prefix = "live.map.pin.post:12345678-1234-4000-8000-00000000000"
        XCTAssertTrue(app.buttons[prefix + "1"].waitForExistence(timeout: stepTimeout))
        tap(app.segmentedControls["friends.filter"].buttons["去過"], in: app)
        tap(app.buttons["friends.author"], in: app)
        tap(app.buttons["阿凱"], in: app)
        XCTAssertTrue(app.buttons[prefix + "3"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons[prefix + "1"].exists)
        XCTAssertFalse(app.buttons[prefix + "2"].exists)
        attach(app, name: "friends-visited")
        tap(app.buttons[prefix + "3"], in: app)
        XCTAssertTrue(app.staticTexts["樓上有二手書。"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["friends.reminders.open"].exists)
        attach(app, name: "friends-book")
        tap(app.buttons["friends.detail.close"], in: app)
        openFriendTools(app)
        tap(app.buttons["friends.reminders.open"], in: app)
        let toggle = app.switches["friends.reminders"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(toggle.value as? String, "0")
        attach(app, name: "friends-reminders-off")
        switchFriendSetting(toggle, to: "1")
    }

    @MainActor
    func testFriendReminderOpensFreshRecommendationAndCanBeDisabled() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-map", "-save.appLanguage", "zh-Hant"], launchEnvironment: [
            "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_FRIENDS": "1",
            "SAVE_UI_TEST_FRIEND_ALERT": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"
        ])
        launch(app)
        XCTAssertTrue(app.staticTexts["靠窗的位子很安靜。"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.staticTexts["想試手沖。"].exists)
        attach(app, name: "friends-alert")
        tap(app.buttons["friends.detail.close"], in: app)
        openFriendTools(app)
        tap(app.buttons["friends.reminders.open"], in: app)
        let toggle = app.switches["friends.reminders"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(toggle.value as? String, "1")
        attach(app, name: "friends-reminders")
        switchFriendSetting(toggle, to: "0")
    }

    @MainActor
    func testFriendShareRequiresPublishingAndCanBeWithdrawn() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved"], launchEnvironment: [
            "SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_FRIENDS": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"
        ])
        launch(app)
        tap(app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"], in: app)
        let toggle = app.switches["friends.share.recommend"].firstMatch
        for step in 0..<3 {
            tap(app.buttons["live.place.savedMenu"], in: app)
            tap(app.buttons["live.place.savedMenu.friends"], in: app)
            XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout))
            XCTAssertEqual(toggle.value as? String, step == 1 ? "1" : "0")
            if step == 0 {
                // SwiftUI exposes the whole row as a switch. Tap the actual control.
                toggle.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
                XCTAssertEqual(toggle.value as? String, "1")
                attach(app, name: "friends-share")
                tap(app.buttons["friends.share.publish"], in: app)
            } else if step == 1 {
                tap(app.buttons["friends.share.withdraw"], in: app)
            } else {
                XCTAssertFalse(app.buttons["friends.share.withdraw"].exists)
            }
        }
    }

    // MARK: - Saved decisions and visit persistence

    @MainActor
    func testSavedPickOpensMapWithHonestHoursAndActions() {
        let app = launchGallery()
        let pick = app.buttons["live.saved.pick"]
        XCTAssertTrue(pick.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(pick.isHittable)
        attach(app, name: "saved-actions")
        pick.tap()
        let details = app.buttons["live.map.openNearby.openDetail"]
        let hours = app.staticTexts["live.map.openNearby.hours"]
        XCTAssertTrue(hours.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(hours.label, "營業時間待確認")
        let note = app.staticTexts["live.map.openNearby.note"]
        XCTAssertTrue(note.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(note.label.contains("下次帶爸媽來"))
        XCTAssertFalse(note.label.contains("Source URL"))
        attach(app, name: "saved-pick")
        let name = app.staticTexts["live.map.openNearby.name"]
        let original = name.label
        app.buttons["live.map.openNearby.next"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", original), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: stepTimeout), .completed)
        XCTAssertEqual(hours.label, "營業時間待確認")
        guard details.waitForExistence(timeout: stepTimeout) else { return XCTFail("Expected a nearby save") }
        XCTAssertTrue(app.buttons["live.map.openNearby.directions"].isHittable)
        details.tap()
        let visited = app.buttons["live.place.visit.visited"]
        XCTAssertTrue(visited.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(visited.isHittable)
        XCTAssertFalse(app.buttons["live.place.checkin"].exists)
        attach(app, name: "saved-pick-detail")
    }

    @MainActor
    func testUnavailableSharedListsReturnToPersonalSavesAndCapture() {
        let app = launchGallery()
        for id in ["demo.tab.trips", "live.trips.dock.ai", "live.journey.menu.cities",
                   "live.journey.menu.add", "live.team.viewSaved", "live.saved.capture"] {
            let button = app.buttons[id]
            guard button.waitForExistence(timeout: launchTimeout) else { return XCTFail("Missing \(id)") }
            if id == "live.team.viewSaved" { attach(app, name: "shared-unavailable") }
            button.tap()
        }
        for id in ["link", "photo", "list"] {
            let button = app.buttons["capture.mode." + id]
            XCTAssertTrue(button.waitForExistence(timeout: stepTimeout))
            XCTAssertTrue(button.isHittable)
        }
        XCTAssertTrue(app.textViews["capture.input"].exists)
        XCTAssertFalse(app.buttons["capture.fromPhoto"].exists)
        XCTAssertFalse(app.buttons["capture.importGoogleTakeout"].exists)
        attach(app, name: "saved-capture")
    }

    @MainActor
    private func assertSavedAddDock(_ app: XCUIApplication) {
        let expanded = app.buttons["live.saved.dock.add.expanded"]
        XCTAssertTrue(expanded.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(expanded.isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["live.saved.glass.add"].firstMatch.exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
    }

    @MainActor
    func testSavedPlaceCardsStackExpandAndReturnToTheSamePlace() {
        let app = launchGallery()
        let tools = app.buttons["live.library.add"]
        let close = app.buttons["live.saved.dock.tools.expanded"]
        let first = app.buttons["live.saved.cards.00000000-0000-4000-8000-000000000001"]
        let second = app.buttons["live.saved.cards.00000000-0000-4000-8000-000000000002"]
        let layout = app.buttons["live.saved.cards.layout"]
        tap(tools, in: app)
        tap(app.buttons["live.saved.glass.tools.display"], in: app)
        XCTAssertTrue(app.buttons["live.saved.viewMode.cards"].waitForExistence(timeout: stepTimeout))
        attach(app, name: "cards-tools")
        tap(app.buttons["live.saved.viewMode.cards"], in: app)
        if close.exists { tap(close, in: app) }
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(second.isHittable)
        XCTAssertTrue(first.label.contains("福州世祖胡椒餅"))
        XCTAssertTrue(second.label.contains("阜杭豆漿"))
        XCTAssertTrue(first.label.contains("去過"))
        XCTAssertTrue(second.label.contains("想去"))
        XCTAssertGreaterThan(first.frame.height, second.frame.height)
        attach(app, name: "cards-stack")
        tap(second, in: app)
        XCTAssertTrue(layout.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["live.place.close"].exists)
        XCTAssertGreaterThan(second.frame.height, first.frame.height)
        attach(app, name: "cards-focus")
        tap(layout, in: app)
        XCTAssertTrue(second.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(first.frame.height, second.frame.height, accuracy: 4)
        attach(app, name: "cards-spread")
        tap(second, in: app)
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.staticTexts["阜杭豆漿"].firstMatch.waitForExistence(timeout: stepTimeout))
        attach(app, name: "cards-detail")
        tap(app.buttons["live.place.close"], in: app)
        tap(layout, in: app)
        XCTAssertTrue(second.waitForExistence(timeout: stepTimeout))
        XCTAssertGreaterThan(second.frame.height, first.frame.height)
        XCTAssertTrue(second.isHittable)
        attach(app, name: "cards-return")
        tap(tools, in: app)
        tap(app.buttons["live.saved.glass.tools.display"], in: app)
        tap(app.buttons["live.saved.viewMode.gallery"], in: app)
        if close.exists { tap(close, in: app) }
        XCTAssertTrue(app.buttons["live.library.place.00000000-0000-4000-8000-000000000002"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(layout.exists)
        attach(app, name: "cards-gallery")
    }

    @MainActor
    func testSavedCardsExposeOpenPlacesAtAccessibilitySizes() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--map-mode-personal", "--uitest-force-light", "--preview-tab-saved", "-save.appLanguage", "zh-Hant",
            "-savvy.saved.viewMode", "cards", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_LANGUAGE": "zh-Hant", "SAVE_UI_TEST_GALLERY_COLLECTION": "1"])
        launch(app)
        let first = app.buttons["live.saved.cards.00000000-0000-4000-8000-000000000001"]
        let second = app.buttons["live.saved.cards.00000000-0000-4000-8000-000000000002"]
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["live.saved.cards.layout"].exists)
        XCTAssertEqual(first.value as? String, "查看地點")
        attach(app, name: "cards-large")
        tap(second, in: app)
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: stepTimeout))
    }

    @MainActor
    func testSavedAddSwitchesSourcesInPlaceAndKeepsToolsSeparate() {
        let app = launchGallery()
        tap(app.buttons["live.saved.capture"], in: app)
        let input = app.textViews["capture.input"]
        XCTAssertTrue(input.waitForExistence(timeout: stepTimeout))
        assertSavedAddDock(app)
        typeText("Taipei", into: input)
        if app.buttons["capture.keyboardDone"].exists { tap(app.buttons["capture.keyboardDone"], in: app) }
        XCTAssertTrue(app.buttons["capture.analyze"].isEnabled)
        tap(app.buttons["capture.mode.photo"], in: app)
        XCTAssertTrue(app.buttons["capture.fromPhoto"].waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(input.exists)
        attach(app, name: "saved-photo")
        tap(app.buttons["capture.mode.list"], in: app)
        XCTAssertTrue(app.buttons["capture.importGoogleTakeout"].waitForExistence(timeout: stepTimeout))
        XCTAssertNotEqual(input.value as? String, "Taipei")
        assertSavedAddDock(app)
        attach(app, name: "saved-list")
        tap(app.buttons["capture.mode.link"], in: app)
        XCTAssertEqual(input.value as? String, "Taipei")
        tap(app.buttons["live.saved.dock.add.expanded"], in: app)
        XCTAssertTrue(input.waitForNonExistence(timeout: stepTimeout))
        tap(app.buttons["live.saved.capture"], in: app)
        XCTAssertTrue(input.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(input.value as? String, "Taipei")
        tap(app.buttons["capture.close"], in: app)
        XCTAssertTrue(input.waitForNonExistence(timeout: stepTimeout))
        tap(app.buttons["live.library.add"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["live.saved.glass.tools"].firstMatch.waitForExistence(timeout: stepTimeout))
        XCTAssertFalse(app.buttons["live.saved.glass.capture.manual"].exists)
        XCTAssertFalse(app.buttons["capture.mode.photo"].exists)
        attach(app, name: "saved-tools")
    }

    @MainActor
    private func launchGallery() -> XCUIApplication {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--map-mode-personal", "--uitest-force-light", "--preview-tab-saved", "-save.appLanguage", "zh-Hant"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_GALLERY_NOTE": "司機推薦，下次帶爸媽來\nSource URL: https://example.com",
                                "SAVE_UI_TEST_LANGUAGE": "zh-Hant", "SAVE_UI_TEST_GALLERY_COLLECTION": "1"])
        launch(app)
        return app
    }

    @MainActor
    func testPlaceVisitControlsLightGalleryAndPersist() { verifyPlaceVisitControls() }

    @MainActor
    func testPlaceVisitControlsAtAccessibilitySize() { verifyPlaceVisitControls(largeType: true) }

    @MainActor
    private func verifyPlaceVisitControls(largeType: Bool = false) {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved", "-save.appLanguage", "zh-Hant"]
            + (largeType ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_UNVISITED_GALLERY": "1", "SAVE_UI_TEST_BUSINESS_COVER": "1",
                                "SAVE_UI_TEST_LANGUAGE": "zh-Hant"])
        launch(app)
        let frame = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(frame.value as? String, "想去")
        frame.tap()
        let visited = app.buttons["live.place.visit.visited"]
        XCTAssertTrue(visited.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(visited.isHittable, "Visit action is reachable in the first detail sheet without opening another editor")
        XCTAssertLessThanOrEqual(visited.frame.maxY, app.frame.maxY - 8, "The complete visit control stays on screen")
        attach(app, name: largeType ? "place-visit-controls-large" : "place-visit-controls")
        visited.tap()
        let savedVisit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true AND enabled == true"), object: visited)
        XCTAssertEqual(XCTWaiter.wait(for: [savedVisit], timeout: stepTimeout), .completed)
        app.buttons["live.place.close"].tap()
        XCTAssertTrue(frame.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(frame.value as? String, "去過")
        attach(app, name: largeType ? "gallery-marked-visited-large" : "gallery-marked-visited")
        terminate(app)
        launch(app)
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(frame.value as? String, "去過", "Visit writes persist across a real app relaunch")
        frame.tap()
        let wanted = app.buttons["live.place.visit.wantToGo"]
        XCTAssertTrue(wanted.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(wanted.isHittable)
        wanted.tap()
        let savedWant = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true AND enabled == true"), object: wanted)
        XCTAssertEqual(XCTWaiter.wait(for: [savedWant], timeout: stepTimeout), .completed)
        app.buttons["live.place.close"].tap()
        XCTAssertTrue(frame.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(frame.value as? String, "想去")
        terminate(app)
        launch(app)
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(frame.value as? String, "想去", "Returning to Want to go persists too")
    }
}
#endif

#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW && targetEnvironment(simulator)
import XCTest

final class LiveCreatorOriginalsUITests: SAVEUITestCase {
    @MainActor
    func testLiveNativeSourceDisclosureAndOriginalDestinations() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SAVE_LIVE_APPLE_PLACE_PROBE"] == "1", "Explicit public native lookup")
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline", "--uitest-native-creator-sources"],
                          launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_LIVE_APPLE_PLACE_PROBE": "1"])
        launch(app)
        let toggle = app.buttons["live.place.otherMentions"]
        XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout))
        let urls = ["https://www.threads.com/@zeke_6973/post/Dd_T2fQAXTU",
                    "https://www.threads.com/@zeke_6973/post/DfEObM2ID6l",
                    "https://www.threads.com/@zeke_6973/post/DfEPZk4IGxq"]
        func link(_ url: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "live.place.original." + url).firstMatch
        }
        func reveal(_ element: XCUIElement, upward: Bool = true) {
            for _ in 0..<6 {
                if element.exists && element.isHittable { return }
                if upward { app.swipeUp() } else { app.swipeDown() }
            }
            XCTAssertTrue(element.isHittable)
        }
        XCTAssertTrue(link(urls[0]).exists)
        XCTAssertFalse(link(urls[1]).exists)
        XCTAssertFalse(link(urls[2]).exists)
        reveal(toggle)
        attach(app, name: "live-jingmei-one-source-collapsed")
        toggle.tap()
        XCTAssertTrue(link(urls[1]).waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(link(urls[2]).exists)
        reveal(link(urls[2]))
        attach(app, name: "live-jingmei-other-mentions-expanded")
        for (index, url) in urls.enumerated() {
            reveal(link(url), upward: index > 0)
            link(url).tap()
            XCTAssertEqual(app.staticTexts["probe.openedURL"].label, url,
                           "Each actual Link must hand off its own original URL")
        }
        reveal(toggle, upward: false)
        toggle.tap()
        XCTAssertTrue(link(urls[1]).waitForNonExistence(timeout: stepTimeout))
        XCTAssertFalse(link(urls[2]).exists)
        XCTAssertTrue(link(urls[0]).exists)
    }
}
#endif

#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW && targetEnvironment(simulator)
final class LiveMapSearchUXUITests: SAVEUITestCase {
    @MainActor
    func testSearchSheetResultsReturnAndHistory() throws {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline", "--uitest-map-search"],
                          launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString])
        launch(app)
        let map = app.buttons["demo.tab.map"]
        XCTAssertTrue(map.waitForExistence(timeout: stepTimeout)); map.tap()
        let open = app.buttons["live.search"]
        XCTAssertTrue(open.waitForExistence(timeout: stepTimeout)); open.tap()
        let food = app.buttons["live.map.search.nearby.food"]
        XCTAssertTrue(food.waitForExistence(timeout: stepTimeout))
        XCTAssertTrue(app.buttons["live.map.search.nearby.coffee"].exists)
        XCTAssertFalse(app.buttons["live.map.search.clearRecent"].exists)
        let close = app.buttons["live.map.search.close"]
        XCTAssertGreaterThan(close.frame.minY, app.frame.height * 0.35, "Search begins as a half sheet")
        attach(app, name: "map-search-half-sheet-initial")
        food.tap()
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.map.search.result.")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: stepTimeout)); result.tap()
        let detailClose = app.buttons["live.place.close"]
        XCTAssertTrue(detailClose.waitForExistence(timeout: stepTimeout), "Pick must open the native place detail")
        XCTAssertTrue(app.staticTexts["Search Fixture Café"].exists)
        detailClose.tap()
        XCTAssertTrue(open.waitForExistence(timeout: stepTimeout)); open.tap()
        XCTAssertTrue(result.waitForExistence(timeout: stepTimeout))
        let search = app.searchFields.firstMatch
        XCTAssertEqual(search.value as? String, "Food")
        attach(app, name: "map-search-preserved-results")
        search.tap()
        search.buttons.firstMatch.tap()
        let recent = app.buttons["live.map.search.recent.Food"]
        XCTAssertTrue(recent.waitForExistence(timeout: stepTimeout))
        app.swipeUp()
        attach(app, name: "map-search-recent-and-categories")
        let clear = app.buttons["live.map.search.clearRecent"]
        XCTAssertTrue(clear.isHittable); clear.tap()
        XCTAssertFalse(recent.exists)
        XCTAssertTrue(food.exists)
        search.tap(); search.typeText("Coffee")
        XCTAssertTrue(result.waitForExistence(timeout: stepTimeout), "Typing should produce results without submit")
        close.tap()
    }
}
#endif

#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW && targetEnvironment(simulator)
import XCTest

final class LiveSavedGalleryCordUITests: SAVEUITestCase {
    @MainActor
    func testRealBranchOriginalLinksAndSocialPhotoInSavedAndDetail() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved", "--uitest-force-light"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_PUBLIC_PREVIEW": "1"])
        launch(app)
        let frame = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(frame.label.contains("鼎泰豐"))
        frame.tap()
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: stepTimeout))
        let picture = app.images.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.post.preview.")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 50), "A real post image must decode; a category icon is not proof")
        attach(app, name: "real-101-post-photo-detail")
        // The Apple-style half sheet opens on the photo. Expand/scroll it to
        // the original actions, just as a user would, before checking taps.
        app.swipeUp()
        for id in ["instagram:DL1XY90vtPU", "threads:DYcJeWgAVc7"] {
            let link = app.descendants(matching: .any).matching(identifier: "live.reviewed.original." + id).firstMatch
            for _ in 0..<3 {
                if link.exists && link.isHittable { break }
                app.swipeUp()
            }
            if !link.exists || !link.isHittable {
                print("ORIGINAL_LINK_HIERARCHY\n" + app.debugDescription)
                attach(app, name: "original-link-diagnostic")
            }
            XCTAssertTrue(link.exists && link.isHittable, "Each platform original action must be visible and tappable")
        }
        attach(app, name: "real-101-originals-and-post-photo")
        app.buttons["live.place.close"].tap()
        XCTAssertTrue(frame.waitForExistence(timeout: stepTimeout))
        attach(app, name: "real-101-post-photo-saved")
    }

    @MainActor
    func testSavedAndDetailShowSameBundledBusinessPhoto() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved", "--uitest-force-light"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_BUSINESS_COVER": "1", "SAVE_UI_TEST_SOURCE_COVER": "1"])
        launch(app)
        let frame = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertTrue(frame.label.contains("福州世祖胡椒餅"))
        XCTAssertFalse(frame.label.contains("Saved source image") || frame.label.contains("收藏來源圖片"))
        attach(app, name: "saved-business-photo")
        frame.tap()
        XCTAssertTrue(app.buttons["live.place.close"].waitForExistence(timeout: stepTimeout))
        let actualPhoto = app.images["饒河街福州世祖胡椒餅創始攤的招牌與製作胡椒餅的店員"]
        XCTAssertTrue(actualPhoto.waitForExistence(timeout: stepTimeout), "Decoded branch image, not a category placeholder")
        XCTAssertFalse(app.staticTexts["live.place.sourcePhotoLabel"].exists)
        attach(app, name: "detail-business-photo")
    }

    @MainActor
    func testVisitedGalleryStartsLitWithoutUpperRightControls() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_SOURCE_COVER": "1"])
        launch(app)
        let first = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(first.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(first.value as? String, "Illuminated", "Visited places start lit")
        for id in ["gallery.bulb", "live.library.filter", "live.library.review.disclosure"] {
            XCTAssertFalse(app.buttons[id].exists, "The upper-right controls are removed")
        }
        XCTAssertFalse(app.segmentedControls["live.library.status"].exists)
        XCTAssertTrue(first.label.contains("Marked visited") || first.label.contains("標記去過"))
        attach(app, name: "gallery-visited-clean-header")
        XCTAssertTrue(first.label.contains("收藏來源圖片") || first.label.contains("Saved source image"),
                      "The frame exposes source-image provenance to VoiceOver")
        first.tap()
        let close = app.buttons["live.place.close"]
        XCTAssertTrue(close.waitForExistence(timeout: stepTimeout), "A single tap opens details")
        close.tap()
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(first.value as? String, "Illuminated", "Visited illumination survives opening detail")
        attach(app, name: "gallery-tap-light-after-detail")

    }

    @MainActor
    func testMuseumCollectionUsesExpandableCategories() { verifyMuseumCollection() }

    @MainActor
    func testMuseumCollectionAtAccessibilitySize() { verifyMuseumCollection(largeType: true) }

    @MainActor
    private func verifyMuseumCollection(largeType: Bool = false) {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--preview-tab-saved", "-save.appLanguage", "zh-Hant"]
            + (largeType ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString,
                                "SAVE_UI_TEST_GALLERY_COLLECTION": "1", "SAVE_UI_TEST_LANGUAGE": "zh-Hant"])
        launch(app)
        let first = app.buttons["live.library.place.00000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(first.waitForExistence(timeout: launchTimeout))
        XCTAssertFalse(app.segmentedControls["live.library.status"].exists)
        XCTAssertFalse(app.buttons["live.library.review.entry"].exists)
        XCTAssertFalse(app.staticTexts["Your gallery"].exists)
        XCTAssertFalse(app.staticTexts["我的收藏館"].exists)
        XCTAssertTrue(first.isHittable, "Photos begin immediately without a gallery header")
        let firstWidth = first.frame.width
        let accountTop = app.buttons["demo.tab.passport"].frame.minY
        attach(app, name: largeType ? "museum-large-type" : "museum-all-collection")
        app.buttons["demo.tab.saved"].tap()
        let all = app.buttons["live.library.category.all"]
        XCTAssertTrue(all.waitForExistence(timeout: stepTimeout))
        attach(app, name: largeType ? "museum-categories-large" : "museum-categories-expanded")
        let shopping = app.buttons["live.library.category.shopping"]
        let categoryScroll = app.descendants(matching: .any)["live.library.categories"].firstMatch.scrollViews.firstMatch
        for _ in 0..<4 where !shopping.isHittable { categoryScroll.swipeUp() }
        XCTAssertTrue(shopping.isHittable, "Last category remains reachable at large type")
        shopping.tap()
        XCTAssertFalse(first.exists)
        app.buttons["demo.tab.saved"].tap()
        let dismiss = app.descendants(matching: .any)["live.library.categories.dismiss"].firstMatch
        dismiss.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.1)).tap()
        XCTAssertFalse(all.exists, "Tap outside collapses the card")
        app.buttons["demo.tab.saved"].tap()
        app.buttons["live.library.category.cafe"].tap()
        XCTAssertFalse(first.exists, "Category selection filters the collection")
        XCTAssertFalse(all.exists, "Choosing a category collapses the card")
        XCTAssertTrue(app.staticTexts["沒有符合的收藏"].exists)
        app.buttons["demo.tab.saved"].tap()
        app.buttons["live.library.category.food"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
        if largeType && !first.isHittable { app.swipeUp() }
        XCTAssertEqual(first.frame.width, firstWidth, accuracy: 2, "Filtering preserves frame geometry")
        XCTAssertEqual(first.value as? String, "Illuminated")
        attach(app, name: "museum-food-category")
        if !largeType {
            app.buttons["live.library.search"].tap()
            let search = app.textFields["live.library.search"]
            XCTAssertTrue(search.waitForExistence(timeout: stepTimeout))
            search.typeText("福州")
            XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
            XCTAssertFalse(app.buttons["live.library.place.00000000-0000-4000-8000-000000000002"].exists)
            XCTAssertEqual(first.frame.width, firstWidth, accuracy: 2, "One search result keeps the same frame width")
            let closeSearch = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Close search", "關閉搜尋")).firstMatch
            XCTAssertTrue(closeSearch.isHittable, "Keyboard must not cover search controls")
            XCTAssertEqual(app.buttons["demo.tab.passport"].frame.minY, accountTop, accuracy: 2,
                           "Keyboard must not shift the gallery header into the status bar")
            XCTAssertLessThanOrEqual(app.descendants(matching: .any)["gallery.torch"].firstMatch.frame.maxY,
                                     search.frame.minY, "The gallery guide stays above the search dock")
            attach(app, name: "museum-category-search-keyboard")
            closeSearch.tap()
        }
        XCTAssertTrue(app.buttons["demo.tab.saved"].waitForExistence(timeout: stepTimeout))
        app.buttons["demo.tab.saved"].tap()
        app.buttons["live.library.category.all"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout))
    }

    @MainActor
    func testGalleryTorchExploresWithoutOpeningDetail() {
        let app = makeApp(launchArguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-reviewed-venue-posts", "--preview-tab-saved"],
            launchEnvironment: ["SAVE_UI_TEST_STORAGE_ID": UUID().uuidString, "SAVE_UI_TEST_UNVISITED_GALLERY": "1",
                                "SAVE_UI_TEST_BUSINESS_COVER": "1"])
        launch(app)
        let torch = app.descendants(matching: .any)["gallery.torch"].firstMatch
        let frame = app.buttons["live.library.place.C77AF9C1-064A-45D0-833D-E0C809C1F013"]
        XCTAssertTrue(torch.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(frame.value as? String, "Dim")
        torch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.1,
            thenDragTo: frame.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.48)),
            withVelocity: .slow, thenHoldForDuration: 3)
        XCTAssertEqual(frame.value as? String, "Dim", "Releasing the flashlight never turns on the visit lamp")
        XCTAssertTrue(frame.label.contains("Not visited") || frame.label.contains("尚未造訪"))
        attach(app, name: "gallery-full-page-unvisited")
        XCTAssertFalse(frame.label.contains("Marked visited") || frame.label.contains("標記去過"))
        XCTAssertFalse(app.buttons["live.place.close"].exists)
        frame.tap()
        let close = app.buttons["live.place.close"]
        XCTAssertTrue(close.waitForExistence(timeout: stepTimeout))
        close.tap()
        XCTAssertTrue(frame.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(frame.value as? String, "Dim", "Returning from details preserves the unvisited state")
        XCTAssertFalse(app.buttons["gallery.bulb"].exists)
        XCTAssertTrue(frame.label.contains("Not visited") || frame.label.contains("尚未造訪"))
        app.buttons["live.library.search"].tap()
        let search = app.textFields["live.library.search"]
        XCTAssertTrue(search.waitForExistence(timeout: stepTimeout))
        search.typeText("no matching saved place")
        XCTAssertFalse(frame.exists, "The empty search tears down the gallery")
        let closeSearch = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Close search", "關閉搜尋")).firstMatch
        closeSearch.tap()
        XCTAssertTrue(frame.waitForExistence(timeout: stepTimeout))
        XCTAssertEqual(frame.value as? String, "Dim", "Filtering never changes the visit lamp")
        terminate(app)
        launch(app)
        XCTAssertTrue(frame.waitForExistence(timeout: launchTimeout))
        XCTAssertEqual(frame.value as? String, "Dim", "Exploration is presentation state, not persisted visit data")
        XCTAssertTrue(frame.label.contains("Not visited") || frame.label.contains("尚未造訪"))
    }

}
#endif
