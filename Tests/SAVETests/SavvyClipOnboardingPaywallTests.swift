import Foundation
import XCTest
@testable import SAVE

final class SavvyClipOnboardingPaywallTests: XCTestCase {
    // MARK: - Commercial Policy Parity

    func testClipPolicyMatchesAuthoritativeSAVEProAccessPolicy() {
        let clipPolicy = SavvyClipPolicyConfig.default
        XCTAssertEqual(clipPolicy.freeSavedPlaceLimit, SAVEProAccessPolicy.freeSavedPlaceLimit)
        XCTAssertEqual(clipPolicy.freeSavedPlaceLimit, 15)
        XCTAssertEqual(clipPolicy.freeTrialDays, 7)
        XCTAssertFalse(clipPolicy.showsAutomaticLaunchPaywall)
        XCTAssertEqual(clipPolicy.showsAutomaticLaunchPaywall, SAVEProAccessPolicy.showsAutomaticLaunchPaywall)
        XCTAssertEqual(clipPolicy.termsURL, SAVEProAccessPolicy.Legal.termsURL)
        XCTAssertEqual(clipPolicy.privacyURL, SAVEProAccessPolicy.Legal.privacyURL)
        XCTAssertEqual(
            clipPolicy.localizedTermsURL(language: .traditionalChinese)?.absoluteString,
            "https://savvy.jeezlabs.io/terms?lang=zh-Hant"
        )
        XCTAssertEqual(
            clipPolicy.localizedPrivacyURL(language: .japanese)?.absoluteString,
            "https://savvy.jeezlabs.io/privacy?lang=ja"
        )
    }

    // MARK: - Language Resolution

