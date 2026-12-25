import Foundation
import XCTest
@testable import SAVE

@MainActor
final class SavvyOnboardingTests: XCTestCase {
    // MARK: - Step Transitions

    func testStepOrderingAndNavigationLinks() {
        let steps: [OnboardingStep] = [.clue, .demo, .sources]
        XCTAssertEqual(OnboardingStep.allCases, steps)
        for (i, step) in steps.enumerated() {
            XCTAssertEqual(step.stepNumber, i + 1)
            XCTAssertEqual(step.stepCounterText, "0\(i + 1) / 03")
            XCTAssertEqual(step.previous, i == 0 ? nil : steps[i - 1])
            XCTAssertEqual(step.next, i == steps.count - 1 ? nil : steps[i + 1])
        }
    }

    func testPrimaryActionOutcomesForFirstRunAndReplay() {
        for replay in [false, true] {
            for step in OnboardingStep.allCases {
                let expected = step.next.map(OnboardingView.PrimaryActionOutcome.advance)
                XCTAssertEqual(OnboardingView.primaryActionOutcome(for: step, isReplay: replay),
                               expected ?? (replay ? .completeReplay : .completeFirstRun))
            }
        }
    }

    func testBilingualStepCopyAndReplayPrimaryTitles() {
        XCTAssertEqual(OnboardingStep.clue.primaryTitle(language: .english), "Organize my saves")
        XCTAssertEqual(OnboardingStep.clue.primaryTitle(language: .traditionalChinese), "開始整理我的收藏")

        XCTAssertEqual(OnboardingStep.demo.primaryTitle(language: .english), "Continue")
        XCTAssertEqual(OnboardingStep.demo.primaryTitle(language: .traditionalChinese), "繼續")

        XCTAssertEqual(OnboardingStep.sources.primaryTitle(language: .english), "Sign in to start my map")
        XCTAssertEqual(OnboardingStep.sources.primaryTitle(language: .traditionalChinese), "登入並建立我的地圖")

        XCTAssertEqual(
            OnboardingStep.sources.primaryTitle(language: .english, isReplay: true),
            "Back to Passport"
        )
        XCTAssertEqual(
            OnboardingStep.sources.primaryTitle(language: .traditionalChinese, isReplay: true),
            "返回護照"
        )

        for step in OnboardingStep.allCases {
            let enTitle = step.title(language: .english)
            let enSubtitle = step.subtitle(language: .english)
            let enPrimary = step.primaryTitle(language: .english)
            for language in AppLanguage.allCases {
                XCTAssertFalse(step.title(language: language).isEmpty)
                XCTAssertFalse(step.subtitle(language: language).isEmpty)
                XCTAssertFalse(step.primaryTitle(language: language).isEmpty)
                if language != .english {
                    XCTAssertNotEqual(step.title(language: language), enTitle, "Step \(step) title not localized for \(language)")
                    XCTAssertNotEqual(step.subtitle(language: language), enSubtitle, "Step \(step) subtitle not localized for \(language)")
                    XCTAssertNotEqual(step.primaryTitle(language: language), enPrimary, "Step \(step) primaryTitle not localized for \(language)")
                }
            }
        }
    }

    // MARK: - Pro Preview Visibility Rules

