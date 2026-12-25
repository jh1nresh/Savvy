import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import SAVE

final class QuickSaveActionQueueTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickSaveActionQueueTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testNormalizedHTTPURLPreservesExplicitAttachmentPunctuationAndRejectsInvalidSchemes() {
        let validCases: [(String, String)] = [
            ("https://www.instagram.com/reel/ABC123/", "https://www.instagram.com/reel/ABC123/"),
            ("  HTTPS://XhsLink.com/a/abc123 ", "https://xhslink.com/a/abc123"),
            ("https://en.wikipedia.org/wiki/Noma_(restaurant)", "https://en.wikipedia.org/wiki/Noma_(restaurant)"),
            ("https://example.com/menu/v2.0!", "https://example.com/menu/v2.0!"),
        ]
        for (raw, expected) in validCases {
            XCTAssertEqual(
                QuickSaveActionQueue.normalizedHTTPURL(from: raw),
                expected,
                "Failed normalizing explicit URL \(raw)"
            )
        }

        let rejectedCases: [String] = [
            "",
            "   ",
            "javascript:alert(1)",
            "file:///etc/passwd",
            "mailto:hello@example.com",
            "https://localhost/place",
            "https://user:pass@example.com/place",
            "Mr.Li",
            "best.bar",
            "https://example.com/with space",
        ]
        for raw in rejectedCases {
            XCTAssertNil(
                QuickSaveActionQueue.normalizedHTTPURL(from: raw),
                "Expected rejection for \(raw)"
            )
        }
    }

    func testFirstHTTPURLExtractsFromMixedSocialTextWithBalancedDelimiters() {
        let proseCases: [(String, String)] = [
            ("台北深夜咖啡廳大推！👉 https://xhslink.com/o/123456789，一定要點布丁", "https://xhslink.com/o/123456789"),
            ("Check this out: https://threads.net/@foodie/post/xyz」", "https://threads.net/@foodie/post/xyz"),
            ("See (https://en.wikipedia.org/wiki/Noma_(restaurant)) for details.", "https://en.wikipedia.org/wiki/Noma_(restaurant)"),
            ("Visit http://maps.google.com/?q=Taipei+101.", "http://maps.google.com/?q=Taipei+101"),
        ]
        for (text, expected) in proseCases {
            XCTAssertEqual(
                QuickSaveActionQueue.firstHTTPURL(in: text),
                expected,
                "Failed extracting URL from prose: \(text)"
            )
        }

        let bareDomainText = "去找 Mr.Li 吃飯，聽說 best.bar 也不錯"
        XCTAssertNil(QuickSaveActionQueue.firstHTTPURL(in: bareDomainText))
    }

    func testBuildItemNeverSilentlyConfirmsAndSeparatesScreenshotState() throws {
        let now = Date(timeIntervalSince1970: 1_734_672_000)

        let urlItem = try QuickSaveActionQueue.buildItem(
            from: QuickSaveCapturedInput(
                urlString: "https://www.instagram.com/p/C9abc/",
                title: "隱藏版拉麵",
                text: "這家叉燒超厚 https://www.instagram.com/p/C9abc/"
            ),
            ownerSubject: "user-1",
            now: now
        )
        XCTAssertTrue(urlItem.isSourceOnly)
        XCTAssertEqual(urlItem.confidence, 0)
        XCTAssertEqual(urlItem.address, "")
        XCTAssertEqual(urlItem.reviewState, "analysis_pending")
        XCTAssertEqual(urlItem.candidateName, "隱藏版拉麵")
        XCTAssertEqual(urlItem.sourceURL, "https://www.instagram.com/p/C9abc/")
        XCTAssertEqual(urlItem.missingInfo, ["Analysis pending", "User confirmation"])
        XCTAssertEqual(urlItem.ownerSubject, "user-1")

        let screenshotItem = try QuickSaveActionQueue.buildItem(
            from: QuickSaveCapturedInput(
                ocrLines: ["興波咖啡 Simple Kaffa", "台北市中正區忠孝東路二段27號", "興波咖啡 Simple Kaffa"]
            ),
            ownerSubject: "user-1",
            now: now
        )
        XCTAssertTrue(screenshotItem.isSourceOnly)
        XCTAssertEqual(screenshotItem.reviewState, "screenshot_source_only")
        XCTAssertNil(screenshotItem.sourceURL)
        XCTAssertEqual(screenshotItem.candidateName, "興波咖啡 Simple Kaffa")
        XCTAssertEqual(
            screenshotItem.sourceText,
            "興波咖啡 Simple Kaffa\n台北市中正區忠孝東路二段27號"
        )

        XCTAssertThrowsError(
            try QuickSaveActionQueue.buildItem(
                from: QuickSaveCapturedInput(urlString: "javascript:void(0)", title: "   ", text: "\n"),
                ownerSubject: nil,
                now: now
            )
        ) { error in
            XCTAssertEqual(error as? QuickSaveError, .emptyContent)
        }
    }

    @MainActor
    func testEnqueuePreservesRichExistingCandidatesAndInteropsWithPendingPlaceImportService() throws {
        let queueURL = tempDir.appendingPathComponent(SAVEProductionConfig.pendingReviewCandidatesFileName)
        let richExisting = PendingReviewCandidate(
            ownerSubject: "user-a",
            candidateName: "Simple Kaffa",
            address: "No. 27, Sec. 2, Zhongxiao E. Rd., Taipei",
            category: "cafe",
            latitude: 25.0439,
            longitude: 121.5293,
            sourceURL: "https://maps.google.com/?cid=123",
            sourceText: "Best coffee",
            evidence: ["Verified map link"],
            confidence: 0.94,
            missingInfo: [],
            savedAt: Date(timeIntervalSince1970: 1_734_670_000),
            isSourceOnly: false,
            reviewState: "ready",
            googlePlaceId: "ChIJ_rich_existing_123",
            openingHours: "10:00–17:00",
            weekdayHours: ["Monday: 10:00–17:00"],
            reservable: true,
            bookingUrl: "https://inline.app/booking/simplekaffa",
            bookingProvider: "inline"
        )
        let otherOwnerExisting = PendingReviewCandidate(
            ownerSubject: "user-b",
            candidateName: "Other User Spot",
            address: "",
            category: "food",
            sourceURL: "https://example.com/other",
            sourceText: nil,
            evidence: [],
            confidence: 0,
            missingInfo: ["Analysis pending"],
            savedAt: Date(timeIntervalSince1970: 1_734_670_100),
            isSourceOnly: true,
            reviewState: "analysis_pending"
        )
        let seedData = try JSONEncoder().encode([richExisting, otherOwnerExisting])
        try seedData.write(to: queueURL, options: [.atomic])

        let quickItem = try QuickSaveActionQueue.buildItem(
            from: QuickSaveCapturedInput(
                text: "超好吃的司康店 https://www.threads.net/@taipei/post/999"
            ),
            ownerSubject: "user-a",
            now: Date(timeIntervalSince1970: 1_734_672_500)
        )
        try QuickSaveActionQueue.enqueue(quickItem, to: queueURL) {}

        let importService = PendingPlaceImportService(overrideContainerURL: tempDir)
        let consumedForA = importService.consumePendingReviewCandidates(ownerSubject: "user-a")
        XCTAssertEqual(consumedForA.count, 2)

        // Existing rich candidate kept all extended fields intact (no silent field stripping).
        let decodedRich = try XCTUnwrap(consumedForA.first(where: { $0.candidateName == "Simple Kaffa" }))
        XCTAssertEqual(decodedRich.googlePlaceId, "ChIJ_rich_existing_123")
        XCTAssertEqual(decodedRich.latitude, 25.0439)
        XCTAssertEqual(decodedRich.longitude, 121.5293)
        XCTAssertEqual(decodedRich.openingHours, "10:00–17:00")
        XCTAssertEqual(decodedRich.bookingUrl, "https://inline.app/booking/simplekaffa")
        XCTAssertFalse(decodedRich.isSourceOnly)

        // Newly appended quick-save item decoded cleanly as analysis_pending source clue.
        let decodedQuick = try XCTUnwrap(consumedForA.first(where: { $0.sourceURL == "https://www.threads.net/@taipei/post/999" }))
        XCTAssertTrue(decodedQuick.isSourceOnly)
        XCTAssertEqual(decodedQuick.reviewState, "analysis_pending")
        XCTAssertEqual(decodedQuick.ownerSubject, "user-a")
        XCTAssertTrue(decodedQuick.missingInfo.contains("Analysis pending"))

        // Other account's pending candidate remained isolated and untouched.
        let consumedForB = importService.consumePendingReviewCandidates(ownerSubject: "user-b")
        XCTAssertEqual(consumedForB.map(\.candidateName), ["Other User Spot"])
    }

    func testEnqueueFailsClosedOnCorruptedQueueAndPreservesOriginalBytes() throws {
        let queueURL = tempDir.appendingPathComponent(SAVEProductionConfig.pendingReviewCandidatesFileName)
        let corruptPayloads = [
            Data("{not-valid-json".utf8),
            Data("{\"unexpected\":\"object-root\"}".utf8),
        ]
        let item = try QuickSaveActionQueue.buildItem(
            from: QuickSaveCapturedInput(urlString: "https://example.com/spot"),
            ownerSubject: "user-a"
        )
        for payload in corruptPayloads {
            try payload.write(to: queueURL, options: [.atomic])
            XCTAssertThrowsError(try QuickSaveActionQueue.enqueue(item, to: queueURL) {}) { error in
                XCTAssertEqual(error as? QuickSaveError, .corruptedQueue)
            }
            XCTAssertEqual(try Data(contentsOf: queueURL), payload)
        }
    }

    func testEnqueueAbortsWithoutWritingWhenSessionChangesInsideCoordinatedWrite() throws {
        let queueURL = tempDir.appendingPathComponent(SAVEProductionConfig.pendingReviewCandidatesFileName)
        let item = try QuickSaveActionQueue.buildItem(
            from: QuickSaveCapturedInput(urlString: "https://example.com/spot"),
            ownerSubject: "user-a"
        )
        XCTAssertThrowsError(
            try QuickSaveActionQueue.enqueue(item, to: queueURL) {
                throw ShareAnalysisError.sessionChanged
            }
        ) { error in
            XCTAssertEqual(error as? QuickSaveError, .sessionChanged)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: queueURL.path))
    }

    @MainActor
    func testSavedAddExposesAllFourSourcesAndIsolatesManualDrafts() {
        XCTAssertEqual(SaveCaptureAddSource.allCases, [.link, .manual, .photo, .list])

        var state = SaveCaptureDraftState(
            link: "https://www.instagram.com/p/demo/",
            manual: "興波咖啡 台北",
            photo: "Simple Kaffa",
            list: "https://maps.app.goo.gl/list123",
            selectedSource: .manual
        )
        XCTAssertEqual(state.initialSavedAddSource, .manual)
        XCTAssertEqual(state.text(for: .link), "https://www.instagram.com/p/demo/")
        XCTAssertEqual(state.text(for: .manual), "興波咖啡 台北")
        XCTAssertEqual(state.text(for: .photo), "Simple Kaffa")
        XCTAssertEqual(state.text(for: .list), "https://maps.app.goo.gl/list123")

        // Editing or clearing manual draft must never mutate external link storage.
        var assistantLink: String? = "https://www.instagram.com/p/demo/"
        var onboardingClue = "Backup clue"
        let previousLink = assistantLink ?? onboardingClue
        state.update("阜杭豆漿 台北", for: .manual)
        SaveCaptureDraftState.syncExternalLinkDraft(
            previousLink: previousLink,
            nextLink: state.text(for: .link),
            assistantCaptureLink: &assistantLink,
            pendingOnboardingClue: &onboardingClue
        )
        XCTAssertEqual(assistantLink, "https://www.instagram.com/p/demo/")
        XCTAssertEqual(onboardingClue, "Backup clue")
        XCTAssertEqual(state.text(for: .manual), "阜杭豆漿 台北")
        XCTAssertEqual(state.initialSavedAddSource, .manual)

        // Clearing submitted manual draft leaves link/photo/list intact and resets reopen tab to .link.
        state.clear(.manual)
        XCTAssertEqual(state.text(for: .manual), "")
        XCTAssertEqual(state.text(for: .link), "https://www.instagram.com/p/demo/")
        XCTAssertEqual(state.text(for: .photo), "Simple Kaffa")
        XCTAssertEqual(state.text(for: .list), "https://maps.app.goo.gl/list123")
        XCTAssertEqual(state.initialSavedAddSource, .link)

        // Whitespace-only manual draft falls back to .link on reopen.
        state.selectSource(.manual)
        state.update("   \n\t ", for: .manual)
        XCTAssertEqual(state.initialSavedAddSource, .link)

        state.clearAll()
        for src in SaveCaptureAddSource.allCases {
            XCTAssertEqual(state.text(for: src), "")
        }
    }

    @MainActor
    func testContentViewOpenDrawerSkipsMapResetOnlyForInlineSavedAdd() {
        let targets: [DrawerLaunchTarget] = [.ask, .addLink, .saved, .review]
        let modes: [SaveCaptureInitialMode] = [.standard, .savedAdd, .photoPicker, .emptyClipboardFeedback]

        for target in targets {
            for mode in modes {
                let expected = !(target == .addLink && mode == .savedAdd)
                XCTAssertEqual(
                    ContentView.shouldResetMapDrawerOnOpen(target: target, captureMode: mode),
                    expected,
                    "Unexpected reset decision for target=\(target) mode=\(mode)"
                )
            }
        }
    }

    @MainActor
    func testSavedAddInlineMountRendersAllSourcesWithoutMainThreadStackOverflow() throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "Requires a simulator UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "capture-stack-proof.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        for selected in SaveCaptureAddSource.allCases {
            var draft = SaveCaptureDraftState(
                link: selected == .link ? "https://www.threads.com/@foodie/post/123" : "",
                manual: selected == .manual ? "興波咖啡 台北" : "",
                photo: selected == .photo ? "Fika Fika Cafe" : "",
                list: selected == .list ? "https://maps.app.goo.gl/abc123" : "",
                selectedSource: selected
            )
            let binding = Binding<SaveCaptureDraftState>(get: { draft }, set: { draft = $0 })
            // Mirror LivePlanningMapRoot's deep inline glass-dock nesting (ZStack + AnyView + padding + clipShape).
            let view = ZStack(alignment: .bottom) {
                Color.clear
                VStack(spacing: 0) {
                    AnyView(
                        SaveCaptureFlowView(
                            tripName: nil,
                            initialText: "",
                            existingPlaces: [],
                            onDraftChange: { _ in },
                            onImport: { _ in [] },
                            onSaveGoogleTakeoutImport: { _ in
                                GoogleTakeoutSaveSummary(saved: 0, skippedDuplicates: 0, reviewDrafts: 0)
                            },
                            onComplete: { _ in },
                            onCancel: {},
                            onSearchNearby: {},
                            initialMode: .savedAdd,
                            savedAddDrafts: binding
                        )
                        .environment(\.appLanguageSettings, language)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .padding(14)
            }

            let host = UIHostingController(rootView: view)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.isHidden = false
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.height, 0, "Inline .savedAdd must lay out cleanly for source=\(selected)")
            window.isHidden = true
            window.rootViewController = nil
        }
#endif
    }
}
