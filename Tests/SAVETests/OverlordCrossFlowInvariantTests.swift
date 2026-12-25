#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import CoreLocation
import Foundation
import XCTest
@testable import SAVE

/// Overlord Gate 2 cross-PR grief, degenerate-state, and monotonic replay-seed suite.
///
/// Freezes cross-PR interactions across:
/// - #750 + #751: OCR heuristics, video frame merging, and Shortcuts confirmation under hostile Unicode/watermark/branch inputs
/// - #739 + #740 + #742 + #745 + #747: Friends overlay quick-scope consistency, venue mute identity conservation, and coordinate safety
/// - #743 + #746 + #748 + #744: Multi-source capture draft isolation, Savvy AI companion route matching, and Passport birthday clamping
@MainActor
final class OverlordCrossFlowInvariantTests: XCTestCase {
    // MARK: - Replay Seed 1 (Cross-PR #750 x #751): Zero-width invisible Unicode grief

    /// Replay seed for Overlord Defect #1:
    /// Social copy-paste and Vision OCR lines containing zero-width formatters
    /// (\u{200B}, \u{200C}, \u{200D}, \u{FEFF}, \u{2060}, \u{00AD}) must not:
    /// 1. drop paired uppercase brands ("FUGLEN\u{200B}") or CJK landmarks ("\u{200B}台北 101"),
    /// 2. duplicate the same venue across video frames in `SocialMovieAnalysis.candidates(in:)`,
    /// 3. break `ScreenshotMapConfirmation.supportsConfirmation` / `proposedPin` canonical matching.
    func testOverlordSeed01ZeroWidthUnicodePreservesOCRVideoDedupAndShortcutsConfirmation() async throws {
        let invisibleChars = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{2060}", "\u{00AD}"]

        for ch in invisibleChars {
            let paired = SocialOCRCandidateHeuristics.visualCandidates(from: [
                "FUGLEN\(ch)",
                "\(ch)SPECIALTY COFFEE",
            ])
            XCTAssertEqual(
                paired.map(\.name),
                ["FUGLEN"],
                "Zero-width scalar U+\(String(ch.unicodeScalars.first!.value, radix: 16, uppercase: true)) must not drop paired uppercase brand"
            )
            XCTAssertEqual(paired.first?.reviewCategory(fallback: "attraction"), "cafe")

            let landmark = SocialOCRCandidateHeuristics.visualCandidates(from: [
                "\(ch)台北 101\(ch)",
            ])
            XCTAssertEqual(
                landmark.map(\.name),
                ["台北 101"],
                "Zero-width scalar must not break CJK landmark extraction"
            )

            // Video multi-frame dedup: frame 1 clean + frame 2 with zero-width formatter must coalesce to 1 detection.
            let frames = [
                SocialMovieAnalysis.Frame(seconds: 0.5, lines: ["FUGLEN", "SPECIALTY COFFEE"]),
                SocialMovieAnalysis.Frame(seconds: 1.5, lines: ["FUGLEN\(ch)", "106台北市大安區忠孝東路四段100號"]),
            ]
            let merged = SocialMovieAnalysis.candidates(in: frames)
            XCTAssertEqual(
                merged.count,
                1,
                "Video frame merge must coalesce identical venue names separated only by invisible Unicode"
            )
            XCTAssertEqual(merged.first?.place.name, "FUGLEN")
            XCTAssertEqual(merged.first?.place.address, "106台北市大安區忠孝東路四段100號")
            XCTAssertEqual(merged.first?.place.reviewCategory(fallback: "attraction"), "cafe")
        }

        // Shortcuts confirmation: invisible formatter in persisted candidate name must still match real canonical landmark.
        let store = CanonicalSocialConsensusStore.shared
        await store.waitForBundledSnapshot()
        let matches = store.screenshotMatches(named: "南機場夜市")
        XCTAssertFalse(matches.isEmpty, "Bundled snapshot must include canonical 南機場夜市 fixture")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("overlord-zws-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = SaveLocalVaultService(overrideVaultURL: file)
        let pending = PendingReviewCandidate(
            ownerSubject: nil,
            candidateName: "南機場夜市\u{200B}",
            address: "",
            category: "attraction",
            sourceURL: "",
            sourceText: "南機場夜市\u{200B}",
            evidence: ["OCR fixture"],
            confidence: 0.5,
            missingInfo: [],
            savedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        _ = try vault.saveReviewCandidate(pending)
        let savedCandidate = try XCTUnwrap(try vault.reviewCandidates(belongingTo: nil).first)
        let proposed = ScreenshotMapConfirmation.proposedPin(for: savedCandidate, matches: matches)
        XCTAssertNotNil(proposed, "Invisible zero-width character must not break canonical pin matching")
        XCTAssertEqual(proposed?.name, "南機場夜市")
    }

    // MARK: - Replay Seed 2 (Cross-PR #750 x #751): Monotonic OCR golden corpus & multi-branch safety

    func testOverlordSeed02MonotonicOCRGoldenCorpusAndMultiFrameCategoryIsolation() {
        struct OCRCase {
            let label: String
            let lines: [String]
            let expectedNames: [String]
            let expectedFirstCategory: String?
        }

        let cases: [OCRCase] = [
            .init(
                label: "CJK Korean lodging (PR #750 P2)",
                lines: ["부산 호텔 라온", "해운대 근처", "rooftop view"],
                expectedNames: ["부산 호텔 라온"],
                expectedFirstCategory: nil
            ),
            .init(
                label: "CJK Japanese lodging prefix",
                lines: ["ホテル日航大阪", "心斎橋駅直結"],
                expectedNames: ["ホテル日航大阪"],
                expectedFirstCategory: nil
            ),
            .init(
                label: "Brand + descriptor (PR #750 P2)",
                lines: ["FUGLEN", "SPECIALTY COFFEE"],
                expectedNames: ["FUGLEN"],
                expectedFirstCategory: "cafe"
            ),
            .init(
                label: "Cocktail bar descriptor not promoted as venue (PR #751 P2)",
                lines: ["SPEAKEASY", "Cocktail Bar"],
                expectedNames: ["SPEAKEASY"],
                expectedFirstCategory: "bar"
            ),
            .init(
                label: "Title-case cover with intervening city + descriptor",
                lines: ["Din Tai Fung", "Taipei", "Michelin Star Restaurant"],
                expectedNames: ["Din Tai Fung"],
                expectedFirstCategory: "food"
            ),
            .init(
                label: "Menu prices, ratings, and UI chrome never promoted",
                lines: ["午間套餐 NT$2,880 / 套", "餐點：4.8/5", "Follow", "View profile", "Open app", "Link in bio"],
                expectedNames: [],
                expectedFirstCategory: nil
            ),
            .init(
                label: "Generic single-word descriptors never promoted alone",
                lines: ["Specialty Coffee", "Cocktail Bar", "Fine Dining Restaurant", "咖啡店"],
                expectedNames: [],
                expectedFirstCategory: nil
            ),
        ]

        for item in cases {
            let results = SocialOCRCandidateHeuristics.visualCandidates(from: item.lines)
            XCTAssertEqual(results.map(\.name), item.expectedNames, "Failed corpus case: \(item.label)")
            if let expectedCategory = item.expectedFirstCategory {
                XCTAssertEqual(
                    results.first?.reviewCategory(fallback: "attraction"),
                    expectedCategory,
                    "Unexpected category for corpus case: \(item.label)"
                )
            }
        }

        // Bounded OCR evidence retention when an opening-hours line separates venue and address (PR #750 P2).
        let interveningHoursLines = [
            "FUGLEN",
            "SPECIALTY COFFEE",
            "Open daily 08:00-20:00",
            "台北市大安區仁愛路四段100號",
        ]
        let persisted = ScreenshotPromptCaptureClient.localCandidates(
            interveningHoursLines,
            note: "Save for weekend",
            ownerSubject: nil
        )
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted[0].candidateName, "FUGLEN")
        let persistedSource = persisted[0].sourceText ?? ""
        XCTAssertTrue(
            persistedSource.contains("台北市大安區仁愛路四段100號"),
            "Bounded OCR context must retain non-adjacent address separated by opening hours"
        )
        XCTAssertTrue(persistedSource.contains("Save for weekend"))

        // Multi-frame video merge must never leak descriptors across distinct venues or branches.
        let multiBranchFrames = [
            SocialMovieAnalysis.Frame(seconds: 0.4, lines: ["TULA", "106台北市大安區忠孝東路四段100號"]),
            SocialMovieAnalysis.Frame(seconds: 1.2, lines: ["TULA", "110台北市信義區松仁路28號"]),
            SocialMovieAnalysis.Frame(seconds: 2.0, lines: ["TULA", "Cocktail Bar"]),
            SocialMovieAnalysis.Frame(seconds: 2.8, lines: ["台北 101"]),
        ]
        let multiBranch = SocialMovieAnalysis.candidates(in: multiBranchFrames)
        XCTAssertEqual(multiBranch.count, 3, "Two distinct branches + Taipei 101 must remain separate")
        XCTAssertEqual(multiBranch[2].place.name, "台北 101")
        XCTAssertEqual(multiBranch[2].place.reviewCategory(fallback: "attraction"), "attraction")
    }

    // MARK: - Replay Seed 3 (Cross-PR #739 x #740 x #745 x #747): Friends overlay quick-scope & mute conservation

    func testOverlordSeed03FriendsOverlayQuickScopeDisplayAndCrossTypeMuteConservation() {
        // Every non-.all quick scope must resolve to .all whenever friends overlay is active,
        // and preserve the user's selected scope when friends overlay is inactive.
        for scope in LiveMapQuickScope.allCases {
            XCTAssertEqual(
                LiveInteractiveMapSurface.effectiveQuickScope(scope, showingFriends: true),
                .all,
                "Friends overlay must override \(scope) to .all"
            )
            XCTAssertEqual(
                LiveInteractiveMapSurface.effectiveQuickScope(scope, showingFriends: false),
                scope,
                "Inactive friends overlay must preserve \(scope)"
            )
        }

        // Cross-type 7-day mute identity conservation (PR #740 P2):
        // Same canonical Google Place ID or provider ID produces identical mute UUID across friend and personal Place models,
        // regardless of leading/trailing whitespace.
        let friendPoint = SaveFriendReminderPoint(
            latitude: 25.0330,
            longitude: 121.5654,
            coordinate_system: .wgs84,
            location_provider: .googlePlaces,
            google_place_id: "  ChIJ_shared_venue_123  ",
            provider_place_id: nil
        )
        let personalPlace = Place(
            id: UUID(),
            name: "Shared Venue",
            address: "Taipei",
            latitude: 25.0330,
            longitude: 121.5654,
            googlePlaceId: "ChIJ_shared_venue_123",
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            coordinateSystem: .wgs84,
            locationProvider: .googlePlaces,
            providerPlaceId: nil,
            providerMapUrl: nil,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertEqual(
            friendPoint.venueKey.map(SaveFriendReminderPoint.muteID(key:)),
            SaveFriendReminderPoint.muteID(for: personalPlace),
            "Personal and friend reminders must share identical venue mute UUID"
        )

        // Degenerate coordinates (NaN / Inf / out-of-range) must never produce a geoPoint.
        for (lat, lon) in [(Double.nan, 121.5), (25.0, Double.infinity), (91.0, 121.5), (25.0, -181.0)] {
            let bad = SaveFriendReminderPoint(
                latitude: lat,
                longitude: lon,
                coordinate_system: .wgs84,
                location_provider: .googlePlaces,
                google_place_id: "ChIJ_bad_coord"
            )
            XCTAssertNil(bad.geoPoint(owner: "user-1"), "Invalid coordinate (\(lat), \(lon)) must not create a geofence")
        }
    }

    // MARK: - Replay Seed 4 (Cross-PR #743 x #744 x #748): Capture drafts, AI companion, Passport boundaries

    func testOverlordSeed04CaptureDraftIsolationAICompanionAndPassportBoundaries() {
        // Multi-source capture draft isolation: editing list/photo must never clobber link draft,
        // and dismissing/reopening must restore the active non-empty source.
        var state = SaveCaptureDraftState()
        state.update("https://instagram.com/p/abc", for: .link)
        state.update("https://maps.app.goo.gl/list123", for: .list)
        state.update("OCR photo note", for: .photo)
        XCTAssertEqual(state.text(for: .link), "https://instagram.com/p/abc")
        XCTAssertEqual(state.text(for: .list), "https://maps.app.goo.gl/list123")
        XCTAssertEqual(state.text(for: .photo), "OCR photo note")
        XCTAssertEqual(state.initialSavedAddSource, .photo)

        state.clear(.photo)
        XCTAssertEqual(state.text(for: .photo), "")
        XCTAssertEqual(state.text(for: .list), "https://maps.app.goo.gl/list123")
        XCTAssertEqual(state.text(for: .link), "https://instagram.com/p/abc")
        XCTAssertEqual(state.initialSavedAddSource, .link)

        state.clearAll()
        for src in SaveCaptureAddSource.allCases {
            XCTAssertEqual(state.text(for: src), "")
        }

        // Savvy AI Companion mode wraparound across negative and large steps + error-turn exclusion.
        for mode in SavvyAIMode.allCases {
            XCTAssertEqual(mode.shifted(SavvyAIMode.allCases.count), mode)
            XCTAssertEqual(mode.shifted(-SavvyAIMode.allCases.count), mode)
            XCTAssertEqual(mode.shifted(1).shifted(-1), mode)
        }
        let placeID = UUID()
        let savedPlace = Place(
            id: placeID,
            name: "Fika Fika Cafe",
            address: "Taipei",
            latitude: 25.0522,
            longitude: 121.5220,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            coordinateSystem: .wgs84,
            locationProvider: nil,
            providerPlaceId: nil,
            providerMapUrl: nil,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let savedByID = [placeID: savedPlace]
        let okTurn = LiveUnifiedSearchChatTurn(role: .assistant, text: "Try this", matchedPlaceIDs: [placeID, placeID, UUID()])
        XCTAssertEqual(SavvyAIDayRoute.matches(okTurn, in: savedByID).map(\.id), [placeID], "Must deduplicate and ignore unknown IDs")

        let errorTurn = LiveUnifiedSearchChatTurn(role: .assistant, text: "Error", matchedPlaceIDs: [placeID], isError: true)
        XCTAssertTrue(SavvyAIDayRoute.matches(errorTurn, in: savedByID).isEmpty, "Error turns must never emit route stops")

        let userTurn = LiveUnifiedSearchChatTurn(role: .user, text: "Hi", matchedPlaceIDs: [placeID])
        XCTAssertTrue(SavvyAIDayRoute.matches(userTurn, in: savedByID).isEmpty, "User turns must never emit route stops")

        // PassportDetails.Birthday leap-year & clamping boundaries (PR #748).
        let today = PassportDetails.Birthday(year: 2026, month: 12, day: 25)
        XCTAssertEqual(PassportDetails.Birthday(year: 2000, month: 2, day: 29).daysInMonth(), 29)
        XCTAssertEqual(PassportDetails.Birthday(year: 1900, month: 2, day: 1).daysInMonth(), 28)
        XCTAssertEqual(PassportDetails.Birthday(year: 2024, month: 2, day: 31).clamped(to: today), .init(year: 2024, month: 2, day: 29))
        XCTAssertEqual(PassportDetails.Birthday(year: 2025, month: 2, day: 31).clamped(to: today), .init(year: 2025, month: 2, day: 28))
        XCTAssertEqual(PassportDetails.Birthday(year: 2099, month: 1, day: 1).clamped(to: today), today)
        XCTAssertEqual(PassportDetails.Birthday(year: 1800, month: 0, day: 0).clamped(to: today), .init(year: 1900, month: 1, day: 1))
    }
}

#endif