    func testProPreviewOnlyAppearsOnStep3FirstRunWhenEnabledWithHandler() {
        XCTAssertTrue(
            OnboardingView.shouldShowProPreview(
                step: .sources,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: true
            )
        )

        // Hidden on earlier steps
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .clue,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: true
            )
        )
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .demo,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: true
            )
        )

        // Hidden when feature option is off
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .sources,
                showsProPreviewOption: false,
                isReplay: false,
                hasPaywallHandler: true
            )
        )

        // Hidden during replay
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .sources,
                showsProPreviewOption: true,
                isReplay: true,
                hasPaywallHandler: true
            )
        )

        // Hidden when paywall handler is nil
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .sources,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: false
            )
        )
    }

    // MARK: - Initializer Compatibility & Current Brand Guardrails

    func testCompletionNeedsNoCluePayload() {
        _ = OnboardingView {}
        _ = OnboardingView(isReplay: true) {}
        _ = OnboardingView(
            isReplay: false,
            showsProPreviewOption: true,
            onRequestPaywall: {},
            onComplete: {}
        )
    }

    func testOnboardingUsesBuild253MonochromeInkAndLivingCompanionAvatar() throws {
        let source = try onboardingSource()
        let wallSource = try onboardingWallSource()

        // Build 253 crisp Monochrome Ink + Living Companion Avatar + interactive 3D wall + v4 personalization
        XCTAssertTrue(source.contains("OnboardingV9Palette"))
        XCTAssertTrue(source.contains("OnboardingPostDemo"))
        XCTAssertTrue(source.contains("SavvyMiniCompanionEyes"))
        XCTAssertTrue(source.contains("onboarding.companionAvatar"))
        XCTAssertTrue(source.contains("design: .rounded"))
        XCTAssertTrue(source.contains("glassEffect"))
        XCTAssertTrue(source.contains("SavvyWordmark"))
        XCTAssertTrue(wallSource.contains("SavvyBrandMark"))
        XCTAssertTrue(wallSource.contains("BundledVenuePhotos"))
        XCTAssertTrue(wallSource.contains("onboarding.example."))
        XCTAssertTrue(source.contains("source.instruction(language: language)"))
        XCTAssertTrue(source.contains("onboarding.source."))
        for obsolete in ["onboarding.backlog.", "onboarding.starterCount", "SavvyOnboardingStarterStore.save",
                         "60+", "100+", "正在核對無業配", "onboarding.reject", "onboarding.wordSwap"] {
            XCTAssertFalse(source.contains(obsolete) || wallSource.contains(obsolete), obsolete)
        }

        // Pure Build 253 Monochrome Ink tokens + native SwiftUI animation + Reduce Motion
        XCTAssertTrue(wallSource.contains("FFFFFF"))
        XCTAssertTrue(wallSource.contains("111111"))
        XCTAssertTrue(wallSource.contains("F4F4F5"))
        XCTAssertTrue(wallSource.contains("6E6E73"))
        XCTAssertTrue(wallSource.contains(".task(id: reduceMotion)"))
        XCTAssertTrue(wallSource.contains("accessibilityReduceMotion"))
        XCTAssertFalse(wallSource.contains("V9ScallopedStampShape"))
        XCTAssertFalse(wallSource.contains("SceneKit"))

        // Step 3 single-action subtraction: no cluttered inline Pro preview row or Replay button
        XCTAssertFalse(source.contains("onboarding.viewPro"))
        XCTAssertFalse(source.contains("onboarding.restart"))

        // Adaptive Light + Dark: never force light mode; zero legacy SaveBrandUI / obsidian box / beige paper / vermilion / Ink Notebook / Atlas / Doodle tokens
        let forbiddenStyles = [
            ".preferredColorScheme(.light)",
            "SaveBrandUI",
            "0A0A09",
            "FAF9F4",
            "B8481F",
            "D45529",
            "OnboardingNightCafe",
            "SaveInkPalette",
            "SaveInkType",
            "SaveInkRough",
            "SaveInkStampMark",
            "SaveInkLanguageSheet",
            "SaveAtlasPalette",
            "SaveAtlasType",
            "SaveDoodle",
            "galleryNightFill",
            "dash: [6, 5]",
        ]
        for token in forbiddenStyles {
            XCTAssertFalse(source.contains(token), "OnboardingView must not use retired token \(token)")
            XCTAssertFalse(wallSource.contains(token), "OnboardingInkCollectionWall must not use retired token \(token)")
        }

        // Commercial & product guardrails: no hardcoded prices, no AI quota/assist, no trip planning, no retired taxi-card copy
        let forbiddenCopy = [
            "$6.99", "$39.99", "AI quota", "AI assist", "次數", "trip planning", "Trip planning",
            "Taxi", "taxi", "計程車", "打车", "司機", "司机", "タクシー", "택시",
        ]
        for token in forbiddenCopy {
            XCTAssertFalse(source.contains(token), "OnboardingView must not contain \(token)")
            XCTAssertFalse(wallSource.contains(token), "OnboardingInkCollectionWall must not contain \(token)")
        }
    }

    func testDemoUsesOnlyBundledPhotosWithoutLocalRecommendations() throws {
        let photos = OnboardingPostDemo.photos
        XCTAssertEqual(photos.count, 3)
        for source in photos {
            let root = repoRoot().appendingPathComponent("SAV-E/Resources")
            let file: URL
            switch source {
            case .bundledVenuePhoto(let name):
                file = root.appendingPathComponent("BundledVenuePhotos/\(name)")
            case .assetCatalog(let name):
                file = root.appendingPathComponent("Assets.xcassets/\(name).imageset/Contents.json")
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), file.path)
        }
        let walkthrough = try onboardingSource() + onboardingWallSource()
        for forbidden in ["OnboardingCollectionWallState", "onboarding.wall.", "CLLocationManager",
                          "requestWhenInUseAuthorization", "StarterBundleCityLocator", "Dongmen", "東門", "Taipei",
                          "台北", "Shanghai", "上海", "4 min walk", "Yongkang", "永康", "步行約", "savvy_place_id"] {
            XCTAssertFalse(walkthrough.contains(forbidden), forbidden)
        }
        XCTAssertTrue(walkthrough.contains("reduceMotion ? .pin : stage"))
        XCTAssertTrue(walkthrough.contains("guard !reduceMotion else { return }"))
        XCTAssertTrue(walkthrough.contains("if !isReplay { onSelectSource(sources.first) }"))
    }

    func testStarterStorePersistsDeduplicatesAndClears() throws {
        let suiteName = "SavvyOnboardingStarterStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(SavvyOnboardingStarterStore.load(userDefaults: defaults), [])

        SavvyOnboardingStarterStore.save(
            spotIDs: ["starter.hidden-moon-cafe", "starter.raohe-pepper-bun", "starter.hidden-moon-cafe"],
            userDefaults: defaults
        )
        XCTAssertEqual(
            SavvyOnboardingStarterStore.load(userDefaults: defaults),
            ["starter.hidden-moon-cafe", "starter.raohe-pepper-bun"]
        )

        SavvyOnboardingStarterStore.save(spotIDs: [], userDefaults: defaults)
        XCTAssertEqual(SavvyOnboardingStarterStore.load(userDefaults: defaults), [])

        SavvyOnboardingStarterStore.save(spotIDs: ["starter.fubon-art-museum"], userDefaults: defaults)
        SavvyOnboardingStarterStore.clear(userDefaults: defaults)
        XCTAssertEqual(SavvyOnboardingStarterStore.load(userDefaults: defaults), [])
    }

    func testQAStepLaunchArgumentResolution() {
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: []), .clue)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=1"]), .clue)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=2"]), .demo)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=3"]), .sources)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=4"]), .clue)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=invalid"]), .clue)
    }

    func testSourceGuidesAreLocalizedAndScreenshotDoesNotSuggestSharingALink() {
        XCTAssertEqual(OnboardingSocialSource.allCases, [.instagram, .threads, .xiaohongshu, .maps, .screenshots])
        for language in AppLanguage.allCases {
            for source in OnboardingSocialSource.allCases {
                let guide = source.instruction(language: language)
                XCTAssertFalse(guide.isEmpty)
                if source == .screenshots {
                    XCTAssertFalse(guide.contains("→"))
                } else {
                    XCTAssertTrue(guide.contains(source.chipLabel(language: language)))
                    XCTAssertTrue(guide.hasSuffix("Savvy"))
                }
            }
        }
    }

    func testPostOnboardingPaywallPresentsOnceOnFirstRunAndSkipsReplay() {
        XCTAssertTrue(
            OnboardingView.shouldPresentPostOnboardingPaywall(
                isReplay: false,
                hasSeenOnboardingPaywall: false
            )
        )
        XCTAssertFalse(
            OnboardingView.shouldPresentPostOnboardingPaywall(
                isReplay: true,
                hasSeenOnboardingPaywall: false
            ),
            "Tutorial replay must skip post-onboarding paywall"
        )
        XCTAssertFalse(
            OnboardingView.shouldPresentPostOnboardingPaywall(
                isReplay: false,
                hasSeenOnboardingPaywall: true
            ),
            "Post-onboarding paywall must never loop or re-show after dismissal"
        )
        XCTAssertFalse(
            OnboardingView.shouldPresentPostOnboardingPaywall(
                isReplay: false,
                hasSeenOnboardingPaywall: false,
                hasExternalPaywallHandoff: true
            )
        )

        // Cold post-auth state (0 saved places) MUST NEVER trigger the onboarding paywall.
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: false,
                isReplay: false,
                isAuthenticated: true,
                savedPlaceCount: 0,
                previousSavedPlaceCount: 0,
                isPro: false
            ),
            "Onboarding paywall must not ambush users cold at 0 saved places right after sign-in"
        )
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: false,
                isReplay: false,
                isAuthenticated: true,
                savedPlaceCount: -1,
                previousSavedPlaceCount: 0,
                isPro: false
            ),
            "Negative saved-place counts must never trigger the onboarding paywall"
        )

        // Peak aha! moment: newly onboarded, authenticated, free user saves their first place (0 -> >= 1).
        for firstSaveBatchCount in [1, 2, 5, 15] {
            XCTAssertTrue(
                SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                    hasSeenOnboardingPaywall: false,
                    isReplay: false,
                    isAuthenticated: true,
                    savedPlaceCount: firstSaveBatchCount,
                    previousSavedPlaceCount: 0,
                    isPro: false
                ),
                "Expected post-onboarding paywall eligible on first real save (0 -> \(firstSaveBatchCount))"
            )
        }

        // Returning accounts that already had >= 1 saved place must never be ambushed.
        for (previousCount, nextCount) in [(1, 2), (3, 4), (8, 9), (15, 16)] {
            XCTAssertFalse(
                SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                    hasSeenOnboardingPaywall: false,
                    isReplay: false,
                    isAuthenticated: true,
                    savedPlaceCount: nextCount,
                    previousSavedPlaceCount: previousCount,
                    isPro: false
                ),
                "Returning account (\(previousCount) -> \(nextCount)) must not receive the first-save onboarding paywall"
            )
        }

        // Already-Pro, unauthenticated, already-seen, and replay states must never trigger.
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: false,
                isReplay: false,
                isAuthenticated: true,
                savedPlaceCount: 1,
                previousSavedPlaceCount: 0,
                isPro: true
            ),
            "Already-Pro accounts must skip the onboarding Pro offer"
        )
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: false,
                isReplay: false,
                isAuthenticated: false,
                savedPlaceCount: 1,
                previousSavedPlaceCount: 0,
                isPro: false
            ),
            "Onboarding paywall must wait until authentication so StoreKit purchase/restore has a session owner"
        )
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: true,
                isReplay: false,
                isAuthenticated: true,
                savedPlaceCount: 1,
                previousSavedPlaceCount: 0,
                isPro: false
            )
        )
        XCTAssertFalse(
            SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                hasSeenOnboardingPaywall: false,
                isReplay: true,
                isAuthenticated: true,
                savedPlaceCount: 1,
                previousSavedPlaceCount: 0,
                isPro: false
            )
        )
    }

    func testPostOnboardingPaywallExhaustiveTruthTableInvariant() {
        for hasSeen in [false, true] {
            for isReplay in [false, true] {
                for isAuthenticated in [false, true] {
                    for isPro in [false, true] {
                        for previousCount in [-1, 0, 1, 5] {
                            for savedCount in [-1, 0, 1, 2, 15] {
                                let actual = SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
                                    hasSeenOnboardingPaywall: hasSeen,
                                    isReplay: isReplay,
                                    isAuthenticated: isAuthenticated,
                                    savedPlaceCount: savedCount,
                                    previousSavedPlaceCount: previousCount,
                                    isPro: isPro
                                )
                                let expected = isAuthenticated
                                    && !isReplay
                                    && !hasSeen
                                    && !isPro
                                    && previousCount == 0
                                    && savedCount >= 1
                                XCTAssertEqual(
                                    actual,
                                    expected,
                                    "Mismatch for hasSeen=\(hasSeen) isReplay=\(isReplay) auth=\(isAuthenticated) pro=\(isPro) prev=\(previousCount) saved=\(savedCount)"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func testFirstPlaceSavedNotificationPayloadRoundTripsAndRejectsWrongObject() {
        let expected = SaveFirstPlaceSavedNotification.Payload(
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            ownerSubject: "did:privy:user-first-save",
            sessionGeneration: 4
        )
        let notification = Notification(
            name: SaveFirstPlaceSavedNotification.didConfirmPlace,
            object: expected
        )
        XCTAssertEqual(SaveFirstPlaceSavedNotification.payload(from: notification), expected)

        let emptyNotification = Notification(name: SaveFirstPlaceSavedNotification.didConfirmPlace)
        XCTAssertNil(SaveFirstPlaceSavedNotification.payload(from: emptyNotification))
        let wrongObjectNotification = Notification(
            name: SaveFirstPlaceSavedNotification.didConfirmPlace,
            object: "unexpected"
        )
        XCTAssertNil(SaveFirstPlaceSavedNotification.payload(from: wrongObjectNotification))
    }

    // MARK: - Production Wiring, Shared Backlog Contract & Returning-Pro Race Guard

    func testProductionEntryRoutesFreshInstallToOnboardingViewAndRemovesBlockingIntroOverlay() throws {
        // Fresh unauthenticated launches route to onboarding; completed launches route to SignInView.
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: false, forceOnboardingForUITests: false),
            .oneLineWelcome
        )
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: true, forceOnboardingForUITests: false),
            .signIn(canGoBackToWelcome: true)
        )

        let saveApp = try String(
            contentsOf: repoRoot().appendingPathComponent("SAV-E/App/SaveApp.swift"),
            encoding: .utf8
        )
        let onboarding = try onboardingSource()
        let wall = try onboardingWallSource()

        // Production root wires OnboardingView before SignInView and defers paywall to post-auth.
        XCTAssertTrue(saveApp.contains("} else if shouldShowOnboarding {"))
        XCTAssertTrue(saveApp.contains("OnboardingView(\n                isReplay: false,"))
        XCTAssertTrue(saveApp.contains("onRequestPaywall: {},"))
        XCTAssertFalse(saveApp.contains("storeUnclaimedOnboardingClue"))
        XCTAssertTrue(saveApp.contains("pendingOnboardingClue: accountOnboardingClue"))
        XCTAssertFalse(saveApp.contains("showsGetStartedCTA: true,\n                onGetStarted:"))

        // Step 1 no longer mounts the blocking 3.25s SavvyOneLineOpeningView overlay or legacy TextEditor.
        XCTAssertFalse(onboarding.contains("if showsOneLineIntro && !reduceMotion"))
        XCTAssertFalse(onboarding.contains("TextEditor(text:"))
        XCTAssertFalse(onboarding.contains("TextField("))
        XCTAssertFalse(onboarding.contains("onboarding.ownClue"))
        XCTAssertFalse(onboarding.contains("onboarding.clueEditor"))
        XCTAssertFalse(onboarding.contains(".onTapGesture"))

        XCTAssertFalse(wall.contains("showsIndicators: false"))
        XCTAssertTrue(onboarding.contains(".scrollIndicators(.hidden)"))

        // SaveApp SignInView & SavvyOneLineOpeningView have no .onTapGesture skip overlays.
        XCTAssertFalse(saveApp.contains(".onTapGesture"))
    }

    func testLegacyBacklogTierStorageRemainsReadable() throws {
        let suiteName = "SavvyOnboardingBacklogStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(OnboardingBacklogTier.defaultsKey, "savvy.onboarding.backlogTier")
        XCTAssertNil(OnboardingBacklogTier.load(from: defaults))

        let expectedRawValues: [(OnboardingBacklogTier, String)] = [
            (.small, "under20"),
            (.medium, "twentyToHundred"),
            (.large, "hundredPlus"),
        ]
        for (tier, expectedRaw) in expectedRawValues {
            XCTAssertEqual(tier.storageRawValue, expectedRaw)
            tier.persist(to: defaults)
            XCTAssertEqual(defaults.string(forKey: "savvy.onboarding.backlogTier"), expectedRaw)
            XCTAssertEqual(OnboardingBacklogTier.load(from: defaults), tier)
            XCTAssertEqual(OnboardingBacklogTier(storageRawValue: expectedRaw), tier)
        }

        OnboardingBacklogTier.clear(from: defaults)
        XCTAssertNil(defaults.string(forKey: "savvy.onboarding.backlogTier"))
        XCTAssertNil(OnboardingBacklogTier.load(from: defaults))
    }

    func testOnboardingCompletedAnalyticsAttachesZeroPIIPropertiesAndDropsArbitraryStrings() async throws {
        let suiteName = "SavvyOnboardingAnalyticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [URLRequest] = []
            func append(_ request: URLRequest) {
                lock.lock()
                items.append(request)
                lock.unlock()
            }
            func snapshot() -> [URLRequest] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }

        let recorder = RequestRecorder()
        let analytics = SaveFunnelAnalytics(
            userDefaults: defaults,
            configuration: SaveFunnelAnalyticsConfiguration(
                postHogAPIKey: "phc_test_key",
                postHogHost: "https://us.i.posthog.com",
                backendMirrorURL: URL(string: "https://api.example.com/v0/analytics/events"),
                appVersion: "1.0.2",
                buildNumber: "254",
                localeIdentifier: "en-US"
            ),
            transport: { request in recorder.append(request) }
        )

        // Valid allowlisted zero-PII properties pass through.
        let trackedValid = await analytics.trackAndFlush(
            .onboardingCompleted(sourceApp: "instagram", backlogTier: "hundredPlus")
        )
        XCTAssertTrue(trackedValid)

        // Arbitrary/PII values are strictly dropped by allowlist sanitization.
        let trackedInvalid = await analytics.trackAndFlush(
            .onboardingCompleted(sourceApp: "alice@example.com", backlogTier: "123 Secret Cafe Rd")
        )
        XCTAssertTrue(trackedInvalid)

        let requests = recorder.snapshot()
        XCTAssertEqual(requests.count, 4)

        let validBody = try XCTUnwrap(requests[0].httpBody)
        let validJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: validBody) as? [String: Any])
        XCTAssertEqual(validJSON["event"] as? String, "onboarding_completed")
        let validProps = try XCTUnwrap(validJSON["properties"] as? [String: Any])
        XCTAssertEqual(validProps["source_app"] as? String, "instagram")
        XCTAssertEqual(validProps["backlog_tier"] as? String, "hundredPlus")

        let invalidBody = try XCTUnwrap(requests[2].httpBody)
        let invalidString = String(data: invalidBody, encoding: .utf8) ?? ""
        XCTAssertFalse(invalidString.contains("alice@example.com"))
        XCTAssertFalse(invalidString.contains("Secret Cafe"))
        let invalidJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: invalidBody) as? [String: Any])
        let invalidProps = try XCTUnwrap(invalidJSON["properties"] as? [String: Any])
        XCTAssertNil(invalidProps["source_app"])
        XCTAssertNil(invalidProps["backlog_tier"])
    }

    func testPostOnboardingPaywallGateBlocksReturningProAndRequiresVerifiedSessionAndRefresh() async {
        // 1. Unverified session must defer without refreshing or presenting.
        var unverifiedRefreshCalls = 0
        let unverifiedDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: false,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: {
                SavvyPostOnboardingEntitlementSnapshot(
                    hasAuthoritativeTier: false,
                    tier: .free,
                    storeKitVerifiedTier: nil,
                    isRefreshing: false
                )
            },
            refreshEntitlement: { unverifiedRefreshCalls += 1 }
        )
        XCTAssertEqual(unverifiedDecision, .deferUntilReady)
        XCTAssertEqual(unverifiedRefreshCalls, 0)

        // 2. Returning Pro user starts unrefreshed (.free default) -> awaits refresh -> permanently suppressed.
        var entitlement = SavvyPostOnboardingEntitlementSnapshot(
            hasAuthoritativeTier: false,
            tier: .free,
            storeKitVerifiedTier: nil,
            isRefreshing: false
        )
        var proRefreshCalls = 0
        let proDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: { entitlement },
            refreshEntitlement: {
                proRefreshCalls += 1
                entitlement = SavvyPostOnboardingEntitlementSnapshot(
                    hasAuthoritativeTier: true,
                    tier: .pro,
                    storeKitVerifiedTier: .pro,
                    isRefreshing: false
                )
            }
        )
        XCTAssertEqual(proRefreshCalls, 1)
        XCTAssertEqual(proDecision, .suppressPermanently)

        // 3. In-flight refresh must defer rather than guessing .free.
        let inFlightDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: {
                SavvyPostOnboardingEntitlementSnapshot(
                    hasAuthoritativeTier: false,
                    tier: .free,
                    storeKitVerifiedTier: nil,
                    isRefreshing: true
                )
            },
            refreshEntitlement: { XCTFail("Must not double-refresh while a refresh is already in flight") }
        )
        XCTAssertEqual(inFlightDecision, .deferUntilReady)

        // 4. Verified free user resolves authoritative .free -> presents once, then suppresses on hasSeen = true.
        var freeEntitlement = SavvyPostOnboardingEntitlementSnapshot(
            hasAuthoritativeTier: false,
            tier: .free,
            storeKitVerifiedTier: nil,
            isRefreshing: false
        )
        let freeDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: { freeEntitlement },
            refreshEntitlement: {
                freeEntitlement = SavvyPostOnboardingEntitlementSnapshot(
                    hasAuthoritativeTier: true,
                    tier: .free,
                    storeKitVerifiedTier: nil,
                    isRefreshing: false
                )
            }
        )
        XCTAssertEqual(freeDecision, .present)

        let secondDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: true,
            pendingPostOnboardingPaywall: false,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: { freeEntitlement },
            refreshEntitlement: { XCTFail("Already-seen paywall must not re-refresh") }
        )
        XCTAssertEqual(secondDecision, .suppressPermanently)

        // 5. Session change mid-refresh must defer safely instead of leaking into the next account.
        var sessionCurrent = true
        let switchedSessionDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: false,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            isSessionStillCurrent: { sessionCurrent },
            readEntitlement: {
                SavvyPostOnboardingEntitlementSnapshot(
                    hasAuthoritativeTier: false,
                    tier: .free,
                    storeKitVerifiedTier: nil,
                    isRefreshing: false
                )
            },
            refreshEntitlement: { sessionCurrent = false }
        )
        XCTAssertEqual(switchedSessionDecision, .deferUntilReady)

        // 6. Reviewer demo never presents paywall.
        let demoDecision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: true,
            isReviewerDemo: true,
            hasSeenOnboardingPaywall: false,
            pendingPostOnboardingPaywall: true,
            savedPlaceCount: 1,
            previousSavedPlaceCount: 0,
            readEntitlement: { freeEntitlement },
            refreshEntitlement: {}
        )
        XCTAssertEqual(demoDecision, .deferUntilReady)
    }

    @MainActor
    func testSkipAndSelectedSourceNeverWritePreviewPlacesOrFabricateBacklog() async throws {
        let suiteName = "SavvyOnboardingSkipBacklogTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [URLRequest] = []
            private var onAppend: (@Sendable () -> Void)?
            func setHook(_ hook: (@Sendable () -> Void)?) {
                lock.lock()
                onAppend = hook
                lock.unlock()
            }
            func append(_ request: URLRequest) {
                lock.lock()
                items.append(request)
                let hook = onAppend
                lock.unlock()
                hook?()
            }
            func snapshot() -> [URLRequest] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }

        let recorder = RequestRecorder()
        let analytics = SaveFunnelAnalytics(
            userDefaults: defaults,
            configuration: SaveFunnelAnalyticsConfiguration(
                postHogAPIKey: nil,
                backendMirrorURL: URL(string: "https://api.example.com/v0/analytics/events"),
                appVersion: "1.0.2",
                buildNumber: "254",
                localeIdentifier: "en-US"
            ),
            transport: { request in recorder.append(request) }
        )

        // Pre-seed a stale backlog tier to verify Step-1 skip clears it instead of persisting default `.medium`.
        OnboardingBacklogTier.medium.persist(to: defaults)
        XCTAssertEqual(OnboardingBacklogTier.load(from: defaults), .medium)

        let skipEventExpectation = expectation(description: "Step-1 skip emits onboarding_completed without backlog_tier")
        recorder.setHook { skipEventExpectation.fulfill() }

        OnboardingView.persistCompletionState(
            isReplay: false, selectedSource: nil, userDefaults: defaults, analytics: analytics
        )
        await fulfillment(of: [skipEventExpectation], timeout: 2.0)
        recorder.setHook(nil)

        XCTAssertNil(
            OnboardingBacklogTier.load(from: defaults),
            "Step-1 skip must NOT persist default .medium ('twentyToHundred') to UserDefaults"
        )
        XCTAssertNil(
            SavvyOnboardingBacklogTier.load(from: defaults),
            "Paywall must see nil backlog tier after Step-1 skip rather than fake 'twentyToHundred'"
        )
        let skipRequest = try XCTUnwrap(recorder.snapshot().last)
        let skipJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: try XCTUnwrap(skipRequest.httpBody)) as? [String: Any]
        )
        XCTAssertEqual(skipJSON["event"] as? String, "onboarding_completed")
        let skipProps = try XCTUnwrap(skipJSON["properties"] as? [String: Any])
        XCTAssertNil(skipProps["source_app"])
        XCTAssertNil(skipProps["backlog_tier"], "Step-1 skip must NOT emit fake backlog_tier")

        SavvyOnboardingStarterStore.save(spotIDs: ["starter.hidden-moon-cafe"], userDefaults: defaults)
        for source in OnboardingSocialSource.allCases {
            let exp = expectation(description: "Completed with \(source)")
            recorder.setHook { exp.fulfill() }
            OnboardingView.persistCompletionState(
                isReplay: false, selectedSource: source, userDefaults: defaults, analytics: analytics
            )
            await fulfillment(of: [exp], timeout: 2.0)
            recorder.setHook(nil)
            XCTAssertNil(SavvyOnboardingBacklogTier.load(from: defaults))
            let req = try XCTUnwrap(recorder.snapshot().last)
            let json = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any]
            )
            let props = try XCTUnwrap(json["properties"] as? [String: Any])
            XCTAssertEqual(props["source_app"] as? String, source == .screenshots ? nil : source.rawValue)
            XCTAssertNil(props["backlog_tier"])
            XCTAssertEqual(SavvyOnboardingStarterStore.load(userDefaults: defaults), ["starter.hidden-moon-cafe"])
        }
        let countBeforeReplay = recorder.snapshot().count
        OnboardingBacklogTier.large.persist(to: defaults)
        OnboardingView.persistCompletionState(
            isReplay: true, selectedSource: .maps, userDefaults: defaults, analytics: analytics
        )
        XCTAssertEqual(defaults.string(forKey: OnboardingBacklogTier.defaultsKey), "hundredPlus")
        XCTAssertEqual(recorder.snapshot().count, countBeforeReplay)
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func onboardingSource() throws -> String {
        let url = repoRoot().appendingPathComponent("SAV-E/Views/Onboarding/OnboardingView.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func onboardingWallSource() throws -> String {
        let url = repoRoot().appendingPathComponent("SAV-E/Views/Onboarding/OnboardingInkCollectionWall.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }
}