    func testLanguageResolutionHonorsQAArgAndLocaleFallback() {
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: ["--qa-lang=zh-Hant"], preferredLanguages: ["en-US"]),
            .traditionalChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: ["--qa-lang=zh-Hans"], preferredLanguages: ["en-US"]),
            .simplifiedChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: ["--qa-lang=ja"], preferredLanguages: ["en-US"]),
            .japanese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: ["--qa-lang=ko"], preferredLanguages: ["en-US"]),
            .korean
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: ["--qa-lang", "en"], preferredLanguages: ["zh-Hant-TW"]),
            .english
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["zh-Hant-TW"]),
            .traditionalChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["zh_HK"]),
            .traditionalChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["zh-Hans-CN"]),
            .simplifiedChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["zh-CN"]),
            .simplifiedChinese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["ja-JP"]),
            .japanese
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["ko-KR"]),
            .korean
        )
        XCTAssertEqual(
            SavvyClipLanguage.resolved(arguments: [], preferredLanguages: ["fr-FR"]),
            .english
        )
        XCTAssertEqual(SavvyClipLanguage.allCases, [.english, .traditionalChinese, .simplifiedChinese, .japanese, .korean])
        XCTAssertEqual(SavvyClipLanguage.english.toggled, .traditionalChinese)
        XCTAssertEqual(SavvyClipLanguage.traditionalChinese.toggled, .simplifiedChinese)
        XCTAssertEqual(SavvyClipLanguage.simplifiedChinese.toggled, .japanese)
        XCTAssertEqual(SavvyClipLanguage.japanese.toggled, .korean)
        XCTAssertEqual(SavvyClipLanguage.korean.toggled, .english)
    }

    // MARK: - 0-Step Instant Shared Place & Save -> Compact Half-Sheet State Machine

    func testInstantSaveStateTransitionsFromReadyToSavedAndTriggersSKOverlay() {
        var state = SavvyClipInstantSaveState()
        XCTAssertEqual(state.phase, .ready)
        XCTAssertFalse(state.isSaved)
        XCTAssertFalse(state.showsHandoffSheet)
        XCTAssertFalse(state.presentsAppStoreOverlay)

        // 1-tap Save immediately marks saved and presents the compact half-sheet
        state.tapSave()
        XCTAssertEqual(state.phase, .saved)
        XCTAssertTrue(state.isSaved)
        XCTAssertTrue(state.showsHandoffSheet)
        XCTAssertFalse(state.presentsAppStoreOverlay)

        // Tapping Get Savvy triggers native SKOverlay
        state.requestAppStoreOverlay()
        XCTAssertTrue(state.presentsAppStoreOverlay)

        // Dismissing sheet preserves saved state and clears overlay
        state.dismissHandoffSheet()
        XCTAssertTrue(state.isSaved)
        XCTAssertFalse(state.showsHandoffSheet)
        XCTAssertFalse(state.presentsAppStoreOverlay)

        // Initialized directly in handoff-sheet QA state
        let qaSheetState = SavvyClipInstantSaveState(initiallyShowsHandoffSheet: true)
        XCTAssertTrue(qaSheetState.isSaved)
        XCTAssertTrue(qaSheetState.showsHandoffSheet)
        XCTAssertFalse(qaSheetState.presentsAppStoreOverlay)
    }

    func testFeaturedSharedPlaceAndBilingualCopyAreCompleteAndTruthful() {
        let place = SavvyClipSharedPlacePreview.featured
        XCTAssertEqual(place.heroImageName, "ClipHeroCafe")
        XCTAssertEqual(place.name, "Hidden Moon Café")
        XCTAssertNotNil(place.appleMapsURL())
        XCTAssertTrue(place.appleMapsURL()?.absoluteString.contains("maps.apple.com") == true)

        for lang in SavvyClipLanguage.allCases {
            XCTAssertFalse(place.sharerPillText(language: lang).isEmpty)
            XCTAssertFalse(place.districtCategory(language: lang).isEmpty)
            XCTAssertFalse(place.consensusBadgeText(language: lang).isEmpty)
            XCTAssertFalse(place.friendNote(language: lang).isEmpty)

            XCTAssertFalse(SavvyClipInstantCopy.microContext(language: lang).isEmpty)
            XCTAssertFalse(SavvyClipInstantCopy.primarySaveButton(isSaved: false, language: lang).isEmpty)
            XCTAssertFalse(SavvyClipInstantCopy.primarySaveButton(isSaved: true, language: lang).isEmpty)
            XCTAssertFalse(SavvyClipInstantCopy.openInAppleMaps(language: lang).isEmpty)

            let handoffText = [
                SavvyClipHandoffCopy.savedPill(language: lang),
                SavvyClipHandoffCopy.headline(language: lang),
                SavvyClipHandoffCopy.valueLine(language: lang),
                SavvyClipHandoffCopy.getAppCTA(language: lang),
                SavvyClipHandoffCopy.doneButton(language: lang),
            ].joined(separator: " ")

            XCTAssertTrue(handoffText.contains("7"), "Handoff copy (\(lang)) should mention 7-day Savvy Pro trial")
            XCTAssertFalse(handoffText.contains("$6.99"))
            XCTAssertFalse(handoffText.contains("$39.99"))
            XCTAssertFalse(handoffText.localizedCaseInsensitiveContains("AI quota"))
            XCTAssertFalse(handoffText.localizedCaseInsensitiveContains("AI assist"))
            XCTAssertFalse(handoffText.contains("次數"))
            XCTAssertFalse(handoffText.localizedCaseInsensitiveContains("trip planning"))
        }
    }

    // MARK: - QA Launch Arguments

    func testQALaunchModeParsingAndNonInterferenceWithNormalClipLaunch() {
        XCTAssertNil(SavvyClipQALaunchMode.resolve(arguments: ["--uitest-clip-screen", "place-sender"]))
        XCTAssertNil(SavvyClipQALaunchMode.resolve(arguments: []))

        XCTAssertEqual(
            SavvyClipQALaunchMode.resolve(arguments: ["--qa-clip-onboarding", "--qa-lang=en"]),
            .instantPlace(showsHandoffSheet: false, language: .english)
        )
        XCTAssertEqual(
            SavvyClipQALaunchMode.resolve(arguments: ["--qa-clip-onboarding-flow", "--qa-lang=zh-Hant"]),
            .instantPlace(showsHandoffSheet: false, language: .traditionalChinese)
        )
        XCTAssertEqual(
            SavvyClipQALaunchMode.resolve(arguments: ["--qa-clip-paywall", "--qa-lang=en"]),
            .instantPlace(showsHandoffSheet: true, language: .english)
        )
        XCTAssertEqual(
            SavvyClipQALaunchMode.resolve(arguments: ["--qa-clip-paywall-limit", "--qa-lang=zh-Hant"]),
            .instantPlace(showsHandoffSheet: true, language: .traditionalChinese)
        )
        XCTAssertEqual(
            SavvyClipQALaunchMode.resolve(arguments: ["--qa-clip-paywall-onboarding", "--qa-lang=en"]),
            .instantPlace(showsHandoffSheet: true, language: .english)
        )
    }

    // MARK: - Apple HIG App Clip & Editorial Guardrails

    func testAppClipUsesZeroStepInstantPlaceAndCompactHandoffWithoutWizardOrBillingMatrix() throws {
        let files = [
            "SAV-EClip/SavvyClipBrandTheme.swift",
            "SAV-EClip/SavvyClipPaywallModels.swift",
            "SAV-EClip/SavvyClipOnboardingView.swift",
            "SAV-EClip/SavvyClipPaywallView.swift",
        ]

        var combined = ""
        for relative in files {
            let content = try source(at: relative)
            combined += "\n" + content

            // Zero Ink Notebook or retired Atlas/Doodle design tokens
            XCTAssertFalse(content.contains("SaveInkPalette"), "\(relative) must not reference SaveInkPalette")
            XCTAssertFalse(content.contains("SaveInkType"), "\(relative) must not reference SaveInkType")
            XCTAssertFalse(content.contains("SaveInkRough"), "\(relative) must not reference SaveInkRough")
            XCTAssertFalse(content.contains("SaveInkStampMark"), "\(relative) must not reference SaveInkStampMark")
            XCTAssertFalse(content.contains("SaveAtlasPalette"), "\(relative) must not reference SaveAtlasPalette")
            XCTAssertFalse(content.contains("SaveDoodle"), "\(relative) must not reference SaveDoodle")

            // Must stay adaptive Light + Dark (never force light mode)
            XCTAssertFalse(content.contains(".preferredColorScheme(.light)"), "\(relative) must support Light and Dark mode")

            // Never hardcode storefront prices or forbidden copy
            XCTAssertFalse(content.contains("$6.99"), "\(relative) must not hardcode $6.99")
            XCTAssertFalse(content.contains("$39.99"), "\(relative) must not hardcode $39.99")
            XCTAssertFalse(content.localizedCaseInsensitiveContains("AI quota"), "\(relative) must not mention AI quota")
            XCTAssertFalse(content.localizedCaseInsensitiveContains("AI assist"), "\(relative) must not mention AI assist")
            XCTAssertFalse(content.contains("次數"), "\(relative) must not mention 次數")
            XCTAssertFalse(content.localizedCaseInsensitiveContains("trip planning"), "\(relative) must not mention trip planning")

            // Plan A Apple HIG App Clip purity: NO 3-step onboarding wizard and NO full-screen billing matrix
            XCTAssertFalse(content.contains("stepCounterText"), "\(relative) must not contain multi-step onboarding counter")
            XCTAssertFalse(content.contains("Restore Purchases"), "\(relative) must not embed subscription billing matrix inside App Clip")
            XCTAssertFalse(content.contains("0F172E"), "\(relative) must not contain fake dark-navy banner")
            XCTAssertFalse(content.contains("cup.and.saucer.fill"), "\(relative) must not use placeholder SF Symbol hero art")
        }

        // Verify Editorial adaptive palette, real photo hero, SKOverlay handoff, and SAVEProAccessPolicy parity
        XCTAssertTrue(combined.contains("FDEBF2"))
        XCTAssertTrue(combined.contains("181416"))
        XCTAssertTrue(combined.contains("1C1719"))
        XCTAssertTrue(combined.contains("F6F1F3"))
        XCTAssertTrue(combined.contains("F26B7E"))
        XCTAssertTrue(combined.contains("FF7B8E"))
        XCTAssertTrue(combined.contains("177045"))
        XCTAssertTrue(combined.contains("DEF5E8"))
        XCTAssertTrue(combined.contains("ClipHeroCafe"))
        XCTAssertTrue(combined.contains("SKOverlay.AppClipConfiguration(position: .bottom)"))
        XCTAssertTrue(combined.contains("SAVEProAccessPolicy"))
    }

    // MARK: - Helpers

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(at relativePath: String) throws -> String {
        try String(contentsOf: repositoryRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }
}
