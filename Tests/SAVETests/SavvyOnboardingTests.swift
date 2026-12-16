import Foundation
import XCTest
@testable import SAVE

@MainActor
final class SavvyOnboardingTests: XCTestCase {
    // MARK: - Step Transitions

    func testStepOrderingAndNavigationLinks() {
        XCTAssertEqual(OnboardingStep.allCases, [.clue, .candidate, .mapStamp])

        XCTAssertEqual(OnboardingStep.clue.stepNumber, 1)
        XCTAssertEqual(OnboardingStep.clue.stepCounterText, "01 / 03")
        XCTAssertNil(OnboardingStep.clue.previous)
        XCTAssertEqual(OnboardingStep.clue.next, .candidate)

        XCTAssertEqual(OnboardingStep.candidate.stepNumber, 2)
        XCTAssertEqual(OnboardingStep.candidate.stepCounterText, "02 / 03")
        XCTAssertEqual(OnboardingStep.candidate.previous, .clue)
        XCTAssertEqual(OnboardingStep.candidate.next, .mapStamp)

        XCTAssertEqual(OnboardingStep.mapStamp.stepNumber, 3)
        XCTAssertEqual(OnboardingStep.mapStamp.stepCounterText, "03 / 03")
        XCTAssertEqual(OnboardingStep.mapStamp.previous, .candidate)
        XCTAssertNil(OnboardingStep.mapStamp.next)
    }

