#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import CoreLocation
import Foundation
import SwiftUI
import UIKit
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

    // MARK: - PR #755 Overlord Gate 2 Replay Seeds & 100x Hot-Path Proofs

    /// Replay Seed 5 (PR #755): Narrow-screen & hostile-width 2-pill rit3zh dock invariants.
    func testOverlordPR755Seed05DockMetricsNarrowScreensAndHostileWidths() {
        let screenWidths: [CGFloat] = [320, 375, 393, 430] // SE, mini, 14 Pro, Pro Max
        for screenW in screenWidths {
            let rowW = screenW - LiveExpandableDockMetrics.horizontalInset * 2
            let collapsed = LiveExpandableDockMetrics.collapsedTabsWidth(rowWidth: rowW)
            let expanded = LiveExpandableDockMetrics.expandedToolsWidth(rowWidth: rowW)
            XCTAssertGreaterThan(collapsed, 0, "Collapsed tabs width must be positive on \(screenW)pt screen")
            XCTAssertGreaterThan(expanded, 0, "Expanded tools width must be positive on \(screenW)pt screen")
            // Exact non-overflowing row sums:
            XCTAssertEqual(
                collapsed + LiveExpandableDockMetrics.barGap + LiveExpandableDockMetrics.pairedAccessoryWidth,
                rowW,
                accuracy: 0.01,
                "Collapsed 2-pill dock must fit exact rowWidth on \(screenW)pt screen"
            )
            XCTAssertEqual(
                LiveExpandableDockMetrics.barHeight * 2 + LiveExpandableDockMetrics.barGap * 2 + expanded,
                rowW,
                accuracy: 0.01,
                "Expanded 3-pill dock must fit exact rowWidth on \(screenW)pt screen"
            )
            // 4 tabs inside left pill stay >= 40pt each even on 320pt SE.
            XCTAssertGreaterThanOrEqual(collapsed / 4.0, 41.0, "4-tab pill must not crowd below 41pt/tab on \(screenW)pt")
        }

        // Minimum floor (260pt) and hostile degenerate widths must remain finite, positive, and non-overflowing.
        for hostile: CGFloat in [-500, -1, 0, 100, 259, 260, .nan, .infinity, -.infinity] {
            let collapsed = LiveExpandableDockMetrics.collapsedTabsWidth(rowWidth: hostile)
            let expanded = LiveExpandableDockMetrics.expandedToolsWidth(rowWidth: hostile)
            XCTAssertTrue(collapsed.isFinite && collapsed >= 138)
            XCTAssertTrue(expanded.isFinite && expanded >= 116)
        }
        // At exact 260pt floor, expanded non-paired fallback (116) + 2*62 + 2*10 == 260 (zero 4pt overflow).
        XCTAssertEqual(
            LiveExpandableDockMetrics.expandedToolsWidth(rowWidth: 260)
                + LiveExpandableDockMetrics.barHeight * 2
                + LiveExpandableDockMetrics.barGap * 2,
            260,
            accuracy: 0.01
        )
    }

    /// Replay Seed 6 (PR #755): Wallet Cascade collapsed-card hit-test slot occlusion & lip consistency.
    /// Freezes the live Simulator UI bug caught in `testSavedPlaceCardsStackExpandAndReturnToTheSamePlace`:
    /// collapsed non-trailing cards must expose `visibleSlotHeight == lip` so center taps (`lip / 2`)
    /// land strictly above the next card's top edge (`lip`), never intercepted by the higher-zIndex neighbor.
    func testOverlordPR755Seed06WalletCascadeCollapsedSlotPreventsNeighborOcclusion() {
        let cardSize = LiveSavedCardLayoutMath.cardSize(containerWidth: 393)
        let lip: CGFloat = LiveSavedCardLayoutMath.defaultCascadeLip

        // 3 cards, index 0 focused -> card 1 is collapsed and covered below y=lip by card 2.
        let slot0 = LiveSavedCardLayoutMath.visibleSlotHeight(index: 0, focusedIndex: 0, count: 3, cardHeight: cardSize.height, lip: lip)
        let slot1 = LiveSavedCardLayoutMath.visibleSlotHeight(index: 1, focusedIndex: 0, count: 3, cardHeight: cardSize.height, lip: lip)
        let slot2 = LiveSavedCardLayoutMath.visibleSlotHeight(index: 2, focusedIndex: 0, count: 3, cardHeight: cardSize.height, lip: lip)
        XCTAssertEqual(slot0, cardSize.height, accuracy: 0.01, "Focused card exposes full height")
        XCTAssertEqual(slot1, lip, accuracy: 0.01, "Collapsed non-trailing card slot must equal lip so center tap is unoccluded")
        XCTAssertLessThan(slot1 * 0.5, lip, "Center of collapsed card hit-target must lie strictly above next card")
        XCTAssertEqual(slot2, cardSize.height, accuracy: 0.01, "Trailing card is unoccluded and exposes full height")

        // Single-card & huge-lip / hostile NaN boundaries stay finite and consistent across cascadeCardY & visibleSlotHeight.
        for badLip: CGFloat in [-20, 0, 10, 78, 500, .nan, .infinity] {
            let slot = LiveSavedCardLayoutMath.visibleSlotHeight(index: 0, focusedIndex: 1, count: 3, cardHeight: cardSize.height, lip: badLip)
            XCTAssertTrue(slot.isFinite && slot >= 44 && slot <= cardSize.height - 16)
            let y0 = LiveSavedCardLayoutMath.cascadeCardY(index: 0, focusedIndex: 1, count: 3, cardHeight: cardSize.height, lip: badLip)
            let y1 = LiveSavedCardLayoutMath.cascadeCardY(index: 1, focusedIndex: 1, count: 3, cardHeight: cardSize.height, lip: badLip)
            XCTAssertEqual(y1 - y0, slot, accuracy: 0.01, "cascadeCardY spacing must match visibleSlotHeight even for extreme lip=\(badLip)")
        }
    }

    /// Replay Seed 7 (PR #755): SavvyAIModeWheelPhysics large-finite Int-overflow grief,
    /// RightEdgeMorphingEarShape non-finite rect/fillet safety, and 4-source capture draft isolation.
    func testOverlordPR755Seed07WheelOverflowEarHostileRectsAndCaptureDraftFourSourceIsolation() {
        // Large finite CGFloat offsets must NEVER trap on Int(wheelOffset.rounded()) and must preserve
        // ULP-safe modulo consistency (`abs(wrappedDistance(nearestIndex)) <= 0.5`, never flipping to -2.0).
        for hostileOffset: CGFloat in [1e20, -1e20, CGFloat.greatestFiniteMagnitude, -CGFloat.greatestFiniteMagnitude, .nan, .infinity, -.infinity] {
            let idx = SavvyAIModeWheelPhysics.nearestIndex(for: hostileOffset)
            XCTAssertTrue((0..<SavvyAIMode.allCases.count).contains(idx))
            let d = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: idx, wheelOffset: hostileOffset)
            XCTAssertTrue(d.isFinite)
            if hostileOffset.isFinite {
                XCTAssertLessThanOrEqual(
                    abs(d),
                    0.5,
                    "wrappedDistance for nearestIndex must stay within 0.5 of center (got \(d) for \(hostileOffset))"
                )
            }
        }
        // Extreme count near Int.max must NEVER SIGTRAP on `(rem + count) % count` overflow.
        XCTAssertEqual(SavvyAIModeWheelPhysics.nearestIndex(for: 1.0, count: Int.max), 1)
        XCTAssertEqual(SavvyAIModeWheelPhysics.nearestIndex(for: 9223372036854774784.0, count: Int.max), 9223372036854774784)
        XCTAssertEqual(SavvyAIModeWheelPhysics.nearestIndex(for: -1.0, count: Int.max), Int.max - 1)
        // Negative/NaN maxMomentumSteps or infinite itemSpacing must never invert clamp bounds or produce NaN.
        for badMax: CGFloat in [-5, 0, .nan, .infinity] {
            let snapped = SavvyAIModeWheelPhysics.projectedSnapOffset(
                dragStartOffset: 1,
                translationHeight: -120,
                predictedEndTranslationHeight: -400,
                maxMomentumSteps: badMax
            )
            XCTAssertTrue(snapped.isFinite)
        }
        XCTAssertTrue(
            SavvyAIModeWheelPhysics.projectedSnapOffset(
                dragStartOffset: 1,
                translationHeight: -100,
                predictedEndTranslationHeight: -200,
                itemSpacing: .infinity
            ).isFinite
        )

        // RightEdgeMorphingEarShape must return an empty path for non-finite rects (including maxX/maxY overflow)
        // and finite paths for hostile fillets.
        for badRect in [
            CGRect(x: CGFloat(0), y: CGFloat(0), width: CGFloat.infinity, height: CGFloat(240)),
            CGRect(x: CGFloat(0), y: CGFloat(0), width: CGFloat(58), height: CGFloat.infinity),
            CGRect(x: CGFloat.nan, y: CGFloat(0), width: CGFloat(58), height: CGFloat(240)),
            CGRect(x: CGFloat(0), y: CGFloat.infinity, width: CGFloat(58), height: CGFloat(240)),
            CGRect(x: CGFloat(0), y: CGFloat(0), width: CGFloat(-10), height: CGFloat(240)),
            CGRect(x: CGFloat(1e308), y: CGFloat(1e308), width: CGFloat(1e308), height: CGFloat(1e308)),
        ] {
            XCTAssertTrue(RightEdgeMorphingEarShape(progress: 1).path(in: badRect).isEmpty)
        }
        let hostileFillets = RightEdgeMorphingEarShape(progress: 1, cornerRadius: .nan, topFillet: .infinity, bottomFillet: -10)
            .path(in: CGRect(x: 0, y: 0, width: 58, height: 240))
            .boundingRect
        XCTAssertTrue(hostileFillets.minX.isFinite && hostileFillets.maxX.isFinite && hostileFillets.minY.isFinite && hostileFillets.maxY.isFinite)

        // 4-source capture draft isolation including `.manual`.
        var drafts = SaveCaptureDraftState()
        drafts.update("https://ig.com/p/1", for: .link)
        drafts.update("Din Tai Fung Taipei", for: .manual)
        drafts.update("OCR clue", for: .photo)
        drafts.update("https://maps.app.goo.gl/abc", for: .list)
        XCTAssertEqual(drafts.text(for: .link), "https://ig.com/p/1")
        XCTAssertEqual(drafts.text(for: .manual), "Din Tai Fung Taipei")
        XCTAssertEqual(drafts.text(for: .photo), "OCR clue")
        XCTAssertEqual(drafts.text(for: .list), "https://maps.app.goo.gl/abc")
        drafts.clear(.manual)
        XCTAssertEqual(drafts.text(for: .manual), "")
        XCTAssertEqual(drafts.text(for: .link), "https://ig.com/p/1")
        XCTAssertEqual(drafts.text(for: .photo), "OCR clue")
        XCTAssertEqual(drafts.text(for: .list), "https://maps.app.goo.gl/abc")
    }

    /// Replay Seed 8 (PR #755): SavedPullToRefreshModel rapid pull/cancel/double-refresh/NaN fuzzer,
    /// iOS 17 SavedLegacyOverscrollAnchor real UIScrollView attachment, and Friends unfollow-while-loading race.
    func testOverlordPR755Seed08PTRModelFuzzLegacyScrollAnchorAndFriendsUnfollowRace() async {
        // 1. 200-step deterministic seeded fuzzer on SavedPullToRefreshState (including NaN/Inf/negative).
        var rng: UInt64 = 0x5A77_0755_BEEF_CAFE
        func nextUnit() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
        var ptr = SavedPullToRefreshState()
        for step in 0..<200 {
            let roll = nextUnit()
            let dist: CGFloat = switch step % 11 {
            case 0: .nan
            case 1: .infinity
            case 2: -.infinity
            case 3: -40
            default: CGFloat(roll * 160 - 20)
            }
            let dragging = nextUnit() > 0.35
            let event = ptr.updateOverscroll(dist, isDragging: dragging)
            if event == .triggerRefresh || (nextUnit() < 0.15 && ptr.isRefreshing) {
                if nextUnit() < 0.5 { ptr.finishRefresh() } else { ptr.cancel() }
            } else if nextUnit() < 0.2 {
                if ptr.handleDragEnded() == .triggerRefresh {
                    ptr.finishRefresh()
                }
            }
            XCTAssertTrue(ptr.pullDistance.isFinite && ptr.pullDistance >= 0)
            XCTAssertTrue((0...1).contains(ptr.progress))
            XCTAssertTrue((0...1).contains(ptr.stageOpacity))
            XCTAssertTrue(ptr.stageScale.isFinite && ptr.stageScale > 0)
            XCTAssertTrue(ptr.stageOffsetY.isFinite)
        }

        // 2. SavedPullToRefreshModel double-refresh guard + rapid cancel during in-flight async refresh.
        let model = SavedPullToRefreshModel()
        var refreshCalls = 0
        var pinnedStates: [Bool] = []
        model.onRefreshingPinnedChanged = { pinnedStates.append($0) }

        model.setDragging(true)
        model.handleOverscroll(.nan, reduceMotion: true, onRefresh: nil)
        XCTAssertEqual(model.state.phase, .idle)

        model.handleOverscroll(110, reduceMotion: true) { refreshCalls += 1 }
        XCTAssertEqual(model.state.phase, .armed)
        model.handleDragEnded(reduceMotion: true) {
            refreshCalls += 1
            try? await Task.sleep(for: .milliseconds(80))
        }
        // Second trigger while already refreshing must be ignored (no double refresh).
        model.handleOverscroll(120, reduceMotion: true) { refreshCalls += 1 }
        model.handleDragEnded(reduceMotion: true) { refreshCalls += 1 }
        XCTAssertEqual(model.state.phase, .refreshing)
        // Cancel mid-refresh must unpin and reset cleanly to idle.
        model.cancel()
        XCTAssertEqual(model.state.phase, .idle)
        XCTAssertEqual(model.state.pullDistance, 0)
        XCTAssertEqual(pinnedStates.last, false)
        try? await Task.sleep(for: .milliseconds(110))
        XCTAssertEqual(refreshCalls, 1, "Double pull/release during active refresh must invoke onRefresh at most once")

        // 3. Real UIKit proof for Codex PRRT_kwDOTYZUp87I2KU8: SavedLegacyOverscrollAnchor mounted INSIDE
        // UIScrollView content finds its enclosing UIScrollView and delivers overscroll callbacks.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 600))
        let scrollView = UIScrollView(frame: window.bounds)
        scrollView.contentSize = CGSize(width: 393, height: 1200)
        let contentContainer = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 1200))
        let anchor = SavedLegacyOverscrollAnchor.Anchor(frame: .zero)
        var observedOverscrolls: [CGFloat] = []
        anchor.onOverscroll = { distance, _ in observedOverscrolls.append(distance) }
        contentContainer.addSubview(anchor)
        scrollView.addSubview(contentContainer)
        window.addSubview(scrollView)
        anchor.connectIfNeeded()
        XCTAssertTrue(anchor.scroll === scrollView, "Legacy overscroll anchor inside scroll content must connect to enclosing UIScrollView")
        scrollView.contentOffset = CGPoint(x: 0, y: -96)
        XCTAssertEqual(observedOverscrolls.last ?? 0, 96, accuracy: 0.5)
        anchor.disconnect()
        XCTAssertNil(anchor.scroll)

        // 4. LiveFriendsTabLogic unfollow-while-loading race:
        // While feed.isLoading == true, selection is preserved; as soon as loading settles (isLoading == false),
        // the unfollowed author is cleared even if avatarTiles did not change again.
        XCTAssertEqual(
            LiveFriendsTabLogic.reconcileSelectedAuthor("alice", availableIDs: ["bob"], isLoading: true),
            "alice"
        )
        XCTAssertNil(
            LiveFriendsTabLogic.reconcileSelectedAuthor("alice", availableIDs: ["bob"], isLoading: false),
            "Once loading settles, unfollowed author must be cleared"
        )
        XCTAssertEqual(
            LiveFriendsTabLogic.reconcileSelectedAuthor("bob", availableIDs: ["bob"], isLoading: false),
            "bob"
        )
    }

    /// 100x Hot-Path Benchmark (PR #755): measures Wallet Cascade zero-state-write scroll math,
    /// SavvyAIModeWheelItem 120Hz wheel physics, and SavedPullToRefreshState idle scroll path.
    func testOverlordPR755HotPathBenchmarks() {
        let clock = ContinuousClock()

        // 1. LiveSavedPlaceCards zero-state-write scroll path: 100,000 topPocketFactor + visibleSlotHeight evaluations
        var cardAcc: CGFloat = 0
        let tCards = clock.measure {
            for i in 0..<100_000 {
                let minY = CGFloat((i % 200) - 80)
                cardAcc += LiveSavedCardLayoutMath.topPocketFactor(minYInViewport: minY)
                cardAcc += LiveSavedCardLayoutMath.visibleSlotHeight(
                    index: i % 200, focusedIndex: 50, count: 200, cardHeight: 222, lip: 78
                )
            }
        }

        // 2. SavvyAIModeWheelItem 120Hz wheel path: 100,000 frames x 4 modes
        var wheelAcc: Double = 0
        let tWheel = clock.measure {
            for i in 0..<100_000 {
                let offset = CGFloat(i) * 0.013
                for idx in 0..<4 {
                    let d = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: idx, wheelOffset: offset)
                    wheelAcc += SavvyAIModeWheelPhysics.itemOpacity(distance: d)
                        + Double(SavvyAIModeWheelPhysics.iconScale(distance: d))
                }
            }
        }

        // 3. SavedPullToRefreshState idle downward-scroll path: 100,000 frames
        var ptr = SavedPullToRefreshState()
        var ptrEvents = 0
        let tPTR = clock.measure {
            for i in 0..<100_000 {
                let ev = ptr.updateOverscroll(CGFloat(-(i % 500)), isDragging: true)
                if ev != .none { ptrEvents += 1 }
            }
        }

        XCTAssertTrue(cardAcc.isFinite && cardAcc > 0)
        XCTAssertTrue(wheelAcc.isFinite && wheelAcc > 0)
        XCTAssertEqual(ptrEvents, 0)
        print("PR755_HOTPATH_BENCH cards_100k=\(tCards) wheel_400k=\(tWheel) ptr_idle_100k=\(tPTR)")
    }
}

#endif