    func testPrimaryActionOutcomesForFirstRunAndReplay() {
        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .clue, isReplay: false),
            .advance(.candidate)
        )
        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .candidate, isReplay: false),
            .advance(.mapStamp)
        )
        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .mapStamp, isReplay: false),
            .completeFirstRun
        )

        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .clue, isReplay: true),
            .advance(.candidate)
        )
        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .candidate, isReplay: true),
            .advance(.mapStamp)
        )
        XCTAssertEqual(
            OnboardingView.primaryActionOutcome(for: .mapStamp, isReplay: true),
            .completeReplay
        )
    }

    func testBilingualStepCopyAndReplayPrimaryTitles() {
        XCTAssertEqual(OnboardingStep.clue.primaryTitle(language: .english), "Try this example")
        XCTAssertEqual(OnboardingStep.clue.primaryTitle(language: .traditionalChinese), "用這個範例試試")

        XCTAssertEqual(OnboardingStep.candidate.primaryTitle(language: .english), "Confirm & build my wall")
        XCTAssertEqual(OnboardingStep.candidate.primaryTitle(language: .traditionalChinese), "確認並生成我的地圖牆")

        XCTAssertEqual(OnboardingStep.mapStamp.primaryTitle(language: .english), "Continue to create your map")
        XCTAssertEqual(OnboardingStep.mapStamp.primaryTitle(language: .traditionalChinese), "繼續建立你的地圖")

        XCTAssertEqual(
            OnboardingStep.mapStamp.primaryTitle(language: .english, isReplay: true),
            "Back to Passport"
        )
        XCTAssertEqual(
            OnboardingStep.mapStamp.primaryTitle(language: .traditionalChinese, isReplay: true),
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

    // MARK: - Clue Validation & Filtering Invariants

    func testEmptyAndWhitespaceCluesAreRejected() {
        let blanks = ["", " ", "   ", "\n", "\t\r\n   \t"]
        for raw in blanks {
            for language in AppLanguage.allCases {
                XCTAssertNil(
                    OnboardingView.clueWorthKeeping(rawClue: raw, language: language),
                    "Blank input \(raw.debugDescription) must be rejected for \(language)"
                )
            }
        }
    }

    func testSampleCluesAreExcludedAcrossLanguagesAndWhitespace() {
        for sampleLang in AppLanguage.allCases {
            let sample = OnboardingView.sampleClue(language: sampleLang)
            XCTAssertFalse(sample.isEmpty)
            for activeLang in AppLanguage.allCases {
                XCTAssertNil(
                    OnboardingView.clueWorthKeeping(rawClue: sample, language: activeLang),
                    "Exact \(sampleLang) sample must be excluded when UI is \(activeLang)"
                )
                XCTAssertNil(
                    OnboardingView.clueWorthKeeping(rawClue: " \n\t\(sample) \r\n", language: activeLang),
                    "Padded \(sampleLang) sample must be excluded when UI is \(activeLang)"
                )
            }
        }
    }

    func testRealAndMultilingualCluesAreTrimmedAndKept() {
        let cases: [(raw: String, expected: String, language: AppLanguage)] = [
            ("  A quiet cafe in Taipei\n", "A quiet cafe in Taipei", .english),
            ("  興波咖啡 華山旗艦店  ", "興波咖啡 華山旗艦店", .traditionalChinese),
            ("\nhttps://www.instagram.com/reel/ABC123/\t", "https://www.instagram.com/reel/ABC123/", .english),
            ("  ブルーボトルコーヒー 清澄白河 ☕️ ", "ブルーボトルコーヒー 清澄白河 ☕️", .traditionalChinese),
            (
                " " + OnboardingView.sampleClue(language: .english) + " (Da'an) ",
                OnboardingView.sampleClue(language: .english) + " (Da'an)",
                .english
            ),
            (
                OnboardingView.sampleClue(language: .traditionalChinese) + " 大安區",
                OnboardingView.sampleClue(language: .traditionalChinese) + " 大安區",
                .traditionalChinese
            ),
        ]

        for entry in cases {
            XCTAssertEqual(
                OnboardingView.clueWorthKeeping(rawClue: entry.raw, language: entry.language),
                entry.expected
            )
        }
    }

    // MARK: - Pro Preview Visibility Rules

    func testProPreviewOnlyAppearsOnStep3FirstRunWhenEnabledWithHandler() {
        XCTAssertTrue(
            OnboardingView.shouldShowProPreview(
                step: .mapStamp,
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
                step: .candidate,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: true
            )
        )

        // Hidden when feature option is off
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .mapStamp,
                showsProPreviewOption: false,
                isReplay: false,
                hasPaywallHandler: true
            )
        )

        // Hidden during replay
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .mapStamp,
                showsProPreviewOption: true,
                isReplay: true,
                hasPaywallHandler: true
            )
        )

        // Hidden when paywall handler is nil
        XCTAssertFalse(
            OnboardingView.shouldShowProPreview(
                step: .mapStamp,
                showsProPreviewOption: true,
                isReplay: false,
                hasPaywallHandler: false
            )
        )
    }

    // MARK: - Initializer Compatibility & Current Brand Guardrails

    func testInitializerSupportsLegacyAndProPreviewCallSites() {
        _ = OnboardingView { _ in }
        _ = OnboardingView(isReplay: true) { _ in }
        _ = OnboardingView(
            isReplay: false,
            showsProPreviewOption: true,
            onRequestPaywall: {},
            onComplete: { _ in }
        )
    }

    func testOnboardingUsesBuild253MonochromeInkAndLivingCompanionAvatar() throws {
        let source = try onboardingSource()
        let wallSource = try onboardingWallSource()

        // Build 253 crisp Monochrome Ink + Living Companion Avatar + interactive 3D wall + v4 personalization
        XCTAssertTrue(source.contains("OnboardingV9Palette"))
        XCTAssertTrue(source.contains("OnboardingInkCollectionWall"))
        XCTAssertTrue(source.contains("SavvyMiniCompanionEyes"))
        XCTAssertTrue(source.contains("onboarding.companionAvatar"))
        XCTAssertTrue(source.contains("design: .rounded"))
        XCTAssertTrue(source.contains("glassEffect"))
        XCTAssertTrue(source.contains("SavvyWordmark"))
        XCTAssertTrue(source.contains("SavvyBrandMark"))
        XCTAssertTrue(wallSource.contains("BundledVenuePhotos"))
        XCTAssertTrue(source.contains("onboarding.wordSwap"))
        XCTAssertTrue(source.contains("onboarding.shareCue"))
        XCTAssertTrue(source.contains("onboarding.source."))
        XCTAssertTrue(source.contains("onboarding.backlog."))
        XCTAssertTrue(source.contains("onboarding.starterCount"))
        XCTAssertTrue(source.contains("SavvyOnboardingStarterStore"))

        // Pure Build 253 Monochrome Ink tokens + native SwiftUI 3D + Reduce Motion
        XCTAssertTrue(wallSource.contains("FFFFFF"))
        XCTAssertTrue(wallSource.contains("111111"))
        XCTAssertTrue(wallSource.contains("F4F4F5"))
        XCTAssertTrue(wallSource.contains("6E6E73"))
        XCTAssertTrue(wallSource.contains("rotation3DEffect"))
        XCTAssertTrue(wallSource.contains("DragGesture"))
        XCTAssertTrue(wallSource.contains("accessibilityReduceMotion"))
        XCTAssertTrue(wallSource.contains("V9ScallopedStampShape"))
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

    // MARK: - Build 253 Interactive 3D Wall & Living Companion Avatar Invariants

    func testCuratedWallSpotsAreExamplesAndBackedByVerifiedRealPhotos() {
        let spots = OnboardingExampleSpot.curatedCatalog
        XCTAssertGreaterThanOrEqual(spots.count, 6)

        let cities = Set(spots.map(\.cityCode))
        XCTAssertTrue(cities.contains("TPE"), "Catalog must showcase real Taipei spots")
        XCTAssertTrue(cities.contains("SHA"), "Catalog must showcase real Shanghai spots")

        let bundledRoot = repoRoot().appendingPathComponent("SAV-E/Resources/BundledVenuePhotos")
        let assetsRoot = repoRoot().appendingPathComponent("SAV-E/Resources/Assets.xcassets")

        for spot in spots {
            XCTAssertTrue(spot.isExample, "\(spot.id) must always be flagged as an example")
            XCTAssertFalse(spot.sourceHandle.isEmpty)
            switch spot.photoSource {
            case .bundledVenuePhoto(let fileName):
                let fileURL = bundledRoot.appendingPathComponent(fileName)
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: fileURL.path),
                    "Missing real bundled venue photo \(fileName)"
                )
            case .assetCatalog(let assetName):
                let imagesetURL = assetsRoot.appendingPathComponent("\(assetName).imageset")
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: imagesetURL.path),
                    "Missing real bundled imageset \(assetName)"
                )
            }
            for language in AppLanguage.allCases {
                XCTAssertFalse(spot.displayName(language: language).isEmpty)
                XCTAssertFalse(spot.areaLabel(language: language).isEmpty)
            }
        }

        for language in AppLanguage.allCases {
            XCTAssertFalse(OnboardingExampleSpot.exampleBadge(language: language).isEmpty)
            XCTAssertFalse(OnboardingExampleSpot.demoCaption(language: language).isEmpty)
            XCTAssertTrue(OnboardingExampleSpot.savedUnvisitedLabel(language: language).contains("○"))
            XCTAssertTrue(OnboardingExampleSpot.visitedStampLabel(language: language).contains("✓"))
        }
    }

    func testWallStateTransitionsAndMonochromeToColorStampPayoff() {
        let spots = OnboardingExampleSpot.curatedCatalog
        var state = OnboardingCollectionWallState(step: .clue, reduceMotion: false)

        XCTAssertTrue(state.is3DActive)
        XCTAssertFalse(state.introSettled)
        XCTAssertGreaterThan(state.tiltDegreesX, 22)
        XCTAssertGreaterThan(state.introScale, 1.0)

        state.interruptIntro()
        XCTAssertTrue(state.introSettled)
        XCTAssertEqual(state.tiltDegreesX, 22)
        XCTAssertEqual(state.introScale, 1.0)

        let unvisitedSpot = spots.first(where: { !$0.startsStampedOnPreview })!
        let anchorSpot = spots.first(where: { $0.startsStampedOnPreview })!

        let clueUnvisited = state.visualState(for: unvisitedSpot)
        XCTAssertFalse(clueUnvisited.isStamped)
        XCTAssertFalse(clueUnvisited.usesWhiteMatteStampFrame)
        XCTAssertEqual(clueUnvisited.badgeSymbolName, "bookmark.fill")
        XCTAssertEqual(clueUnvisited.statusGlyph, "○")
        XCTAssertEqual(clueUnvisited.photoSaturation, 0.0)
        XCTAssertTrue(clueUnvisited.isExample)

        let clueAnchor = state.visualState(for: anchorSpot)
        XCTAssertTrue(clueAnchor.isStamped)
        XCTAssertFalse(clueAnchor.usesWhiteMatteStampFrame)
        XCTAssertEqual(clueAnchor.badgeSymbolName, "checkmark.circle.fill")
        XCTAssertEqual(clueAnchor.statusGlyph, "✓")
        XCTAssertEqual(clueAnchor.photoSaturation, 1.0)

        state.sync(step: .candidate, reduceMotion: false)
        XCTAssertEqual(state.tiltDegreesX, 14)

        state.sync(step: .mapStamp, reduceMotion: false)
        XCTAssertEqual(state.tiltDegreesX, 8)
        let unlinkedCount = spots.filter { $0.linkedStarterID == nil }.count
        XCTAssertEqual(state.stampedCount(in: spots), unlinkedCount + OnboardingStarterSpot.defaultSelectedIDs.count)
        let stampedVisual = state.visualState(for: unvisitedSpot)
        XCTAssertTrue(stampedVisual.isStamped)
        XCTAssertTrue(stampedVisual.usesWhiteMatteStampFrame)
        XCTAssertEqual(stampedVisual.badgeSymbolName, "checkmark.circle.fill")
        XCTAssertEqual(stampedVisual.statusGlyph, "✓")
        XCTAssertEqual(stampedVisual.photoSaturation, 1.0)
    }

    func testLinkedWallTilesAndStarterSelectionsShareSingleSourceOfTruthAcrossAllStepsAndSequences() {
        let spots = OnboardingExampleSpot.curatedCatalog
        let starters = OnboardingStarterSpot.taipeiStarters
        let starterIDs = starters.map(\.id)
        let linkedSpots = spots.filter { $0.linkedStarterID != nil }
        let unlinkedSpots = spots.filter { $0.linkedStarterID == nil }

        // 1-to-1 bijection between starter picks and starter-linked wall tiles
        XCTAssertEqual(linkedSpots.count, starters.count)
        XCTAssertEqual(Set(linkedSpots.compactMap(\.linkedStarterID)), Set(starterIDs))
        for spot in linkedSpots {
            let starterID = spot.linkedStarterID!
            XCTAssertEqual(
                spot.startsStampedOnPreview,
                OnboardingStarterSpot.defaultSelectedIDs.contains(starterID),
                "Preview default for \(spot.id) must match defaultSelectedIDs"
            )
        }

        func assertSynchronized(
            _ state: OnboardingCollectionWallState,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            for spot in linkedSpots {
                let starterID = spot.linkedStarterID!
                let expectedSelected = state.selectedStarterIDs.contains(starterID)
                XCTAssertEqual(
                    state.isStamped(spot),
                    expectedSelected,
                    "Linked tile \(spot.id) out of sync with starter \(starterID) on step \(state.step)",
                    file: file,
                    line: line
                )
                let visual = state.visualState(for: spot)
                XCTAssertEqual(visual.isStamped, expectedSelected, file: file, line: line)
                XCTAssertEqual(visual.photoSaturation, expectedSelected ? 1.0 : 0.0, file: file, line: line)
                XCTAssertEqual(
                    visual.usesWhiteMatteStampFrame,
                    state.step == .mapStamp && expectedSelected,
                    file: file,
                    line: line
                )
                XCTAssertNil(
                    state.manualStampOverrides[spot.id],
                    "Linked tile \(spot.id) must derive state from selectedStarterIDs, not manualStampOverrides",
                    file: file,
                    line: line
                )
            }
        }

        // Parameterized over all steps x all 2^N initial starter selection subsets
        let subsetCount = 1 << starterIDs.count
        for step in OnboardingStep.allCases {
            for mask in 0..<subsetCount {
                let initialSelection = starterIDs.enumerated().compactMap { index, id in
                    (mask & (1 << index)) != 0 ? id : nil
                }

                // Wall-tile single-tap invariant for every linked tile
                for spot in linkedSpots {
                    var state = OnboardingCollectionWallState(
                        step: step,
                        reduceMotion: false,
                        selectedStarterIDs: initialSelection
                    )
                    assertSynchronized(state)

                    let wasSelected = initialSelection.contains(spot.linkedStarterID!)
                    let firstTapStamped = state.toggleStamp(for: spot)
                    XCTAssertEqual(
                        firstTapStamped,
                        !wasSelected,
                        "First tap on \(spot.id) at step \(step) must immediately flip selection"
                    )
                    assertSynchronized(state)

                    let secondTapStamped = state.toggleStamp(for: spot)
                    XCTAssertEqual(secondTapStamped, wasSelected)
                    assertSynchronized(state)
                }

                // Starter-chip single-tap invariant for every starter ID
                for starter in starters {
                    var state = OnboardingCollectionWallState(
                        step: step,
                        reduceMotion: false,
                        selectedStarterIDs: initialSelection
                    )
                    let wasSelected = initialSelection.contains(starter.id)
                    let nowSelected = state.toggleStarter(starter.id)
                    XCTAssertEqual(nowSelected, !wasSelected)
                    assertSynchronized(state)
                }
            }
        }

        // End-to-end sequence reproducing Step 3 Din Tai Fung + chip deselect + unlinked tile independence
        var flow = OnboardingCollectionWallState(step: .clue, reduceMotion: false)
        assertSynchronized(flow)
        flow.sync(step: .candidate, reduceMotion: false)
        assertSynchronized(flow)
        flow.sync(step: .mapStamp, reduceMotion: false)
        assertSynchronized(flow)

        let yongkang = linkedSpots.first(where: { $0.linkedStarterID == "starter.hidden-moon-cafe" })!
        let dinTaiFung = linkedSpots.first(where: { $0.linkedStarterID == "starter.fubon-art-museum" })!
        let raohe = linkedSpots.first(where: { $0.linkedStarterID == "starter.raohe-pepper-bun" })!
        let unlinked = unlinkedSpots[0]

        XCTAssertTrue(flow.isStamped(yongkang))
        XCTAssertFalse(flow.isStamped(dinTaiFung))
        XCTAssertFalse(flow.isStamped(raohe))
        XCTAssertEqual(flow.stampedCount(in: spots), unlinkedSpots.count + 1)

        // Tapping Din Tai Fung ONCE immediately stamps AND selects its starter
        XCTAssertTrue(flow.toggleStamp(for: dinTaiFung))
        XCTAssertTrue(flow.selectedStarterIDs.contains("starter.fubon-art-museum"))
        XCTAssertEqual(flow.stampedCount(in: spots), unlinkedSpots.count + 2)
        assertSynchronized(flow)

        // Deselecting Din Tai Fung via starter chip immediately unstamps its wall photo
        XCTAssertFalse(flow.toggleStarter("starter.fubon-art-museum"))
        XCTAssertFalse(flow.isStamped(dinTaiFung))
        XCTAssertEqual(flow.stampedCount(in: spots), unlinkedSpots.count + 1)
        assertSynchronized(flow)

        // Deselecting Yongkang via starter chip leaves 0 starters selected and Yongkang unstamped
        XCTAssertFalse(flow.toggleStarter("starter.hidden-moon-cafe"))
        XCTAssertEqual(flow.selectedStarterIDs, [])
        XCTAssertFalse(flow.isStamped(yongkang))
        XCTAssertEqual(flow.stampedCount(in: spots), unlinkedSpots.count)
        assertSynchronized(flow)

        // Selecting Raohe via wall tile + unlinked tile toggle leaves starter selection untouched
        XCTAssertTrue(flow.toggleStamp(for: raohe))
        let startersBeforeUnlinkedTap = flow.selectedStarterIDs
        let unlinkedBefore = flow.isStamped(unlinked)
        XCTAssertEqual(flow.toggleStamp(for: unlinked), !unlinkedBefore)
        XCTAssertEqual(flow.selectedStarterIDs, startersBeforeUnlinkedTap)
        assertSynchronized(flow)

        // Navigating back and forth preserves exact synchronization
        flow.sync(step: .candidate, reduceMotion: false)
        assertSynchronized(flow)
        flow.sync(step: .clue, reduceMotion: false)
        assertSynchronized(flow)
        flow.sync(step: .mapStamp, reduceMotion: false)
        assertSynchronized(flow)
    }

    func testEveryTileFlipsOnFirstAndSecondTapAcrossAllSteps() {
        let spots = OnboardingExampleSpot.curatedCatalog

        for step in OnboardingStep.allCases {
            for spot in spots {
                var state = OnboardingCollectionWallState(step: step, reduceMotion: false)
                let initialStamped = state.isStamped(spot)
                let initialStarters = state.selectedStarterIDs

                // First tap must always flip visible stamp state immediately (including untouched unlinked tiles on Step 2)
                let afterFirstTap = state.toggleStamp(for: spot)
                XCTAssertEqual(
                    afterFirstTap,
                    !initialStamped,
                    "First tap on \(spot.id) at step \(step) must invert \(initialStamped)"
                )
                XCTAssertEqual(state.isStamped(spot), !initialStamped)
                XCTAssertEqual(state.visualState(for: spot).isStamped, !initialStamped)

                if spot.linkedStarterID == nil {
                    XCTAssertEqual(
                        state.selectedStarterIDs,
                        initialStarters,
                        "Unlinked tile \(spot.id) must not mutate starter selections"
                    )
                }

                // Second tap must flip cleanly back to initial state
                let afterSecondTap = state.toggleStamp(for: spot)
                XCTAssertEqual(
                    afterSecondTap,
                    initialStamped,
                    "Second tap on \(spot.id) at step \(step) must restore \(initialStamped)"
                )
                XCTAssertEqual(state.isStamped(spot), initialStamped)
                XCTAssertEqual(state.visualState(for: spot).isStamped, initialStamped)
            }
        }
    }

    func testWallDragClampsAndReduceMotion2DFallback() {
        var motionState = OnboardingCollectionWallState(step: .clue, reduceMotion: false)
        motionState.applyDrag(baseOffset: 0, translation: CGSize(width: 500, height: -500))
        XCTAssertTrue(motionState.introSettled)
        XCTAssertEqual(motionState.scrollOffset, OnboardingCollectionWallState.scrollRange.lowerBound)
        XCTAssertEqual(motionState.tiltDegreesY, OnboardingCollectionWallState.maxYawDegrees)
        motionState.endDrag(baseOffset: 0, predictedTranslation: CGSize(width: 200, height: -40))
        XCTAssertEqual(motionState.tiltDegreesY, 0)

        let target = OnboardingExampleSpot.curatedCatalog[1]
        var reducedState = OnboardingCollectionWallState(step: .clue, reduceMotion: true)
        XCTAssertFalse(reducedState.is3DActive)
        XCTAssertTrue(reducedState.introSettled)
        XCTAssertEqual(reducedState.tiltDegreesX, 0)
        XCTAssertEqual(reducedState.tiltDegreesY, 0)
        reducedState.applyDrag(baseOffset: 0, translation: CGSize(width: 120, height: -20))
        XCTAssertEqual(reducedState.tiltDegreesY, 0)
        XCTAssertTrue(reducedState.toggleStamp(for: target))
        XCTAssertTrue(reducedState.isStamped(target))
        XCTAssertFalse(reducedState.toggleStamp(for: target))
        XCTAssertFalse(reducedState.isStamped(target))
    }

    func testCompanionPresenterMoodsAndFiveLanguageCaptions() {
        for language in AppLanguage.allCases {
            let idleClue = OnboardingCompanionPresenter.resolve(
                step: .clue,
                isDraggingWall: false,
                recentlyStamped: false,
                selectedSource: .instagram,
                selectedBacklog: .medium,
                stampedCount: 2,
                language: language,
                reduceMotion: false
            )
            XCTAssertEqual(idleClue.mood, .listening)
            XCTAssertEqual(idleClue.faceOverride, .calm)
            XCTAssertFalse(idleClue.caption.isEmpty)

            let dragging = OnboardingCompanionPresenter.resolve(
                step: .clue,
                isDraggingWall: true,
                recentlyStamped: false,
                selectedSource: .threads,
                selectedBacklog: .medium,
                stampedCount: 2,
                language: language,
                reduceMotion: false
            )
            XCTAssertEqual(dragging.mood, .searching)
            XCTAssertEqual(dragging.faceOverride, .inspecting)
            XCTAssertFalse(dragging.caption.isEmpty)

            let stamped = OnboardingCompanionPresenter.resolve(
                step: .clue,
                isDraggingWall: false,
                recentlyStamped: true,
                selectedSource: .xiaohongshu,
                selectedBacklog: .medium,
                stampedCount: 3,
                language: language,
                reduceMotion: false
            )
            XCTAssertEqual(stamped.mood, .happy)
            XCTAssertEqual(stamped.faceOverride, .happy)
            XCTAssertTrue(stamped.caption.contains("3"))

            let largeBacklog = OnboardingCompanionPresenter.resolve(
                step: .candidate,
                isDraggingWall: false,
                recentlyStamped: false,
                selectedSource: .instagram,
                selectedBacklog: .large,
                stampedCount: 2,
                language: language,
                reduceMotion: false
            )
            XCTAssertEqual(largeBacklog.faceOverride, .surprised)

            let step3 = OnboardingCompanionPresenter.resolve(
                step: .mapStamp,
                isDraggingWall: false,
                recentlyStamped: false,
                selectedSource: .instagram,
                selectedBacklog: .medium,
                stampedCount: 6,
                language: language,
                reduceMotion: false
            )
            XCTAssertEqual(step3.mood, .happy)
            XCTAssertEqual(step3.faceOverride, .happy)
        }

        // Reduce motion stays calm while dragging
        let reducedDrag = OnboardingCompanionPresenter.resolve(
            step: .clue,
            isDraggingWall: true,
            recentlyStamped: false,
            selectedSource: .instagram,
            selectedBacklog: .large,
            stampedCount: 2,
            language: .english,
            reduceMotion: true
        )
        XCTAssertEqual(reducedDrag.mood, .listening)
    }

    // MARK: - v3 Starter Wall Selection, Persistence & QA Step Hook

    func testStarterSpotToggleAndBilingualCounterLabels() {
        let spots = OnboardingStarterSpot.taipeiStarters
        XCTAssertEqual(spots.count, 3)

        var selected: [String] = []
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .english),
            "Tap spots to save"
        )
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .traditionalChinese),
            "點擊照片直接收藏"
        )

        selected = OnboardingStarterSpot.toggle(spots[0].id, in: selected)
        XCTAssertEqual(selected, [spots[0].id])
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .english),
            "1/3 saved"
        )
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .traditionalChinese),
            "已收藏 1/3"
        )

        selected = OnboardingStarterSpot.toggle(spots[1].id, in: selected)
        selected = OnboardingStarterSpot.toggle(spots[2].id, in: selected)
        XCTAssertEqual(selected.count, 3)
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .english),
            "3 saved"
        )
        XCTAssertEqual(
            OnboardingStarterSpot.counterLabel(savedCount: selected.count, totalCount: 3, language: .traditionalChinese),
            "已收藏 3 間"
        )

        // Tapping an already-saved spot removes it
        selected = OnboardingStarterSpot.toggle(spots[1].id, in: selected)
        XCTAssertEqual(selected, [spots[0].id, spots[2].id])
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
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=2"]), .candidate)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=3"]), .mapStamp)
        XCTAssertEqual(OnboardingView.resolvedInitialStep(arguments: ["--qa-onboarding-step=invalid"]), .clue)
    }

    // MARK: - v4 Personalization (Source Picker, Backlog Resonance, Personalized Step 3)

    func testSocialSourcePersonalizesShareCueAndStepCopyInBothLanguages() {
        XCTAssertEqual(OnboardingSocialSource.allCases, [.instagram, .threads, .xiaohongshu, .maps])

        XCTAssertEqual(OnboardingSocialSource.instagram.shareCueShortLabel(language: .english), "IG")
        XCTAssertEqual(OnboardingSocialSource.threads.shareCueShortLabel(language: .english), "Threads")
        XCTAssertEqual(OnboardingSocialSource.xiaohongshu.shareCueShortLabel(language: .traditionalChinese), "小紅書")
        XCTAssertEqual(OnboardingSocialSource.maps.shareCueShortLabel(language: .traditionalChinese), "地圖")

        XCTAssertEqual(
            OnboardingSocialSource.instagram.step3Eyebrow(language: .english),
            "YOUR INSTAGRAM STARTER WALL"
        )
        XCTAssertEqual(
            OnboardingSocialSource.instagram.step3Eyebrow(language: .traditionalChinese),
            "你的 IG 專屬初始相片牆"
        )

        for source in OnboardingSocialSource.allCases {
            for language in AppLanguage.allCases {
                XCTAssertFalse(source.chipLabel(language: language).isEmpty)
                XCTAssertFalse(source.step1Subtitle(language: language).isEmpty)
                XCTAssertFalse(source.step3Eyebrow(language: language).isEmpty)
            }
        }
    }

    func testBacklogTierResonanceHeadlinesAndPersonalizedStep3Subtitles() {
        XCTAssertEqual(OnboardingBacklogTier.allCases, [.small, .medium, .large])
        XCTAssertEqual(OnboardingBacklogTier.allCases.map(\.pillLabel), ["< 20", "20–100", "100+"])

        XCTAssertEqual(
            OnboardingBacklogTier.small.step2Headline(language: .english),
            "Keep your next 20 spots off messy screenshots."
        )
        XCTAssertEqual(
            OnboardingBacklogTier.medium.step2Headline(language: .english),
            "Rescue 60+ spots before they get forgotten."
        )
        XCTAssertEqual(
            OnboardingBacklogTier.large.step2Headline(language: .english),
            "Turn 100+ buried saves into a weekend map."
        )

        XCTAssertEqual(
            OnboardingBacklogTier.small.step2Headline(language: .traditionalChinese),
            "別讓這 20 間口袋名單埋在相簿裡。"
        )
        XCTAssertEqual(
            OnboardingBacklogTier.medium.step2Headline(language: .traditionalChinese),
            "把這 60+ 間差點被遺忘的好店救回地圖。"
        )
        XCTAssertEqual(
            OnboardingBacklogTier.large.step2Headline(language: .traditionalChinese),
            "讓 100+ 則埋沒的珍藏，變成這週末的地圖。"
        )

        let igMediumEn = OnboardingBacklogTier.medium.step3Subtitle(source: .instagram, language: .english)
        XCTAssertTrue(igMediumEn.contains("60+"))
        XCTAssertTrue(igMediumEn.contains("IG"))

        let xhsLargeZh = OnboardingBacklogTier.large.step3Subtitle(source: .xiaohongshu, language: .traditionalChinese)
        XCTAssertTrue(xhsLargeZh.contains("100+"))
        XCTAssertTrue(xhsLargeZh.contains("小紅書"))
    }

    func testStep3DynamicHeadlineReflectsSavedStarterCount() {
        XCTAssertEqual(
            OnboardingView.step3Headline(savedCount: 0, language: .english),
            "Your first wall is ready."
        )
        XCTAssertEqual(
            OnboardingView.step3Headline(savedCount: 0, language: .traditionalChinese),
            "你的第一座相片牆好了。"
        )
        XCTAssertEqual(
            OnboardingView.step3Headline(savedCount: 1, language: .english),
            "1 ad-free spot ready."
        )
        XCTAssertEqual(
            OnboardingView.step3Headline(savedCount: 3, language: .english),
            "3 ad-free spots ready."
        )
        XCTAssertEqual(
            OnboardingView.step3Headline(savedCount: 3, language: .traditionalChinese),
            "3 間無業配真店已就位。"
        )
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
        XCTAssertTrue(saveApp.contains("storeUnclaimedOnboardingClue(clue)"))
        XCTAssertFalse(saveApp.contains("showsGetStartedCTA: true,\n                onGetStarted:"))

        // Step 1 no longer mounts the blocking 3.25s SavvyOneLineOpeningView overlay or legacy TextEditor.
        XCTAssertFalse(onboarding.contains("if showsOneLineIntro && !reduceMotion"))
        XCTAssertFalse(onboarding.contains("TextEditor(text:"))
        XCTAssertTrue(onboarding.contains("axis: .vertical"))
        XCTAssertFalse(onboarding.contains(".onTapGesture"))

        // OnboardingInkCollectionWall uses modern .scrollIndicators(.hidden) instead of deprecated showsIndicators: false.
        XCTAssertFalse(wall.contains("showsIndicators: false"))
        XCTAssertTrue(wall.contains(".scrollIndicators(.hidden)"))

        // SaveApp SignInView & SavvyOneLineOpeningView have no .onTapGesture skip overlays.
        XCTAssertFalse(saveApp.contains(".onTapGesture"))
    }

    func testBacklogTierPersistsSharedRawStringsAndFreeLimitValueFraming() throws {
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

            for language in AppLanguage.allCases {
                let framing = tier.step2FreeLimitFraming(language: language)
                XCTAssertTrue(
                    framing.contains("\(SAVEProAccessPolicy.freeSavedPlaceLimit)"),
                    "Backlog value framing must reference free limit \(SAVEProAccessPolicy.freeSavedPlaceLimit) for \(tier) / \(language)"
                )
                XCTAssertFalse(framing.contains("$"), "Onboarding value framing must not hardcode prices")
            }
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
    func testStep1SkipDoesNotPersistOrEmitFakeBacklogTierWhileConfirmedStep2Does() async throws {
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
            isReplay: false,
            selectedSource: .instagram,
            selectedBacklog: .medium,
            hasConfirmedBacklogSelection: false,
            selectedStarterIDs: [],
            userDefaults: defaults,
            analytics: analytics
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
        XCTAssertEqual(skipProps["source_app"] as? String, "instagram")
        XCTAssertNil(skipProps["backlog_tier"], "Step-1 skip must NOT emit fake backlog_tier")

        // Confirmed Step-2 selections persist exact raw values and emit matching backlog_tier across all 3 tiers.
        for (tier, expectedRaw) in [
            (OnboardingBacklogTier.small, "under20"),
            (OnboardingBacklogTier.medium, "twentyToHundred"),
            (OnboardingBacklogTier.large, "hundredPlus"),
        ] {
            let exp = expectation(description: "Confirmed Step-2 tier \(expectedRaw)")
            recorder.setHook { exp.fulfill() }
            OnboardingView.persistCompletionState(
                isReplay: false,
                selectedSource: .threads,
                selectedBacklog: tier,
                hasConfirmedBacklogSelection: true,
                selectedStarterIDs: ["taipei-starter-1"],
                userDefaults: defaults,
                analytics: analytics
            )
            await fulfillment(of: [exp], timeout: 2.0)
            recorder.setHook(nil)

            XCTAssertEqual(defaults.string(forKey: OnboardingBacklogTier.defaultsKey), expectedRaw)
            XCTAssertEqual(SavvyOnboardingBacklogTier.load(from: defaults)?.rawValue, expectedRaw)
            let req = try XCTUnwrap(recorder.snapshot().last)
            let json = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any]
            )
            let props = try XCTUnwrap(json["properties"] as? [String: Any])
            XCTAssertEqual(props["source_app"] as? String, "threads")
            XCTAssertEqual(props["backlog_tier"] as? String, expectedRaw)
        }

        // Replay mode must neither overwrite persisted tier nor emit analytics.
        let countBeforeReplay = recorder.snapshot().count
        OnboardingView.persistCompletionState(
            isReplay: true,
            selectedSource: .maps,
            selectedBacklog: .small,
            hasConfirmedBacklogSelection: false,
            selectedStarterIDs: [],
            userDefaults: defaults,
            analytics: analytics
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
