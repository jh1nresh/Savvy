#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import SwiftUI
import UIKit
import XCTest
@testable import SAVE

@MainActor
final class LivePlanningLibraryTests: XCTestCase {
    func testSavedCardsFollowOnlyFilteredPlaceIDsAndNeverSelectANeighbor() {
        let west = savedPlace(name: "Cafe", address: "台北市大同區民生西路", lat: 25.058, lon: 121.516,
                              category: .cafe, status: .visited)
        let east = savedPlace(name: "Cafe", address: "台北市信義區信義路", lat: 25.035, lon: 121.563,
                              category: .cafe, status: .wantToGo)
        let bakery = savedPlace(name: "Flour", address: "台北市中山區", lat: 25.05, lon: 121.52,
                                category: .food, status: .wantToGo)
        let places = [west, east, bakery]
        let cafes = LiveLibraryCollection(places: places, query: "Cafe", regionID: nil, category: nil)
        let ids = cafes.matches.map(\.id)
        XCTAssertEqual(Set(ids), Set([west.id, east.id]))
        guard ids.count == 2 else { return XCTFail("Expected only the two matching cafes") }
        var deck = LiveSavedCardDeckState()
        deck.reconcile(ids)
        XCTAssertEqual(deck.focused, ids.first)
        XCTAssertFalse(deck.spread)
        XCTAssertFalse(deck.tap(ids[1]), "A folded card unfolds before detail")
        XCTAssertTrue(deck.tap(ids[1]))
        let selected = deck.focused
        deck.reconcile(Array(ids.reversed()))
        XCTAssertEqual(deck.focused, selected)
        deck.spread = true
        XCTAssertTrue(deck.tap(ids[0]), "All photos are already open when spread")
        deck.reconcile([bakery.id])
        XCTAssertEqual(deck.focused, bakery.id)
        deck.reconcile([])
        XCTAssertNil(deck.focused)
        deck.reconcile(ids)
        XCTAssertEqual(deck.focused, ids.first)
    }

    func testSavedSignatureScrubsWithoutRequestingUntilNativeRelease() throws {
        XCTAssertNotNil(UIImage(named: "SavvyWordmark"))
        var strokes = 0
        SavedSignatureMaskShape.signature(width: 132).applyWithBlock { element in
            if element.pointee.type == .moveToPoint { strokes += 1 }
        }
        XCTAssertEqual(strokes, 5, "Savvy wordmark brush mask must keep all 5 letter strokes")

        var state = SavedPullToRefreshState()
        // Zero work when scrolling downward from rest.
        XCTAssertEqual(state.updateOverscroll(0, isDragging: true), .none)
        XCTAssertEqual(state.updateOverscroll(-40, isDragging: true), .none)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.progress, 0, accuracy: 0.001)
        XCTAssertFalse(state.isVisible)

        // Smooth forward pull below threshold does not trigger refresh.
        XCTAssertEqual(state.updateOverscroll(47, isDragging: true), .none)
        XCTAssertEqual(state.phase, .pulling)
        XCTAssertEqual(state.progress, 0.5, accuracy: 0.01)
        XCTAssertFalse(state.isRefreshing)

        // Early release tracks bounce-back smoothly down to zero without refreshing.
        XCTAssertEqual(state.updateOverscroll(26, isDragging: false), .none)
        XCTAssertGreaterThan(state.progress, 0)
        XCTAssertEqual(state.updateOverscroll(0, isDragging: false), .reset)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.progress, 0, accuracy: 0.001)

        // Crossing threshold arms once with haptic detent, then releasing triggers refresh.
        XCTAssertEqual(state.updateOverscroll(SavedPullToRefreshState.threshold, isDragging: true), .crossedThreshold)
        XCTAssertEqual(state.updateOverscroll(SavedPullToRefreshState.threshold + 20, isDragging: true), .none)
        XCTAssertEqual(state.phase, .armed)
        XCTAssertEqual(state.progress, 1, accuracy: 0.001)
        XCTAssertEqual(state.handleDragEnded(), .triggerRefresh)
        XCTAssertTrue(state.isRefreshing)
        XCTAssertEqual(state.progress, 1, accuracy: 0.001)

        // While refreshing, scroll jitter does not re-trigger or reset progress.
        XCTAssertEqual(state.updateOverscroll(0, isDragging: false), .none)
        XCTAssertTrue(state.isRefreshing)

        // Completion resets cleanly back to idle / 0.
        state.finishRefresh()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.progress, 0, accuracy: 0.001)
        XCTAssertEqual(state.pullDistance, 0, accuracy: 0.001)
        XCTAssertFalse(state.isVisible)
    }

    func testSavedPullToRefreshStateBoundaryAndMonotonicityProperties() {
        var state = SavedPullToRefreshState()

        // Non-finite distances never poison progress or phase.
        for bad in [CGFloat.nan, .infinity, -.infinity, -200, -1, 0] {
            XCTAssertEqual(state.updateOverscroll(bad, isDragging: true), .none)
            XCTAssertEqual(state.progress, 0)
            XCTAssertEqual(state.phase, .idle)
            XCTAssertFalse(state.isVisible)
        }

        // Monotonic progress, opacity, and scale across forward pull sweep.
        var previousProgress: CGFloat = -1
        var previousOpacity: Double = -1
        var previousScale: CGFloat = 0
        for distance: CGFloat in [0, 5.9, 6, 15, 30, 47, 70, 87.9, 88, 120, 400] {
            _ = state.updateOverscroll(distance, isDragging: true)
            XCTAssertGreaterThanOrEqual(state.progress, previousProgress)
            XCTAssertGreaterThanOrEqual(state.stageOpacity, previousOpacity)
            XCTAssertGreaterThanOrEqual(state.stageScale, previousScale)
            XCTAssertTrue((0...1).contains(state.progress))
            XCTAssertTrue((0...1).contains(state.stageOpacity))
            XCTAssertTrue((0.76...1.0).contains(state.stageScale))
            previousProgress = state.progress
            previousOpacity = state.stageOpacity
            previousScale = state.stageScale
        }
        XCTAssertEqual(state.phase, .armed)

        // Dragging back below threshold before release disarms so release does NOT trigger refresh.
        XCTAssertEqual(state.updateOverscroll(30, isDragging: true), .none)
        XCTAssertEqual(state.phase, .pulling)
        XCTAssertEqual(state.handleDragEnded(), .none)
        XCTAssertFalse(state.isRefreshing)

        // Cancel from mid-refresh always returns cleanly to idle / 0.
        XCTAssertEqual(state.updateOverscroll(SavedPullToRefreshState.threshold, isDragging: true), .crossedThreshold)
        XCTAssertEqual(state.handleDragEnded(), .triggerRefresh)
        XCTAssertTrue(state.isRefreshing)
        state.cancel()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.progress, 0)
        XCTAssertEqual(state.pullDistance, 0)
    }

    func testSavedPullToRefreshDetentPreparesOnceFiresOnceUnderJitterAndRearms() async {
        var prepareCount = 0
        var detentCount = 0
        var releaseHapticCount = 0
        let model = SavedPullToRefreshModel(
            onPrepareDetent: { prepareCount += 1 },
            onFireDetent: { detentCount += 1 },
            onRefreshTriggeredHaptic: { releaseHapticCount += 1 }
        )
        let onRefresh: @MainActor () async -> Void = {}

        // 1. Pulling below 35% progress does NOT prepare or fire detent.
        model.setDragging(true)
        model.handleOverscroll(20, reduceMotion: false, onRefresh: onRefresh) // progress ~ 0.17
        XCTAssertEqual(prepareCount, 0)
        XCTAssertEqual(detentCount, 0)
        XCTAssertEqual(model.detentToken, 0)

        // 2. Pulling past 35% progress prepares the Taptic Engine ONCE (no repeated spam).
        model.handleOverscroll(40, reduceMotion: false, onRefresh: onRefresh) // progress ~ 0.41
        model.handleOverscroll(60, reduceMotion: false, onRefresh: onRefresh) // progress ~ 0.66
        model.handleOverscroll(82, reduceMotion: false, onRefresh: onRefresh) // progress ~ 0.93
        XCTAssertEqual(prepareCount, 1, "Taptic Engine prepare should fire once past 35% progress")
        XCTAssertEqual(detentCount, 0, "Detent must not fire before crossing threshold")

        // 3. Crossing threshold fires detent EXACTLY ONCE and bumps detentToken for the wordmark pop.
        model.handleOverscroll(SavedPullToRefreshState.threshold, reduceMotion: false, onRefresh: onRefresh)
        XCTAssertEqual(detentCount, 1)
        XCTAssertEqual(model.detentToken, 1)
        XCTAssertEqual(model.state.phase, .armed)
        XCTAssertEqual(model.state.progress, 1, accuracy: 0.001)

        // 4. Micro-jitter right around the threshold (above 0.72 * threshold = 63.36pt) NEVER double-buzzes or disarms.
        for jitter: CGFloat in [87.5, 89, 84, 88.2, 72, 95, 64, 88] {
            model.handleOverscroll(jitter, reduceMotion: false, onRefresh: onRefresh)
            XCTAssertEqual(model.state.phase, .armed, "Jitter at \(jitter)pt must stay armed within hysteresis band")
            XCTAssertEqual(model.state.progress, 1, accuracy: 0.001)
            XCTAssertEqual(detentCount, 1, "Jitter at \(jitter)pt must never double-fire detent")
            XCTAssertEqual(model.detentToken, 1)
        }

        // 5. Dropping clearly below hysteresis (< 0.72 * threshold) disarms cleanly; crossing again fires detent once more.
        model.handleOverscroll(SavedPullToRefreshState.disarmThreshold - 5, reduceMotion: false, onRefresh: onRefresh)
        XCTAssertEqual(model.state.phase, .pulling)
        XCTAssertEqual(detentCount, 1)

        model.handleOverscroll(SavedPullToRefreshState.threshold, reduceMotion: false, onRefresh: onRefresh)
        XCTAssertEqual(model.state.phase, .armed)
        XCTAssertEqual(detentCount, 2, "Re-crossing threshold after disarming below hysteresis must fire detent cleanly")
        XCTAssertEqual(model.detentToken, 2)

        // 6. Releasing while armed triggers refresh; after completion, next pull prepares and fires cleanly again.
        model.setDragging(false)
        model.handleDragEnded(reduceMotion: true, onRefresh: onRefresh)
        XCTAssertEqual(releaseHapticCount, 1)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(model.state.phase, .idle)

        model.setDragging(true)
        model.handleOverscroll(45, reduceMotion: true, onRefresh: onRefresh)
        XCTAssertEqual(prepareCount, 2, "Next pull after completed refresh must re-prepare Taptic Engine")
        model.handleOverscroll(SavedPullToRefreshState.threshold + 4, reduceMotion: true, onRefresh: onRefresh)
        XCTAssertEqual(detentCount, 3, "Next pull after completed refresh must fire detent once")
        XCTAssertEqual(model.detentToken, 3)

        // 7. Fast single-frame yank from idle straight past threshold prepares before firing detent once.
        model.cancel()
        model.setDragging(true)
        model.handleOverscroll(110, reduceMotion: true, onRefresh: onRefresh)
        XCTAssertEqual(prepareCount, 3)
        XCTAssertEqual(detentCount, 4)
        model.cancel()
    }

    func testUxShellOverhaulInvariantsAcrossAllDeliverables() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let library = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        let mapRoot = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        let home = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"),
            encoding: .utf8
        )
        let capture = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"),
            encoding: .utf8
        )

        // 1. Saved Pull-to-Refresh uses native SwiftUI signature host across all 4 modes + empty state, zero UIRefreshControl hack.
        XCTAssertFalse(library.contains("UIRefreshControl"), "Broken UIRefreshControl hack must be removed")
        XCTAssertTrue(library.contains("SavedPullToRefreshHost(onRefresh: onRefresh)"), "Cards/Rolodex must wrap scroll in SavedPullToRefreshHost")
        XCTAssertTrue(library.contains("onDeletePlace: onDeletePlace"), "Cards must wire onDeletePlace for bookmark-to-delete parity")
        XCTAssertTrue(library.contains("LiveSavedPlaceCards(") && library.contains("onRefresh: activeRefresh"))

        // 2. Redundant top Saved header & Map 'Pick in this area' removed; floating right-side '+' FAB present.
        XCTAssertFalse(mapRoot.contains("live.saved.pick"))
        XCTAssertFalse(mapRoot.contains("live.map.pickArea"))
        XCTAssertFalse(mapRoot.contains("在這區找"))
        XCTAssertFalse(mapRoot.contains("現在去哪？"))
        XCTAssertTrue(mapRoot.contains(".overlay(alignment: .bottomTrailing)"))
        XCTAssertTrue(mapRoot.contains("\"live.saved.capture\""))

        // 3. Liquid Glass tool panels have zero opaque canvas slab behind LiveUpwardGlassSheet and zero flat 0.18s drill-down.
        XCTAssertFalse(library.contains("EditsPalette.canvas.opacity(0.52)"))
        XCTAssertFalse(library.contains(".easeInOut(duration: 0.18)"))

        // 4. Bottom-left Map quick-scope bar stays hidden; Friends surfaced in top-right gear ear + Map Tools quick-focus row (+ 0-friends inline card).
        XCTAssertTrue(mapRoot.contains("showsQuickScopeFilter: false"))
        XCTAssertTrue(library.contains("friends.map.open"))
        XCTAssertTrue(mapRoot.contains("LiveFriendEmptyMapCard("))
        XCTAssertTrue(home.contains("live.settingsEar.friends"))
        XCTAssertTrue(mapRoot.contains("onOpenFriends:"))

        // 5. Calm critically-damped dock & sheet springs: zero full-canvas blur(radius: 3.0), no duplicate dock .animation, no opaque black secondary dock slab.
        XCTAssertFalse(mapRoot.contains(".blur(radius: (isCanvasBlurred"))
        XCTAssertFalse(home.contains(".animation(glassAnimation, value: mode)"))
        XCTAssertTrue(home.contains(".interpolatingSpring(mass: 0.85, stiffness: 280, damping: 27)"))
        XCTAssertTrue(home.contains(".interpolatingSpring(mass: 0.80, stiffness: 300, damping: 29)"))
        XCTAssertTrue(home.contains(".spring(response: 0.30, dampingFraction: 0.92)"))
        XCTAssertTrue(home.contains(".spring(response: 0.24, dampingFraction: 0.96)"))
        let secondaryDock = try XCTUnwrap(home.components(separatedBy: "private func dockSecondarySegment(").last?
            .components(separatedBy: "private struct DockMorphBlur:").first)
        XCTAssertFalse(
            secondaryDock.contains("Capsule()\n                .fill(EditsPalette.ink)\n"),
            "Expanded secondary dock must use pure Liquid Glass, not opaque black fill"
        )
        XCTAssertTrue(secondaryDock.contains("EditsPalette.ink.opacity(0.08)"))

        // 6. Ask Savvy right-ear retract/close hook wired cleanly in LiveUnifiedFullScreenAISheetContainer.
        XCTAssertTrue(mapRoot.contains("isWelcomeRailPresented"))
        XCTAssertTrue(mapRoot.contains("dismissWithEarRetract"))

        // 7. Smooth side-by-side Saved <-> Map slide, shared floating '+', calm progressive-disclosure tools, and zero-flash isolated PTR.
        XCTAssertTrue(mapRoot.contains("LiveHorizontalPageClip()"))
        XCTAssertFalse(mapRoot.contains(".transition(reduceMotion ? .identity : .opacity)"))
        XCTAssertTrue(mapRoot.contains("private var showsFloatingAddButton: Bool"))
        XCTAssertTrue(library.contains("final class SavedPullToRefreshModel: ObservableObject"))
        XCTAssertTrue(library.contains("static let cachedWordmarkPath: Path"))
        XCTAssertTrue(library.contains("live.saved.glass.tools.filtersToggle"))
        XCTAssertTrue(library.contains("live.map.glass.filter.expand"))
        XCTAssertTrue(capture.contains("captureSourcePill"))
        XCTAssertTrue(capture.contains("photo.on.rectangle.angled"))
    }

    func testOnlyCurrentPendingCandidatesAppearAndResolvedRowsCannotReopen() {
        let review = candidate(status: "review")
        let needsEvidence = candidate(status: "needs_more_evidence")
        let source = candidate(status: "source_only")
        let terminal = ["saved", "confirmed", "rejected", "superseded", "unknown"].map { candidate(status: $0) }
        var replaced = candidate(status: "review")
        replaced.supersededByCandidateID = review.id
        var replacedByMany = candidate(status: "source_only")
        replacedByMany.supersededByCandidateIDs = [review.id, source.id]
        let pending = [review, needsEvidence, source]
        let projection = LiveLibraryReviewProjection(candidates: pending + terminal + [replaced, replacedByMany],
                                                      batchIDs: nil, query: "")
        XCTAssertEqual(Set(projection.matches.map(\.id)), Set(pending.map(\.id)))
        for resolved in terminal + [replaced, replacedByMany] {
            XCTAssertFalse(LiveLibraryReviewProjection.isPending(resolved))
        }
    }

    func testBatchOnlyFiltersPendingAndShowAllRestoresOlderClues() {
        let older = candidate(name: "Earlier clue", age: 20)
        let first = candidate(name: "First new clue", age: 2)
        let second = candidate(name: "Second new clue", age: 1)
        let all = [older, first, second]
        let batch = LiveLibraryReviewProjection(candidates: all, batchIDs: [first.id, second.id], query: "")
        XCTAssertEqual(batch.eligible.count, 3, "Batch is a presentation filter, never removal of retained clues")
        XCTAssertEqual(batch.matches.map(\.id), [second.id, first.id])
        XCTAssertNil(batch.emptyState)
        let cleared = LiveLibraryReviewProjection(candidates: all, batchIDs: nil, query: "")
        XCTAssertEqual(cleared.matches.map(\.id), [second.id, first.id, older.id])
        let emptySelection = LiveLibraryReviewProjection(candidates: all, batchIDs: [], query: "")
        XCTAssertTrue(emptySelection.matches.isEmpty)
        XCTAssertEqual(emptySelection.emptyState, .batchReviewed)
        XCTAssertEqual(emptySelection.eligible.count, 3)
    }

    func testSearchUsesOnlyNameAndAddressAndDoesNotSurfaceCaptionOrSourceHandleMatches() {
        let named = candidate(name: "Fixture Coffee", address: "Harbor Street")
        let addressed = candidate(name: "Fixture Bakery", address: "Coffee Road")
        var proseOnly = candidate(name: "Different clue", address: "Another street")
        proseOnly.evidence = ["Coffee is mentioned only inside a long imported caption."]
        proseOnly.sourceHandle = "coffee_publisher"
        let projection = LiveLibraryReviewProjection(candidates: [named, addressed, proseOnly], batchIDs: nil,
                                                      query: "  coffee\n")
        XCTAssertEqual(Set(projection.matches.map(\.id)), Set([named.id, addressed.id]))
        let batch = LiveLibraryReviewProjection(candidates: [named, addressed], batchIDs: [named.id], query: "road")
        XCTAssertTrue(batch.matches.isEmpty)
        XCTAssertEqual(batch.emptyState, .noSearchMatches)
        XCTAssertEqual(LiveLibraryReviewProjection(candidates: [named, addressed], batchIDs: [named.id], query: "").matches.map(\.id), [named.id])
    }

    func testStaleAndResolvedBatchHasHonestEmptyStateWhileOtherPendingCluesRemainRecoverable() {
        var resolved = candidate(name: "Now confirmed")
        resolved.status = "confirmed"
        let older = candidate(name: "Still waiting")
        let stale = LiveLibraryReviewProjection(candidates: [resolved, older], batchIDs: [resolved.id, UUID()], query: "")
        XCTAssertEqual(stale.emptyState, .batchReviewed)
        XCTAssertTrue(stale.matches.isEmpty)
        XCTAssertEqual(stale.eligible.map(\.id), [older.id])
        let cleared = LiveLibraryReviewProjection(candidates: [resolved, older], batchIDs: nil, query: "")
        XCTAssertEqual(cleared.matches.map(\.id), [older.id])
        XCTAssertNil(cleared.emptyState)
        XCTAssertEqual(LiveLibraryReviewProjection(candidates: [resolved], batchIDs: nil, query: "").emptyState, .nonePending)
    }

    func testCanonicalNewestFirstOrderingUsesStableIDForEqualDates() {
        let a = candidate(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, age: 1)
        let b = candidate(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, age: 1)
        let latest = candidate(age: 0)
        let projection = LiveLibraryReviewProjection(candidates: [b, latest, a], batchIDs: nil, query: "")
        XCTAssertEqual(projection.matches.map(\.id), [latest.id, a.id, b.id])
    }

    func testStateSeparatesAnalysisSourcePossiblePlaceAndUnplacedWithoutConfirmingAnything() {
        let located = candidate()
        var source = candidate(status: "source_only")
        source.latitude = nil; source.longitude = nil
        var pending = source
        pending.missingInfo = ["Analysis pending"]
        var unplaced = located
        unplaced.missingInfo = [PlaceReviewCandidate.unplacedInboxMarker]
        var unlocatedReview = candidate(status: "needs_more_evidence")
        unlocatedReview.latitude = nil; unlocatedReview.longitude = nil

        XCTAssertEqual(LiveLibraryReviewState(located), .possiblePlace)
        XCTAssertEqual(LiveLibraryReviewState(source), .sourceClue)
        XCTAssertEqual(LiveLibraryReviewState(pending), .analysisPending)
        XCTAssertEqual(LiveLibraryReviewState(unplaced), .unplaced)
        XCTAssertEqual(LiveLibraryReviewState(unlocatedReview), .sourceClue)
        XCTAssertTrue(LiveLibraryReviewProjection.isPending(unplaced), "Located Unplaced is retained until explicit recovery")
        XCTAssertEqual(unplaced.status, "review")
        XCTAssertEqual(located.status, "review")
    }

    @MainActor
    func testReviewPreviewPinBuildsOnlyForMappableNonSourceOnlyCandidates() {
        var mappable = candidate(status: "review")
        mappable.name = "VOYAGE COFFEE Espresso"
        mappable.address = "地安門東大街 97 號"
        mappable.latitude = 39.9355
        mappable.longitude = 116.4034
        let pin = LiveMapPlace.reviewPreview(mappable)
        XCTAssertNotNil(pin)
        XCTAssertEqual(pin?.id, "review:\(mappable.id.uuidString)")
        XCTAssertEqual(pin?.origin, .search)

        var sourceOnly = candidate(status: "source_only")
        sourceOnly.latitude = 39.9355
        sourceOnly.longitude = 116.4034
        XCTAssertNil(LiveMapPlace.reviewPreview(sourceOnly))

        var unmapped = candidate(status: "review")
        unmapped.latitude = nil
        unmapped.longitude = nil
        XCTAssertNil(LiveMapPlace.reviewPreview(unmapped))
    }

    @MainActor
    func testFocusReviewCandidateOnMapRotatesNonceAndSuppressesOnlyWhenSelectionChanges() throws {
        let mapVM = MapViewModel()
        var first = candidate(status: "review")
        first.latitude = 25.033
        first.longitude = 121.565
        mapVM.reviewCandidates = [first]

        let initialNonce = mapVM.focusedReviewCandidateNonce
        XCTAssertTrue(mapVM.focusReviewCandidateOnMap(first))
        let secondNonce = mapVM.focusedReviewCandidateNonce
        XCTAssertNotEqual(initialNonce, secondNonce)
        XCTAssertTrue(mapVM.consumeReviewFocusOnlySelection(), "First focus changed selectedReviewCandidate from nil so suppression should consume once")
        XCTAssertFalse(mapVM.consumeReviewFocusOnlySelection())

        // Focusing the same already-selected candidate must still rotate nonce (so LivePlanningMapRoot flies again)
        // without arming a stale suppression flag.
        XCTAssertTrue(mapVM.focusReviewCandidateOnMap(first))
        XCTAssertNotEqual(secondNonce, mapVM.focusedReviewCandidateNonce)
        XCTAssertFalse(mapVM.consumeReviewFocusOnlySelection(), "Re-focusing an already-selected candidate must not leave a stale suppression flag")

        mapVM.beginExactSearchResolution(for: first)
        XCTAssertTrue(mapVM.hasActiveExactSearchResolution)
        mapVM.dropExactSearchResolutionUnlessLocked()
        XCTAssertFalse(mapVM.hasActiveExactSearchResolution, "Abandoning an unlocked auto-bound resolution must clear view-model resolution state")

        let reviewPin = try XCTUnwrap(LiveMapPlace.reviewPreview(first))
        let merged = LiveMapFieldFilterEngine.mergingRequiredPins([], requiredPins: [reviewPin])
        XCTAssertEqual(merged.map(\.id), [reviewPin.id], "Focused review preview pin must survive active map field filters")
        XCTAssertEqual(LiveMapPlace.activeSearchPin(reviewPin, reviewCandidates: [first])?.id, reviewPin.id)
        XCTAssertNil(
            LiveMapPlace.activeSearchPin(reviewPin, reviewCandidates: []),
            "Review preview pin must retire immediately once its underlying candidate is confirmed or rejected"
        )
    }

    func testCityFilterDetectsTaipeiShanghaiBeijingFromAddressesAndCoordinates() {
        XCTAssertEqual(LiveCityFilter.detect(address: "臺北市大安區永康街15號", coordinate: nil), .taipei)
        XCTAssertEqual(LiveCityFilter.detect(address: "上海市静安区南京西路1601号", coordinate: nil), .shanghai)
        XCTAssertEqual(LiveCityFilter.detect(address: "北京市朝阳区三里屯太古里", coordinate: nil), .beijing)
        XCTAssertEqual(LiveCityFilter.detect(address: "Jing'an, Shanghai, China", coordinate: nil), .shanghai)
        XCTAssertEqual(LiveCityFilter.detect(address: "淮海中路1850号",
                                             coordinate: .init(latitude: 31.2045, longitude: 121.4375)), .shanghai)
        XCTAssertEqual(LiveCityFilter.detect(address: "三里屯路19号",
                                             coordinate: .init(latitude: 39.9355, longitude: 116.4551)), .beijing)
        XCTAssertNil(LiveCityFilter.detect(address: "Unknown Street",
                                           coordinate: .init(latitude: 0, longitude: 0)))
        XCTAssertTrue(LiveCityFilter.all.matches(address: "Tokyo, Japan", coordinate: nil))
    }

    func testCollectionComposesCityCategoryAndVisitStatusFilters() {
        let taipeiCafeVisited = savedPlace(name: "永康街咖啡", address: "台北市大安區永康街10號",
                                           lat: 25.032, lon: 121.529, category: .cafe, status: .visited)
        let shanghaiCafeWant = savedPlace(name: "武康路咖啡", address: "上海市徐汇区武康路100号",
                                          lat: 31.204, lon: 121.437, category: .cafe, status: .wantToGo)
        let shanghaiFoodVisited = savedPlace(name: "萊萊小籠", address: "上海市黄浦区天津路506号",
                                             lat: 31.235, lon: 121.478, category: .food, status: .visited)
        let beijingFoodWant = savedPlace(name: "四季民福", address: "北京市东城区南池子大街11号",
                                         lat: 39.914, lon: 116.403, category: .food, status: .wantToGo)
        let places = [taipeiCafeVisited, shanghaiCafeWant, shanghaiFoodVisited, beijingFoodWant]

        let shanghaiAll = LiveLibraryCollection(places: places, query: "", regionID: nil,
                                                category: nil, city: .shanghai, status: nil)
        XCTAssertEqual(Set(shanghaiAll.matches.map(\.id)), Set([shanghaiCafeWant.id, shanghaiFoodVisited.id]))

        let shanghaiVisited = LiveLibraryCollection(places: places, query: "", regionID: nil,
                                                    category: nil, city: .shanghai, status: .visited)
        XCTAssertEqual(shanghaiVisited.matches.map(\.id), [shanghaiFoodVisited.id])

        let cafesWant = LiveLibraryCollection(places: places, query: "", regionID: nil,
                                              category: .cafe, city: .all, status: .wantToGo)
        XCTAssertEqual(cafesWant.matches.map(\.id), [shanghaiCafeWant.id])

        let beijingOnly = LiveLibraryCollection(places: places, query: "", regionID: nil,
                                                category: .food, city: .beijing, status: .wantToGo)
        XCTAssertEqual(beijingOnly.matches.map(\.id), [beijingFoodWant.id])
    }

    func testListFirstMapScopeIsolatesActiveCollaborativeListAndBroadensOnDemand() throws {
        let personal = savedPlace(name: "個人台北早餐", address: "台北市中正區忠孝東路一段108號",
                                  lat: 25.044, lon: 121.525, category: .food, status: .visited)
        let personalPin = try XCTUnwrap(LiveMapPlace.saved(personal))
        let listID = UUID()
        let listItem = SaveListItem(
            id: UUID(), source: .mapCandidate, sourceID: "list-shanghai-1",
            title: "上海散步咖啡", subtitle: "上海市静安区富民路100号",
            latitude: 31.219, longitude: 121.452, category: .cafe,
            rating: nil, reviewCount: nil, sourceURL: nil, photoURLs: [],
            note: nil, addedByDisplayName: "Alex", addedAt: Date(),
            extraPlaceIds: nil, coordinateSystem: .wgs84, locationProvider: .appleMaps,
            providerMapUrl: nil, googlePlaceId: nil
        )
        let listPin = try XCTUnwrap(LiveMapPlace.shared(listItem, listID: listID))
        let publicVenue = LivePublicDiscoveryVenue(
            id: "apple_maps:pub-1",
            place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "pub-1",
                                            name: "公開貼文店", address: "台北市信義區市府路45號",
                                            latitude: 25.033, longitude: 121.564,
                                            coordinateSystem: "WGS84", category: "food"),
            posts: []
        )
        let publicPin = try XCTUnwrap(LiveMapPlace.discovery(publicVenue))

        // Default List-First (savedOnly == true): shows personal saves, suppresses global public dump.
        let defaultPins = LiveMapPinScope.resolve(
            saved: [personalPin], discovery: [publicPin], friendEntries: [], groupPlaces: [listPin],
            savedPlaces: [personal]
        )
        XCTAssertEqual(defaultPins.map(\.id), [personalPin.id])

        // Active collaborative list selected: isolates strictly to that list's pins unless broadened.
        let isolatedList = LiveMapPinScope.resolve(
            saved: [personalPin], discovery: [publicPin], friendEntries: [], groupPlaces: [listPin],
            savedPlaces: [personal], savedOnly: true, showsFriends: true,
            hasActiveCollaborativeList: true, broadenActiveList: false
        )
        XCTAssertEqual(isolatedList.map(\.id), [listPin.id])

        // Broadening active list adds personal saves (and Explore when savedOnly == false).
        let broadened = LiveMapPinScope.resolve(
            saved: [personalPin], discovery: [publicPin], friendEntries: [], groupPlaces: [listPin],
            savedPlaces: [personal], savedOnly: false, showsFriends: true,
            hasActiveCollaborativeList: true, broadenActiveList: true
        )
        XCTAssertEqual(Set(broadened.map(\.id)), Set([personalPin.id, listPin.id, publicPin.id]))

        // Visited status filter never promotes unconfirmed public posts.
        let visitedOnly = LiveMapPinScope.resolve(
            saved: [personalPin], discovery: [publicPin], friendEntries: [], groupPlaces: [listPin],
            savedPlaces: [personal], savedOnly: false, showsFriends: true,
            hasActiveCollaborativeList: true, broadenActiveList: true, status: .visited
        )
        XCTAssertEqual(visitedOnly.map(\.id), [personalPin.id])
    }

    func testSpatialNumericClusteringSeparatesStateLanesAndComputesZoomRegion() throws {
        let a = try XCTUnwrap(LiveMapPlace.saved(savedPlace(
            name: "店 A", address: "台北市大安區永康街1號", lat: 25.0330, lon: 121.5290, category: .food, status: .visited)))
        let b = try XCTUnwrap(LiveMapPlace.saved(savedPlace(
            name: "店 B", address: "台北市大安區永康街50號", lat: 25.0345, lon: 121.5305, category: .cafe, status: .wantToGo)))
        let pub = try XCTUnwrap(LiveMapPlace.discovery(LivePublicDiscoveryVenue(
            id: "apple_maps:pub-a",
            place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "pub-a",
                                            name: "公開店", address: "台北市大安區永康街2號",
                                            latitude: 25.0330, longitude: 121.5290,
                                            coordinateSystem: "WGS84", category: "food"),
            posts: []
        )))

        // Zoomed-out city span clusters nearby saved pins together while keeping public posts in their own lane.
        let wideSpan = MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        let wideGroups = LiveExplorePinGroup.group([a, b, pub], span: wideSpan)
        XCTAssertEqual(wideGroups.count, 2)
        let savedCluster = try XCTUnwrap(wideGroups.first { !$0.isPublicOnly })
        XCTAssertEqual(savedCluster.pins.count, 2)
        XCTAssertTrue(savedCluster.hasSavedPlace)
        XCTAssertTrue(savedCluster.hasVisitedPlace)
        let zoom = try XCTUnwrap(savedCluster.zoomRegion(currentSpan: wideSpan))
        XCTAssertLessThan(zoom.span.latitudeDelta, wideSpan.latitudeDelta)

        // Street-level zoom splits separated shops into individual pins.
        let tightSpan = MKCoordinateSpan(latitudeDelta: 0.002, longitudeDelta: 0.002)
        let splitGroups = LiveExplorePinGroup.group([a, b], span: tightSpan)
        XCTAssertEqual(splitGroups.count, 2)

        // Co-located same-building pins return nil zoomRegion so tapping opens the chooser dialog.
        let sameSpot = try XCTUnwrap(LiveMapPlace.saved(savedPlace(
            name: "店 A 二樓", address: "台北市大安區永康街1號2F", lat: 25.0330, lon: 121.5290, category: .cafe, status: .wantToGo)))
        let coLocated = try XCTUnwrap(LiveExplorePinGroup.group([a, sameSpot], span: wideSpan).first)
        XCTAssertEqual(coLocated.pins.count, 2)
        XCTAssertNil(coLocated.zoomRegion(currentSpan: wideSpan))

        // Confirmation-state separation: saved, shared, search, and public pins at identical
        // coordinates must NEVER merge into one cluster badge.
        let sharedItem = SaveListItem(
            id: UUID(), source: .mapCandidate, sourceID: "shared-a",
            title: "共用店 A", subtitle: "台北市大安區永康街1號",
            latitude: 25.0330, longitude: 121.5290, category: .food,
            rating: nil, reviewCount: nil, sourceURL: nil, photoURLs: [],
            note: nil, addedByDisplayName: "Sam", addedAt: Date(),
            extraPlaceIds: nil, coordinateSystem: .wgs84, locationProvider: .appleMaps,
            providerMapUrl: nil, googlePlaceId: nil
        )
        let sharedPin = try XCTUnwrap(LiveMapPlace.shared(sharedItem, listID: UUID()))
        let searchItem = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 25.0330, longitude: 121.5290)))
        searchItem.name = "搜尋店 A"
        let searchPin = try XCTUnwrap(LiveMapPlace.search(searchItem))
        let separated = LiveExplorePinGroup.group([a, sharedPin, searchPin, pub], span: wideSpan)
        XCTAssertEqual(separated.count, 4)
        XCTAssertEqual(separated.map(\.origin), [.saved, .shared, .search, .publicPost])

        // Grid-boundary regression: two adjacent pins centimeters apart straddling a spatial
        // hash cell boundary at 0.07° span must still merge into one cluster.
        let boundarySpan = MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
        let boundarySouth = try XCTUnwrap(LiveMapPlace.saved(savedPlace(
            name: "邊界南側店", address: "台北市中山區忠孝東路", lat: 25.0403999, lon: 121.54, category: .food, status: .wantToGo)))
        let boundaryNorth = try XCTUnwrap(LiveMapPlace.saved(savedPlace(
            name: "邊界北側店", address: "台北市中山區忠孝東路", lat: 25.0404001, lon: 121.54, category: .cafe, status: .visited)))
        let boundaryGroups = LiveExplorePinGroup.group([boundarySouth, boundaryNorth], span: boundarySpan)
        XCTAssertEqual(boundaryGroups.count, 1)
        XCTAssertEqual(boundaryGroups[0].pins.count, 2)
    }

    func testGroundedAssistantMatchesRealSavedPlacesAndNeverFabricates() {
        let taipeiCafeWant = savedPlace(name: "永康咖啡", address: "台北市大安區永康街10號",
                                        lat: 25.032, lon: 121.529, category: .cafe, status: .wantToGo)
        let shanghaiFoodVisited = savedPlace(name: "萊萊小籠", address: "上海市黄浦区天津路506号",
                                             lat: 31.235, lon: 121.478, category: .food, status: .visited)
        let places = [taipeiCafeWant, shanghaiFoodVisited]

        let taipeiWant = LiveGroundedPlaceAssistant.evaluate(query: "台北想去的咖啡", in: places)
        XCTAssertFalse(taipeiWant.isLinkHandoff)
        XCTAssertEqual(taipeiWant.detectedCity, .taipei)
        XCTAssertEqual(taipeiWant.detectedCategory, .cafe)
        XCTAssertEqual(taipeiWant.detectedStatus, .wantToGo)
        XCTAssertTrue(taipeiWant.keywords.isEmpty)
        XCTAssertEqual(taipeiWant.matches.map(\.id), [taipeiCafeWant.id])

        // Starter prompts and plural/compound terms must consume complete tokens without stray fragments.
        for starter in ["Unvisited cafes", "還沒去過的咖啡", "台北咖啡廳", "Taipei want to go"] {
            let res = LiveGroundedPlaceAssistant.evaluate(query: starter, in: places)
            XCTAssertTrue(res.keywords.isEmpty, "Unexpected residual keywords for \(starter): \(res.keywords)")
            XCTAssertEqual(res.matches.map(\.id), [taipeiCafeWant.id], "Starter prompt \(starter) should match taipeiCafeWant")
        }
        for visitedStarter in ["Visited favorites", "去過的地點", "Shanghai food", "上海美食"] {
            let res = LiveGroundedPlaceAssistant.evaluate(query: visitedStarter, in: places)
            XCTAssertTrue(res.keywords.isEmpty, "Unexpected residual keywords for \(visitedStarter): \(res.keywords)")
            XCTAssertEqual(res.matches.map(\.id), [shanghaiFoodVisited.id], "Starter prompt \(visitedStarter) should match shanghaiFoodVisited")
        }

        let noMatch = LiveGroundedPlaceAssistant.evaluate(query: "北京酒吧", in: places)
        XCTAssertTrue(noMatch.matches.isEmpty)
        XCTAssertEqual(noMatch.totalSavedCount, 2)

        let linkQuery = LiveGroundedPlaceAssistant.evaluate(query: "https://www.threads.net/@demo/post/123", in: places)
        XCTAssertTrue(linkQuery.isLinkHandoff)
        XCTAssertTrue(linkQuery.matches.isEmpty)
    }

    func testTripCitySummaryGroupsOnlyRealSavedCities() {
        let t1 = savedPlace(name: "永康咖啡", address: "台北市大安區永康街10號",
                            lat: 25.032, lon: 121.529, category: .cafe, status: .wantToGo)
        let t2 = savedPlace(name: "阜杭豆漿", address: "台北市中正區忠孝東路一段108號",
                            lat: 25.044, lon: 121.525, category: .food, status: .visited)
        let s1 = savedPlace(name: "武康咖啡", address: "上海市徐汇区武康路100号",
                            lat: 31.204, lon: 121.437, category: .cafe, status: .wantToGo)

        let summaries = LiveTripCitySummary.build(from: [t1, t2, s1])
        XCTAssertEqual(summaries.map(\.city), [.taipei, .shanghai])
        XCTAssertEqual(summaries[0].totalCount, 2)
        XCTAssertEqual(summaries[0].visitedCount, 1)
        XCTAssertEqual(summaries[0].wantToGoCount, 1)
        XCTAssertEqual(summaries[1].totalCount, 1)
        XCTAssertTrue(LiveTripCitySummary.build(from: []).isEmpty)
    }

    func testExploreSourceFilterSeparatesCrossPlatformSharesAndSavedLanes() throws {
        var savedFromThreads = savedPlace(name: "已收藏 Threads 店", address: "台北市大安區永康街1號",
                                          lat: 25.0330, lon: 121.5290, category: .cafe, status: .wantToGo)
        savedFromThreads.sourcePlatform = .threads
        let savedPin = try XCTUnwrap(LiveMapPlace.saved(savedFromThreads))

        let threadsVenue = LivePublicDiscoveryVenue(
            id: "apple_maps:threads-1",
            place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "threads-1",
                                            name: "Threads 分享咖啡", address: "台北市大安區永康街1號",
                                            latitude: 25.0330, longitude: 121.5290,
                                            coordinateSystem: "WGS84", category: "cafe"),
            posts: [
                LivePublicDiscoveryPost(
                    id: "post-t-1", platform: "threads", sourceURL: "https://www.threads.net/@a/post/1",
                    authorName: "Alice", authorHandle: "@a", title: "永康街好喝咖啡",
                    publishedAt: nil, verifiedAt: "2026-12-01T00:00:00Z",
                    visibility: "public", locationEvidence: "exact", cover: nil,
                    place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "threads-1",
                                                    name: "Threads 分享咖啡", address: "台北市大安區永康街1號",
                                                    latitude: 25.0330, longitude: 121.5290,
                                                    coordinateSystem: "WGS84", category: "cafe")
                )
            ]
        )
        let xhsVenue = LivePublicDiscoveryVenue(
            id: "apple_maps:xhs-1",
            place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "xhs-1",
                                            name: "小紅書探店", address: "上海市静安区富民路100号",
                                            latitude: 31.219, longitude: 121.452,
                                            coordinateSystem: "WGS84", category: "food"),
            posts: [
                LivePublicDiscoveryPost(
                    id: "post-x-1", platform: "xiaohongshu", sourceURL: "https://www.xiaohongshu.com/explore/1",
                    authorName: "Bob", authorHandle: "@b", title: "上海必吃",
                    publishedAt: nil, verifiedAt: "2026-12-01T00:00:00Z",
                    visibility: "public", locationEvidence: "exact", cover: nil,
                    place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "xhs-1",
                                                    name: "小紅書探店", address: "上海市静安区富民路100号",
                                                    latitude: 31.219, longitude: 121.452,
                                                    coordinateSystem: "WGS84", category: "food")
                )
            ]
        )
        let threadsPin = try XCTUnwrap(LiveMapPlace.discovery(threadsVenue))
        let xhsPin = try XCTUnwrap(LiveMapPlace.discovery(xhsVenue))

        let threadsFiltered = LiveMapPinScope.resolve(
            saved: [savedPin], discovery: [threadsPin, xhsPin], friendEntries: [], groupPlaces: [],
            savedPlaces: [savedFromThreads], searchPin: nil, savedOnly: false,
            sourceFilter: .threads
        )
        XCTAssertEqual(Set(threadsFiltered.map(\.id)), Set([savedPin.id, threadsPin.id]))

        // Confirmed saved pin and unconfirmed public Threads pin at the exact same spot remain separate lanes.
        let grouped = LiveExplorePinGroup.group(threadsFiltered, span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05))
        XCTAssertEqual(grouped.count, 2)
        XCTAssertEqual(Set(grouped.map(\.origin)), Set([.saved, .publicPost]))

        let xhsFiltered = LiveMapPinScope.resolve(
            saved: [savedPin], discovery: [threadsPin, xhsPin], friendEntries: [], groupPlaces: [],
            savedPlaces: [savedFromThreads], searchPin: nil, savedOnly: false,
            sourceFilter: .xiaohongshu
        )
        XCTAssertEqual(xhsFiltered.map(\.id), [xhsPin.id])
    }

    func testProfileShareSummaryExcludesPrivateNotes() {
        var place = savedPlace(name: "永康咖啡", address: "台北市大安區永康街10號",
                               lat: 25.032, lon: 121.529, category: .cafe, status: .visited)
        place.note = "PRIVATE_SECRET_DOOR_CODE_9981"

        let zh = LiveProfileShareSummary.text(places: [place], language: .traditionalChinese)
        XCTAssertTrue(zh.contains("永康咖啡"))
        XCTAssertTrue(zh.contains("台北"))
        XCTAssertFalse(zh.contains("PRIVATE_SECRET_DOOR_CODE_9981"))

        let en = LiveProfileShareSummary.text(places: [place], language: .english)
        XCTAssertTrue(en.contains("永康咖啡"))
        XCTAssertTrue(en.contains("Taipei"))
        XCTAssertFalse(en.contains("PRIVATE_SECRET_DOOR_CODE_9981"))
    }

    // MARK: - Rule 2 & Rule 3: Exhaustive State-Matrix & Deterministic Property Tests

    private struct SeededRNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
        mutating func int(in range: Range<Int>) -> Int {
            range.lowerBound + Int(next() % UInt64(range.count))
        }
        mutating func unit() -> Double {
            Double(next() >> 11) / Double(1 << 53)
        }
    }

    /// Exhaustive Cartesian verification over all 96 combinations of
    /// `(sourceFilter, savedOnly, showsFriends, hasSelectedList, broadenActiveList)`
    /// across all 12 transitions (1,152 state transitions) verifying zero deadlocks
    /// and strict consistency with `LiveMapPinScope.resolve`.
    func testExploreSourceStateExhaustiveCartesianMatrix() throws {
        var personal = savedPlace(name: "個人 Threads 咖啡", address: "台北市大安區永康街10號",
                                  lat: 25.033, lon: 121.529, category: .cafe, status: .wantToGo)
        personal.sourcePlatform = .threads
        let personalPin = try XCTUnwrap(LiveMapPlace.saved(personal))
        let listItem = SaveListItem(
            id: UUID(), source: .mapCandidate, sourceID: "m-1", title: "共同清單店",
            subtitle: "台北市大安區永康街20號", latitude: 25.034, longitude: 121.530,
            category: .food, rating: nil, reviewCount: nil, sourceURL: nil, photoURLs: [],
            note: nil, addedByDisplayName: "Alex", addedAt: Date(), extraPlaceIds: nil,
            coordinateSystem: .wgs84, locationProvider: .appleMaps, providerMapUrl: nil, googlePlaceId: nil
        )
        let listPin = try XCTUnwrap(LiveMapPlace.shared(listItem, listID: UUID()))
        let threadsPin = try XCTUnwrap(LiveMapPlace.discovery(LivePublicDiscoveryVenue(
            id: "apple_maps:m-t",
            place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "m-t",
                                            name: "Threads 公開店", address: "台北市大安區永康街30號",
                                            latitude: 25.035, longitude: 121.531,
                                            coordinateSystem: "WGS84", category: "cafe"),
            posts: [LivePublicDiscoveryPost(
                id: "mp-1", platform: "threads", sourceURL: "https://www.threads.net/@u/post/1",
                authorName: "U", authorHandle: "@u", title: "good", publishedAt: nil,
                verifiedAt: "2026-12-01T00:00:00Z", visibility: "public",
                locationEvidence: "exact", cover: nil,
                place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "m-t",
                                                name: "Threads 公開店", address: "台北市大安區永康街30號",
                                                latitude: 25.035, longitude: 121.531,
                                                coordinateSystem: "WGS84", category: "cafe")
            )]
        )))

        var transitionCount = 0
        for initialSource in LiveExploreSourceFilter.allCases {
            for savedOnly in [false, true] {
                for showsFriends in [false, true] {
                    for hasList in [false, true] {
                        for broaden in [false, true] {
                            let start = LiveExploreSourceState(sourceFilter: initialSource,
                                                               savedOnly: savedOnly,
                                                               showsFriends: showsFriends,
                                                               broadenActiveList: broaden)

                            // 1) Selecting any source filter must leave a deadlock-free state.
                            for target in LiveExploreSourceFilter.allCases {
                                var s = start
                                s.select(target)
                                transitionCount += 1
                                XCTAssertEqual(s.sourceFilter, target)
                                if target.isSocialPlatform {
                                    XCTAssertFalse(s.showsFriends)
                                    XCTAssertFalse(s.savedOnly)
                                    XCTAssertFalse(s.isActiveListIsolated(hasSelectedList: hasList))
                                    XCTAssertTrue(s.wantsDiscovery(hasSelectedList: hasList))
                                } else if target == .all {
                                    XCTAssertFalse(s.showsFriends)
                                    XCTAssertFalse(s.savedOnly)
                                    XCTAssertFalse(s.isActiveListIsolated(hasSelectedList: hasList))
                                    XCTAssertTrue(s.wantsDiscovery(hasSelectedList: hasList))
                                } else if target == .saved {
                                    XCTAssertTrue(s.savedOnly)
                                    XCTAssertFalse(s.showsFriends)
                                    XCTAssertFalse(s.wantsDiscovery(hasSelectedList: hasList))
                                } else if target == .friends {
                                    XCTAssertTrue(s.showsFriends)
                                    XCTAssertEqual(s.isActiveListIsolated(hasSelectedList: hasList), hasList)
                                }
                                let resolved = LiveMapPinScope.resolve(
                                    saved: [personalPin], discovery: [threadsPin], friendEntries: [],
                                    groupPlaces: hasList ? [listPin] : [], savedPlaces: [personal],
                                    searchPin: nil, savedOnly: s.savedOnly, showsFriends: s.showsFriends,
                                    hasActiveCollaborativeList: hasList, broadenActiveList: s.broadenActiveList,
                                    sourceFilter: s.sourceFilter
                                )
                                if target == .threads {
                                    XCTAssertTrue(resolved.contains { $0.id == threadsPin.id },
                                                  "Threads selection must never be deadlocked by prior list isolation")
                                } else if target == .all {
                                    XCTAssertTrue(resolved.contains { $0.id == personalPin.id })
                                    XCTAssertTrue(resolved.contains { $0.id == threadsPin.id })
                                }
                            }

                            // 2) Broadening an active list must actually reveal saved + Explore + list pins!
                            var broadened = start
                            broadened.setBroadenActiveList(true)
                            transitionCount += 1
                            XCTAssertEqual(broadened.sourceFilter, .all)
                            XCTAssertTrue(broadened.showsFriends)
                            XCTAssertFalse(broadened.savedOnly)
                            XCTAssertTrue(broadened.wantsDiscovery(hasSelectedList: hasList))
                            let broadenedPins = LiveMapPinScope.resolve(
                                saved: [personalPin], discovery: [threadsPin], friendEntries: [],
                                groupPlaces: hasList ? [listPin] : [], savedPlaces: [personal],
                                searchPin: nil, savedOnly: broadened.savedOnly, showsFriends: broadened.showsFriends,
                                hasActiveCollaborativeList: hasList, broadenActiveList: broadened.broadenActiveList,
                                sourceFilter: broadened.sourceFilter
                            )
                            XCTAssertTrue(broadenedPins.contains { $0.id == personalPin.id })
                            XCTAssertTrue(broadenedPins.contains { $0.id == threadsPin.id })
                            if hasList { XCTAssertTrue(broadenedPins.contains { $0.id == listPin.id }) }

                            // 3) Toggling savedOnly / showsFriends stays consistent without deadlocks.
                            var toggledExplore = start
                            toggledExplore.setSavedOnly(false)
                            transitionCount += 1
                            XCTAssertNotEqual(toggledExplore.sourceFilter, .saved)

                            var toggledSaved = start
                            toggledSaved.setSavedOnly(true)
                            transitionCount += 1
                            XCTAssertFalse(toggledSaved.wantsDiscovery(hasSelectedList: hasList))

                            var friendsOff = start
                            friendsOff.setShowsFriends(false)
                            transitionCount += 1
                            XCTAssertNotEqual(friendsOff.sourceFilter, .friends)
                            XCTAssertFalse(friendsOff.isActiveListIsolated(hasSelectedList: hasList))

                            var friendsOn = start
                            friendsOn.setShowsFriends(true)
                            transitionCount += 1
                            XCTAssertTrue(friendsOn.showsFriends)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(transitionCount, LiveExploreSourceFilter.allCases.count * 16 * (LiveExploreSourceFilter.allCases.count + 5))
    }

    /// Deterministic property test over 250 randomized pin sets & extreme spans verifying:
    /// pin conservation, strict origin-lane separation, determinism, coordinate bounds,
    /// and strict zoomRegion monotonicity.
    func testSpatialClusteringPropertyInvariantsAcross250RandomScenarios() throws {
        var rng = SeededRNG(state: 0x5A77_0001)
        let spans: [MKCoordinateSpan?] = [
            nil,
            .init(latitudeDelta: 0.0, longitudeDelta: 0.0),
            .init(latitudeDelta: -1.0, longitudeDelta: 0.05),
            .init(latitudeDelta: .nan, longitudeDelta: 0.05),
            .init(latitudeDelta: .infinity, longitudeDelta: .infinity),
            .init(latitudeDelta: 0.001, longitudeDelta: 0.001),
            .init(latitudeDelta: 0.008, longitudeDelta: 0.008),
            .init(latitudeDelta: 0.08, longitudeDelta: 0.08),
            .init(latitudeDelta: 2.5, longitudeDelta: 2.5),
            .init(latitudeDelta: 170.0, longitudeDelta: 350.0)
        ]

        for trial in 0..<250 {
            let count = rng.int(in: 0..<32)
            let baseLat = [-89.5, 25.03, 31.22, 39.91, 89.5][trial % 5]
            let baseLon = [-179.9, 121.53, 121.45, 116.40, 179.9][trial % 5]
            let spread = [0.0, 0.0001, 0.004, 0.06, 1.2][rng.int(in: 0..<5)]
            var pins: [LiveMapPlace] = []
            for i in 0..<count {
                let lat = min(max(baseLat + (rng.unit() - 0.5) * spread, -89.9), 89.9)
                let lon = min(max(baseLon + (rng.unit() - 0.5) * spread, -179.9), 179.9)
                let kind = rng.int(in: 0..<4)
                let pin: LiveMapPlace?
                switch kind {
                case 0:
                    pin = LiveMapPlace.saved(savedPlace(name: "S\(i)", address: "Addr \(i)",
                                                        lat: lat, lon: lon, category: .cafe,
                                                        status: i.isMultiple(of: 2) ? .visited : .wantToGo))
                case 1:
                    let item = SaveListItem(
                        id: UUID(), source: .mapCandidate, sourceID: "sh-\(trial)-\(i)",
                        title: "Sh\(i)", subtitle: "Addr \(i)", latitude: lat, longitude: lon,
                        category: .food, rating: nil, reviewCount: nil, sourceURL: nil, photoURLs: [],
                        note: nil, addedByDisplayName: "F", addedAt: Date(), extraPlaceIds: nil,
                        coordinateSystem: .wgs84, locationProvider: .appleMaps, providerMapUrl: nil, googlePlaceId: nil
                    )
                    pin = LiveMapPlace.shared(item, listID: UUID())
                case 2:
                    let mk = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: lat, longitude: lon)))
                    mk.name = "Search\(trial)-\(i)"
                    pin = LiveMapPlace.search(mk)
                default:
                    let venue = LivePublicDiscoveryVenue(
                        id: "apple_maps:pub-\(trial)-\(i)",
                        place: LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "pub-\(trial)-\(i)",
                                                        name: "Pub\(i)", address: "Addr \(i)",
                                                        latitude: lat, longitude: lon,
                                                        coordinateSystem: "WGS84", category: "food"),
                        posts: []
                    )
                    pin = LiveMapPlace.discovery(venue)
                }
                if let pin { pins.append(pin) }
            }

            let span = spans[trial % spans.count]
            let groups = LiveExplorePinGroup.group(pins, span: span)
            let groupsRepeat = LiveExplorePinGroup.group(pins, span: span)

            // Determinism
            XCTAssertEqual(groups.map(\.id), groupsRepeat.map(\.id))

            // Conservation of exact pin multiset
            let flattenedIDs = groups.flatMap { $0.pins.map(\.id) }
            XCTAssertEqual(flattenedIDs.count, pins.count)
            XCTAssertEqual(flattenedIDs.sorted(), pins.map(\.id).sorted())

            for group in groups {
                // Five-second state boundary: every pin inside a cluster shares one exact origin.
                let origins = Set(group.pins.map(\.origin))
                XCTAssertEqual(origins.count, 1, "Cluster merged multiple origins: \(origins)")
                XCTAssertTrue(group.center.latitude.isFinite && (-90.0...90.0).contains(group.center.latitude))
                XCTAssertTrue(group.center.longitude.isFinite && (-180.0...180.0).contains(group.center.longitude))

                if let span {
                    let zoom = group.zoomRegion(currentSpan: span)
                    if !span.latitudeDelta.isFinite || !span.longitudeDelta.isFinite
                        || span.latitudeDelta <= 0 || span.longitudeDelta <= 0 {
                        XCTAssertNil(zoom, "Invalid span must never produce a zoomRegion")
                    } else if let zoom {
                        XCTAssertTrue(zoom.span.latitudeDelta.isFinite && zoom.span.latitudeDelta > 0)
                        XCTAssertTrue(zoom.span.longitudeDelta.isFinite && zoom.span.longitudeDelta > 0)
                        XCTAssertLessThan(zoom.span.latitudeDelta, min(span.latitudeDelta, 180.0))
                        XCTAssertLessThan(zoom.span.longitudeDelta, min(span.longitudeDelta, 360.0))
                    }
                }
            }
        }
    }

    /// Fuzz/property test over 200 randomized queries verifying grounded AI subset & stability invariants.
    func testGroundedAssistantFuzzPropertyInvariants() {
        var rng = SeededRNG(state: 0xA1_F00D)
        let places = [
            savedPlace(name: "永康咖啡", address: "台北市大安區永康街10號", lat: 25.032, lon: 121.529, category: .cafe, status: .wantToGo),
            savedPlace(name: "萊萊小籠", address: "上海市黄浦区天津路506号", lat: 31.235, lon: 121.478, category: .food, status: .visited),
            savedPlace(name: "三里屯酒吧", address: "北京市朝阳区三里屯路19号", lat: 39.935, lon: 116.455, category: .bar, status: .wantToGo),
            savedPlace(name: "大安選物書店", address: "台北市大安區新生南路", lat: 25.028, lon: 121.533, category: .shopping, status: .visited)
        ]
        let placeIDs = Set(places.map(\.id))

        // Repeated synonyms must consume cleanly without leaving stray tokens.
        let repeated = LiveGroundedPlaceAssistant.evaluate(query: "台北 台北 咖啡 coffee cafes!", in: places)
        XCTAssertTrue(repeated.keywords.isEmpty, "Repeated synonyms left stray keywords: \(repeated.keywords)")
        XCTAssertEqual(repeated.matches.map(\.id), [places[0].id])

        let fragments = ["台北", "臺北", "上海", "北京", "Taipei", "Shanghai", "Beijing",
                         "咖啡", "咖啡廳", "cafes", "food", "美食", "bar", "酒吧", "shopping",
                         "想去", "還沒去過", "去過", "visited", "unvisited", "☕️", "🍜", "!!", "???", "   ",
                         "永康", "小籠", "三里屯", "nonexistent_xyz_999", "https://instagram.com/p/abc"]

        for _ in 0..<200 {
            let partsCount = rng.int(in: 0..<5)
            let query = (0..<partsCount).map { _ in fragments[rng.int(in: 0..<fragments.count)] }.joined(separator: " ")
            let result = LiveGroundedPlaceAssistant.evaluate(query: query, in: places)
            XCTAssertEqual(result.totalSavedCount, places.count)
            XCTAssertTrue(Set(result.matches.map(\.id)).isSubset(of: placeIDs),
                          "Assistant fabricated a place not in input set")
            if result.isLinkHandoff {
                XCTAssertTrue(result.matches.isEmpty)
            }
            // Every returned place must satisfy every detected structured filter.
            for match in result.matches {
                if let city = result.detectedCity { XCTAssertTrue(city.matches(place: match)) }
                if let cat = result.detectedCategory { XCTAssertEqual(match.category, cat) }
                if let status = result.detectedStatus { XCTAssertEqual(match.status, status) }
            }
        }
    }

    /// Property test over 100 randomized place collections verifying zero private note or URL leakage.
    func testProfileShareSummaryPrivacyPropertyAcross100RandomCollections() {
        var rng = SeededRNG(state: 0x9981_CAFE)
        for trial in 0..<100 {
            let count = rng.int(in: 1..<12)
            var places: [Place] = []
            var secrets: [String] = []
            for i in 0..<count {
                var p = savedPlace(name: "Shop\nLine\(i)\t\(trial)", address: "台北市大安區永康街\(i)號",
                                   lat: 25.03, lon: 121.53, category: .cafe,
                                   status: rng.int(in: 0..<2) == 0 ? .visited : .wantToGo)
                let secretNote = "SECRET_NOTE_\(trial)_\(i)_\(rng.next())"
                let secretURL = "https://private.example/\(trial)/\(i)/\(rng.next())"
                p.note = secretNote
                p.sourceUrl = secretURL
                places.append(p)
                secrets.append(secretNote)
                secrets.append(secretURL)
            }
            for lang in [AppLanguage.english, .traditionalChinese] {
                let text = LiveProfileShareSummary.text(places: places, language: lang)
                for secret in secrets {
                    XCTAssertFalse(text.contains(secret), "Profile share summary leaked private field: \(secret)")
                }
                // Newlines inside place names must be collapsed so share output has <= 3 clean lines.
                XCTAssertLessThanOrEqual(text.components(separatedBy: "\n").count, 3)
            }
        }
    }

    /// Seeded property test over 200 randomized adversarial backend responses verifying:
    /// 1) Request builder bounds places <= 200, query <= 600, and serializes want_to_go/visited accurately.
    /// 2) Sanitizer NEVER admits any matchedPlaceId or taxiCard.placeId outside the user's real saved places.
    /// 3) Duplicate IDs are deduplicated, matches capped <= 12, non-http(s) URLs rejected, empty answers replaced.
    func testEmptyLibraryNearbyDiscoveryPreservesAttributionAndDoesNotSave() async throws {
        let request = try XCTUnwrap(LiveUnifiedSearchConversation.buildAssistantRequest(
            query: "Restaurants near me", places: [], language: .english, turns: []
        ))
        XCTAssertTrue(request.places.isEmpty)
        XCTAssertEqual(request.supportsGroundingSources, true)
        XCTAssertEqual(request.locale, "en")
        let withoutLocation = try await LiveAssistantSubmission.prepare(request, shareLocation: false)
        XCTAssertNil(withoutLocation.nearby)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(withoutLocation)) as? [String: Any])
        XCTAssertNil(encoded["nearby"])

        let source = LiveAssistantGroundingPlace(title: "Cafe East", uri: "https://maps.app.goo.gl/CafeEast1")
        let reply = try await LiveGroundedAssistantClient.resolve(
            query: request.query, places: [], language: .english, activeCity: .all
        ) { submitted in
            XCTAssertEqual(submitted, request)
            return SaveAssistantQueryResponse(
                answer: "Try Cafe East.", matchedPlaceIds: [UUID().uuidString], detectedUrl: nil,
                taxiCard: nil, mode: "gemini", model: nil, groundingPlaces: [source]
            )
        }
        XCTAssertEqual(reply.answer, "Try Cafe East.")
        XCTAssertEqual(reply.groundingPlaces, [source])
        XCTAssertTrue(reply.matches.isEmpty)
        XCTAssertNil(reply.taxiCard)
    }

    func testNearbyLocationIsOptInApproximateAndFresh() throws {
        for language in AppLanguage.allCases {
            let prompts = LiveUnifiedSearchEngine.quickPrompts(for: [], language: language)
            XCTAssertFalse(prompts.isEmpty)
            XCTAssertTrue(prompts.allSatisfy { LiveAssistantSubmission(query: $0).asksNearby })
        }
        for text in ["Where can I eat NEAR ME?", "附近有什麼好吃的？", "Restaurants nearby"] {
            XCTAssertTrue(LiveAssistantSubmission(query: text).asksNearby)
        }
        for text in ["Dinner in Aurora", "https://example.com/nearby", "linear method cafe", "unnearby spot"] {
            XCTAssertFalse(LiveAssistantSubmission(query: text).asksNearby, "Unexpected nearby match for: \(text)")
        }
        // Distinct submissions with identical query text keep distinct IDs so .onChange(of: pending) never drops retries.
        let chipSubmission = LiveAssistantSubmission(query: "Restaurants near me")
        XCTAssertNotEqual(chipSubmission, LiveAssistantSubmission(query: "Restaurants near me"))
        // Selecting a discovery chip updates `prompt` before `.onChange(of: prompt)` fires; matching pending submission must NOT be cancelled.
        XCTAssertFalse(LiveAssistantSubmission.shouldCancelPending(
            forNextPrompt: "Restaurants near me",
            activeQueryText: nil,
            pendingSubmission: chipSubmission
        ))
        XCTAssertFalse(LiveAssistantSubmission.shouldCancelPending(
            forNextPrompt: "  Restaurants near me  ",
            activeQueryText: nil,
            pendingSubmission: chipSubmission
        ))
        // Editing or clearing the prompt must still cancel the pending submission.
        XCTAssertTrue(LiveAssistantSubmission.shouldCancelPending(
            forNextPrompt: "Sushi in Tokyo",
            activeQueryText: nil,
            pendingSubmission: chipSubmission
        ))
        XCTAssertTrue(LiveAssistantSubmission.shouldCancelPending(
            forNextPrompt: "",
            activeQueryText: nil,
            pendingSubmission: chipSubmission
        ))
        let now = Date()
        func fix(age: TimeInterval, accuracy: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: 39.68123, longitude: -104.86123), altitude: 0,
                       horizontalAccuracy: accuracy, verticalAccuracy: 10, timestamp: now.addingTimeInterval(-age))
        }
        let rounded = try XCTUnwrap(LiveAssistantSubmission.approximate(fix(age: 30, accuracy: 10), now: now))
        XCTAssertEqual(rounded.latitude, 39.68)
        XCTAssertEqual(rounded.longitude, -104.86)
        for (age, accuracy) in [(300.0, 10.0), (-10, 10), (0, -1), (0, 4000)] {
            XCTAssertNil(LiveAssistantSubmission.approximate(fix(age: age, accuracy: accuracy), now: now))
        }
        // Coordinates rounding to Null Island (0, 0) must be rejected; near-zero single axis normalizes -0.0 -> +0.0.
        let nearZero = CLLocation(coordinate: .init(latitude: 0.004, longitude: -0.004), altitude: 0,
                                  horizontalAccuracy: 10, verticalAccuracy: 10, timestamp: now)
        XCTAssertNil(LiveAssistantSubmission.approximate(nearZero, now: now))
        let negZeroLat = CLLocation(coordinate: .init(latitude: -0.004, longitude: 25.004), altitude: 0,
                                    horizontalAccuracy: 10, verticalAccuracy: 10, timestamp: now)
        let normalized = LiveAssistantSubmission.approximate(negZeroLat, now: now)
        XCTAssertEqual(normalized, .init(latitude: 0, longitude: 25))
        XCTAssertEqual(normalized?.latitude.sign, .plus)
        XCTAssertNil(LiveAssistantSubmission.approximate(nil, now: now))
    }

    @MainActor
    func testNearbyLocationTimeoutAndCancellationNeverStallAssistant() async throws {
        // 1. Fast fix returns immediately.
        let expected = CLLocation(latitude: 39.68, longitude: -104.86)
        let fast = try await LiveAssistantSubmission.resolveLocationWithTimeout(timeout: .seconds(2)) {
            expected
        }
        XCTAssertEqual(fast?.coordinate.latitude, 39.68)

        // 2. Hung CoreLocation fetch resolves to nil on timeout instead of stalling indefinitely.
        let timedOut = try await LiveAssistantSubmission.resolveLocationWithTimeout(timeout: .milliseconds(40)) {
            try? await Task.sleep(for: .seconds(30))
            return expected
        }
        XCTAssertNil(timedOut)

        // 3. Task cancellation exits immediately with CancellationError.
        let task = Task { @MainActor in
            try await LiveAssistantSubmission.resolveLocationWithTimeout(timeout: .seconds(30)) {
                try? await Task.sleep(for: .seconds(30))
                return expected
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected.
        }
    }

    func testAssistantClientGroundingAndBoundingInvariantsAcross200RandomResponses() throws {
        var rng = SeededRNG(state: 0xA157_2026)

        // 1) Request bounding, blank-name filtering, & active-city prioritization when > 200 places exist.
        var blankNamePlace = savedPlace(
            name: "   \n\t  ", address: "上海市徐匯區安福路1號",
            lat: 31.21, lon: 121.44, category: .cafe, status: .wantToGo
        )
        blankNamePlace.createdAt = Date(timeIntervalSince1970: 1_900_000_000) // newest, must still be dropped
        let largePlaces: [Place] = [blankNamePlace] + (0..<245).map { idx in
            let isShanghai = idx >= 210
            var p = savedPlace(
                name: isShanghai ? "上海店 \(idx)" : "台北店 \(idx)",
                address: isShanghai ? "上海市徐匯區武康路\(idx)號" : "台北市大安區永康街\(idx)號",
                lat: isShanghai ? 31.21 : 25.03,
                lon: isShanghai ? 121.44 : 121.53,
                category: PlaceCategory.allCases[idx % PlaceCategory.allCases.count],
                status: idx % 2 == 0 ? .wantToGo : .visited
            )
            p.createdAt = Date(timeIntervalSince1970: 1_800_000_000 + Double(idx))
            return p
        }
        let oversizedQuery = String(repeating: "上海咖啡", count: 250) // 1,000 chars
        let req = try XCTUnwrap(LiveGroundedAssistantClient.buildRequest(
            query: "   \(oversizedQuery)   ",
            places: largePlaces,
            language: .traditionalChinese,
            activeCity: .shanghai
        ))
        XCTAssertEqual(req.query.count, LiveGroundedAssistantClient.maxQueryLength)
        XCTAssertEqual(req.locale, "zh-Hant")
        XCTAssertEqual(req.city, "Shanghai")
        XCTAssertEqual(req.places.count, LiveGroundedAssistantClient.maxPlaces)
        XCTAssertTrue(req.places.allSatisfy { !$0.name.isEmpty })
        XCTAssertFalse(req.places.contains { $0.id == blankNamePlace.id.uuidString })
        XCTAssertTrue(req.places.allSatisfy { $0.status == "want_to_go" || $0.status == "visited" })
        // Active city places (35 Shanghai places) must be prioritized before non-Shanghai places.
        XCTAssertEqual(req.places.prefix(35).filter { $0.city == "Shanghai" }.count, 35)
        XCTAssertNil(LiveGroundedAssistantClient.buildRequest(
            query: "   \n\t  ", places: largePlaces, language: .english, activeCity: .all
        ))

        // 2) Defense-in-depth grounding sanitizer across 200 randomized adversarial responses.
        let corpus: [Place] = (0..<18).map { i in
            savedPlace(
                name: "Saved Spot \(i)",
                address: i % 2 == 0 ? "台北市大安區仁愛路\(i)號" : "上海市靜安區南京西路\(i)號",
                lat: i % 2 == 0 ? 25.035 : 31.225,
                lon: i % 2 == 0 ? 121.545 : 121.455,
                category: PlaceCategory.allCases[i % PlaceCategory.allCases.count],
                status: i % 3 == 0 ? .visited : .wantToGo
            )
        }
        let realIDs = Set(corpus.map(\.id))
        let badURLs: [String?] = [
            nil, "", "   ", "javascript:alert(1)", "file:///etc/passwd",
            "ftp://example.com/post", "https://user:pass@instagram.com/p/abc/",
            "https://www.instagram.com/p/ValidPost123/",
            "http://example.com/place"
        ]

        for trial in 0..<200 {
            let candidateCount = rng.int(in: 0..<30)
            var rawIDs: [String] = []
            for _ in 0..<candidateCount {
                switch rng.int(in: 0..<5) {
                case 0:
                    rawIDs.append(corpus[rng.int(in: 0..<corpus.count)].id.uuidString)
                case 1:
                    rawIDs.append("  \(corpus[rng.int(in: 0..<corpus.count)].id.uuidString.lowercased())  ")
                case 2:
                    rawIDs.append(UUID().uuidString) // Hallucinated UUID
                case 3:
                    rawIDs.append("invented-venue-\(rng.next())") // Non-UUID forgery
                default:
                    rawIDs.append("")
                }
            }

            let taxiCard: SaveAssistantTaxiCard?
            switch rng.int(in: 0..<4) {
            case 0:
                taxiCard = nil
            case 1:
                let valid = corpus[rng.int(in: 0..<corpus.count)]
                taxiCard = SaveAssistantTaxiCard(
                    placeId: rng.int(in: 0..<2) == 0 ? valid.id.uuidString.lowercased() : valid.id.uuidString,
                    localName: rng.int(in: 0..<4) == 0 ? "   " : valid.name,
                    localAddress: rng.int(in: 0..<4) == 0 ? "" : valid.address
                )
            case 2:
                // Forged taxi card pointing at a non-existent place ID.
                taxiCard = SaveAssistantTaxiCard(
                    placeId: UUID().uuidString,
                    localName: "Hallucinated Bistro",
                    localAddress: "999 Fake Road"
                )
            default:
                taxiCard = SaveAssistantTaxiCard(placeId: "not-a-place", localName: "X", localAddress: "Y")
            }

            let lang: AppLanguage = trial % 2 == 0 ? .english : .traditionalChinese
            let answerText = rng.int(in: 0..<4) == 0 ? "   \n  " : String(repeating: "A", count: rng.int(in: 1..<800))
            let response = SaveAssistantQueryResponse(
                answer: answerText,
                matchedPlaceIds: rawIDs,
                detectedUrl: badURLs[rng.int(in: 0..<badURLs.count)],
                taxiCard: taxiCard,
                mode: trial % 3 == 0 ? "gemini" : "fallback",
                model: "gemini-2.5-flash"
            )
            let local = LiveGroundedPlaceAssistant.evaluate(query: "cafe", in: corpus)
            let sanitized = LiveGroundedAssistantClient.sanitize(
                response: response, against: corpus, language: lang, fallback: local
            )

            // Strict grounding invariant: zero hallucinated places ever admitted.
            XCTAssertTrue(Set(sanitized.matches.map(\.id)).isSubset(of: realIDs),
                          "Sanitizer admitted hallucinated place ID on trial \(trial)")
            XCTAssertEqual(sanitized.matches.count, Set(sanitized.matches.map(\.id)).count,
                           "Sanitizer failed to deduplicate matchedPlaceIds on trial \(trial)")
            XCTAssertLessThanOrEqual(sanitized.matches.count, LiveGroundedAssistantClient.maxReturnedMatches)

            // Strict taxi-card grounding invariant.
            if let card = sanitized.taxiCard {
                XCTAssertTrue(realIDs.contains(card.place.id))
                XCTAssertFalse(card.localName.isEmpty)
                XCTAssertFalse(card.localAddress.isEmpty)
            }

            // Strict URL scheme invariant.
            if let urlStr = sanitized.detectedURL {
                let comps = URLComponents(string: urlStr)
                XCTAssertTrue(["http", "https"].contains(comps?.scheme?.lowercased() ?? ""))
                XCTAssertNil(comps?.user)
                XCTAssertNil(comps?.password)
            }

            // Answer is always non-empty and bounded.
            XCTAssertFalse(sanitized.answer.isEmpty)
            XCTAssertLessThanOrEqual(sanitized.answer.count, LiveGroundedAssistantClient.maxQueryLength)
        }
    }

    func testAssistantClientOfflineTimeoutFallbackAndCancellation() async throws {
        let taipeiCafe = savedPlace(
            name: "Fika Fika Cafe", address: "台北市中山區伊通街33號",
            lat: 25.051, lon: 121.534, category: .cafe, status: .wantToGo
        )
        let shanghaiFood = savedPlace(
            name: "人和館", address: "上海市徐匯區肇嘉浜路407號",
            lat: 31.2016, lon: 121.4601, category: .food, status: .visited
        )
        let places = [taipeiCafe, shanghaiFood]

        // 1) Offline / timeout / server errors seamlessly fall back to local deterministic grounding.
        let failures: [Error] = [
            URLError(.notConnectedToInternet),
            URLError(.timedOut),
            SupabaseError.notConfigured
        ]
        for error in failures {
            let reply = try await LiveGroundedAssistantClient.resolve(
                query: "台北想去咖啡",
                places: places,
                language: .traditionalChinese,
                activeCity: .taipei,
                remote: { _ in throw error }
            )
            XCTAssertEqual(reply.source, .localFallback)
            XCTAssertEqual(reply.matches.map(\.id), [taipeiCafe.id])
            XCTAssertNil(reply.taxiCard)
        }

        // 2) Cancellation must propagate cleanly (never masked as a fallback reply).
        do {
            _ = try await LiveGroundedAssistantClient.resolve(
                query: "台北咖啡",
                places: places,
                language: .traditionalChinese,
                activeCity: .taipei,
                remote: { _ in throw CancellationError() }
            )
            XCTFail("Expected CancellationError to propagate")
        } catch is CancellationError {
            // Expected.
        }

        // 3) Valid Gemini response preserves grounded matches, taxi card, and verified URL.
        let liveReply = try await LiveGroundedAssistantClient.resolve(
            query: "給我人和館的司機地址卡",
            places: places,
            language: .traditionalChinese,
            activeCity: .shanghai,
            remote: { request in
                XCTAssertEqual(request.city, "Shanghai")
                XCTAssertEqual(request.locale, "zh-Hant")
                return SaveAssistantQueryResponse(
                    answer: "這是「人和館」的司機地址卡，可直接給師傅看或複製貼到滴滴。",
                    matchedPlaceIds: [shanghaiFood.id.uuidString, UUID().uuidString],
                    detectedUrl: nil,
                    taxiCard: SaveAssistantTaxiCard(
                        placeId: shanghaiFood.id.uuidString,
                        localName: "人和館",
                        localAddress: "上海市徐匯區肇嘉浜路407號"
                    ),
                    mode: "gemini",
                    model: "gemini-2.5-flash"
                )
            }
        )
        XCTAssertEqual(liveReply.source, .gemini)
        XCTAssertEqual(liveReply.matches.map(\.id), [shanghaiFood.id])
        XCTAssertEqual(liveReply.taxiCard?.place.id, shanghaiFood.id)
        XCTAssertEqual(liveReply.taxiCard?.localAddress, "上海市徐匯區肇嘉浜路407號")
    }

    func testExploreSourceFilterSupportsAllSevenPlatforms() throws {
        let sevenPlatforms: [(filter: LiveExploreSourceFilter, key: String, url: String)] = [
            (.threads, "threads", "https://www.threads.com/@fixture/post/PostA"),
            (.instagram, "instagram", "https://www.instagram.com/p/PostB/"),
            (.xiaohongshu, "xiaohongshu", "https://www.xiaohongshu.com/explore/abcdef0123456789abcdef01"),
            (.youtube, "youtube", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
            (.tiktok, "tiktok", "https://www.tiktok.com/@foodie/video/7321000000000000001"),
            (.douyin, "douyin", "https://www.douyin.com/video/7321000000000000002"),
            (.x, "x", "https://x.com/foodie_tw/status/1850000000000000001")
        ]

        var spoofedPlace = savedPlace(
            name: "Spoofed Host", address: "台北市大安區忠孝東路1號",
            lat: 25.04, lon: 121.55, category: .food, status: .wantToGo
        )
        spoofedPlace.sourceUrl = "https://evil-x.com/foodie/status/123"
        let spoofedPin = try XCTUnwrap(LiveMapPlace.saved(spoofedPlace))
        XCTAssertFalse(LiveExploreSourceFilter.x.matches(pin: spoofedPin))

        for entry in sevenPlatforms {
            XCTAssertTrue(entry.filter.isSocialPlatform)
            XCTAssertEqual(entry.filter.socialPlatformKey, entry.key)
            XCTAssertFalse(LiveExploreSourceFilter.shortBadge(for: entry.key, language: .english).isEmpty)
            XCTAssertFalse(LiveExploreSourceFilter.shortBadge(for: entry.key, language: .traditionalChinese).isEmpty)
            XCTAssertNotEqual(LiveExploreSourceFilter.symbol(for: entry.key), "link")
            XCTAssertFalse(LivePublicDiscoverySummary.platformName(entry.key).isEmpty)

            let publicPin = try XCTUnwrap(LiveMapPlace.discovery(LivePublicDiscoveryVenue(
                id: "apple_maps:venue-\(entry.key)",
                place: LivePublicDiscoveryPlace(
                    provider: "apple_maps", providerPlaceID: "venue-\(entry.key)",
                    name: "Venue \(entry.key)", address: "台北市大安區永康街10號",
                    latitude: 25.033, longitude: 121.529, coordinateSystem: "WGS84", category: "food"
                ),
                posts: [LivePublicDiscoveryPost(
                    id: "\(entry.key):id1", platform: entry.key, sourceURL: entry.url,
                    authorName: "Author", authorHandle: "author", title: "Title",
                    publishedAt: nil, verifiedAt: "2026-11-14T12:00:00Z",
                    visibility: "public", locationEvidence: "reviewed_match", cover: nil,
                    place: LivePublicDiscoveryPlace(
                        provider: "apple_maps", providerPlaceID: "venue-\(entry.key)",
                        name: "Venue \(entry.key)", address: "台北市大安區永康街10號",
                        latitude: 25.033, longitude: 121.529, coordinateSystem: "WGS84", category: "food"
                    )
                )]
            )))
            XCTAssertTrue(entry.filter.matches(pin: publicPin), "Filter \(entry.key) should match its public pin")
            for other in sevenPlatforms where other.filter != entry.filter {
                XCTAssertFalse(other.filter.matches(pin: publicPin),
                               "Filter \(other.key) must not match \(entry.key) public pin")
            }

            var saved = savedPlace(
                name: "Saved \(entry.key)", address: "台北市大安區永康街11號",
                lat: 25.034, lon: 121.530, category: .food, status: .wantToGo
            )
            saved.sourceUrl = entry.url
            saved.sourcePlatform = entry.filter.sourcePlatform ?? .other
            let savedPin = try XCTUnwrap(LiveMapPlace.saved(saved))
            XCTAssertTrue(entry.filter.matches(pin: savedPin), "Filter \(entry.key) should match its saved pin")
        }
    }

    /// Property test over 150 randomized multi-category saved-pin sets verifying:
    /// 1) Cluster <-> Single collapse NEVER collides on `LiveExplorePinGroup.id`.
    /// 2) `All -> empty category -> All` and `All -> single-pin category -> All` restore exact pin & group IDs.
    /// 3) Group IDs are order-independent and encode origin + cardinality + sorted members.
    func testMapCategoryRoundTripNeverCollidesClusterAndSinglePinIDs() throws {
        var rng = SeededRNG(state: 0xCA7E_6091)
        let clusterSpan = MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)

        for trial in 0..<150 {
            let cafeCount = rng.int(in: 1..<4)
            let foodCount = rng.int(in: 1..<5)
            var savedPlaces: [Place] = []
            for i in 0..<cafeCount {
                savedPlaces.append(savedPlace(
                    name: "Cafe \(trial)-\(i)",
                    address: "台北市大安區永康街\(i + 1)號",
                    lat: 25.0330 + Double(i) * 0.0002,
                    lon: 121.5290 + Double(i) * 0.0002,
                    category: .cafe,
                    status: .wantToGo
                ))
            }
            for i in 0..<foodCount {
                savedPlaces.append(savedPlace(
                    name: "Food \(trial)-\(i)",
                    address: "台北市大安區永康街\(i + 20)號",
                    lat: 25.0332 + Double(i) * 0.0002,
                    lon: 121.5292 + Double(i) * 0.0002,
                    category: .food,
                    status: .visited
                ))
            }
            let savedPins = savedPlaces.compactMap(LiveMapPlace.saved)

            // Baseline: All categories
            let allBefore = LiveMapPinScope.resolve(
                saved: savedPins, discovery: [], friendEntries: [], groupPlaces: [],
                savedPlaces: savedPlaces, savedOnly: true, category: nil, sourceFilter: .saved
            )
            let allGroupsBefore = LiveExplorePinGroup.group(allBefore, span: clusterSpan)
            XCTAssertEqual(allBefore.count, savedPins.count)

            // Transition 1: All -> empty category (.stay) -> All
            let emptyPins = LiveMapPinScope.resolve(
                saved: savedPins, discovery: [], friendEntries: [], groupPlaces: [],
                savedPlaces: savedPlaces, savedOnly: true, category: .stay, sourceFilter: .saved
            )
            XCTAssertTrue(emptyPins.isEmpty)
            XCTAssertTrue(LiveExplorePinGroup.group(emptyPins, span: clusterSpan).isEmpty)

            let allAfterEmpty = LiveMapPinScope.resolve(
                saved: savedPins, discovery: [], friendEntries: [], groupPlaces: [],
                savedPlaces: savedPlaces, savedOnly: true, category: nil, sourceFilter: .saved
            )
            let allGroupsAfterEmpty = LiveExplorePinGroup.group(allAfterEmpty, span: clusterSpan)
            XCTAssertEqual(allGroupsAfterEmpty.map(\.id), allGroupsBefore.map(\.id))
            XCTAssertEqual(allAfterEmpty.map(\.id), allBefore.map(\.id))

            // Transition 2: All -> single-category (.cafe) -> All (cluster collapses to single or smaller cluster)
            let cafePins = LiveMapPinScope.resolve(
                saved: savedPins, discovery: [], friendEntries: [], groupPlaces: [],
                savedPlaces: savedPlaces, savedOnly: true, category: .cafe, sourceFilter: .saved
            )
            let cafeGroups = LiveExplorePinGroup.group(cafePins, span: clusterSpan)
            XCTAssertEqual(cafePins.count, cafeCount)

            let allClusterIDs = Set(allGroupsBefore.filter { $0.pins.count > 1 }.map(\.id))
            for single in cafeGroups where single.pins.count == 1 {
                XCTAssertTrue(single.id.hasPrefix("single:saved:"))
                XCTAssertFalse(allClusterIDs.contains(single.id),
                               "Collapsed single pin must NEVER reuse its parent cluster's Annotation ID")
            }
            for cluster in allGroupsBefore where cluster.pins.count > 1 {
                XCTAssertTrue(cluster.id.hasPrefix("cluster:saved:\(cluster.pins.count):"))
                // Order-independent structural identity
                let reversedID = LiveExplorePinGroup.structuralID(for: Array(cluster.pins.reversed()))
                XCTAssertEqual(cluster.id, reversedID)
            }

            let allAfterCafe = LiveMapPinScope.resolve(
                saved: savedPins, discovery: [], friendEntries: [], groupPlaces: [],
                savedPlaces: savedPlaces, savedOnly: true, category: nil, sourceFilter: .saved
            )
            let allGroupsAfterCafe = LiveExplorePinGroup.group(allAfterCafe, span: clusterSpan)
            XCTAssertEqual(allGroupsAfterCafe.map(\.id), allGroupsBefore.map(\.id))
            XCTAssertEqual(allAfterCafe.map(\.id), allBefore.map(\.id))
        }
    }

    /// Seeded property test over 200 randomized capture outcomes verifying:
    /// 1) 1-tap quick-confirm ONLY triggers for a single exact verified place (`status == "review"`,
    ///    non-generic name, valid non-zero finite coords, no blocking missingInfo, confidence >= 0.65).
    /// 2) Multi-place (2+), ambiguous, unplaced, source_only, low-confidence, or coord-less clues
    ///    ALWAYS fall back to the hidden Review inbox (`nil`).
    /// 3) Once confirmed/saved, `LiveLibraryReviewProjection.eligible` drops to 0 (zero-visibility invariant).
    func testSinglePlaceQuickConfirmEligibilityPropertyAcross200RandomCaptures() {
        var rng = SeededRNG(state: 0x51C6_1E7A)

        // Explicit positive exact-match case + duplicate-same-UUID dedup
        let exact = candidate(name: "Fika Fika Cafe", address: "台北市中山區伊通街33號", status: "review")
        XCTAssertEqual(
            SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [exact.id], candidates: [exact])?.id,
            exact.id
        )
        XCTAssertEqual(
            SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [exact.id, exact.id], candidates: [exact])?.id,
            exact.id
        )

        // Multi-place capture MUST route to Review inbox (nil)
        let second = candidate(name: "Simple Kaffa", address: "台北市中正區忠孝東路二段27號", status: "review")
        XCTAssertNil(
            SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [exact.id, second.id], candidates: [exact, second])
        )
        XCTAssertNil(
            SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [], candidates: [exact])
        )

        // Zero-visibility review projection invariant once candidates are confirmed/saved/dismissed/replaced
        let confirmed = candidate(name: "Saved Spot", address: "台北市大安區仁愛路1號", status: "confirmed")
        let dismissed = candidate(name: "Skipped", address: "台北市大安區仁愛路2號", status: "dismissed")
        var replaced = candidate(name: "Old Split", address: "台北市大安區仁愛路3號", status: "review")
        replaced.supersededByCandidateID = exact.id
        let zeroProjection = LiveLibraryReviewProjection(
            candidates: [confirmed, dismissed, replaced],
            batchIDs: nil,
            query: ""
        )
        XCTAssertTrue(zeroProjection.eligible.isEmpty)

        // 200 randomized adversarial candidate states
        let statuses = ["review", "source_only", "needs_more_evidence", "confirmed", "dismissed"]
        let names = ["Fika Fika Cafe", "人和館", "", "   \n", "Source clue", "source clue"]
        let coords: [(Double?, Double?)] = [
            (25.033, 121.529),
            (31.2304, 121.4737),
            (nil, nil),
            (25.033, nil),
            (0.0, 0.0),
            (95.0, 121.5),
            (.nan, 121.5)
        ]
        let missingPools: [[String]] = [
            [],
            ["Opening hours"],
            ["Exact place"],
            ["Location"],
            ["Address"],
            ["Ambiguous venue"],
            ["Multiple places"],
            ["Analysis pending"],
            [PlaceReviewCandidate.unplacedInboxMarker]
        ]
        let confidences: [Double?] = [nil, 0.92, 0.65, 0.64, 0.2, .nan]

        for trial in 0..<200 {
            let status = statuses[rng.int(in: 0..<statuses.count)]
            let name = names[rng.int(in: 0..<names.count)]
            let (lat, lon) = coords[rng.int(in: 0..<coords.count)]
            let missing = missingPools[rng.int(in: 0..<missingPools.count)]
            let confidence = confidences[rng.int(in: 0..<confidences.count)]
            let hasReplacement = rng.int(in: 0..<6) == 0
            let isMultiImport = rng.int(in: 0..<5) == 0

            var item = PlaceReviewCandidate(
                id: UUID(),
                captureId: nil,
                name: name,
                address: "台北市大安區永康街\(trial)號",
                city: "Taipei",
                latitude: lat,
                longitude: lon,
                evidence: [],
                confidence: confidence,
                missingInfo: missing,
                status: status,
                createdAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
            if hasReplacement { item.supersededByCandidateID = UUID() }

            let importedIDs = isMultiImport ? [item.id, exact.id] : [item.id]
            let eligible = SaveCaptureQuickConfirmPolicy.eligibleCandidate(
                importedIDs: importedIDs,
                candidates: [item, exact]
            )

            let expectedValidName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Source clue") != .orderedSame
            let expectedValidCoords: Bool = {
                guard let lat, let lon, lat.isFinite, lon.isFinite,
                      (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon),
                      !(abs(lat) < 0.0001 && abs(lon) < 0.0001) else { return false }
                return true
            }()
            let expectedNoBlockingMissing = !missing.contains { raw in
                let l = raw.lowercased()
                return l.contains("exact place") || l.contains("location") || l.contains("address")
                    || l.contains("coordinate") || l.contains("ambiguous") || l.contains("multiple")
                    || l.contains("analysis pending") || l == PlaceReviewCandidate.unplacedInboxMarker.lowercased()
            }
            let expectedConfidence = confidence.map { $0.isFinite && $0 >= 0.65 } ?? true
            let shouldBeEligible = !isMultiImport
                && status == "review"
                && !hasReplacement
                && expectedValidName
                && expectedValidCoords
                && expectedNoBlockingMissing
                && expectedConfidence

            if shouldBeEligible {
                XCTAssertEqual(eligible?.id, item.id, "Expected single exact candidate eligible on trial \(trial)")
            } else {
                XCTAssertNil(eligible, "Expected ineligible candidate to route to Review inbox on trial \(trial)")
            }
        }
    }

    func testFreeSavedPlaceLimitIs50AcrossPolicyHandoffAndClip() {
        XCTAssertEqual(SAVEProAccessPolicy.freeSavedPlaceLimit, 50)
        XCTAssertEqual(SAVEProAccessPolicy.freeDailyAILimit, 10)
        XCTAssertEqual(ClipListHandoff.freeLimit, 50)
        XCTAssertEqual(ClipListSaveCounts.freeLimit, 50)
        XCTAssertEqual(SavePlaceLimitError.parkedInUnplacedInbox.errorDescription, "Free: 50 places")
        XCTAssertEqual(SavePlaceLimitGate.decide(tier: .free, savedPlaceCount: 49), .allowed)
        XCTAssertEqual(SavePlaceLimitGate.decide(tier: .free, savedPlaceCount: 50), .overFreeLimit)
        XCTAssertEqual(SavePlaceLimitGate.decide(tier: .free, savedPlaceCount: 51), .overFreeLimit)
        XCTAssertEqual(SavePlaceLimitGate.remainingNewSaves(tier: .free, savedPlaceCount: 49), 1)
        XCTAssertEqual(SavePlaceLimitGate.remainingNewSaves(tier: .free, savedPlaceCount: 50), 0)
        XCTAssertEqual(SavePlaceLimitGate.decide(tier: .pro, savedPlaceCount: 50), .allowed)
        XCTAssertNil(SavePlaceLimitGate.remainingNewSaves(tier: .pro, savedPlaceCount: 50))
    }

    func testBulkReviewPolicySeededPropertyInvariants() {
        struct SplitMix64 {
            var state: UInt64
            mutating func next() -> UInt64 {
                state &+= 0x9E3779B97F4A7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                return z ^ (z >> 31)
            }
            mutating func int(in range: Range<Int>) -> Int {
                range.lowerBound + Int(next() % UInt64(range.count))
            }
        }

        var rng = SplitMix64(state: 0xB01C_2026_0500)
        let statuses = ["review", "review", "needs_more_evidence", "source_only", "confirmed", "saved", "rejected"]
        let names = ["好初早餐", "Fika Fika", "   ", "", "Simple Kaffa"]
        let coords: [(Double?, Double?)] = [
            (25.033, 121.564), (31.230, 121.474), (nil, nil), (0, 0), (.nan, 121.5), (95.0, 121.5)
        ]
        let missingOptions: [[String]] = [
            [], [], ["Analysis pending"], [PlaceReviewCandidate.unplacedInboxMarker]
        ]

        for trial in 0..<200 {
            let count = rng.int(in: 1..<14)
            var input: [PlaceReviewCandidate] = []
            for idx in 0..<count {
                let status = statuses[rng.int(in: 0..<statuses.count)]
                let name = names[rng.int(in: 0..<names.count)]
                let (lat, lon) = coords[rng.int(in: 0..<coords.count)]
                let missing = missingOptions[rng.int(in: 0..<missingOptions.count)]
                var item = PlaceReviewCandidate(
                    id: UUID(),
                    captureId: nil,
                    name: name,
                    address: "台北市信義區松仁路\(idx)號",
                    city: "Taipei",
                    latitude: lat,
                    longitude: lon,
                    evidence: [],
                    confidence: 0.85,
                    missingInfo: missing,
                    status: status,
                    createdAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(idx))
                )
                if rng.int(in: 0..<6) == 0 { item.supersededByCandidateID = UUID() }
                input.append(item)
                if rng.int(in: 0..<8) == 0 {
                    // Inject duplicate ID to verify idempotency/deduplication.
                    input.append(item)
                }
            }

            let ready = LiveReviewBulkActionPolicy.readyToSave(in: input)
            let clearable = LiveReviewBulkActionPolicy.clearable(in: input)

            XCTAssertEqual(Set(ready.map(\.id)).count, ready.count, "readyToSave must deduplicate IDs (trial \(trial))")
            XCTAssertEqual(Set(clearable.map(\.id)).count, clearable.count, "clearable must deduplicate IDs (trial \(trial))")
            XCTAssertTrue(
                Set(ready.map(\.id)).isSubset(of: Set(clearable.map(\.id))),
                "Every ready candidate must also be clearable (trial \(trial))"
            )

            for item in ready {
                XCTAssertEqual(item.status, "review", "Only review status is bulk-savable (trial \(trial))")
                XCTAssertTrue(item.replacementCandidateIDs.isEmpty)
                XCTAssertFalse(item.isAnalysisPending)
                XCTAssertFalse(item.isUnplacedInbox)
                XCTAssertTrue(item.hasSavableLocation)
                XCTAssertFalse(item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            for item in clearable {
                XCTAssertTrue(LiveLibraryReviewProjection.isPending(item))
            }
        }
    }

    func testBulkSaveReadyStopsImmediatelyOnFreeLimitAndSessionChange() async {
        let first = candidate(name: "First Ready")
        let second = candidate(name: "Second Ready")
        let third = candidate(name: "Third Ready")
        var sourceOnly = candidate(name: "Source Only", status: "source_only")
        sourceOnly.latitude = nil
        sourceOnly.longitude = nil

        // 1. Free-limit stop: first saves, second hits cap, third is never attempted.
        var savedIDs: [UUID] = []
        let capSummary = await LiveReviewBulkActionPolicy.executeSaveReady(
            [first, sourceOnly, second, third],
            sessionIsCurrent: { true },
            saveCandidate: { item in
                savedIDs.append(item.id)
                if item.id == second.id {
                    throw SavePlaceLimitError.parkedInUnplacedInbox
                }
                return Place.from(item)
            }
        )
        XCTAssertEqual(capSummary, LiveReviewBulkExecutionSummary(
            attempted: 3, succeeded: 1, failed: 0, hitFreeLimit: true, stoppedForSessionChange: false
        ))
        XCTAssertEqual(savedIDs, [first.id, second.id])

        // 2. Transient error on first continues to second; session change before third stops cleanly.
        var isCurrent = true
        var attemptedIDs: [UUID] = []
        let mixedSummary = await LiveReviewBulkActionPolicy.executeSaveReady(
            [first, second, third],
            sessionIsCurrent: { isCurrent },
            saveCandidate: { item in
                attemptedIDs.append(item.id)
                if item.id == first.id {
                    throw URLError(.timedOut)
                }
                if item.id == second.id {
                    isCurrent = false
                }
                return Place.from(item)
            }
        )
        XCTAssertEqual(mixedSummary, LiveReviewBulkExecutionSummary(
            attempted: 3, succeeded: 1, failed: 1, hitFreeLimit: false, stoppedForSessionChange: true
        ))
        XCTAssertEqual(attemptedIDs, [first.id, second.id])
    }

    func testBulkClearAllRemovesPendingAndStopsOnSessionChange() async {
        let first = candidate(name: "Clue 1", status: "review")
        let second = candidate(name: "Clue 2", status: "source_only")
        let third = candidate(name: "Clue 3", status: "needs_more_evidence")
        let confirmed = candidate(name: "Already Saved", status: "confirmed")

        var isCurrent = true
        var rejectedIDs: [UUID] = []
        let summary = await LiveReviewBulkActionPolicy.executeClearAll(
            [first, confirmed, second, third],
            sessionIsCurrent: { isCurrent },
            rejectCandidate: { item in
                rejectedIDs.append(item.id)
                if item.id == first.id {
                    throw URLError(.networkConnectionLost)
                }
                if item.id == second.id {
                    isCurrent = false
                }
            }
        )
        XCTAssertEqual(summary, LiveReviewBulkExecutionSummary(
            attempted: 3, succeeded: 1, failed: 1, hitFreeLimit: false, stoppedForSessionChange: true
        ))
        XCTAssertEqual(rejectedIDs, [first.id, second.id])
    }

    func testReviewInboxRowsExposeSingleItemDeleteButtonWithBulkActionsContract() throws {
        let libraryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift")
        let source = try String(contentsOf: libraryURL, encoding: .utf8)
        XCTAssertTrue(source.contains("live.review.delete.\\(id.uuidString)"))
        XCTAssertTrue(source.contains("deleteSingleReviewCandidate(candidate)"))
        XCTAssertTrue(source.contains("deletingReviewIDs.isEmpty"))
        XCTAssertTrue(source.contains("actions.rejectCandidate(candidate)"))
    }

    // MARK: - Taiwan Apple Maps Locality, Postal Code & Subtitle Regression Tests

    func testTaiwanAppleMapsAddressResolvesToCityAndDistrictInsteadOfPostalCode() {
        let bahe = savedPlace(
            name: "八和和牛燒肉專門店",
            address: "4號 安和路一段102巷, 敦安里, 大安區, TPE, 106064, 台灣",
            lat: 25.0332,
            lon: 121.5528,
            category: .food,
            status: .wantToGo
        )
        let entry = LiveLibraryCollection.Entry(place: bahe)
        XCTAssertEqual(entry.region?.name, "台北市")
        XCTAssertEqual(entry.region?.id, "taipei")
        XCTAssertEqual(entry.location, "台北市 · 大安區")
        XCTAssertEqual(bahe.shareAreaLabel, "台北市")
        XCTAssertEqual(LiveCityFilter.detect(address: bahe.address, coordinate: nil), .taipei)

        let banqiao = savedPlace(
            name: "和牛涮",
            address: "280號 文化路一段, 介壽里, 板橋區, NWT, 220002, 台灣",
            lat: 25.0150,
            lon: 121.4660,
            category: .food,
            status: .wantToGo
        )
        let banqiaoEntry = LiveLibraryCollection.Entry(place: banqiao)
        XCTAssertEqual(banqiaoEntry.region?.name, "新北市")
        XCTAssertEqual(banqiaoEntry.location, "新北市 · 板橋區")
        XCTAssertEqual(banqiao.shareAreaLabel, "新北市")
        XCTAssertEqual(LiveCityFilter.detect(address: banqiao.address, coordinate: nil), .taipei)

        // Reverse-ordered comma-separated address with explicit 台北市 also keeps district.
        let huashan = savedPlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "15號 八德路一段, 中正區, 台北市, 100, 台灣",
            lat: 25.0441,
            lon: 121.5293,
            category: .food,
            status: .wantToGo
        )
        let huashanEntry = LiveLibraryCollection.Entry(place: huashan)
        XCTAssertEqual(huashanEntry.region?.name, "台北市")
        XCTAssertEqual(huashanEntry.location, "台北市 · 中正區")

        // Country-omitted Apple Maps subtitle (street, district, TPE).
        let noCountry = savedPlace(
            name: "八和和牛燒肉專門店",
            address: "4號 安和路一段102巷, 大安區, TPE",
            lat: 25.0332,
            lon: 121.5528,
            category: .food,
            status: .wantToGo
        )
        let noCountryEntry = LiveLibraryCollection.Entry(place: noCountry)
        XCTAssertEqual(noCountryEntry.region?.name, "台北市")
        XCTAssertEqual(noCountryEntry.location, "台北市 · 大安區")
    }

    func testSaveAddressLocalityMapsAll22TaiwanISOCodesAndNeverEmitsBarePostcodes() {
        let codes: [(String, String)] = [
            ("TPE", "台北市"), ("NWT", "新北市"), ("KEE", "基隆市"), ("TAO", "桃園市"),
            ("HSZ", "新竹市"), ("HSQ", "新竹縣"), ("MIA", "苗栗縣"), ("TXG", "台中市"),
            ("CHA", "彰化縣"), ("NAN", "南投縣"), ("YUN", "雲林縣"), ("CYI", "嘉義市"),
            ("CYQ", "嘉義縣"), ("TNN", "台南市"), ("KHH", "高雄市"), ("PIF", "屏東縣"),
            ("ILA", "宜蘭縣"), ("HUA", "花蓮縣"), ("TTT", "台東縣"), ("PEN", "澎湖縣"),
            ("KIN", "金門縣"), ("LIE", "連江縣"),
        ]
        for (code, expectedCity) in codes {
            let addr = "10號 中山路, \(code), 106064, 台灣"
            let resolved = SaveAddressLocality.resolve(addr)
            XCTAssertEqual(resolved?.label, expectedCity, "Failed for ISO code \(code)")
            let formatted = AppleMapsPlaceSearchService.formattedAddress(
                subThoroughfare: "10號",
                thoroughfare: "中山路",
                subLocality: nil,
                locality: "中區",
                administrativeArea: code,
                postalCode: "106064",
                country: "台灣",
                isoCountryCode: "TW"
            )
            XCTAssertTrue(formatted.contains(expectedCity), "AppleMaps formattedAddress missed \(expectedCity) for \(code): \(formatted)")
            XCTAssertFalse(formatted.contains(", \(code),"), "AppleMaps formattedAddress leaked raw code \(code): \(formatted)")
        }

        // Non-Taiwan admin code must stay untouched.
        let usFormatted = AppleMapsPlaceSearchService.formattedAddress(
            subThoroughfare: "100",
            thoroughfare: "Main St",
            subLocality: nil,
            locality: "Austin",
            administrativeArea: "TX",
            postalCode: "78701",
            country: "United States",
            isoCountryCode: "US"
        )
        XCTAssertTrue(usFormatted.contains("TX"))

        // Bare 3..6 digit postcodes must never become a city label or shareAreaLabel.
        for raw in ["106064", "106064, 台灣", "106, 台灣", "200001, China", "100-001, 台灣"] {
            XCTAssertNil(SaveAddressLocality.resolve(raw), "Bare postcode should not resolve to city: \(raw)")
            let place = savedPlace(name: "Test", address: raw, lat: 25.03, lon: 121.55, category: .food, status: .wantToGo)
            XCTAssertFalse(
                SaveAddressLocality.isStandalonePostcodeToken(place.shareAreaLabel),
                "shareAreaLabel leaked postcode for \(raw): \(place.shareAreaLabel)"
            )
        }

        // Multi-trailing postcode + state (Austin, TX, 78701, USA) still resolves to Austin.
        let austin = SaveAddressLocality.resolve("100 Main St, Austin, TX, 78701, USA")
        XCTAssertEqual(austin?.label, "Austin")
        XCTAssertEqual(austin?.region, "tx")

        // Spaced/hyphenated Taiwan & Japanese postcodes and county town (羅東鎮, ILA).
        let luodong = savedPlace(
            name: "羅東夜市",
            address: "10號 民生路, 羅東鎮, ILA, 265 001, 台灣",
            lat: 24.6770,
            lon: 121.7710,
            category: .food,
            status: .wantToGo
        )
        let luodongEntry = LiveLibraryCollection.Entry(place: luodong)
        XCTAssertEqual(luodongEntry.region?.name, "宜蘭縣")
        XCTAssertEqual(luodongEntry.location, "宜蘭縣 · 羅東鎮")

        // Non-Taiwan addresses containing "TPE" substring or numeric street names ("880 Broadway") must never be mangled.
        XCTAssertEqual(SaveAddressLocality.strippingPostalCode(from: "880 Broadway"), "880 Broadway")
        XCTAssertEqual(SaveAddressLocality.resolve("880 Broadway, New York, NY 10003, USA")?.label, "New York")
        XCTAssertEqual(SaveAddressLocality.resolve("120 TPE Plaza, Austin, TX, USA")?.label, "Austin")
        XCTAssertEqual(SaveAddressLocality.resolve("100 Main St, TPE, Canada")?.label, "TPE")

        // Property invariant: no 3..6 digit numeric/spaced/hyphenated postcode ever becomes a city label.
        for code in stride(from: 100, through: 999, by: 37) {
            let variants = ["\(code)", "\(code)064", "\(code)-064", "\(code) 064", "〒\(code)-0001"]
            for variant in variants {
                XCTAssertNil(SaveAddressLocality.resolve(variant), "Postcode leaked as locality: \(variant)")
                XCTAssertNil(SaveAddressLocality.resolve("\(variant), 台灣"), "Taiwan postcode leaked as locality: \(variant)")
            }
        }
    }

    // MARK: - Multi-Branch Relevance Filtering & Location Ranking Tests

    func testPlaceSearchMatchRankerDropsUnrelatedNoiseAndRanksBranchesByLocation() {
        let anhe = PlaceProviderMatch(
            provider: .appleMaps,
            id: "bahe-anhe",
            name: "八和和牛燒肉專門店",
            address: "4號 安和路一段102巷, 敦安里, 大安區, 台北市, 106064, 台灣",
            latitude: 25.0332,
            longitude: 121.5528,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let laoshandong = PlaceProviderMatch(
            provider: .appleMaps,
            id: "laoshandong",
            name: "老山東牛肉麵",
            address: "70號 西寧南路, 萬華區, 台北市, 108001, 台灣",
            latitude: 25.0445,
            longitude: 121.5063,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let wagyushabu = PlaceProviderMatch(
            provider: .appleMaps,
            id: "wagyushabu",
            name: "和牛涮",
            address: "280號 文化路一段, 板橋區, 新北市, 220002, 台灣",
            latitude: 25.0150,
            longitude: 121.4660,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let dunbei = PlaceProviderMatch(
            provider: .appleMaps,
            id: "bahe-dunbei",
            name: "八和和牛燒肉專門店 敦北店",
            address: "100號 敦化北路, 松山區, 台北市, 105, 台灣",
            latitude: 25.0548,
            longitude: 121.5491,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )

        let raw = [anhe, laoshandong, wagyushabu, dunbei]

        // Near 敦北 -> drops 老山東 & 和牛涮, puts 敦北店 first, 安和店 second.
        let nearDunbei = CLLocationCoordinate2D(latitude: 25.0540, longitude: 121.5490)
        let rankedNearDunbei = PlaceSearchMatchRanker.rank(raw, for: "八和和牛", near: nearDunbei)
        XCTAssertEqual(rankedNearDunbei.map(\.id), ["bahe-dunbei", "bahe-anhe"])

        // Near 大安 -> puts 安和店 first, 敦北店 second.
        let nearAnhe = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5530)
        let rankedNearAnhe = PlaceSearchMatchRanker.rank(raw, for: "八和和牛", near: nearAnhe)
        XCTAssertEqual(rankedNearAnhe.map(\.id), ["bahe-anhe", "bahe-dunbei"])

        // Query specifying branch/area ("八和和牛 安和") ranks 安和店 above 敦北店 even without `near`.
        let rankedWithArea = PlaceSearchMatchRanker.rank([dunbei, laoshandong, anhe, wagyushabu], for: "八和和牛 安和", near: nil)
        XCTAssertEqual(rankedWithArea.map(\.id), ["bahe-anhe", "bahe-dunbei"])
    }

    func testPlaceSearchMatchRankerDeduplicatesSameVenueAcrossProvidersWhilePreservingFiveBranches() {
        let anheGoogle = PlaceProviderMatch(
            provider: .googlePlaces,
            id: "g-anhe",
            name: "八和和牛燒肉專門店",
            address: "106台灣台北市大安區安和路一段102巷4號",
            latitude: 25.03320,
            longitude: 121.55280,
            rating: 4.8, reviewCount: 1200, priceLevel: 4, types: ["restaurant"], coordinateSystem: .wgs84
        )
        let anheAppleDuplicate = PlaceProviderMatch(
            provider: .appleMaps,
            id: "a-anhe",
            name: "八和和牛燒肉專門店",
            address: "4號 安和路一段102巷, 大安區, 台北市, 106064, 台灣",
            latitude: 25.03335, // ~17m away -> same venue
            longitude: 121.55285,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let branches: [PlaceProviderMatch] = (0..<4).map { idx in
            PlaceProviderMatch(
                provider: .googlePlaces,
                id: "g-branch-\(idx)",
                name: "八和和牛燒肉專門店",
                address: "台北市分店 \(idx)",
                latitude: 25.040 + Double(idx) * 0.01, // >1km apart
                longitude: 121.550,
                rating: 4.7, reviewCount: 500, priceLevel: 4, types: ["restaurant"], coordinateSystem: .wgs84
            )
        }
        let ranked = PlaceSearchMatchRanker.rank([anheGoogle, anheAppleDuplicate] + branches, for: "八和和牛", near: nil)
        XCTAssertEqual(ranked.count, 5, "Should deduplicate the 17m cross-provider duplicate while preserving all 5 distinct branches")
        XCTAssertEqual(ranked.first?.id, "g-anhe")

        // Counterexample invariant: single-token query `和牛涮` must drop shared-prefix lookalikes (`和牛燒肉`, `和牛本舖`).
        let wagyuBranch1 = PlaceProviderMatch(
            provider: .appleMaps, id: "ws-1", name: "和牛涮 日式鍋物放題 台北林森北店",
            address: "台北市中山區林森北路", latitude: 25.052, longitude: 121.525,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let wagyuBranch2 = PlaceProviderMatch(
            provider: .appleMaps, id: "ws-2", name: "和牛涮 日式鍋物放題 板橋文化店",
            address: "新北市板橋區文化路一段280號", latitude: 25.015, longitude: 121.466,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let lookalike1 = PlaceProviderMatch(
            provider: .appleMaps, id: "other-1", name: "和牛燒肉",
            address: "台北市大安區", latitude: 25.033, longitude: 121.553,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let lookalike2 = PlaceProviderMatch(
            provider: .appleMaps, id: "other-2", name: "和牛本舖",
            address: "台北市信義區", latitude: 25.034, longitude: 121.564,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let wagyuRanked = PlaceSearchMatchRanker.rank(
            [lookalike1, wagyuBranch1, lookalike2, wagyuBranch2],
            for: "和牛涮",
            near: CLLocationCoordinate2D(latitude: 25.016, longitude: 121.467)
        )
        XCTAssertEqual(wagyuRanked.map(\.id), ["ws-2", "ws-1"])

        // Invalid/NaN/(0,0) `near` coordinates never crash or corrupt ordering.
        let zeroNear = PlaceSearchMatchRanker.rank(
            [wagyuBranch1, wagyuBranch2],
            for: "和牛涮",
            near: CLLocationCoordinate2D(latitude: 0, longitude: 0)
        )
        XCTAssertEqual(zeroNear.map(\.id), ["ws-1", "ws-2"])
        let nanNear = PlaceSearchMatchRanker.rank(
            [wagyuBranch1, wagyuBranch2],
            for: "和牛涮",
            near: CLLocationCoordinate2D(latitude: .nan, longitude: .nan)
        )
        XCTAssertEqual(nanNear.map(\.id), ["ws-1", "ws-2"])

        // Address-only CJK query ("安和路一段102巷4號") matches reverse-ordered Apple Maps address ("4號 安和路一段102巷...").
        let addrRanked = PlaceSearchMatchRanker.rank(
            [lookalike1, anheGoogle],
            for: "安和路一段102巷4號",
            near: nil
        )
        XCTAssertEqual(addrRanked.map(\.id), ["g-anhe"])
        let appleStyleAnhe = PlaceProviderMatch(
            provider: .appleMaps, id: "a-anhe-rev", name: "八和和牛燒肉專門店",
            address: "4號 安和路一段102巷, 大安區, 台北市, 106064, 台灣",
            latitude: 25.0332, longitude: 121.5528,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let revAddrRanked = PlaceSearchMatchRanker.rank(
            [lookalike1, appleStyleAnhe],
            for: "安和路一段102巷4號",
            near: nil
        )
        XCTAssertEqual(revAddrRanked.map(\.id), ["a-anhe-rev"])

        // Mixed EN+CJK query ("COFFEE XOVER 咖啡") & 1-char query ("牛") never crash and rank relevant matches first.
        let xover = PlaceProviderMatch(
            provider: .googlePlaces, id: "xover", name: "COFFEE XOVER 咖啡手搖概念店",
            address: "台北市中山區錦西街31號", latitude: 25.058, longitude: 121.522,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        let sbux = PlaceProviderMatch(
            provider: .googlePlaces, id: "sbux", name: "Starbucks Coffee",
            address: "台北市中山區", latitude: 25.058, longitude: 121.523,
            rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84
        )
        XCTAssertEqual(PlaceSearchMatchRanker.rank([sbux, xover], for: "COFFEE XOVER 咖啡", near: nil).map(\.id), ["xover"])
        XCTAssertEqual(PlaceSearchMatchRanker.rank([sbux, wagyuBranch1], for: "牛", near: nil).map(\.id), ["ws-1"])
    }

    func testSavedToolsUpwardSheetModePickerRemainsCompactAcrossContainerHeightsAndDynamicType() {
        let suiteName = "live-saved-tools-layout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        let dynamicTypes: [(DynamicTypeSize, CGFloat)] = [
            (.large, 480),
            (.xxLarge, 520),
            (.accessibility5, 680),
        ]

        for mode in LiveSavedViewMode.allCases {
            for (dynamicType, maxExpectedSheetHeight) in dynamicTypes {
                let sheet = LiveSavedV2ToolsUpwardSheet(
                    selectedCity: .all,
                    selectedStatus: nil,
                    selectedCategory: nil,
                    onSelectCity: { _ in },
                    onSelectStatus: { _ in },
                    onSelectCategory: { _ in },
                    onResetFilters: {},
                    page: .constant(.overview),
                    overrideViewMode: mode
                )
                .environment(\.appLanguageSettings, language)
                .environment(\.dynamicTypeSize, dynamicType)

                let host = UIHostingController(rootView: sheet)
                let compactProposal = host.sizeThatFits(in: CGSize(width: 365, height: 700))
                let tallProposal = host.sizeThatFits(in: CGSize(width: 365, height: 1400))
                for width: CGFloat in [320, 365, 430] {
                    let measured = host.sizeThatFits(in: CGSize(width: width, height: 1400))
                    XCTAssertGreaterThan(measured.height, 100, "Sheet should render Filters & View as rows (\(mode), \(dynamicType), \(width)pt)")
                    XCTAssertLessThanOrEqual(measured.height, maxExpectedSheetHeight, "Sheet overflowed (\(mode), \(dynamicType), \(width)pt)")
                }

                XCTAssertGreaterThan(compactProposal.height, 100, "Sheet should render tool rows (\(mode), \(dynamicType))")
                XCTAssertEqual(
                    compactProposal.height,
                    tallProposal.height,
                    accuracy: 1.0,
                    "Sheet height must not stretch with taller container proposals (\(mode), \(dynamicType)): 700pt->\(compactProposal.height), 1400pt->\(tallProposal.height)"
                )
                XCTAssertLessThanOrEqual(
                    tallProposal.height,
                    maxExpectedSheetHeight,
                    "Sheet height exploded vertically (\(mode), \(dynamicType)): \(tallProposal.height)"
                )
            }
        }
    }

    func testSavedLibraryFeedShowsPendingAlongsideConfirmedWithDistinctIconsAndStatusFiltering() {
        let wantPlace = savedPlace(name: "Fika Cafe", address: "台北市中山區伊通街", lat: 25.052, lon: 121.533,
                                   category: .cafe, status: .wantToGo)
        let visitedPlace = savedPlace(name: "Din Tai Fung", address: "台北市大安區信義路", lat: 25.033, lon: 121.529,
                                      category: .food, status: .visited)
        var pendingTaipei = candidate(name: "Simple Kaffa", address: "台北市中正區忠孝東路", age: 1)
        pendingTaipei.category = .cafe
        pendingTaipei.city = "Taipei"
        pendingTaipei.latitude = 25.044
        pendingTaipei.longitude = 121.529
        var pendingShanghai = candidate(name: "Manner Coffee", address: "上海市靜安區南京西路", age: 2)
        pendingShanghai.category = .cafe
        pendingShanghai.city = "Shanghai"
        pendingShanghai.latitude = 31.228
        pendingShanghai.longitude = 121.454
        var sourceOnlyWithLocation = candidate(name: "IG Post Clue", address: "台北市信義區松仁路", status: "source_only", age: 3)
        sourceOnlyWithLocation.category = .cafe
        sourceOnlyWithLocation.city = "Taipei"
        sourceOnlyWithLocation.sourceHandle = "@taipei_eats"
        let terminal = candidate(name: "Already Confirmed", status: "confirmed", age: 0)
        var superseded = candidate(name: "Replaced Clue", status: "review", age: 0)
        superseded.supersededByCandidateID = pendingTaipei.id

        let allPlaces = [wantPlace, visitedPlace]
        let allCandidates = [pendingShanghai, pendingTaipei, sourceOnlyWithLocation, terminal, superseded]

        // 1. Default "All" shows ONLY confirmed saved places (never prepends pending clues).
        let allFeed = LiveSavedLibraryFeed(
            places: allPlaces,
            reviewCandidates: allCandidates,
            query: "",
            category: nil,
            city: .all,
            savedStatus: nil
        )
        XCTAssertTrue(allFeed.hasAnyUnfilteredContent)
        XCTAssertTrue(allFeed.pendingMatches.isEmpty, "Default Saved view must not prepend or mix pending clues")
        XCTAssertEqual(allFeed.items.count, 2, "Default Saved view must show only confirmed saved places")
        XCTAssertFalse(allFeed.items.contains(where: \.isPending))

        // 2. Status filter = .pending includes ONLY eligible pending items (newest first), with distinct icons.
        let pendingOnly = LiveSavedLibraryFeed(
            places: allPlaces,
            reviewCandidates: allCandidates,
            query: "",
            category: nil,
            city: .all,
            savedStatus: .pending
        )
        XCTAssertEqual(pendingOnly.pendingMatches.map(\.id), [pendingTaipei.id, pendingShanghai.id, sourceOnlyWithLocation.id])
        XCTAssertEqual(pendingOnly.items.map(\.id), [pendingTaipei.id, pendingShanghai.id, sourceOnlyWithLocation.id])
        XCTAssertTrue(pendingOnly.items.allSatisfy(\.isPending), "Terminal and superseded clues must never appear in Pending")

        let sourceClueItem = pendingOnly.items.first { $0.id == sourceOnlyWithLocation.id }
        let locatedReviewItem = pendingOnly.items.first { $0.id == pendingTaipei.id }
        let wantItem = allFeed.items.first { $0.id == wantPlace.id }
        let visitedItem = allFeed.items.first { $0.id == visitedPlace.id }
        XCTAssertEqual(sourceClueItem?.statusBadgeSymbol, "link", "Source clue with address/city/category must keep source-clue icon")
        XCTAssertEqual(sourceClueItem?.pendingStateLabel(in: .traditionalChinese), "來源線索")
        XCTAssertEqual(sourceClueItem?.pendingStateLabel(in: .english), "Source clue")
        XCTAssertEqual(LiveLibraryReviewState(sourceOnlyWithLocation).coverSymbol(category: .cafe), "link")
        XCTAssertEqual(locatedReviewItem?.statusBadgeSymbol, "clock.fill")
        XCTAssertEqual(locatedReviewItem?.pendingStateLabel(in: .traditionalChinese), "待確認")
        XCTAssertEqual(wantItem?.statusBadgeSymbol, "bookmark.fill")
        XCTAssertEqual(visitedItem?.statusBadgeSymbol, "checkmark.circle.fill")
        let allDistinctSymbols = Set([
            sourceClueItem?.statusBadgeSymbol,
            locatedReviewItem?.statusBadgeSymbol,
            wantItem?.statusBadgeSymbol,
            visitedItem?.statusBadgeSymbol,
        ].compactMap { $0 })
        XCTAssertEqual(allDistinctSymbols.count, 4, "Source Clue, Review Candidate, Want to go, and Visited must use 4 disjoint icons")

        for confirmedFilter in [LiveSavedStatusFilter.wantToGo, .visited] {
            let confirmedFeed = LiveSavedLibraryFeed(
                places: allPlaces,
                reviewCandidates: allCandidates,
                query: "",
                category: nil,
                city: .all,
                savedStatus: confirmedFilter
            )
            XCTAssertTrue(confirmedFeed.pendingMatches.isEmpty, "\(confirmedFilter) must exclude pending clues")
            XCTAssertFalse(confirmedFeed.items.contains(where: \.isPending))
            XCTAssertEqual(confirmedFeed.items.count, 1)
        }

        // 3. City & category filters apply consistently to confirmed saves in default All AND to pending items in .pending.
        let taipeiCafes = LiveSavedLibraryFeed(
            places: allPlaces,
            reviewCandidates: allCandidates,
            query: "",
            category: .cafe,
            city: .taipei,
            savedStatus: nil
        )
        XCTAssertEqual(taipeiCafes.items.map(\.id), [wantPlace.id])

        let taipeiPendingCafes = LiveSavedLibraryFeed(
            places: allPlaces,
            reviewCandidates: allCandidates,
            query: "",
            category: .cafe,
            city: .taipei,
            savedStatus: .pending
        )
        XCTAssertEqual(taipeiPendingCafes.items.map(\.id), [pendingTaipei.id, sourceOnlyWithLocation.id])

        // 4. Accounts with only pending items (0 confirmed places) keep default All free of pending cards,
        // track eligiblePendingCount for the review CTA, and show all pending cards under .pending.
        let pendingOnlyAccountDefault = LiveSavedLibraryFeed(
            places: [],
            reviewCandidates: [pendingTaipei],
            query: "",
            category: nil,
            city: .all,
            savedStatus: nil
        )
        XCTAssertTrue(pendingOnlyAccountDefault.hasAnyUnfilteredContent)
        XCTAssertEqual(pendingOnlyAccountDefault.eligiblePendingCount, 1)
        XCTAssertTrue(pendingOnlyAccountDefault.items.isEmpty)

        let pendingOnlyAccountFiltered = LiveSavedLibraryFeed(
            places: [],
            reviewCandidates: [pendingTaipei],
            query: "",
            category: nil,
            city: .all,
            savedStatus: .pending
        )
        XCTAssertEqual(pendingOnlyAccountFiltered.items.map(\.id), [pendingTaipei.id])

        // 5. Saved Tools pending chip displays pending count whenever pendingReviewCount > 0.
        XCTAssertEqual(
            LiveSavedV2ToolsUpwardSheet.statusChipTitle(for: .pending, pendingReviewCount: 87, language: .traditionalChinese),
            "待確認 87"
        )
        XCTAssertEqual(
            LiveSavedV2ToolsUpwardSheet.statusChipTitle(for: .pending, pendingReviewCount: 0, language: .traditionalChinese),
            "待確認"
        )
        XCTAssertEqual(
            LiveSavedV2ToolsUpwardSheet.statusChipTitle(for: .pending, pendingReviewCount: 12, language: .english),
            "To review 12"
        )
        XCTAssertEqual(
            LiveSavedV2ToolsUpwardSheet.statusChipTitle(for: .wantToGo, pendingReviewCount: 87, language: .traditionalChinese),
            "想去"
        )

        // 6. Map status projection drops .pending so selecting "待確認" in Saved never blanks out the Map.
        XCTAssertNil(LiveSavedStatusFilter.pending.placeStatus)
        XCTAssertEqual(LiveSavedStatusFilter.wantToGo.placeStatus, .wantToGo)
        XCTAssertEqual(LiveSavedStatusFilter.visited.placeStatus, .visited)
    }

    /// Overlord Gate 2: Deterministic replay-seed grief & degenerate state-machine fuzzer
    /// covering hostile candidate fields, stale UUID collisions with confirmed Places,
    /// rapid filter transitions, and removal/deck invariants across 250 seeded steps.
    func testOverlordSavedUnifiedFeedAndRemovalStateMachineFuzzSeeds() {
        struct SplitMix64 {
            var state: UInt64
            mutating func next() -> UInt64 {
                state &+= 0x9E37_79B9_7F4A_7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
            mutating func int(in range: Range<Int>) -> Int {
                range.lowerBound + Int(next() % UInt64(range.count))
            }
        }

        // Frozen Replay Seed #1: stale review candidate sharing UUID with an already-confirmed Place
        // must NEVER shadow the confirmed Map Stamp or leak into pending-only views.
        let sharedID = UUID(uuidString: "A1111111-2222-4333-8444-555555555555")!
        let confirmed = Place(
            id: sharedID,
            name: "Confirmed Ramen",
            address: "台北市大安區永康街10號",
            latitude: 25.033,
            longitude: 121.529,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .threads,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 500)
        )
        var staleCandidate = candidate(name: "Stale Pending Ramen", address: "台北市大安區永康街10號", status: "review", age: 1)
        staleCandidate.id = sharedID
        staleCandidate.latitude = 25.033
        staleCandidate.longitude = 121.529
        staleCandidate.category = .food

        let collisionAll = LiveSavedLibraryFeed(
            places: [confirmed],
            reviewCandidates: [staleCandidate],
            query: "",
            category: nil,
            city: .all,
            savedStatus: nil
        )
        XCTAssertEqual(collisionAll.items.count, 1, "Seed #1: duplicate UUID must collapse to 1 item")
        XCTAssertFalse(collisionAll.items[0].isPending, "Seed #1: confirmed Place must always win over stale pending candidate with same UUID")
        XCTAssertEqual(collisionAll.items[0].statusBadgeSymbol, "bookmark.fill")
        let collisionPendingOnly = LiveSavedLibraryFeed(
            places: [confirmed],
            reviewCandidates: [staleCandidate],
            query: "",
            category: nil,
            city: .all,
            savedStatus: .pending
        )
        XCTAssertTrue(collisionPendingOnly.items.isEmpty, "Seed #1: already-confirmed UUID must never reappear under pending filter")

        // Tie-break ordering invariant: identical createdAt sorts identically to uuidString ascending.
        let tiedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let tiedUUIDs = [
            UUID(uuidString: "FFFFFFFF-0000-4000-8000-000000000001")!,
            UUID(uuidString: "00000001-FFFF-4000-8000-000000000000")!,
            UUID(uuidString: "80000000-0000-4000-8000-FFFFFFFFFFFF")!,
            UUID(uuidString: "80000000-0000-4000-8000-000000000001")!,
            UUID(uuidString: "00000001-0000-4000-8000-FFFFFFFFFFFF")!,
        ]
        let tiedPlaces = tiedUUIDs.enumerated().map { idx, id in
            Place(
                id: id, name: "Tie \(idx)", address: "台北市大安區永康街10號",
                latitude: 25.033, longitude: 121.529, googlePlaceId: nil,
                category: .food, status: .wantToGo, rating: nil, note: nil,
                sourceUrl: nil, sourcePlatform: .threads, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: tiedDate
            )
        }
        let tiedFeed = LiveSavedLibraryFeed(
            places: tiedPlaces, reviewCandidates: [], query: "", category: nil, city: .all, savedStatus: nil
        )
        XCTAssertEqual(
            tiedFeed.savedMatches.map(\.id.uuidString),
            tiedUUIDs.map(\.uuidString).sorted(),
            "Zero-allocation UUID tie-break must match uuidString ascending order exactly"
        )

        // Frozen Replay Seed #2: 250-step deterministic grief fuzz over hostile candidates, filters, deck & removal state.
        var rng = SplitMix64(state: 0x5A77_7000_0756_0002)
        let hostileNames = ["", "   \n\t ", "🍜 Café — 台北(1)", "اختبار مطعم", String(repeating: "店", count: 140), "Zero\u{200B}Width"]
        let hostileAddresses = ["", "台北市大安區仁愛路四段100號", "上海市靜安區南京西路", "北京市朝陽區三里屯", "Unknown Alley #0", "臺北車站"]
        let hostileStatuses = ["review", "needs_more_evidence", "source_only", "confirmed", "saved", "rejected", "superseded", "garbage_state"]
        let coords: [(Double?, Double?)] = [(nil, nil), (0, 0), (.nan, .nan), (.infinity, -121), (999, -999), (25.04, 121.54), (31.23, 121.47), (39.90, 116.40)]
        let categories: [PlaceCategory?] = [nil, .food, .cafe, .bar, .attraction, .shopping]
        let cities = LiveCityFilter.allCases
        let filters: [LiveSavedStatusFilter?] = [nil, .pending, .wantToGo, .visited]
        let queries = ["", "   ", "台北", "Cafe", "🍜", "nonexistent_xyz"]

        var places: [Place] = []
        places.reserveCapacity(12)
        for idx in 0..<12 {
            let name: String = hostileNames[idx % hostileNames.count]
            let address: String = hostileAddresses[idx % hostileAddresses.count]
            let lat: Double = 25.03 + Double(idx) * 0.005
            let lon: Double = 121.52 + Double(idx) * 0.003
            let category: PlaceCategory = PlaceCategory.allCases[idx % PlaceCategory.allCases.count]
            let status: PlaceStatus = idx.isMultiple(of: 2) ? .visited : .wantToGo
            places.append(
                savedPlace(
                    name: name,
                    address: address,
                    lat: lat,
                    lon: lon,
                    category: category,
                    status: status
                )
            )
        }
        var candidates: [PlaceReviewCandidate] = (0..<18).map { idx in
            let status = hostileStatuses[idx % hostileStatuses.count]
            var item = candidate(
                name: hostileNames[(idx + 1) % hostileNames.count],
                address: hostileAddresses[(idx + 2) % hostileAddresses.count],
                status: status,
                age: Double(idx + 1)
            )
            let pair = coords[idx % coords.count]
            item.latitude = pair.0
            item.longitude = pair.1
            item.category = categories[idx % categories.count]
            item.city = idx.isMultiple(of: 3) ? "Taipei" : (idx.isMultiple(of: 5) ? "Shanghai" : nil)
            if idx == 4 { item.missingInfo.append(PlaceReviewCandidate.unplacedInboxMarker) }
            if idx == 7 { item.status = "source_only"; item.missingInfo.append("Analysis pending") }
            if idx == 11 { item.supersededByCandidateID = UUID() }
            if idx == 15 { item.id = places[0].id } // Deliberate stale collision with confirmed Place
            return item
        }

        var deck = LiveSavedCardDeckState()
        var removal = LiveSavedGalleryRemovalState()

        for step in 0..<250 {
            let filter = filters[rng.int(in: 0..<filters.count)]
            let city = cities[rng.int(in: 0..<cities.count)]
            let category = categories[rng.int(in: 0..<categories.count)]
            let query = queries[rng.int(in: 0..<queries.count)]

            let feed = LiveSavedLibraryFeed(
                places: places,
                reviewCandidates: candidates,
                query: query,
                category: category,
                city: city,
                savedStatus: filter
            )

            // Invariant A: zero duplicate IDs across combined items.
            let ids = feed.items.map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "Step \(step): duplicate item ID in feed")

            // Invariant B: confirmed Place IDs never appear as pending.
            let confirmedIDs = Set(places.map(\.id))
            for item in feed.items where item.isPending {
                XCTAssertFalse(confirmedIDs.contains(item.id), "Step \(step): stale pending candidate shadowed confirmed Place")
            }

            // Invariant C: pending items appear ONLY under .pending filter; confirmed places appear ONLY outside .pending.
            var seenSaved = false
            for item in feed.items {
                if item.isPending {
                    XCTAssertFalse(seenSaved, "Step \(step): pending item appeared after saved item")
                    XCTAssertEqual(filter, .pending, "Step \(step): pending leaked into \(String(describing: filter))")
                    if case .pending(let c, _) = item {
                        XCTAssertTrue(LiveLibraryReviewProjection.isPending(c), "Step \(step): terminal/superseded candidate leaked")
                        let state = LiveLibraryReviewState(c)
                        if state == .sourceClue {
                            XCTAssertEqual(item.statusBadgeSymbol, "link", "Step \(step): source clue must keep link badge")
                            XCTAssertEqual(item.pendingStateLabel(in: .english), "Source clue")
                        } else if state == .unplaced {
                            XCTAssertEqual(item.statusBadgeSymbol, "tray.full.fill")
                        } else {
                            XCTAssertEqual(item.statusBadgeSymbol, "clock.fill")
                        }
                    }
                } else {
                    seenSaved = true
                    XCTAssertNotEqual(filter, .pending, "Step \(step): confirmed Place leaked into .pending filter")
                    XCTAssertTrue(["bookmark.fill", "checkmark.circle.fill"].contains(item.statusBadgeSymbol))
                }
            }

            // Invariant D: Deck state reconciles cleanly to valid ID or nil.
            deck.reconcile(ids)
            if let focused = deck.focused {
                XCTAssertTrue(ids.contains(focused), "Step \(step): deck focused stale ID")
            } else {
                XCTAssertTrue(ids.isEmpty, "Step \(step): deck focused nil on non-empty feed")
            }

            // Invariant E: Removal two-tap state machine never arms visited items and cleans up cleanly.
            if let target = feed.items.first {
                let outcome = removal.tapBadge(for: target.id, isVisited: target.isVisited)
                if target.isVisited {
                    XCTAssertEqual(outcome, .ignore, "Step \(step): visited item must never arm for deletion")
                } else if case .beginRemoval(let removingID) = outcome {
                    removal.beginDeletionRequest()
                    let failed = (step % 7 == 0)
                    removal.finishDeletion(failed: failed, isCancelled: false)
                    XCTAssertNil(removal.removingID)
                    if !failed {
                        if target.isPending {
                            candidates.removeAll { $0.id == removingID }
                        } else {
                            places.removeAll { $0.id == removingID }
                        }
                    }
                }
            } else {
                removal.disarm()
            }
        }
    }

    /// 100x Gate 4 + Overlord Gate 4: Hot-path latency benchmark for LiveSavedLibraryFeed at N=2,000 items.
    func testSavedLibraryFeedHotPathBenchmark2000Items() {
        let addresses = [
            "台北市大安區忠孝東路四段181巷",
            "台北市中山區民生東路二段115巷",
            "台北市信義區松壽路11號",
            "上海市靜安區南京西路1601號",
            "北京市朝陽區三里屯路19號",
            "新北市板橋區文化路一段",
        ]
        let places: [Place] = (0..<1_500).map { idx in
            savedPlace(
                name: "Benchmark Saved Place \(idx)",
                address: addresses[idx % addresses.count],
                lat: 25.03 + Double(idx % 50) * 0.001,
                lon: 121.52 + Double(idx % 50) * 0.001,
                category: PlaceCategory.allCases[idx % PlaceCategory.allCases.count],
                status: idx.isMultiple(of: 3) ? .visited : .wantToGo
            )
        }
        let pending: [PlaceReviewCandidate] = (0..<500).map { idx in
            var c = candidate(
                name: "Benchmark Pending Clue \(idx)",
                address: addresses[idx % addresses.count],
                status: idx.isMultiple(of: 4) ? "source_only" : "review",
                age: Double(idx + 1)
            )
            c.latitude = 25.03 + Double(idx % 40) * 0.001
            c.longitude = 121.52 + Double(idx % 40) * 0.001
            c.category = PlaceCategory.allCases[idx % PlaceCategory.allCases.count]
            return c
        }

        // Warm once, then measure 20 iterations across city/status/query combinations.
        _ = LiveSavedLibraryFeed(places: places, reviewCandidates: pending, query: "", category: nil, city: .taipei, savedStatus: nil)
        let clock = ContinuousClock()
        var samplesMs: [Double] = []
        for i in 0..<20 {
            let city: LiveCityFilter = i.isMultiple(of: 2) ? .taipei : .all
            let status: LiveSavedStatusFilter? = i.isMultiple(of: 3) ? .pending : nil
            let elapsed = clock.measure {
                let feed = LiveSavedLibraryFeed(places: places, reviewCandidates: pending, query: "", category: nil, city: city, savedStatus: status)
                XCTAssertFalse(feed.items.isEmpty)
            }
            let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
            samplesMs.append(ms)
        }
        samplesMs.sort()
        let p50 = samplesMs[samplesMs.count / 2]
        let p95 = samplesMs[Int(Double(samplesMs.count - 1) * 0.95)]
        print(String(format: "[100x-BENCH] LiveSavedLibraryFeed N=2000 p50=%.2fms p95=%.2fms", p50, p95))
        XCTAssertLessThan(p95, 50.0, "Hot-path feed build at N=2,000 must stay under 50ms p95 (got \(p95)ms)")
    }

    /// Property & invariant equivalence test proving the zero-copy key-sort LiveSavedLibraryFeed
    /// matches a naive reference projection across tie-breaks, duplicate UUIDs, search queries
    /// (including resolved locality), city coordinate fallbacks (including NaN/Inf/0,0), and pending eligibility.
    func testSavedLibraryFeedKeySortAndFilterEquivalenceProperties() {
        var rng = SeededRNG(state: 0x5A77_2026_0001)
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let addresses = [
            "台北市大安區忠孝東路四段181巷",
            "上海市靜安區南京西路1601號",
            "北京市朝陽區三里屯路19號",
            "4號 安和路一段102巷, 敦安里, 大安區, TPE, 106064, 台灣",
            "Unknown Alley #42",
            "",
        ]
        let coords: [(Double, Double)] = [
            (25.033, 121.529),
            (31.230, 121.473),
            (39.935, 116.455),
            (41.08, 116.4),
            (31.23, 122.15),
            (0, 0),
            (.nan, 121.529),
            (.infinity, -.infinity),
            (999, -999),
        ]

        // 1. 120 random + boundary UUIDs (high-bit 0x80/0xFF, equal high 64 bits, duplicate UUIDs with differing timestamps).
        var places: [Place] = []
        let dupID = UUID(uuidString: "80000000-0000-4000-8000-000000000042")!
        let olderDup = Place(
            id: dupID, name: "Older Duplicate", address: addresses[0],
            latitude: 25.033, longitude: 121.529, googlePlaceId: nil,
            category: .cafe, status: .wantToGo, rating: nil, note: nil,
            sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: baseDate.addingTimeInterval(-100)
        )
        let newerDup = Place(
            id: dupID, name: "Newer Duplicate", address: addresses[0],
            latitude: 25.033, longitude: 121.529, googlePlaceId: nil,
            category: .cafe, status: .wantToGo, rating: nil, note: nil,
            sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: baseDate.addingTimeInterval(50)
        )
        places.append(olderDup)
        places.append(newerDup)

        for idx in 0..<120 {
            let pair = coords[idx % coords.count]
            let tsOffset = Double((idx % 5) * 60) // Forces frequent createdAt ties -> UUID tie-break
            var place = savedPlace(
                name: idx.isMultiple(of: 7) ? "Matcha Spot \(idx)" : "Venue \(idx)",
                address: addresses[idx % addresses.count],
                lat: pair.0,
                lon: pair.1,
                category: PlaceCategory.allCases[idx % PlaceCategory.allCases.count],
                status: idx.isMultiple(of: 2) ? .visited : .wantToGo
            )
            place.createdAt = baseDate.addingTimeInterval(tsOffset)
            places.append(place)
        }

        // Duplicate pending candidate with differing timestamps + stale confirmed collision.
        let dupPendingID = UUID(uuidString: "FF000000-0000-4000-8000-000000000099")!
        var candidates: [PlaceReviewCandidate] = []
        var olderPendingDup = candidate(id: dupPendingID, name: "Older Clue", address: addresses[0], status: "review", age: 120)
        olderPendingDup.category = .cafe
        var newerPendingDup = candidate(id: dupPendingID, name: "Newer Clue", address: addresses[0], status: "review", age: 5)
        newerPendingDup.category = .cafe
        candidates.append(olderPendingDup)
        candidates.append(newerPendingDup)

        var confirmedCollision = candidate(id: dupID, name: "Stale Collision", address: addresses[0], status: "review", age: 1)
        confirmedCollision.category = .cafe
        candidates.append(confirmedCollision)

        let statuses = ["review", "needs_more_evidence", "source_only", "confirmed", "rejected", "saved"]
        for idx in 0..<60 {
            let pair = coords[idx % coords.count]
            var c = candidate(
                name: idx.isMultiple(of: 5) ? "Matcha Clue \(idx)" : "Clue \(idx)",
                address: addresses[idx % addresses.count],
                status: statuses[idx % statuses.count],
                age: Double((idx % 4) * 30)
            )
            c.latitude = idx.isMultiple(of: 9) ? nil : pair.0
            c.longitude = idx.isMultiple(of: 9) ? nil : pair.1
            c.city = idx.isMultiple(of: 6) ? "Taipei" : (idx.isMultiple(of: 11) ? "   " : nil)
            c.category = PlaceCategory.allCases[idx % PlaceCategory.allCases.count]
            if idx == 10 { c.supersededByCandidateID = UUID() }
            if idx == 13 { c.supersededByCandidateIDs = [UUID()] }
            candidates.append(c)
        }

        // Verify duplicate UUID collapses to newest createdAt in both saved and pending feeds.
        let dupSavedFeed = LiveSavedLibraryFeed(
            places: [olderDup, newerDup], reviewCandidates: [], query: "", category: nil, city: .all, savedStatus: nil
        )
        XCTAssertEqual(dupSavedFeed.items.count, 1)
        XCTAssertEqual(dupSavedFeed.savedMatches.map(\.place.name), ["Newer Duplicate"])

        let dupPendingFeed = LiveSavedLibraryFeed(
            places: [], reviewCandidates: [olderPendingDup, newerPendingDup], query: "", category: nil, city: .all, savedStatus: .pending
        )
        XCTAssertEqual(dupPendingFeed.items.count, 1)
        XCTAssertEqual(dupPendingFeed.pendingMatches.map(\.name), ["Newer Clue"])

        // Verify query matching resolved location label ("台北市 · 大安區") even when address uses "TPE".
        let localityQueryFeed = LiveSavedLibraryFeed(
            places: places, reviewCandidates: candidates, query: "台北市 · 大安區", category: nil, city: .all, savedStatus: nil
        )
        XCTAssertFalse(localityQueryFeed.items.isEmpty)
        XCTAssertTrue(localityQueryFeed.savedMatches.allSatisfy {
            $0.place.name.localizedStandardContains("台北市 · 大安區")
                || $0.place.address.localizedStandardContains("台北市 · 大安區")
                || $0.location.localizedStandardContains("台北市 · 大安區")
        })

        // Verify 100% equivalence with naive reference sort & filter across 40 randomized filter combinations.
        let queries = ["", "   ", "Matcha", "大安區", "台北市", "nonexistent_token"]
        let cityFilters = LiveCityFilter.allCases
        let catFilters: [PlaceCategory?] = [nil, .food, .cafe, .bar]
        let statusFilters: [LiveSavedStatusFilter?] = [nil, .pending, .wantToGo, .visited]
        let confirmedIDs = Set(places.map(\.id))

        for _ in 0..<40 {
            let city = cityFilters[rng.int(in: 0..<cityFilters.count)]
            let cat = catFilters[rng.int(in: 0..<catFilters.count)]
            let status = statusFilters[rng.int(in: 0..<statusFilters.count)]
            let query = queries[rng.int(in: 0..<queries.count)]
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

            let feed = LiveSavedLibraryFeed(
                places: places, reviewCandidates: candidates,
                query: query, category: cat, city: city, savedStatus: status
            )

            if status == .pending {
                let refCandidates = candidates
                    .filter { c in
                        LiveLibraryReviewProjection.isPending(c) && !confirmedIDs.contains(c.id)
                    }
                    .filter { c in
                        (cat == nil || c.category == cat)
                            && city.matchesCached(reviewCandidate: c)
                            && (trimmed.isEmpty || c.name.localizedStandardContains(trimmed) || c.address.localizedStandardContains(trimmed))
                    }
                    .sorted {
                        if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                        return $0.id.uuidString < $1.id.uuidString
                    }
                var seen = Set<UUID>()
                let refIDs = refCandidates.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
                XCTAssertEqual(feed.items.map(\.id), refIDs, "Pending feed mismatch for city=\(city) cat=\(String(describing: cat)) q=\(query)")
                XCTAssertEqual(feed.pendingMatches.map(\.id), refIDs)
                XCTAssertTrue(feed.savedMatches.isEmpty)
            } else {
                let targetPlaceStatus = status?.placeStatus
                let refEntries = places
                    .filter { p in
                        (targetPlaceStatus == nil || p.status == targetPlaceStatus)
                            && (cat == nil || p.category == cat)
                            && city.matches(place: p)
                    }
                    .sorted {
                        if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                        return $0.id.uuidString < $1.id.uuidString
                    }
                    .map(LiveLibraryCollection.Entry.init)
                    .filter { entry in
                        trimmed.isEmpty
                            || entry.place.name.localizedStandardContains(trimmed)
                            || entry.place.address.localizedStandardContains(trimmed)
                            || entry.location.localizedStandardContains(trimmed)
                    }
                var seen = Set<UUID>()
                let refIDs = refEntries.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
                XCTAssertEqual(feed.items.map(\.id), refIDs, "Saved feed mismatch for city=\(city) cat=\(String(describing: cat)) status=\(String(describing: status)) q=\(query)")
                XCTAssertEqual(feed.savedMatches.map(\.id), refIDs)
                XCTAssertTrue(feed.pendingMatches.isEmpty)
            }
        }
    }

    /// City-filter coordinate fallback must use `Place.coordinate` / MapKit projection
    /// (WGS-84 and BD-09 → GCJ-02 in mainland China), matching pre-#767 semantics.
    /// Raw stored coordinates incorrectly include/exclude Beijing and Shanghai boundary pins
    /// whose addresses do not name a city.
    func testSavedLibraryFeedCityFilterUsesMapKitProjectedCoordinatesNearChinaBoundaries() {
        let unknownAddress = "Unknown ridge camp"

        func makePlace(
            name: String,
            lat: Double,
            lon: Double,
            system: PlaceCoordinateSystem,
            address: String = unknownAddress
        ) -> Place {
            var place = savedPlace(
                name: name,
                address: address,
                lat: lat,
                lon: lon,
                category: .food,
                status: .wantToGo
            )
            place.coordinateSystem = system
            return place
        }

        func rawCoordinate(lat: Double, lon: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }

        // WGS-84 Beijing north: raw (41.08, 116.4) sits on the box edge; MapKit projects north of 41.08.
        let wgsBeijingNorth = makePlace(name: "WGS Beijing North", lat: 41.08, lon: 116.4, system: .wgs84)
        XCTAssertTrue(LiveCityFilter.beijing.contains(rawCoordinate(lat: 41.08, lon: 116.4)))
        XCTAssertFalse(LiveCityFilter.beijing.contains(wgsBeijingNorth.coordinate))
        XCTAssertFalse(LiveCityFilter.beijing.matches(place: wgsBeijingNorth))
        XCTAssertFalse(LiveCityFilter.beijing.matchesCached(place: wgsBeijingNorth))
        XCTAssertTrue(
            LiveSavedLibraryFeed(
                places: [wgsBeijingNorth], reviewCandidates: [], query: "", category: nil, city: .beijing, savedStatus: nil
            ).items.isEmpty
        )

        // Named-city addresses still short-circuit before coordinate conversion.
        let namedBeijing = makePlace(
            name: "Named Beijing North",
            lat: 41.08,
            lon: 116.4,
            system: .wgs84,
            address: "北京市延庆区某无名营地"
        )
        XCTAssertTrue(LiveCityFilter.beijing.matchesCached(place: namedBeijing))
        XCTAssertEqual(
            LiveSavedLibraryFeed(
                places: [namedBeijing], reviewCandidates: [], query: "", category: nil, city: .beijing, savedStatus: nil
            ).items.map(\.id),
            [namedBeijing.id]
        )

        // WGS-84 Shanghai east: raw longitude 122.15 is inside; projection exits east of 122.15.
        let wgsShanghaiEast = makePlace(name: "WGS Shanghai East", lat: 31.23, lon: 122.15, system: .wgs84)
        XCTAssertTrue(LiveCityFilter.shanghai.contains(rawCoordinate(lat: 31.23, lon: 122.15)))
        XCTAssertFalse(LiveCityFilter.shanghai.contains(wgsShanghaiEast.coordinate))
        XCTAssertFalse(LiveCityFilter.shanghai.matchesCached(place: wgsShanghaiEast))
        XCTAssertTrue(
            LiveSavedLibraryFeed(
                places: [wgsShanghaiEast], reviewCandidates: [], query: "", category: nil, city: .shanghai, savedStatus: nil
            ).items.isEmpty
        )

        // WGS-84 Shanghai south: raw latitude 30.68 is inside; projection exits south of 30.68.
        let wgsShanghaiSouth = makePlace(name: "WGS Shanghai South", lat: 30.68, lon: 121.47, system: .wgs84)
        XCTAssertTrue(LiveCityFilter.shanghai.contains(rawCoordinate(lat: 30.68, lon: 121.47)))
        XCTAssertFalse(LiveCityFilter.shanghai.contains(wgsShanghaiSouth.coordinate))
        XCTAssertFalse(LiveCityFilter.shanghai.matchesCached(place: wgsShanghaiSouth))
        XCTAssertTrue(
            LiveSavedLibraryFeed(
                places: [wgsShanghaiSouth], reviewCandidates: [], query: "", category: nil, city: .shanghai, savedStatus: nil
            ).items.isEmpty
        )

        // BD-09 Beijing north: raw latitude 41.085 is outside; MapKit projects back inside the box.
        let bdBeijingNorth = makePlace(name: "BD Beijing North", lat: 41.085, lon: 116.40, system: .bd09)
        XCTAssertFalse(LiveCityFilter.beijing.contains(rawCoordinate(lat: 41.085, lon: 116.40)))
        XCTAssertTrue(LiveCityFilter.beijing.contains(bdBeijingNorth.coordinate))
        XCTAssertTrue(LiveCityFilter.beijing.matches(place: bdBeijingNorth))
        XCTAssertTrue(LiveCityFilter.beijing.matchesCached(place: bdBeijingNorth))
        XCTAssertEqual(
            LiveSavedLibraryFeed(
                places: [bdBeijingNorth], reviewCandidates: [], query: "", category: nil, city: .beijing, savedStatus: nil
            ).items.map(\.id),
            [bdBeijingNorth.id]
        )

        // BD-09 Shanghai north: raw latitude 31.885 is outside; projection lands inside Shanghai.
        let bdShanghaiNorth = makePlace(name: "BD Shanghai North", lat: 31.885, lon: 121.40, system: .bd09)
        XCTAssertFalse(LiveCityFilter.shanghai.contains(rawCoordinate(lat: 31.885, lon: 121.40)))
        XCTAssertTrue(LiveCityFilter.shanghai.contains(bdShanghaiNorth.coordinate))
        XCTAssertTrue(LiveCityFilter.shanghai.matchesCached(place: bdShanghaiNorth))
        XCTAssertEqual(
            LiveSavedLibraryFeed(
                places: [bdShanghaiNorth], reviewCandidates: [], query: "", category: nil, city: .shanghai, savedStatus: nil
            ).items.map(\.id),
            [bdShanghaiNorth.id]
        )

        // GCJ-02 stored coordinates already match MapKit and must keep raw-box membership.
        let gcjBeijing = makePlace(name: "GCJ Beijing", lat: 39.9042, lon: 116.4074, system: .gcj02)
        XCTAssertEqual(gcjBeijing.coordinate.latitude, 39.9042, accuracy: 1e-9)
        XCTAssertEqual(gcjBeijing.coordinate.longitude, 116.4074, accuracy: 1e-9)
        XCTAssertTrue(LiveCityFilter.beijing.matchesCached(place: gcjBeijing))

        // Taipei is outside mainland China, so WGS-84 must not be shifted.
        let taipei = makePlace(name: "Taipei Unnamed", lat: 25.033, lon: 121.565, system: .wgs84)
        XCTAssertEqual(taipei.coordinate.latitude, 25.033, accuracy: 1e-9)
        XCTAssertEqual(taipei.coordinate.longitude, 121.565, accuracy: 1e-9)
        XCTAssertTrue(LiveCityFilter.taipei.matchesCached(place: taipei))

        // Invalid coordinates never fall back into a city box.
        let invalid = makePlace(name: "Invalid Coord", lat: 0, lon: 0, system: .wgs84)
        XCTAssertFalse(LiveCityFilter.beijing.matchesCached(place: invalid))
        XCTAssertFalse(LiveCityFilter.shanghai.matchesCached(place: invalid))
    }

    /// Duplicate IDs previously survived in `pendingMatches` / `savedMatches` after sort.
    /// `items` already collapsed to the newest row, and bulk review policy dedupes by ID
    /// while keeping the first (newest) candidate, so deriving matches from `items` preserves
    /// bulk-bar membership and visible Saved rows.
    func testSavedLibraryFeedDeduplicatedMatchesPreserveBulkReviewSemantics() {
        let sharedID = UUID(uuidString: "80000000-0000-4000-8000-000000000077")!
        var olderReady = candidate(id: sharedID, name: "Older Ready", address: "台北市大安區", status: "review", age: 40)
        olderReady.latitude = 25.033
        olderReady.longitude = 121.543
        var newerUnready = candidate(id: sharedID, name: "Newer Unready", address: "台北市大安區", status: "source_only", age: 2)
        newerUnready.latitude = 25.033
        newerUnready.longitude = 121.543

        let pendingFeed = LiveSavedLibraryFeed(
            places: [],
            reviewCandidates: [olderReady, newerUnready],
            query: "",
            category: nil,
            city: .all,
            savedStatus: .pending
        )
        XCTAssertEqual(pendingFeed.items.map(\.id), [sharedID])
        XCTAssertEqual(pendingFeed.pendingMatches.map(\.name), ["Newer Unready"])
        XCTAssertEqual(LiveReviewBulkActionPolicy.readyToSave(in: pendingFeed.pendingMatches).map(\.id), [])
        XCTAssertEqual(LiveReviewBulkActionPolicy.clearable(in: pendingFeed.pendingMatches).map(\.id), [sharedID])

        // Prior pendingMatches kept both rows newest-first; bulk policy still keyed off the first ID.
        let priorPendingMatches = [newerUnready, olderReady]
        XCTAssertEqual(
            LiveReviewBulkActionPolicy.readyToSave(in: priorPendingMatches).map(\.id),
            LiveReviewBulkActionPolicy.readyToSave(in: pendingFeed.pendingMatches).map(\.id)
        )
        XCTAssertEqual(
            LiveReviewBulkActionPolicy.clearable(in: priorPendingMatches).map(\.id),
            LiveReviewBulkActionPolicy.clearable(in: pendingFeed.pendingMatches).map(\.id)
        )

        let olderPlace = Place(
            id: sharedID, name: "Older Duplicate", address: "台北市大安區忠孝東路",
            latitude: 25.033, longitude: 121.529, googlePlaceId: nil,
            category: .cafe, status: .wantToGo, rating: nil, note: nil,
            sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - 100)
        )
        let newerPlace = Place(
            id: sharedID, name: "Newer Duplicate", address: "台北市大安區忠孝東路",
            latitude: 25.033, longitude: 121.529, googlePlaceId: nil,
            category: .cafe, status: .wantToGo, rating: nil, note: nil,
            sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let savedFeed = LiveSavedLibraryFeed(
            places: [olderPlace, newerPlace], reviewCandidates: [], query: "", category: nil, city: .all, savedStatus: nil
        )
        XCTAssertEqual(savedFeed.items.map(\.id), [sharedID])
        XCTAssertEqual(savedFeed.savedMatches.map(\.place.name), ["Newer Duplicate"])
    }

    /// Verifies all 3 Codex PR #756 review findings across BOTH Saved modes (Gallery + Wallet Cascade Cards):
    /// 1) Source-clue candidates with nonempty address/city/handle keep distinct visible & accessible
    ///    "Source clue · exact place needed" presentation instead of collapsing into located review candidates.
    /// 2) Bulk review actions ("Save ready" & "Clear all") remain reachable in production non-`reviewOnly`
    ///    Saved pending view across both `.gallery` and `.cards`.
    /// 3) Individual pending card actions (tap & removal badge) are mutually excluded with bulk operations
    ///    across both Gallery and Wallet Cascade Cards.
    func testPendingCardPresentationSourceClueBulkActionsAndCardsMutualExclusion() throws {
        let suiteName = "LivePlanningLibraryTests.codex756.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let english = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["en"] })
        let zhHant = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        var sourceOnly = candidate(name: "Hidden Ramen Reel", address: "台北市信義區松仁路88號", status: "source_only", age: 2)
        sourceOnly.category = .food
        sourceOnly.city = "Taipei"
        sourceOnly.sourceHandle = "@taipei_ramen"

        var located = candidate(name: "Simple Kaffa", address: "台北市中正區忠孝東路二段27號", status: "review", age: 1)
        located.category = .cafe
        located.city = "Taipei"
        located.latitude = 25.044
        located.longitude = 121.529

        let sourceLocation = LiveSavedLibraryFeed.pendingLocation(for: sourceOnly)
        XCTAssertFalse(sourceLocation.isEmpty, "Regression setup requires a nonempty location for source_only candidate")

        let sourceEN = LiveSavedPendingCardPresentation.make(candidate: sourceOnly, location: sourceLocation, language: english)
        let sourceTW = LiveSavedPendingCardPresentation.make(candidate: sourceOnly, location: sourceLocation, language: zhHant)
        let locatedEN = LiveSavedPendingCardPresentation.make(candidate: located, location: LiveSavedLibraryFeed.pendingLocation(for: located), language: english)

        // Thread 1: Source-clue distinction preserved independently of nonempty location.
        XCTAssertEqual(sourceEN.state, .sourceClue)
        XCTAssertEqual(sourceEN.statusPillText, "Source clue")
        XCTAssertEqual(sourceTW.statusPillText, "來源線索")
        XCTAssertTrue(sourceEN.subtitle.contains("Source clue · exact place needed"), "English subtitle must keep source-clue label even with nonempty location: \(sourceEN.subtitle)")
        XCTAssertTrue(sourceTW.subtitle.contains("來源線索 · 尚待找出地點"), "zh-Hant subtitle must keep source-clue label even with nonempty location: \(sourceTW.subtitle)")
        XCTAssertTrue(sourceEN.accessibilityLabel.contains("Source clue · exact place needed"))
        XCTAssertEqual(sourceEN.coverSymbol, "link")
        XCTAssertEqual(sourceEN.badgeSymbol, "link")
        XCTAssertNotEqual(sourceEN.statusPillText, locatedEN.statusPillText)
        XCTAssertNotEqual(sourceEN.badgeSymbol, locatedEN.badgeSymbol)
        XCTAssertNotEqual(sourceEN.coverSymbol, locatedEN.coverSymbol)

        // Thread 2: Production Saved pending view (reviewOnly: false, savedStatus: .pending) renders bulk actions
        // and both Gallery and Cards modes size cleanly with pending + confirmed items.
        let sampleSaved = savedPlace(name: "Fika Cafe", address: "台北市中山區伊通街", lat: 25.052, lon: 121.533, category: .cafe, status: .wantToGo)
        let bulkActions = LiveReviewBulkActions(
            saveCandidate: { _ in sampleSaved },
            rejectCandidate: { _ in },
            sessionIsCurrent: { true }
        )
        for mode in LiveSavedViewMode.allCases {
            let pendingView = LivePlanningLibraryView(
                places: [sampleSaved],
                isLoading: false,
                onOpen: { _ in },
                onCapture: {},
                reviewCandidates: [located, sourceOnly],
                reviewOnly: false,
                isActive: true,
                isSearchBarVisible: false,
                savedStatus: .pending,
                overrideViewMode: mode
            )
            .environment(\.appLanguageSettings, english)
            .environment(\.liveReviewBulkActions, bulkActions)

            let host = UIHostingController(rootView: pendingView)
            let size = host.sizeThatFits(in: CGSize(width: 393, height: 852))
            XCTAssertGreaterThan(size.height, 100, "Saved pending view must render in \(mode)")
        }

        // Thread 3: Behavioral mutual-exclusion matrix across bulk ops, deletingReviewIDs, and gallery removal.
        let idA = UUID()
        let idB = UUID()
        XCTAssertFalse(LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: nil, deletingReviewIDs: [], removingID: nil))
        XCTAssertFalse(LiveSavedReviewActionGate.isIndividualPendingDisabled(activeBulkOperation: nil, deletingReviewIDs: [], removingID: nil))

        for bulkOp in [LiveReviewBulkOperationKind.saveReady, .clearAll] {
            XCTAssertTrue(
                LiveSavedReviewActionGate.isIndividualPendingDisabled(activeBulkOperation: bulkOp, deletingReviewIDs: [], removingID: nil),
                "Individual pending open/remove actions must be disabled while \(bulkOp) is active"
            )
            XCTAssertTrue(
                LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: bulkOp, deletingReviewIDs: [], removingID: nil),
                "Concurrent bulk action must be blocked while \(bulkOp) is active"
            )
        }

        // Individual pending deletion (from either Gallery or Cards) blocks bulk actions AND other pending card actions.
        XCTAssertTrue(LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: nil, deletingReviewIDs: [idA], removingID: nil))
        XCTAssertTrue(LiveSavedReviewActionGate.isIndividualPendingDisabled(activeBulkOperation: nil, deletingReviewIDs: [idA], removingID: nil))
        XCTAssertTrue(LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: nil, deletingReviewIDs: [], removingID: idB))
        XCTAssertTrue(LiveSavedReviewActionGate.isIndividualPendingDisabled(activeBulkOperation: nil, deletingReviewIDs: [], removingID: idB))

        // Once single deletion releases deletingReviewIDs & removingID, both bulk and individual actions re-enable.
        var inFlight: Set<UUID> = [idA]
        XCTAssertTrue(LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: nil, deletingReviewIDs: inFlight, removingID: idA))
        inFlight.remove(idA)
        XCTAssertFalse(LiveSavedReviewActionGate.isBulkBusy(activeBulkOperation: nil, deletingReviewIDs: inFlight, removingID: nil))
        XCTAssertFalse(LiveSavedReviewActionGate.isIndividualPendingDisabled(activeBulkOperation: nil, deletingReviewIDs: inFlight, removingID: nil))

        // Thread 2 + Thread 3 wiring contracts across Gallery, Cards, and Bulk Bar.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let library = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(library.contains("if !reviewOnly, effectiveSavedStatus == .pending"), "Production Saved pending view must expose bulk actions")
        XCTAssertTrue(library.contains("reviewBulkActionBar(matches: feed.pendingMatches)"))
        XCTAssertTrue(library.contains("deletingReviewIDs: $deletingReviewIDs"), "Wallet Cascade Cards must share deletingReviewIDs with bulk mutual exclusion")
        XCTAssertTrue(library.contains("activeBulkOperation: activeBulkOperation"), "Wallet Cascade Cards must disable individual pending actions during bulk operations")
        XCTAssertTrue(library.contains("LiveSavedPendingCardPresentation.make("), "Both Gallery and Cards must share source-clue presentation")
    }

    // Render the actual row. A fixed-size container alone cannot stop a Dynamic Type glyph
    // drawing over its text. Check the gutter instead of snapshotting platform-specific fonts.
    func testToolRowPreservesSpaceBetweenSymbolAndTextAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility5] {
            for icon in ["tray", "square.grid.3x3", "slider.horizontal.3"] {
                let row = LiveToolRow(icon: icon, title: "View as", value: "Gallery", id: "probe") {}
                    .frame(width: 300)
                    .background(.white)
                    .environment(\.colorScheme, .light)
                    .environment(\.dynamicTypeSize, size)
                let renderer = ImageRenderer(content: row)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.cgImage)
                let w = image.width, h = image.height
                let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
                let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                func hasInk(_ columns: Range<Int>) -> Bool {
                    (0..<h).contains { y in columns.contains { x in pixels[y * context.bytesPerRow + x] < 170 } }
                }
                XCTAssertTrue(hasInk(0..<28) && hasInk(40..<220), "Both icon and text must render: \(icon), \(size)")
                XCTAssertFalse(hasInk(32..<36), "Icon crossed the text gutter: \(icon), \(size)")
            }
        }
    }

    // MARK: - P0-2 Persist Structured Place Data, SourceCount, PasteButton & Batch Confirm

    func testPlaceMemoryMetaRoundTripAndLegacyCompatibility() throws {
        let refreshedAt = Date(timeIntervalSince1970: 1_765_000_000.25)
        let visitedAt = Date(timeIntervalSince1970: 1_765_100_000.5)
        var place = savedPlace(
            name: "山海樓",
            address: "台北市中正區仁愛路二段94號",
            lat: 25.0385,
            lon: 121.5295,
            category: .food,
            status: .visited
        )
        place.sourceUrl = "https://www.threads.net/@taipeieats/post/abc1"
        place.sourcePlatform = .threads
        place.sourceHandle = "taipeieats"
        place.openingPeriods = [
            SavePlaceOpeningPeriod(day: 1, openMinutes: 11 * 60 + 30, closeMinutes: 14 * 60 + 30),
            SavePlaceOpeningPeriod(day: 1, openMinutes: 17 * 60 + 30, closeMinutes: 22 * 60),
        ]
        place.weekdayHours = [
            "Monday: 11:30 AM – 2:30 PM, 5:30 – 10:00 PM",
            "Tuesday: 11:30 AM – 2:30 PM, 5:30 – 10:00 PM",
        ]
        place.reservable = true
        place.bookingUrl = "https://inline.app/booking/mountain-and-sea-house"
        place.bookingProvider = "inline"
        place.hoursRefreshedAt = refreshedAt
        place.visitedAt = visitedAt
        place.mergedSources = [
            PlaceSourceRecord(
                platform: .instagram,
                sourceUrl: "https://www.instagram.com/p/xyz999/",
                handle: "foodie_bob",
                savedAt: Date(timeIntervalSince1970: 1_765_050_000)
            )
        ]

        let meta = try XCTUnwrap(place.memoryMetaForPersistence())
        XCTAssertFalse(meta.isEmpty)
        let jsonObject = try meta.jsonObject()
        let serialized = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedMeta = try JSONDecoder.supabase.decode(PlaceMemoryMeta.self, from: serialized)

        XCTAssertEqual(decodedMeta.openingPeriods, place.openingPeriods)
        XCTAssertEqual(decodedMeta.weekdayHours, place.weekdayHours)
        XCTAssertEqual(decodedMeta.reservable, true)
        XCTAssertEqual(decodedMeta.bookingUrl, "https://inline.app/booking/mountain-and-sea-house")
        XCTAssertEqual(decodedMeta.bookingProvider, "inline")
        XCTAssertEqual(try XCTUnwrap(decodedMeta.parsedHoursRefreshedAt).timeIntervalSince1970, refreshedAt.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(decodedMeta.parsedVisitedAt).timeIntervalSince1970, visitedAt.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(decodedMeta.sources?.count, 1)
        XCTAssertEqual(decodedMeta.sources?.first?.handle, "foodie_bob")
        XCTAssertEqual(place.sourceCount, 2)

        // Legacy memory_meta JSON without any P0-2 keys must still decode cleanly.
        let legacyJSON = #"{"v":1,"highlights":["Private rooms"],"vibe":["classic"]}"#
        let legacyDecoded = try JSONDecoder.supabase.decode(PlaceMemoryMeta.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.highlights, ["Private rooms"])
        XCTAssertEqual(legacyDecoded.vibe, ["classic"])
        XCTAssertNil(legacyDecoded.openingPeriods)
        XCTAssertNil(legacyDecoded.reservable)
        XCTAssertNil(legacyDecoded.bookingUrl)
        XCTAssertNil(legacyDecoded.parsedVisitedAt)
        XCTAssertNil(legacyDecoded.sources)
    }

    func testPlaceMergingSourcesDedupsSameCreatorAndCountsDistinctCreatorsWithoutBurningSlot() {
        var first = savedPlace(name: "雙月食品社", address: "台北市中正區青島東路6-2號", lat: 25.0442, lon: 121.5228, category: .food, status: .wantToGo)
        first.googlePlaceId = "ChIJ_shuangyue"
        first.sourcePlatform = .threads
        first.sourceUrl = "https://www.threads.net/@alice/post/1?utm_source=ig"
        first.sourceHandle = "alice"
        first.recommender = "alice"

        // Same creator, different URL -> must NOT inflate sourceCount.
        var sameCreatorDifferentPost = savedPlace(name: "雙月食品社", address: "台北市中正區青島東路6-2號", lat: 25.0442, lon: 121.5228, category: .food, status: .wantToGo)
        sameCreatorDifferentPost.googlePlaceId = "ChIJ_shuangyue"
        sameCreatorDifferentPost.sourcePlatform = .instagram
        sameCreatorDifferentPost.sourceUrl = "https://www.instagram.com/p/alice2/"
        sameCreatorDifferentPost.sourceHandle = "ALICE"

        let mergedSameCreator = first.mergingSources(from: sameCreatorDifferentPost)
        XCTAssertEqual(mergedSameCreator.sourceCount, 1, "Same creator across two posts must dedupe to 1 endorsement")

        // Different creator -> increments sourceCount to 2 and consolidates to 1 place (never burns 2nd free slot).
        var secondCreator = savedPlace(name: "雙月食品社", address: "台北市中正區青島東路6-2號", lat: 25.0442, lon: 121.5228, category: .food, status: .wantToGo)
        secondCreator.googlePlaceId = "ChIJ_shuangyue"
        secondCreator.sourcePlatform = .xiaohongshu
        secondCreator.sourceUrl = "https://www.xiaohongshu.com/explore/9988"
        secondCreator.sourceHandle = "bob_eats"
        secondCreator.reservable = true
        secondCreator.bookingUrl = "https://inline.app/booking/shuangyue"
        secondCreator.bookingProvider = "inline"

        let consolidated = Place.consolidated([first, sameCreatorDifferentPost, secondCreator])
        XCTAssertEqual(consolidated.count, 1, "Merging across creators must stay 1 saved place slot")
        let combined = consolidated[0]
        XCTAssertEqual(combined.sourceCount, 2)
        XCTAssertEqual(combined.reservable, true)
        XCTAssertEqual(combined.bookingUrl, "https://inline.app/booking/shuangyue")
        XCTAssertEqual(combined.bookingProvider, "inline")

        // Anonymous distinct URLs count separately; same URL with tracking query params dedupes.
        var anon1 = savedPlace(name: "Anon Cafe", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .wantToGo)
        anon1.googlePlaceId = "ChIJ_anon"
        anon1.sourceUrl = "https://www.threads.net/t/postA?utm_medium=share"
        var anon1Dup = savedPlace(name: "Anon Cafe", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .wantToGo)
        anon1Dup.googlePlaceId = "ChIJ_anon"
        anon1Dup.sourceUrl = "https://www.threads.net/t/postA/?igshid=abc"
        var anon2 = savedPlace(name: "Anon Cafe", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .wantToGo)
        anon2.googlePlaceId = "ChIJ_anon"
        anon2.sourceUrl = "https://www.threads.net/t/postB"

        XCTAssertEqual(anon1.mergingSources(from: anon1Dup).sourceCount, 1)
        XCTAssertEqual(anon1.mergingSources(from: anon2).sourceCount, 2)
    }

    func testVisitedAtPersistedOnPlaceWorksWhenLocalVisitStoreIsEmpty() {
        let now = Date(timeIntervalSince1970: 1_765_500_000)
        var visited = savedPlace(name: "Visited Bakery", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .visited)
        visited.createdAt = now.addingTimeInterval(-10 * 86_400)
        visited.visitedAt = now

        XCTAssertEqual(SavvyMoseyHomeView.effectiveWalkDate(for: visited, visitDates: [:]), now)
        XCTAssertTrue(SavvyMoseyHomeView.hasCheckedInToday(in: [visited], visitDates: [:], now: now))
        XCTAssertEqual(
            SavvyMoseyHomeView.cardDateLabel(for: visited, visitDates: [:], language: .english, now: now),
            "Today"
        )
        let streak = LiveMoseyStreakCalculator.compute(
            places: [visited],
            visitDates: [:],
            visitDayHistory: [:],
            today: now
        )
        XCTAssertEqual(streak.currentStreakDays, 1, "Persisted visitedAt must credit today's streak even when local visitDates is empty")
        XCTAssertEqual(streak.days.last?.places.map(\.id), [visited.id])
    }

    func testReconciledCheckInDatePrefersLaterTimestampAcrossLocalAndSyncedDevices() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!

        // Case 1: Device B synced a newer check-in (today) while Device A still has an older local entry (yesterday)
        var syncedNewer = savedPlace(name: "Cross-Device Cafe", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .visited)
        syncedNewer.createdAt = cal.date(byAdding: .day, value: -5, to: today)!
        syncedNewer.visitedAt = today
        let staleLocalDates: [UUID: Date] = [syncedNewer.id: yesterday]

        XCTAssertEqual(SavvyMoseyHomeView.effectiveWalkDate(for: syncedNewer, visitDates: staleLocalDates), today)
        XCTAssertTrue(SavvyMoseyHomeView.hasCheckedInToday(in: [syncedNewer], visitDates: staleLocalDates, now: today, calendar: cal))
        XCTAssertEqual(
            SavvyMoseyHomeView.cardDateLabel(for: syncedNewer, visitDates: staleLocalDates, language: .english, now: today, calendar: cal),
            "Today"
        )
        let crossDeviceStreak = LiveMoseyStreakCalculator.compute(
            places: [syncedNewer],
            visitDates: staleLocalDates,
            visitDayHistory: [:],
            today: today,
            calendar: cal
        )
        XCTAssertEqual(crossDeviceStreak.currentStreakDays, 2, "Both yesterday's local check-in and today's synced check-in must credit streak")
        XCTAssertEqual(crossDeviceStreak.days.last?.places.map(\.id), [syncedNewer.id])

        // Case 2: Local check-in (today) is newer than synced visitedAt (yesterday)
        var localNewer = savedPlace(name: "Local Newer Cafe", address: "Taipei", lat: 25.03, lon: 121.54, category: .cafe, status: .visited)
        localNewer.createdAt = cal.date(byAdding: .day, value: -5, to: today)!
        localNewer.visitedAt = yesterday
        let freshLocalDates: [UUID: Date] = [localNewer.id: today]

        XCTAssertEqual(SavvyMoseyHomeView.effectiveWalkDate(for: localNewer, visitDates: freshLocalDates), today)
        XCTAssertTrue(SavvyMoseyHomeView.hasCheckedInToday(in: [localNewer], visitDates: freshLocalDates, now: today, calendar: cal))
    }

    func testWorkflowDecisionPayloadAndLocalVaultPreserveStructuredMetadata() throws {
        let refreshedAt = Date(timeIntervalSince1970: 1_765_400_000)
        let visitedAt = Date(timeIntervalSince1970: 1_765_500_000)
        let periods = [SavePlaceOpeningPeriod(day: 2, openMinutes: 1080, closeMinutes: 1380)]
        let weekdayHours = ["Tuesday: 6:00 – 11:00 PM"]
        let mergedSources = [
            PlaceSourceRecord(
                platform: .instagram,
                sourceUrl: "https://www.instagram.com/p/abc123/",
                handle: "@creator_b",
                savedAt: refreshedAt
            )
        ]

        var place = savedPlace(
            name: "MUME",
            address: "No. 28, Siwei Rd, Da'an District, Taipei",
            lat: 25.0352,
            lon: 121.5488,
            category: .food,
            status: .visited
        )
        place.openingHours = "6:00 – 11:00 PM"
        place.openingPeriods = periods
        place.weekdayHours = weekdayHours
        place.reservable = true
        place.bookingUrl = "https://inline.app/booking/mume"
        place.bookingProvider = "inline"
        place.hoursRefreshedAt = refreshedAt
        place.visitedAt = visitedAt
        place.mergedSources = mergedSources

        let draft = PlaceRecoveryDecisionDraft(
            action: "confirm",
            candidateId: nil,
            finalPlaceId: place.id,
            finalPlace: place,
            reasonCode: nil,
            editedPayload: [:],
            reason: nil
        )
        let finalPlacePayload = try XCTUnwrap(draft.body["final_place"] as? [String: Any])
        let memoryMeta = try XCTUnwrap(finalPlacePayload["memory_meta"] as? [String: Any])
        XCTAssertEqual(memoryMeta["bookingUrl"] as? String, "https://inline.app/booking/mume")
        XCTAssertEqual(memoryMeta["bookingProvider"] as? String, "inline")
        XCTAssertEqual(memoryMeta["reservable"] as? Bool, true)
        XCTAssertEqual(memoryMeta["weekdayHours"] as? [String], weekdayHours)
        XCTAssertNotNil(memoryMeta["openingPeriods"])
        XCTAssertNotNil(memoryMeta["visitedAt"])
        XCTAssertNotNil(memoryMeta["sources"])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vaultURL = directory.appendingPathComponent("vault.json")
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)

        _ = try vault.saveConfirmedPlace(place, ownerSubject: "user-1")
        let reloadedConfirmed = try XCTUnwrap(SaveLocalVaultService(overrideVaultURL: vaultURL).confirmedPlaces().first)
        XCTAssertEqual(reloadedConfirmed.openingHours, "6:00 – 11:00 PM")
        XCTAssertEqual(reloadedConfirmed.openingPeriods, periods)
        XCTAssertEqual(reloadedConfirmed.weekdayHours, weekdayHours)
        XCTAssertEqual(reloadedConfirmed.reservable, true)
        XCTAssertEqual(reloadedConfirmed.bookingUrl, "https://inline.app/booking/mume")
        XCTAssertEqual(reloadedConfirmed.bookingProvider, "inline")
        XCTAssertEqual(reloadedConfirmed.hoursRefreshedAt, refreshedAt)
        XCTAssertEqual(reloadedConfirmed.visitedAt, visitedAt)
        XCTAssertEqual(reloadedConfirmed.mergedSources, mergedSources)

        let pending = PendingReviewCandidate(
            ownerSubject: "user-1",
            candidateName: "MUME Review",
            address: "No. 28, Siwei Rd, Taipei",
            category: "food",
            latitude: 25.0352,
            longitude: 121.5488,
            sourceURL: "https://www.threads.com/@savvysave_/post/review1",
            sourceText: "Great dinner spot",
            evidence: ["Source URL: https://www.threads.com/@savvysave_/post/review1"],
            confidence: 0.9,
            missingInfo: [],
            savedAt: refreshedAt,
            openingHours: "6:00 – 11:00 PM",
            weekdayHours: weekdayHours,
            openingPeriods: periods,
            reservable: true,
            bookingUrl: "https://inline.app/booking/mume",
            bookingProvider: "inline",
            hoursRefreshedAt: refreshedAt
        )
        _ = try vault.saveReviewCandidate(pending)
        let reloadedReview = try XCTUnwrap(SaveLocalVaultService(overrideVaultURL: vaultURL).reviewCandidates().first)
        XCTAssertEqual(reloadedReview.openingHours, "6:00 – 11:00 PM")
        XCTAssertEqual(reloadedReview.openingPeriods, periods)
        XCTAssertEqual(reloadedReview.weekdayHours, weekdayHours)
        XCTAssertEqual(reloadedReview.reservable, true)
        XCTAssertEqual(reloadedReview.bookingUrl, "https://inline.app/booking/mume")
        XCTAssertEqual(reloadedReview.bookingProvider, "inline")
        XCTAssertEqual(reloadedReview.hoursRefreshedAt, refreshedAt)
    }

    func testPlaceBusinessEnricherPersistsAllWeekdayHoursPeriodsReservableAndBooking() async throws {
        var place = savedPlace(name: "MUME", address: "No. 28, Siwei Rd, Da'an District, Taipei", lat: 25.0352, lon: 121.5488, category: .food, status: .wantToGo)
        place.googlePlaceId = "ChIJ_mume"

        final class StubRichDetailsService: GooglePlacesServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
            func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
                GooglePlaceDetails(
                    placeId: placeId,
                    name: "MUME",
                    formattedAddress: "No. 28, Siwei Rd, Da'an District, Taipei",
                    latitude: 25.0352,
                    longitude: 121.5488,
                    rating: 4.7,
                    priceLevel: 4,
                    openingHours: [
                        "Monday: Closed",
                        "Tuesday: 6:00 – 11:00 PM",
                        "Wednesday: 6:00 – 11:00 PM",
                    ],
                    phoneNumber: "02 2700 0901",
                    websiteUrl: "https://inline.app/booking/mume",
                    photoReferences: nil,
                    types: ["restaurant"],
                    openingPeriods: [
                        SavePlaceOpeningPeriod(day: 2, openMinutes: 18 * 60, closeMinutes: 23 * 60),
                        SavePlaceOpeningPeriod(day: 3, openMinutes: 18 * 60, closeMinutes: 23 * 60),
                    ],
                    reservable: true
                )
            }
            func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
        }

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let enrichedResult = await PlaceBusinessEnricher.enrich(
            place,
            service: StubRichDetailsService(),
            mapsPlatformAllowed: true,
            now: now
        )
        let enriched = try XCTUnwrap(enrichedResult)
        XCTAssertEqual(enriched.weekdayHours?.count, 3)
        XCTAssertTrue(enriched.openingHours?.contains("Tuesday: 6:00 – 11:00 PM") == true)
        XCTAssertTrue(enriched.openingHours?.contains("Wednesday: 6:00 – 11:00 PM") == true)
        XCTAssertEqual(enriched.openingPeriods?.count, 2)
        XCTAssertEqual(enriched.reservable, true)
        XCTAssertEqual(enriched.bookingUrl, "https://inline.app/booking/mume")
        XCTAssertEqual(enriched.bookingProvider, "inline")
        XCTAssertEqual(enriched.hoursRefreshedAt, now)
    }

    func testPlaceBusinessEnricherOverwritesOpeningHoursOnExpiredScheduleRefreshWithEqualOrFewerLines() async throws {
        final class StubRefreshedHoursService: GooglePlacesServiceProtocol {
            let refreshedLines: [String]
            let refreshedPeriods: [SavePlaceOpeningPeriod]
            init(refreshedLines: [String], refreshedPeriods: [SavePlaceOpeningPeriod]) {
                self.refreshedLines = refreshedLines
                self.refreshedPeriods = refreshedPeriods
            }
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
            func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
                GooglePlaceDetails(
                    placeId: placeId,
                    name: "MUME",
                    formattedAddress: "No. 28, Siwei Rd, Da'an District, Taipei",
                    latitude: 25.0352,
                    longitude: 121.5488,
                    rating: 4.7,
                    priceLevel: 4,
                    openingHours: refreshedLines,
                    phoneNumber: "02 2700 0901",
                    websiteUrl: nil,
                    photoReferences: nil,
                    types: ["restaurant"],
                    openingPeriods: refreshedPeriods,
                    reservable: nil
                )
            }
            func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
        }

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let expiredRefreshedAt = now.addingTimeInterval(-45 * 86_400)
        let staleLines = [
            "Monday: 11:00 AM – 9:00 PM",
            "Tuesday: 11:00 AM – 9:00 PM",
            "Wednesday: 11:00 AM – 9:00 PM",
            "Thursday: 11:00 AM – 9:00 PM",
            "Friday: 11:00 AM – 9:00 PM",
            "Saturday: 11:00 AM – 9:00 PM",
            "Sunday: 11:00 AM – 9:00 PM",
        ]
        var place = savedPlace(name: "MUME", address: "No. 28, Siwei Rd, Da'an District, Taipei", lat: 25.0352, lon: 121.5488, category: .food, status: .wantToGo)
        place.googlePlaceId = "ChIJ_mume"
        place.businessPhotoUrls = (0..<5).map { "https://example.com/photo-\($0).jpg" }
        place.googleRating = 4.7
        place.priceRange = "$$$$"
        place.openingHours = staleLines.joined(separator: "\n")
        place.weekdayHours = staleLines
        place.openingPeriods = [SavePlaceOpeningPeriod(day: 1, openMinutes: 11 * 60, closeMinutes: 21 * 60)]
        place.hoursRefreshedAt = expiredRefreshedAt

        XCTAssertTrue(PlaceBusinessEnricher.needsEnrichment(place, now: now))

        // 1. Equal weekday line count (7 -> 7) with changed hours must overwrite `openingHours`.
        let equalCountLines = [
            "Monday: Closed",
            "Tuesday: 6:00 – 11:00 PM",
            "Wednesday: 6:00 – 11:00 PM",
            "Thursday: 6:00 – 11:00 PM",
            "Friday: 6:00 – 11:00 PM",
            "Saturday: 6:00 – 11:00 PM",
            "Sunday: Closed",
        ]
        let equalPeriods = [SavePlaceOpeningPeriod(day: 2, openMinutes: 18 * 60, closeMinutes: 23 * 60)]
        let equalResult = await PlaceBusinessEnricher.enrich(
            place,
            service: StubRefreshedHoursService(refreshedLines: equalCountLines, refreshedPeriods: equalPeriods),
            mapsPlatformAllowed: true,
            now: now
        )
        let equalRefreshed = try XCTUnwrap(equalResult)
        XCTAssertEqual(equalRefreshed.openingHours, equalCountLines.joined(separator: "\n"))
        XCTAssertEqual(equalRefreshed.weekdayHours, equalCountLines)
        XCTAssertEqual(equalRefreshed.openingPeriods, equalPeriods)
        XCTAssertEqual(equalRefreshed.hoursRefreshedAt, now)

        // 2. Fewer weekday lines (7 -> 3) on an expired schedule must also overwrite `openingHours`.
        let fewerLines = [
            "Thursday: 5:30 – 10:30 PM",
            "Friday: 5:30 – 10:30 PM",
            "Saturday: 5:30 – 10:30 PM",
        ]
        let fewerPeriods = [SavePlaceOpeningPeriod(day: 4, openMinutes: 17 * 60 + 30, closeMinutes: 22 * 60 + 30)]
        let fewerResult = await PlaceBusinessEnricher.enrich(
            place,
            service: StubRefreshedHoursService(refreshedLines: fewerLines, refreshedPeriods: fewerPeriods),
            mapsPlatformAllowed: true,
            now: now
        )
        let fewerRefreshed = try XCTUnwrap(fewerResult)
        XCTAssertEqual(fewerRefreshed.openingHours, fewerLines.joined(separator: "\n"))
        XCTAssertEqual(fewerRefreshed.weekdayHours, fewerLines)
        XCTAssertEqual(fewerRefreshed.openingPeriods, fewerPeriods)
        XCTAssertEqual(fewerRefreshed.hoursRefreshedAt, now)
    }

    func testPlaceBusinessEnricherDoesNotAdvanceHoursRefreshedAtWithoutOpeningPeriods() async throws {
        final class StubNoPeriodsDetailsService: GooglePlacesServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
            func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
                GooglePlaceDetails(
                    placeId: placeId,
                    name: "MUME",
                    formattedAddress: "No. 28, Siwei Rd, Da'an District, Taipei",
                    latitude: 25.0352,
                    longitude: 121.5488,
                    rating: 4.7,
                    priceLevel: 4,
                    openingHours: ["Tuesday: 6:00 – 11:00 PM"],
                    phoneNumber: "02 2700 0901",
                    websiteUrl: "https://inline.app/booking/mume",
                    photoReferences: nil,
                    types: ["restaurant"],
                    openingPeriods: nil,
                    reservable: true
                )
            }
            func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
        }

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let expiredRefreshedAt = now.addingTimeInterval(-45 * 86_400)
        let expiredPeriods = [SavePlaceOpeningPeriod(day: 1, openMinutes: 11 * 60, closeMinutes: 21 * 60)]
        var place = savedPlace(name: "MUME", address: "No. 28, Siwei Rd, Da'an District, Taipei", lat: 25.0352, lon: 121.5488, category: .food, status: .wantToGo)
        place.googlePlaceId = "ChIJ_mume"
        place.businessPhotoUrls = (0..<5).map { "https://example.com/photo-\($0).jpg" }
        place.googleRating = 4.7
        place.priceRange = "$$$$"
        place.openingHours = "Monday: 11:00 AM – 9:00 PM"
        place.weekdayHours = ["Monday: 11:00 AM – 9:00 PM"]
        place.openingPeriods = expiredPeriods
        place.hoursRefreshedAt = expiredRefreshedAt

        let enrichedResult = await PlaceBusinessEnricher.enrich(
            place,
            service: StubNoPeriodsDetailsService(),
            mapsPlatformAllowed: true,
            now: now
        )
        let result = try XCTUnwrap(enrichedResult)
        // Booking metadata is still applied, while retained expired periods stay expired.
        XCTAssertEqual(result.reservable, true)
        XCTAssertEqual(result.bookingUrl, "https://inline.app/booking/mume")
        XCTAssertEqual(result.bookingProvider, "inline")
        XCTAssertEqual(result.openingPeriods, expiredPeriods)
        XCTAssertEqual(result.hoursRefreshedAt, expiredRefreshedAt)
        XCTAssertTrue(PlaceBusinessEnricher.needsStructuredHoursRefresh(result, now: now))

        // Merging a newly shared place without openingPeriods must also keep retained periods expired.
        var incomingNoPeriods = savedPlace(name: "MUME", address: "No. 28, Siwei Rd, Da'an District, Taipei", lat: 25.0352, lon: 121.5488, category: .food, status: .wantToGo)
        incomingNoPeriods.googlePlaceId = "ChIJ_mume"
        incomingNoPeriods.hoursRefreshedAt = now
        let merged = place.mergingSources(from: incomingNoPeriods)
        XCTAssertEqual(merged.openingPeriods, expiredPeriods)
        XCTAssertEqual(merged.hoursRefreshedAt, expiredRefreshedAt)
        XCTAssertTrue(PlaceBusinessEnricher.needsStructuredHoursRefresh(merged, now: now))
    }

    func testShareQuickFactsPreservedAcrossPendingSharedPlaceAndReviewCandidate() {
        let periods = [SavePlaceOpeningPeriod(day: 5, openMinutes: 11 * 60, closeMinutes: 22 * 60)]
        let pending = PendingSharedPlace(
            ownerSubject: "user-1",
            googlePlaceId: "ChIJ_qf",
            name: "QuickFacts Bistro",
            address: "Taipei",
            category: "food",
            latitude: 25.033,
            longitude: 121.565,
            dishes: ["Truffle Pasta"],
            priceRange: "$$$",
            sourceURL: "https://www.instagram.com/p/qf1/",
            sourceText: nil,
            savedAt: Date(timeIntervalSince1970: 1_766_100_000),
            openingHours: "Friday: 11:00 AM – 10:00 PM",
            weekdayHours: ["Friday: 11:00 AM – 10:00 PM"],
            openingPeriods: periods,
            reservable: true,
            bookingUrl: "https://www.tablecheck.com/shops/qf-bistro/reserve",
            bookingProvider: "tablecheck",
            hoursRefreshedAt: Date(timeIntervalSince1970: 1_766_100_000)
        )
        let fromPending = Place.from(pending)
        XCTAssertEqual(fromPending.openingPeriods, periods)
        XCTAssertEqual(fromPending.weekdayHours, ["Friday: 11:00 AM – 10:00 PM"])
        XCTAssertEqual(fromPending.reservable, true)
        XCTAssertEqual(fromPending.bookingUrl, "https://www.tablecheck.com/shops/qf-bistro/reserve")
        XCTAssertEqual(fromPending.bookingProvider, "tablecheck")

        // Parking into Unplaced inbox and restoring preserves every structured field.
        let parked = PlaceReviewCandidate.unplacedInboxItem(from: fromPending, ownerSubject: "user-1")
        let restored = Place.from(parked)
        XCTAssertEqual(restored.openingPeriods, periods)
        XCTAssertEqual(restored.reservable, true)
        XCTAssertEqual(restored.bookingUrl, "https://www.tablecheck.com/shops/qf-bistro/reserve")
        XCTAssertEqual(restored.bookingProvider, "tablecheck")
    }

    func testZeroPromptClipboardDetectionAndPastedStringsHelpers() async {
        let detectedTrue = await SaveCaptureClipboardAction.detectProbableWebURL { completion in
            completion(.success([.probableWebURL]))
        }
        XCTAssertTrue(detectedTrue)

        let detectedFalse = await SaveCaptureClipboardAction.detectProbableWebURL { completion in
            completion(.success([]))
        }
        XCTAssertFalse(detectedFalse)

        let liveDetected = await LiveSavedCaptureClipboard.detectProbableWebURL { completion in
            completion(.success([.probableWebURL]))
        }
        XCTAssertTrue(liveDetected)

        XCTAssertEqual(
            SaveCaptureClipboardAction.firstValidPastedText(from: ["  ", "https://www.threads.net/@a/post/1 "]),
            "https://www.threads.net/@a/post/1"
        )
        XCTAssertNil(SaveCaptureClipboardAction.firstValidPastedText(from: ["", " \n "]))

        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePastedStrings(["推爆這家 https://maps.app.goo.gl/xyz123"]),
            .captureLink("https://maps.app.goo.gl/xyz123")
        )
        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePastedStrings(["   "]),
            .emptyClipboard
        )
    }

    func testSaveCaptureBatchConfirmPolicySingleMultiAndFreeCapBoundaries() {
        let c1 = candidate(name: "Shop 1", address: "1 Road, Taipei")
        let c2 = candidate(name: "Shop 2", address: "2 Road, Taipei")
        let c3 = candidate(name: "Shop 3", address: "3 Road, Taipei")
        let c4 = candidate(name: "Shop 4", address: "4 Road, Taipei")
        let c5 = candidate(name: "Shop 5", address: "5 Road, Taipei")
        let unresolved = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Source clue",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: [],
            confidence: nil,
            missingInfo: ["Exact place"],
            status: "source_only",
            createdAt: Date()
        )

        // 1 place -> nil (uses single-place quick confirm instead of batch sheet).
        XCTAssertNil(
            SaveCaptureBatchConfirmPolicy.batchPlan(
                importedIDs: [c1.id],
                candidates: [c1],
                existingPlaces: []
            )
        )

        // 5 eligible places + 1 unresolved -> batch plan partitions cleanly.
        let plan = SaveCaptureBatchConfirmPolicy.batchPlan(
            importedIDs: [c1.id, c2.id, c3.id, c4.id, c5.id, unresolved.id],
            candidates: [c1, c2, c3, c4, c5, unresolved],
            existingPlaces: []
        )
        XCTAssertEqual(plan?.eligibleCandidates.count, 5)
        XCTAssertEqual(plan?.needsReviewCandidates.count, 1)

        // Free user with 2 saved places (limit 50) -> all 5 pre-selected, 0 parked.
        let underCapDefault = SaveCaptureBatchConfirmPolicy.defaultSelectedIDs(
            for: plan!,
            existingSavedCount: 2,
            isPro: false,
            freeLimit: 50
        )
        XCTAssertEqual(underCapDefault.count, 5)
        let underCapBudget = SaveCaptureBatchConfirmPolicy.budget(
            selectedIDs: underCapDefault,
            plan: plan!,
            existingSavedCount: 2,
            isPro: false,
            freeLimit: 50
        )
        XCTAssertEqual(underCapBudget.willConfirmDirectlyCount, 5)
        XCTAssertEqual(underCapBudget.willParkInReviewCount, 0)
        XCTAssertFalse(underCapBudget.exceedsFreeCap)

        // Free user with 47 saved places (3 slots left) -> default selects 3; selecting all 5 discloses 3 direct + 2 parked.
        let nearCapDefault = SaveCaptureBatchConfirmPolicy.defaultSelectedIDs(
            for: plan!,
            existingSavedCount: 47,
            isPro: false,
            freeLimit: 50
        )
        XCTAssertEqual(nearCapDefault.count, 3)
        let allFiveSelected = Set([c1.id, c2.id, c3.id, c4.id, c5.id])
        let overCapBudget = SaveCaptureBatchConfirmPolicy.budget(
            selectedIDs: allFiveSelected,
            plan: plan!,
            existingSavedCount: 47,
            isPro: false,
            freeLimit: 50
        )
        XCTAssertEqual(overCapBudget.willConfirmDirectlyCount, 3)
        XCTAssertEqual(overCapBudget.willParkInReviewCount, 2)
        XCTAssertTrue(overCapBudget.exceedsFreeCap)

        // Merging onto existing places does NOT consume free slots!
        let existingMatchingC1 = savedPlace(name: "Shop 1", address: "1 Road, Taipei", lat: 25.03, lon: 121.54, category: .food, status: .wantToGo)
        let planWithMerge = SaveCaptureBatchConfirmPolicy.batchPlan(
            importedIDs: [c1.id, c2.id, c3.id, c4.id, c5.id],
            candidates: [c1, c2, c3, c4, c5],
            existingPlaces: [existingMatchingC1]
        )!
        XCTAssertTrue(planWithMerge.alreadySavedIDs.contains(c1.id))
        let mergeCapDefault = SaveCaptureBatchConfirmPolicy.defaultSelectedIDs(
            for: planWithMerge,
            existingSavedCount: 48,
            isPro: false,
            freeLimit: 50
        )
        // 1 merge (0 slots) + 2 remaining new slots = 3 selected!
        XCTAssertEqual(mergeCapDefault.count, 3)
        XCTAssertTrue(mergeCapDefault.contains(c1.id))
        let mergeBudget = SaveCaptureBatchConfirmPolicy.budget(
            selectedIDs: mergeCapDefault,
            plan: planWithMerge,
            existingSavedCount: 48,
            isPro: false,
            freeLimit: 50
        )
        XCTAssertEqual(mergeBudget.newSlotsNeeded, 2)
        XCTAssertEqual(mergeBudget.willConfirmDirectlyCount, 3)
        XCTAssertEqual(mergeBudget.willParkInReviewCount, 0)

        // Pro user past 50 places -> all 5 pre-selected, 0 parked.
        let proDefault = SaveCaptureBatchConfirmPolicy.defaultSelectedIDs(
            for: plan!,
            existingSavedCount: 60,
            isPro: true,
            freeLimit: 50
        )
        XCTAssertEqual(proDefault.count, 5)
        let proBudget = SaveCaptureBatchConfirmPolicy.budget(
            selectedIDs: proDefault,
            plan: plan!,
            existingSavedCount: 60,
            isPro: true,
            freeLimit: 50
        )
        XCTAssertEqual(proBudget.willConfirmDirectlyCount, 5)
        XCTAssertEqual(proBudget.willParkInReviewCount, 0)
        XCTAssertFalse(proBudget.exceedsFreeCap)
    }

    private func savedPlace(name: String, address: String, lat: Double, lon: Double,
                            category: PlaceCategory, status: PlaceStatus) -> Place {
        Place(id: UUID(), name: name, address: address, latitude: lat, longitude: lon,
              googlePlaceId: nil, category: category, status: status, rating: nil,
              note: nil, sourceUrl: nil, sourcePlatform: .other,
              coordinateSystem: .wgs84, locationProvider: .appleMaps,
              sourceImageUrl: nil, extractedDishes: nil, priceRange: nil,
              recommender: nil, googleRating: nil, googlePriceLevel: nil,
              openingHours: nil, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testSavedGalleryRemovalStateInvariantsAnd200StepFuzz() {
        let a = UUID()
        let b = UUID()
        let visited = UUID()
        var state = LiveSavedGalleryRemovalState()

        // 1. Visited place can never arm or begin removal.
        XCTAssertEqual(state.tapBadge(for: visited, isVisited: true), .ignore)
        XCTAssertFalse(state.showsTrash(for: visited, isVisited: true))

        // 2. First tap arms A; tapping B switches arm to B; tapping A again switches back.
        XCTAssertEqual(state.tapBadge(for: a, isVisited: false), .armed(a))
        XCTAssertTrue(state.showsTrash(for: a, isVisited: false))
        XCTAssertEqual(state.tapBadge(for: b, isVisited: false), .armed(b))
        XCTAssertFalse(state.showsTrash(for: a, isVisited: false))
        XCTAssertTrue(state.showsTrash(for: b, isVisited: false))

        // 3. Second tap on armed B begins removal (keeps trash icon during exit fade) and locks out all concurrent taps.
        XCTAssertEqual(state.tapBadge(for: b, isVisited: false), .beginRemoval(b))
        XCTAssertEqual(state.removingID, b)
        XCTAssertTrue(state.showsTrash(for: b, isVisited: false))
        XCTAssertEqual(state.tapBadge(for: a, isVisited: false), .ignore)
        XCTAssertEqual(state.tapBadge(for: b, isVisited: false), .ignore)

        // 4. Cancellation clears removingID without surfacing a false-positive error alert.
        state.beginDeletionRequest()
        XCTAssertNil(state.pendingID)
        state.finishDeletion(failed: false, isCancelled: true)
        XCTAssertNil(state.removingID)
        XCTAssertFalse(state.removalFailed)

        // 5. Real deletion failure clears removingID and surfaces error alert cleanly.
        XCTAssertEqual(state.tapBadge(for: a, isVisited: false), .armed(a))
        XCTAssertEqual(state.tapBadge(for: a, isVisited: false), .beginRemoval(a))
        state.beginDeletionRequest()
        state.finishDeletion(failed: true, isCancelled: false)
        XCTAssertNil(state.removingID)
        XCTAssertTrue(state.removalFailed)

        // 6. 200-step seeded state-machine fuzz: invariants hold across all interleavings.
        var rngState: UInt64 = 0x715B_0042
        func nextInt(_ upperBound: Int) -> Int {
            rngState &+= 0x9E37_79B9_7F4A_7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(upperBound))
        }
        let pool = [a, b, visited, UUID()]
        state = LiveSavedGalleryRemovalState()
        for _ in 0..<200 {
            let target = pool[nextInt(pool.count)]
            let isVisited = target == visited
            switch nextInt(6) {
            case 0, 1:
                let prevRemoving = state.removingID
                let prevPending = state.pendingID
                let outcome = state.tapBadge(for: target, isVisited: isVisited)
                if isVisited || prevRemoving != nil {
                    XCTAssertEqual(outcome, .ignore)
                } else if prevPending == target {
                    XCTAssertEqual(outcome, .beginRemoval(target))
                    XCTAssertEqual(state.removingID, target)
                } else {
                    XCTAssertEqual(outcome, .armed(target))
                    XCTAssertEqual(state.pendingID, target)
                }
            case 2:
                state.beginDeletionRequest()
                XCTAssertNil(state.pendingID)
            case 3:
                let cancelled = nextInt(2) == 0
                let failed = !cancelled && nextInt(2) == 0
                let beforeFailed = state.removalFailed
                state.finishDeletion(failed: failed, isCancelled: cancelled)
                XCTAssertNil(state.removingID)
                XCTAssertEqual(state.removalFailed, beforeFailed || (failed && !cancelled))
            case 4:
                state.disarmIfMatching(target)
                XCTAssertNotEqual(state.pendingID, target)
            default:
                state.disarm()
                XCTAssertNil(state.pendingID)
                state.removalFailed = false
            }
            // Invariant: visited card NEVER shows trash; at most one card shows trash at any time.
            XCTAssertFalse(state.showsTrash(for: visited, isVisited: true))
            let armedCount = pool.filter { state.showsTrash(for: $0, isVisited: $0 == visited) }.count
            XCTAssertLessThanOrEqual(armedCount, 1)
            if let removing = state.removingID, let pending = state.pendingID {
                XCTAssertEqual(pending, removing)
            }
        }
    }

    // MARK: - Single-View Elo Wallet Cascade Math, Motion Physics & Bookmark-to-Delete Tests

    func testEloWalletCascadeMathMotionPhysicsAndTopPocketCompression() {
        let container = CGSize(width: 393, height: 680)
        let cardSize = LiveSavedCardLayoutMath.cardSize(containerWidth: container.width)
        XCTAssertEqual(cardSize.width, 361, accuracy: 0.5)
        XCTAssertEqual(cardSize.height, max(196, (361 * 0.615).rounded()), accuracy: 0.5)

        // Wide container clamps postcard width to 540pt.
        let wideCard = LiveSavedCardLayoutMath.cardSize(containerWidth: 900)
        XCTAssertEqual(wideCard.width, 540, accuracy: 0.5)

        // Adversarial NaN/Inf/negative inputs must never produce non-finite transforms.
        let bad = LiveSavedCardLayoutMath.transform(
            index: -3,
            count: 10,
            focusedIndex: 99,
            viewportHeight: .infinity,
            cardSize: CGSize(width: -.infinity, height: .nan),
            lip: .nan,
            scrollOffsetY: -.infinity
        )
        XCTAssertTrue(bad.isFinite)
        XCTAssertTrue((0...1).contains(bad.opacity))

        // 1) Strictly monotonic cascade Y + full focused card height reveal + constant lightweight shadow.
        var prevY: CGFloat = -.infinity
        for i in 0..<8 {
            let t = LiveSavedCardLayoutMath.transform(
                index: i, count: 8, focusedIndex: 2, viewportHeight: container.height, cardSize: cardSize
            )
            XCTAssertTrue(t.isFinite)
            XCTAssertGreaterThan(t.y, prevY)
            XCTAssertEqual(t.shadowRadius, LiveSavedCardLayoutMath.cardShadowRadius, accuracy: 0.01)
            XCTAssertEqual(t.shadowY, LiveSavedCardLayoutMath.cardShadowY, accuracy: 0.01)
            XCTAssertEqual(t.shadowOpacity, LiveSavedCardLayoutMath.cardShadowOpacity, accuracy: 0.001)
            prevY = t.y
        }
        XCTAssertEqual(LiveSavedCardLayoutMath.cardShadowRadius, 5, accuracy: 0.01)
        XCTAssertEqual(LiveSavedCardLayoutMath.cardShadowY, -1, accuracy: 0.01)

        // 2) LazyVStack negative bottom padding overlaps stacked cards and unfolds focused card cleanly.
        let stackedPad = LiveSavedCardLayoutMath.cascadeBottomPadding(
            index: 0, focusedIndex: 2, count: 8, cardHeight: cardSize.height, lip: 78
        )
        let focusedPad = LiveSavedCardLayoutMath.cascadeBottomPadding(
            index: 2, focusedIndex: 2, count: 8, cardHeight: cardSize.height, lip: 78
        )
        let trailingPad = LiveSavedCardLayoutMath.cascadeBottomPadding(
            index: 7, focusedIndex: 2, count: 8, cardHeight: cardSize.height, lip: 78
        )
        XCTAssertEqual(stackedPad, -(cardSize.height - 78), accuracy: 0.5)
        XCTAssertEqual(focusedPad, LiveSavedCardLayoutMath.listSpacing, accuracy: 0.5)
        XCTAssertEqual(trailingPad, 0, accuracy: 0.01)
        XCTAssertEqual(
            LiveSavedCardLayoutMath.cascadeBottomPadding(index: 0, focusedIndex: 0, count: 1, cardHeight: cardSize.height, lip: 78),
            0, accuracy: 0.01
        )

        let focusedY = LiveSavedCardLayoutMath.cascadeCardY(index: 2, focusedIndex: 2, count: 8, cardHeight: cardSize.height, lip: 78)
        let nextY = LiveSavedCardLayoutMath.cascadeCardY(index: 3, focusedIndex: 2, count: 8, cardHeight: cardSize.height, lip: 78)
        XCTAssertGreaterThanOrEqual(nextY - focusedY, cardSize.height, "Focused card in cascade must reveal its full height")

        // 3) Gentle GPU-only top-edge pocket tuck (0.97...1.0 over 60pt past topPadding).
        let atRest = LiveSavedCardLayoutMath.transform(
            index: 0, count: 8, focusedIndex: 0, viewportHeight: container.height, cardSize: cardSize, scrollOffsetY: 0
        )
        XCTAssertEqual(atRest.scale, 1.0, accuracy: 0.0001)
        let untouched = LiveSavedCardLayoutMath.topPocketFactor(minYInViewport: LiveSavedCardLayoutMath.topPadding)
        let midPocket = LiveSavedCardLayoutMath.topPocketFactor(minYInViewport: LiveSavedCardLayoutMath.topPadding - 30)
        let deepPocket = LiveSavedCardLayoutMath.topPocketFactor(minYInViewport: LiveSavedCardLayoutMath.topPadding - 60)
        XCTAssertEqual(untouched, 1.0, accuracy: 0.0001)
        XCTAssertLessThan(midPocket, untouched)
        XCTAssertGreaterThan(midPocket, LiveSavedCardLayoutMath.topPocketMinScale)
        XCTAssertEqual(deepPocket, 0.97, accuracy: 0.0001)

        // 4) Zero per-frame velocity state writes or 3D perspective passes in LiveSavedPlaceCards.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let librarySource = (try? String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )) ?? ""
        XCTAssertFalse(librarySource.contains("EloScrollTracker"))
        XCTAssertFalse(librarySource.contains("rotation3DEffect"))
        XCTAssertFalse(librarySource.contains("airTiltDegrees"))
    }

    func testEloCardWindowingBoundsAndDeckBookmarkRemovalInvariants() {
        // Windowing bounds for 0, 1, 5, and 200 cards keep rendering capped for 120Hz performance.
        XCTAssertEqual(LiveSavedCardLayoutMath.visibleWindow(count: 0, activeIndex: 0), 0..<0)
        XCTAssertEqual(LiveSavedCardLayoutMath.visibleWindow(count: 1, activeIndex: 0), 0..<1)
        XCTAssertEqual(LiveSavedCardLayoutMath.visibleWindow(count: 5, activeIndex: 2), 0..<5)
        let start200 = LiveSavedCardLayoutMath.visibleWindow(count: 200, activeIndex: 0)
        XCTAssertEqual(start200, 0..<15)
        let mid200 = LiveSavedCardLayoutMath.visibleWindow(count: 200, activeIndex: 100)
        XCTAssertEqual(mid200, 90..<115)
        XCTAssertEqual(mid200.count, 25)
        let end200 = LiveSavedCardLayoutMath.visibleWindow(count: 200, activeIndex: 199)
        XCTAssertEqual(end200, 189..<200)
        XCTAssertEqual(LiveSavedCardLayoutMath.visibleWindow(count: 200, activeIndex: -50), 0..<15)
        XCTAssertEqual(LiveSavedCardLayoutMath.visibleWindow(count: 200, activeIndex: 999), 189..<200)

        // Bookmark-to-delete 2-step state machine: visited ignored, arming another disarms previous, second tap begins removal.
        let cardA = UUID()
        let cardB = UUID()
        var removal = LiveSavedGalleryRemovalState()
        XCTAssertEqual(removal.tapBadge(for: cardA, isVisited: true), .ignore)
        XCTAssertFalse(removal.showsTrash(for: cardA, isVisited: true))

        XCTAssertEqual(removal.tapBadge(for: cardA, isVisited: false), .armed(cardA))
        XCTAssertTrue(removal.showsTrash(for: cardA, isVisited: false))
        XCTAssertFalse(removal.showsTrash(for: cardB, isVisited: false))

        // Arming cardB automatically disarms cardA.
        XCTAssertEqual(removal.tapBadge(for: cardB, isVisited: false), .armed(cardB))
        XCTAssertFalse(removal.showsTrash(for: cardA, isVisited: false))
        XCTAssertTrue(removal.showsTrash(for: cardB, isVisited: false))

        // Auto-reset disarmIfMatching clears only matching card.
        removal.disarmIfMatching(cardA)
        XCTAssertTrue(removal.showsTrash(for: cardB, isVisited: false))
        removal.disarmIfMatching(cardB)
        XCTAssertFalse(removal.showsTrash(for: cardB, isVisited: false))

        // Second tap on armed card begins deletion and cleans up cleanly on completion.
        XCTAssertEqual(removal.tapBadge(for: cardB, isVisited: false), .armed(cardB))
        XCTAssertEqual(removal.tapBadge(for: cardB, isVisited: false), .beginRemoval(cardB))
        XCTAssertEqual(removal.removingID, cardB)
        removal.beginDeletionRequest()
        XCTAssertNil(removal.pendingID)
        removal.finishDeletion(failed: false, isCancelled: false)
        XCTAssertNil(removal.removingID)
        XCTAssertFalse(removal.removalFailed)

        // Parameterized property sweep across deck sizes and velocities.
        let viewport = CGSize(width: 393, height: 680)
        let size = LiveSavedCardLayoutMath.cardSize(containerWidth: viewport.width)
        for count in [0, 1, 2, 5, 25, 200] {
            for focus in [0, count / 2, max(0, count - 1)] {
                let window = LiveSavedCardLayoutMath.visibleWindow(count: count, activeIndex: focus)
                XCTAssertTrue(window.lowerBound >= 0 && window.upperBound <= count)
                XCTAssertLessThanOrEqual(window.count, 25)
                let totalH = LiveSavedCardLayoutMath.contentHeight(
                    count: count, cardHeight: size.height, lip: 78,
                    focusedIndex: focus, viewportHeight: viewport.height
                )
                XCTAssertTrue(totalH.isFinite && totalH >= viewport.height)
                let targetY = LiveSavedCardLayoutMath.targetScrollOffset(
                    targetIndex: focus, focusedIndex: focus, count: count,
                    cardHeight: size.height, lip: 78, viewportHeight: viewport.height
                )
                XCTAssertTrue(targetY.isFinite && targetY >= 0 && targetY <= max(0, totalH - viewport.height) + 0.01)
                for idx in window {
                    let pad = LiveSavedCardLayoutMath.cascadeBottomPadding(
                        index: idx, focusedIndex: focus, count: count,
                        cardHeight: size.height, lip: 78
                    )
                    XCTAssertTrue(pad.isFinite)
                    let t = LiveSavedCardLayoutMath.transform(
                        index: idx, count: count, focusedIndex: focus,
                        viewportHeight: viewport.height, cardSize: size,
                        scrollOffsetY: targetY
                    )
                    XCTAssertTrue(t.isFinite)
                    XCTAssertTrue((0...1).contains(t.opacity))
                }
            }
        }
    }

    func testEloVerifierRegressionContracts() {
        let viewport = CGSize(width: 393, height: 680)
        let cardSize = LiveSavedCardLayoutMath.cardSize(containerWidth: viewport.width)

        // 1. [P0] Single-card count clamps cleanly to viewportHeight (no blank-screen scroll softlock).
        let h = LiveSavedCardLayoutMath.contentHeight(
            count: 1,
            cardHeight: cardSize.height,
            lip: 78,
            focusedIndex: 0,
            viewportHeight: viewport.height
        )
        XCTAssertEqual(h, viewport.height, accuracy: 0.01)

        // 2. [P0] wouldOpenOnTap matches tap(_:) without pre-mutating focused outside withAnimation.
        let ids = (0..<50).map { _ in UUID() }
        var deck = LiveSavedCardDeckState()
        deck.reconcile(ids)
        XCTAssertEqual(deck.focused, ids[0])
        XCTAssertTrue(deck.wouldOpenOnTap(ids[0]))
        XCTAssertFalse(deck.wouldOpenOnTap(ids[1]))
        XCTAssertEqual(deck.focused, ids[0], "wouldOpenOnTap must not mutate focused")
        XCTAssertFalse(deck.tap(ids[1]))
        XCTAssertTrue(deck.wouldOpenOnTap(ids[1]))

        // 3. [P1] Right-edge scrubber reaches exact rendered bottom when focusedIndex != targetIndex.
        let cascadeTotal = LiveSavedCardLayoutMath.contentHeight(
            count: 50, cardHeight: cardSize.height, lip: 78,
            focusedIndex: 0, viewportHeight: viewport.height
        )
        let expectedMaxScroll = cascadeTotal - viewport.height
        let scrubbedBottomY = LiveSavedCardLayoutMath.targetScrollOffset(
            targetIndex: 49, focusedIndex: 0, count: 50,
            cardHeight: cardSize.height, lip: 78, viewportHeight: viewport.height
        )
        XCTAssertEqual(scrubbedBottomY, expectedMaxScroll, accuracy: 0.5)

        // 4. [P2] Deleting focused card at index 25 of 50 preserves local focus (new index 25, or 48 if last).
        var afterMidDelete = ids
        afterMidDelete.remove(at: 25)
        deck.focused = ids[25]
        deck.reconcile(afterMidDelete, preferredIndex: 25)
        XCTAssertEqual(deck.focused, ids[26])

        var afterEndDelete = ids
        afterEndDelete.removeLast()
        deck.focused = ids[49]
        deck.reconcile(afterEndDelete, preferredIndex: 49)
        XCTAssertEqual(deck.focused, ids[48])

        deck.reconcile([], preferredIndex: 0)
        XCTAssertNil(deck.focused)
    }

    private func candidate(id: UUID = UUID(), name: String = "Fixture clue", address: String = "1 Fixture Street",
                           status: String = "review", age: TimeInterval = 0) -> PlaceReviewCandidate {
        PlaceReviewCandidate(id: id, captureId: nil, name: name, address: address, city: nil,
            latitude: 25.03, longitude: 121.54, evidence: [], confidence: 0.7, missingInfo: [],
            status: status, createdAt: Date(timeIntervalSince1970: 1_800_000_000 - age))
    }
}

@MainActor
final class ZeroCostPhotoAndEnrichmentCooldownTests: XCTestCase {
    private final class CountingGooglePlacesStub: GooglePlacesServiceProtocol {
        var searchCalls = 0
        var detailCalls = 0
        var searchIncludePhotosHistory: [Bool] = []
        var detailIncludePhotosHistory: [Bool] = []
        var photoURLCalls = 0
        var artificialDelayNanoseconds: UInt64 = 0
        var searchHandler: ((String, CLLocationCoordinate2D?, Bool) throws -> [GooglePlaceMatch])?
        var detailsHandler: ((String, Bool) throws -> GooglePlaceDetails?)?

        func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
            try await searchPlace(query: query, near: near, includePhotos: true)
        }

        func searchPlace(query: String, near: CLLocationCoordinate2D?, includePhotos: Bool) async throws -> [GooglePlaceMatch] {
            searchCalls += 1
            searchIncludePhotosHistory.append(includePhotos)
            if artificialDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: artificialDelayNanoseconds)
            }
            return try searchHandler?(query, near, includePhotos) ?? []
        }

        func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
            try await getPlaceDetails(placeId: placeId, includePhotos: true)
        }

        func getPlaceDetails(placeId: String, includePhotos: Bool) async throws -> GooglePlaceDetails {
            detailCalls += 1
            detailIncludePhotosHistory.append(includePhotos)
            if artificialDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: artificialDelayNanoseconds)
            }
            guard let details = try detailsHandler?(placeId, includePhotos) else {
                throw GooglePlacesError.noResults
            }
            return details
        }

        func photoURL(reference: String, maxWidth: Int) -> URL? {
            photoURLCalls += 1
            return URL(string: "https://places.googleapis.com/v1/places/ChIJstub/photos/\(reference)/media?maxWidthPx=\(maxWidth)")
        }
    }

    private func makePlace(
        id: UUID = UUID(),
        name: String,
        address: String = "Taipei, Taiwan",
        lat: Double = 25.0339,
        lon: Double = 121.5645
    ) -> Place {
        Place(
            id: id,
            name: name,
            address: address,
            latitude: lat,
            longitude: lon,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            coordinateSystem: .wgs84,
            locationProvider: .appleMaps,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_766_000_000)
        )
    }

    func testEnrichedAtPersistsInMemoryMetaAndLocalVaultAndDecodesLegacy() throws {
        let now = Date(timeIntervalSince1970: 1_766_123_456.789)
        var place = makePlace(name: "饒河街胡椒餅")
        place.enrichedAt = now

        // 1. PlaceMemoryMeta JSONB round-trip
        let meta = try XCTUnwrap(place.memoryMetaForPersistence())
        XCTAssertFalse(meta.isEmpty)
        let data = try JSONEncoder().encode(meta)
        let decodedMeta = try JSONDecoder().decode(PlaceMemoryMeta.self, from: data)
        XCTAssertEqual(decodedMeta.enrichedAt, meta.enrichedAt)
        XCTAssertEqual(
            try XCTUnwrap(decodedMeta.parsedEnrichedAt).timeIntervalSince1970,
            now.timeIntervalSince1970,
            accuracy: 0.002
        )

        // 2. Legacy memory_meta JSON without `enrichedAt` decodes cleanly
        let legacyJSON = #"{"v":1,"highlights":["Crispy crust"]}"#.data(using: .utf8)!
        let legacyMeta = try JSONDecoder().decode(PlaceMemoryMeta.self, from: legacyJSON)
        XCTAssertNil(legacyMeta.enrichedAt)
        XCTAssertNil(legacyMeta.parsedEnrichedAt)
        XCTAssertEqual(legacyMeta.highlights, ["Crispy crust"])

        // 3. mergingSources keeps the newest enrichedAt & rekeyed preserves it
        let older = now.addingTimeInterval(-5 * 86_400)
        var other = makePlace(name: "饒河街胡椒餅")
        other.enrichedAt = older
        XCTAssertEqual(place.mergingSources(from: other).enrichedAt, now)
        XCTAssertEqual(other.mergingSources(from: place).enrichedAt, now)
        let rekeyed = place.rekeyed(to: UUID())
        XCTAssertEqual(rekeyed.enrichedAt, now)

        // 4. SaveLocalVaultService round-trip
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("enrichedAt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = SaveLocalVaultService(overrideVaultURL: dir.appendingPathComponent("vault.json"))
        _ = try vault.saveConfirmedPlace(place, ownerSubject: "user-1")
        let reloaded = try XCTUnwrap(vault.confirmedPlaces().first(where: { $0.id == place.id }))
        XCTAssertEqual(
            try XCTUnwrap(reloaded.enrichedAt).timeIntervalSince1970,
            now.timeIntervalSince1970,
            accuracy: 1.0
        )
    }

    func testOverlordGriefSeed1NightMarketStallOpened50TimesCallsGoogleOnce() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.detailsHandler = { placeId, _ in
            // Real night-market stall: 0 photos, nil rating, nil price, nil hours.
            GooglePlaceDetails(
                placeId: placeId,
                name: "林家滷味攤",
                formattedAddress: "Ningxia Night Market, Taipei",
                latitude: 25.0558,
                longitude: 121.5153,
                rating: nil,
                priceLevel: nil,
                openingHours: nil,
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: nil,
                types: ["food"]
            )
        }

        var stall = makePlace(name: "林家滷味攤", address: "Ningxia Night Market", lat: 25.0558, lon: 121.5153)
        stall.googlePlaceId = "ChIJ_nightmarket_stall"

        // First open enriches once and stamps persisted enrichedAt
        let firstResult = await PlaceBusinessEnricher.enrich(
            stall,
            service: stub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let first = try XCTUnwrap(firstResult)
        XCTAssertEqual(first.enrichedAt, now)
        XCTAssertEqual(stub.detailCalls, 1)
        XCTAssertEqual(stub.searchCalls, 0)
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(first, now: now))

        // Taps 2..50 with persisted `first` (even with a cold session cache, simulating app restarts)
        let coldCache = PlaceEnrichmentSessionCache()
        for tap in 2...50 {
            let repeated = await PlaceBusinessEnricher.enrich(
                first,
                service: stub,
                mapsPlatformAllowed: true,
                now: now.addingTimeInterval(TimeInterval(tap * 60)),
                sessionCache: coldCache
            )
            XCTAssertNil(repeated)
        }
        XCTAssertEqual(stub.detailCalls, 1, "Persisted enrichedAt must prevent calls on taps 2..50 across restarts")

        // Even if the caller keeps passing the un-updated `stall` (enrichedAt == nil) in the same session:
        for _ in 2...50 {
            _ = await PlaceBusinessEnricher.enrich(
                stall,
                service: stub,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
        }
        XCTAssertEqual(stub.detailCalls, 1, "In-session cache must block repeat calls even on stale in-memory copies")

        // Stall with NO Google match at all opened 50 times in-session -> at most 1 search call
        let unindexedStub = CountingGooglePlacesStub()
        let unindexedStall = makePlace(name: "無名阿嬤蔥油餅", address: "Alley 4", lat: 25.056, lon: 121.516)
        for _ in 1...50 {
            let res = await PlaceBusinessEnricher.enrich(
                unindexedStall,
                service: unindexedStub,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
            XCTAssertNil(res)
        }
        XCTAssertEqual(unindexedStub.searchCalls, 1)
        XCTAssertEqual(unindexedStub.detailCalls, 0)
    }

    func testOverlordGriefSeed2SavedPlaceWithZeroCostPhotoAndPersistedHoursMakesZeroCalls() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.detailsHandler = { placeId, _ in
            GooglePlaceDetails(
                placeId: placeId,
                name: "小巷咖啡",
                formattedAddress: "Da'an, Taipei",
                latitude: 25.033,
                longitude: 121.545,
                rating: 4.6,
                priceLevel: 2,
                openingHours: ["Monday: 10:00 AM – 6:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: ["paid-photo-ref-1", "paid-photo-ref-2"],
                types: ["cafe"]
            )
        }

        // Case A: 1 social/user photo + persisted hours (even with nil priceRange, nil googleRating, nil enrichedAt) -> 0 calls!
        var completeFree = makePlace(name: "小巷咖啡")
        completeFree.googlePlaceId = "ChIJ_alley_cafe"
        completeFree.sourceImageUrl = "https://cdn.instagram.example/alley-cafe-latte.jpg"
        completeFree.openingHours = "Mon–Sun 10:00–18:00"
        XCTAssertTrue(PlaceBusinessEnricher.hasZeroCostPhoto(completeFree))
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(completeFree, now: now))

        for _ in 1...50 {
            let res = await PlaceBusinessEnricher.enrich(
                completeFree,
                service: stub,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
            XCTAssertNil(res)
        }
        XCTAssertEqual(stub.searchCalls, 0)
        XCTAssertEqual(stub.detailCalls, 0)
        XCTAssertEqual(stub.photoURLCalls, 0)

        // Case B: 1 social/user photo + missing hours -> calls Google ONCE with includePhotos == false, 0 paid Google photos appended!
        var needsHoursOnly = makePlace(name: "小巷咖啡")
        needsHoursOnly.googlePlaceId = "ChIJ_alley_cafe"
        needsHoursOnly.sourceImageUrl = "https://cdn.instagram.example/alley-cafe-latte.jpg"
        let enrichedResult = await PlaceBusinessEnricher.enrich(
            needsHoursOnly,
            service: stub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let enriched = try XCTUnwrap(enrichedResult)
        XCTAssertEqual(stub.detailCalls, 1)
        XCTAssertEqual(stub.detailIncludePhotosHistory, [false], "Must omit photos field mask when >= 1 zero-cost photo exists")
        XCTAssertEqual(stub.photoURLCalls, 0, "Must never build paid Google photo URLs when >= 1 zero-cost photo exists")
        XCTAssertEqual(enriched.businessPhotoURLStrings, ["https://cdn.instagram.example/alley-cafe-latte.jpg"])
        XCTAssertEqual(enriched.openingHours, "Monday: 10:00 AM – 6:00 PM")
        XCTAssertEqual(enriched.enrichedAt, now)
    }

    func testOverlordGriefSeed3TwentyConcurrentOpensCoalesceIntoSingleCall() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()

        // 1. 20 concurrent saved-place `.task` detail opens -> 1 coalesced Google Places call
        let savedStub = CountingGooglePlacesStub()
        savedStub.artificialDelayNanoseconds = 40_000_000
        savedStub.detailsHandler = { placeId, _ in
            GooglePlaceDetails(
                placeId: placeId,
                name: "阿城鵝肉",
                formattedAddress: "Jilin Rd, Taipei",
                latitude: 25.057,
                longitude: 121.530,
                rating: 4.5,
                priceLevel: 2,
                openingHours: ["Daily: 11:30 AM – 9:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: ["goose-photo-1"],
                types: ["restaurant"]
            )
        }
        var saved = makePlace(name: "阿城鵝肉", address: "Jilin Rd, Taipei", lat: 25.057, lon: 121.530)
        saved.googlePlaceId = "ChIJ_acheng_goose"

        let savedTasks: [Task<Place?, Never>] = (0..<20).map { _ in
            Task { @MainActor in
                await PlaceBusinessEnricher.enrich(
                    saved,
                    service: savedStub,
                    mapsPlatformAllowed: true,
                    now: now,
                    sessionCache: cache
                )
            }
        }
        var savedResults: [Place?] = []
        for task in savedTasks {
            savedResults.append(await task.value)
        }
        XCTAssertEqual(savedStub.detailCalls, 1, "20 concurrent detail opens must coalesce into 1 Google Places call")
        XCTAssertEqual(savedResults.compactMap { $0 }.count, 20)
        XCTAssertTrue(savedResults.compactMap { $0 }.allSatisfy { $0.enrichedAt == now && $0.googleRating == 4.5 })

        // 2. 20 concurrent unsaved Apple Maps POI candidate taps (`海九澎湖海鮮餐廳`) -> 1 coalesced call, each preserving its own candidate.id!
        let poiStub = CountingGooglePlacesStub()
        poiStub.artificialDelayNanoseconds = 40_000_000
        poiStub.searchHandler = { _, _, _ in
            [
                GooglePlaceMatch(
                    id: "ChIJ_haijiu",
                    name: "海九澎湖海鮮餐廳",
                    address: "No. 170, Sec. 2, Chang'an E. Rd., Zhongshan Dist., Taipei",
                    latitude: 25.0485,
                    longitude: 121.5419,
                    rating: 4.4,
                    reviewCount: 1280,
                    priceLevel: 3,
                    photoReference: "haijiu-photo-1",
                    types: ["restaurant"]
                )
            ]
        }
        poiStub.detailsHandler = { placeId, _ in
            GooglePlaceDetails(
                placeId: placeId,
                name: "海九澎湖海鮮餐廳",
                formattedAddress: "No. 170, Sec. 2, Chang'an E. Rd., Zhongshan Dist., Taipei",
                latitude: 25.0485,
                longitude: 121.5419,
                rating: 4.4,
                priceLevel: 3,
                openingHours: ["Monday: 11:30 AM – 2:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: ["haijiu-photo-1"],
                types: ["restaurant"]
            )
        }

        let candidateInputs: [SaveMapCandidate] = (0..<20).map { idx in
            SaveMapCandidate(
                id: "poi-tap-\(idx)",
                title: "海九澎湖海鮮餐廳",
                subtitle: "Selected on map",
                latitude: 25.0485,
                longitude: 121.5419,
                category: .food,
                sourcePlatform: .other
            )
        }
        let poiTasks: [Task<SaveMapCandidate?, Never>] = candidateInputs.map { cand in
            Task { @MainActor in
                await PlaceBusinessEnricher.enrichedCandidate(
                    cand,
                    service: poiStub,
                    mapsPlatformAllowed: true,
                    now: now,
                    sessionCache: cache
                )
            }
        }
        var poiResults: [SaveMapCandidate?] = []
        for task in poiTasks {
            poiResults.append(await task.value)
        }
        XCTAssertEqual(poiStub.searchCalls, 1, "20 concurrent POI candidate taps must coalesce into 1 search call")
        XCTAssertEqual(poiStub.detailCalls, 1, "20 concurrent POI candidate taps must coalesce into 1 details call")
        let nonNilPOIs = poiResults.compactMap { $0 }
        XCTAssertEqual(nonNilPOIs.count, 20)
        XCTAssertEqual(Set(nonNilPOIs.map(\.id)), Set(candidateInputs.map(\.id)), "Each caller must retain its own candidate.id")

        // 20 additional sequential taps on `海九澎湖海鮮餐廳` -> 0 additional Google calls!
        for idx in 20..<40 {
            let tap = SaveMapCandidate(
                id: "poi-tap-\(idx)",
                title: "海九澎湖海鮮餐廳",
                subtitle: "Selected on map",
                latitude: 25.0485,
                longitude: 121.5419,
                category: .food,
                sourcePlatform: .other
            )
            let cachedResult = await PlaceBusinessEnricher.enrichedCandidate(
                tap,
                service: poiStub,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
            let cached = try XCTUnwrap(cachedResult)
            XCTAssertEqual(cached.id, "poi-tap-\(idx)")
            XCTAssertEqual(cached.rating, 4.4)
        }
        XCTAssertEqual(poiStub.searchCalls, 1)
        XCTAssertEqual(poiStub.detailCalls, 1)

        // Unsaved candidate WITH a zero-cost photo skips paid Google photos (`includePhotos == false`)
        let freeCandStub = CountingGooglePlacesStub()
        freeCandStub.searchHandler = poiStub.searchHandler
        freeCandStub.detailsHandler = poiStub.detailsHandler
        let freeCandidate = SaveMapCandidate(
            id: "poi-free",
            title: "海九澎湖海鮮餐廳",
            subtitle: "Selected on map",
            latitude: 25.0485,
            longitude: 121.5419,
            category: .food,
            sourcePlatform: .threads,
            photoURL: "https://cdn.threads.example/haijiu-crab.jpg"
        )
        let enrichedFreeCandResult = await PlaceBusinessEnricher.enrichedCandidate(
            freeCandidate,
            service: freeCandStub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let enrichedFreeCand = try XCTUnwrap(enrichedFreeCandResult)
        XCTAssertEqual(freeCandStub.searchIncludePhotosHistory, [false])
        XCTAssertEqual(freeCandStub.detailIncludePhotosHistory, [false])
        XCTAssertEqual(freeCandStub.photoURLCalls, 0)
        XCTAssertEqual(enrichedFreeCand.photoURL, "https://cdn.threads.example/haijiu-crab.jpg")
        XCTAssertNil(enrichedFreeCand.businessPhotoURLs)
    }

    func testOverlordGriefSeed4Expired31DayCooldownRefreshesOnceAndClockSkewIsSafe() async throws {
        let day0 = Date(timeIntervalSince1970: 1_766_000_000)
        let day31 = day0.addingTimeInterval(31 * 86_400)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.detailsHandler = { placeId, _ in
            GooglePlaceDetails(
                placeId: placeId,
                name: "老王牛肉麵",
                formattedAddress: "Taipei",
                latitude: 25.033,
                longitude: 121.545,
                rating: 4.3,
                priceLevel: nil,
                openingHours: nil,
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: nil,
                types: ["restaurant"]
            )
        }

        var shop = makePlace(name: "老王牛肉麵")
        shop.googlePlaceId = "ChIJ_laowang"
        shop.enrichedAt = day0

        // Still fresh at Day 29 -> 0 calls
        let day29 = day0.addingTimeInterval(29 * 86_400)
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(shop, now: day29))

        // Expired at Day 31 -> refreshes ONCE, re-stamps enrichedAt = day31, next 49 opens -> 0 calls
        XCTAssertTrue(PlaceBusinessEnricher.needsEnrichment(shop, now: day31))
        let refreshedResult = await PlaceBusinessEnricher.enrich(
            shop,
            service: stub,
            mapsPlatformAllowed: true,
            now: day31,
            sessionCache: cache
        )
        let refreshed = try XCTUnwrap(refreshedResult)
        XCTAssertEqual(refreshed.enrichedAt, day31)
        XCTAssertEqual(stub.detailCalls, 1)

        for tap in 2...50 {
            let next = await PlaceBusinessEnricher.enrich(
                refreshed,
                service: stub,
                mapsPlatformAllowed: true,
                now: day31.addingTimeInterval(TimeInterval(tap * 3600)),
                sessionCache: cache
            )
            XCTAssertNil(next)
        }
        XCTAssertEqual(stub.detailCalls, 1)

        // Minor forward clock skew (+5 min, +12 hours) stays within cooldown -> 0 calls
        var minorSkew = makePlace(name: "微偏移店家")
        minorSkew.googlePlaceId = "ChIJ_minor_skew"
        minorSkew.enrichedAt = day31.addingTimeInterval(300)
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(minorSkew, now: day31))
        minorSkew.enrichedAt = day31.addingTimeInterval(12 * 3600)
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(minorSkew, now: day31))

        // Corrupted far-future timestamp (+400 days) is NOT stuck forever -> refreshes once, heals enrichedAt to now
        var corruptedFuture = makePlace(name: "未來時間店家")
        corruptedFuture.googlePlaceId = "ChIJ_corrupted_future"
        corruptedFuture.enrichedAt = day31.addingTimeInterval(400 * 86_400)
        XCTAssertTrue(PlaceBusinessEnricher.needsEnrichment(corruptedFuture, now: day31))
        let healedResult = await PlaceBusinessEnricher.enrich(
            corruptedFuture,
            service: stub,
            mapsPlatformAllowed: true,
            now: day31,
            sessionCache: cache
        )
        let healed = try XCTUnwrap(healedResult)
        XCTAssertEqual(healed.enrichedAt, day31)
        XCTAssertEqual(stub.detailCalls, 2)
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(healed, now: day31))
    }

    func testOverlordGriefSeed5GalleryOrderingInvariantAcrossAllPermutations() throws {
        let apiBase = "https://api.savvy.example"
        let userPhoto = try XCTUnwrap(URL(string: "https://cdn.savvy.example/user-checkin-1.jpg"))
        let freeAmap = "https://store.is.autonavi.com/showpic/free-amap.jpg"
        let publicCover = try XCTUnwrap(URL(string: "https://cdn.instagram.example/public-venue-cover.jpg"))
        let socialCover = "https://cdn.threads.example/saved-social-cover.jpg"
        let googleURLs = [
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G1/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G2/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G3/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G4/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G5/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJperm/photos/G6/media?maxWidthPx=800",
        ]
        let proxyGoogle = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJperm/photos/P1&maxWidthPx=800"))

        // Deterministic PRNG over 64 shuffled permutations of all photo tiers (including 6+ legacy Google photos)
        var state: UInt64 = 0x5A77_2026_1215
        func nextInt(_ upperBound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(1, upperBound)))
        }

        for trial in 0..<64 {
            var place = makePlace(name: "Permutation Bistro \(trial)")
            place.sourceImageUrl = socialCover
            var rawBiz = googleURLs + [freeAmap]
            for i in stride(from: rawBiz.count - 1, through: 1, by: -1) {
                let j = nextInt(i + 1)
                rawBiz.swapAt(i, j)
            }
            place.businessPhotoUrls = rawBiz

            var extras: [(url: URL, requiresGoogleAttribution: Bool)] = [
                (url: proxyGoogle, requiresGoogleAttribution: true),
                (url: try XCTUnwrap(URL(string: googleURLs[0])), requiresGoogleAttribution: true),
            ]
            if trial % 2 == 0 { extras.reverse() }

            let items = LivePlaceDetailGallery.resolveItems(
                for: place,
                hydrated: .proxiedGoogle(proxyGoogle),
                extraPhotoURLs: extras,
                userPhotoURLs: [userPhoto],
                publicCoverURLs: [publicCover],
                includeSavedSourceCover: true,
                allowsGooglePhotos: true,
                hasDirectGoogleKey: false,
                apiBaseURL: apiBase
            )

            XCTAssertEqual(items.count, LivePlaceDetailGallery.maxGalleryPhotos)
            XCTAssertEqual(Set(items.map(\.id)).count, items.count, "Items must be deduplicated (trial \(trial))")

            // Tier 0 user photo MUST always be first
            XCTAssertEqual(items.first?.id, userPhoto.absoluteString, "User photo must always lead gallery (trial \(trial))")

            // All 4 zero-cost items (user, freeAmap, publicCover, socialCover) MUST survive and precede all paid Google items!
            let freePrefix = items.prefix(4)
            XCTAssertTrue(
                freePrefix.allSatisfy { !$0.requiresGoogleAttribution },
                "All zero-cost photos must strictly precede paid Google photos (trial \(trial))"
            )
            XCTAssertEqual(
                Set(freePrefix.map(\.id)),
                Set([userPhoto.absoluteString, freeAmap, publicCover.absoluteString, socialCover]),
                "6 legacy Google photos must never evict any zero-cost photo (trial \(trial))"
            )
            let paidTail = items.dropFirst(4)
            XCTAssertTrue(
                paidTail.allSatisfy(\.requiresGoogleAttribution),
                "Remaining tail slots should hold legacy Google photos with attribution intact (trial \(trial))"
            )

            // Monotonic partition invariant: once a paid Google photo appears, NO free photo may follow it.
            var seenPaid = false
            for item in items {
                if item.requiresGoogleAttribution {
                    seenPaid = true
                } else {
                    XCTAssertFalse(seenPaid, "Free photo appeared after paid Google photo (trial \(trial))")
                }
            }
        }
    }

    func test100xMeasuredBenchmark500DetailOpensAnd1000PolicyChecks() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()

        // 10 realistic venues opened 50 times each = 500 detail opens:
        // - 4 night-market stalls (0 photos, nil rating/price/hours)
        // - 3 social-saved cafes (1 IG cover + persisted hours, nil price/rating)
        // - 3 restaurants (1 IG cover + missing hours, nil price)
        let stub = CountingGooglePlacesStub()
        stub.detailsHandler = { placeId, includePhotos in
            let isStall = placeId.contains("stall")
            return GooglePlaceDetails(
                placeId: placeId,
                name: placeId,
                formattedAddress: "Taipei",
                latitude: 25.033,
                longitude: 121.545,
                rating: isStall ? nil : 4.5,
                priceLevel: nil,
                openingHours: isStall ? nil : ["Daily: 11:00 AM – 9:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: includePhotos && !isStall ? ["p1", "p2", "p3", "p4", "p5"] : nil,
                types: ["restaurant"]
            )
        }

        var venues: [Place] = []
        for i in 0..<4 {
            var p = makePlace(name: "夜市攤販 \(i)")
            p.googlePlaceId = "ChIJ_stall_\(i)"
            venues.append(p)
        }
        for i in 0..<3 {
            var p = makePlace(name: "IG 咖啡店 \(i)")
            p.googlePlaceId = "ChIJ_cafe_\(i)"
            p.sourceImageUrl = "https://cdn.instagram.example/cafe-\(i).jpg"
            p.openingHours = "Daily: 10:00 AM – 6:00 PM"
            venues.append(p)
        }
        for i in 0..<3 {
            var p = makePlace(name: "人氣餐廳 \(i)")
            p.googlePlaceId = "ChIJ_rest_\(i)"
            p.sourceImageUrl = "https://cdn.instagram.example/rest-\(i).jpg"
            venues.append(p)
        }

        // Legacy baseline (before): every venue has < 5 photos AND priceRange == nil ->
        // all 500 detail opens triggered getPlaceDetails (and stalls triggered extra fallback search!),
        // plus 300 opens fetched 5 Google photos each.
        let legacyDetailCalls = 500
        let legacyPhotoMediaFetches = 3 * 50 * 5 // 750 paid photo URLs
        let legacyEstimatedCostUSD = Double(legacyDetailCalls) * 0.017 + Double(legacyPhotoMediaFetches) * 0.007

        // After: run 500 actual detail opens through PlaceBusinessEnricher
        for _ in 0..<50 {
            for idx in venues.indices {
                if let updated = await PlaceBusinessEnricher.enrich(
                    venues[idx],
                    service: stub,
                    mapsPlatformAllowed: true,
                    now: now,
                    sessionCache: cache
                ) {
                    venues[idx] = updated
                }
            }
        }

        let afterDetailCalls = stub.detailCalls
        let afterPhotoMediaFetches = stub.photoURLCalls
        let afterEstimatedCostUSD = Double(afterDetailCalls) * 0.017 + Double(afterPhotoMediaFetches) * 0.007

        // 4 stalls (1 each) + 0 cafes (already have photo+hours) + 3 restaurants (1 each, includePhotos: false) = 7 total calls vs 500!
        XCTAssertEqual(afterDetailCalls, 7)
        XCTAssertEqual(stub.searchCalls, 0)
        XCTAssertEqual(afterPhotoMediaFetches, 0)
        XCTAssertLessThan(afterEstimatedCostUSD, legacyEstimatedCostUSD * 0.02, "Expected >98% cost reduction")

        // Measure CPU latency on 1,000 needsEnrichment + 1,000 gallery resolve checks
        let apiBase = "https://api.savvy.example"
        var sampleGalleryPlace = makePlace(name: "Benchmark Shop")
        sampleGalleryPlace.sourceImageUrl = "https://cdn.threads.example/bench-social.jpg"
        sampleGalleryPlace.businessPhotoUrls = [
            "https://places.googleapis.com/v1/places/ChIJb/photos/G1/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJb/photos/G2/media?maxWidthPx=800",
            "https://store.is.autonavi.com/showpic/bench-amap.jpg",
        ]
        let sampleUserPhoto = try XCTUnwrap(URL(string: "https://cdn.savvy.example/bench-user.jpg"))
        let samplePublicCover = try XCTUnwrap(URL(string: "https://cdn.instagram.example/bench-public.jpg"))

        let t0 = CFAbsoluteTimeGetCurrent()
        var needsTrueCount = 0
        var galleryItemCount = 0
        for i in 0..<1_000 {
            if PlaceBusinessEnricher.needsEnrichment(venues[i % venues.count], now: now) {
                needsTrueCount += 1
            }
            galleryItemCount += LivePlaceDetailGallery.resolveItems(
                for: sampleGalleryPlace,
                hydrated: nil,
                userPhotoURLs: [sampleUserPhoto],
                publicCoverURLs: [samplePublicCover],
                includeSavedSourceCover: true,
                allowsGooglePhotos: true,
                hasDirectGoogleKey: false,
                apiBaseURL: apiBase
            ).count
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertEqual(needsTrueCount, 0)
        XCTAssertEqual(galleryItemCount, 6_000)
        XCTAssertLessThan(elapsedMs, 1000.0, "1,000 needsEnrichment + 1,000 gallery sorts took \(elapsedMs)ms")
        print(String(
            format: "[100x-BENCHMARK] 500 opens: calls %d -> %d (-%.1f%%), paid photos %d -> %d, est cost $%.2f -> $%.4f; 1000x policy+gallery CPU: %.2fms",
            legacyDetailCalls,
            afterDetailCalls,
            (1.0 - Double(afterDetailCalls) / Double(legacyDetailCalls)) * 100.0,
            legacyPhotoMediaFetches,
            afterPhotoMediaFetches,
            legacyEstimatedCostUSD,
            afterEstimatedCostUSD,
            elapsedMs
        ))
    }

    func testTransientProviderFailureIsNotCachedFor30DaysAndRecoversOnline() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        var isOffline = true

        // 1. Saved place opened while offline -> transient error is NOT negative-cached -> recovers once online
        let savedStub = CountingGooglePlacesStub()
        savedStub.searchHandler = { _, _, _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return [
                GooglePlaceMatch(
                    id: "ChIJ_recovered_shop",
                    name: "山海樓",
                    address: "Taipei",
                    latitude: 25.041,
                    longitude: 121.525,
                    rating: 4.6,
                    photoReference: "shanhai-1"
                )
            ]
        }
        savedStub.detailsHandler = { placeId, _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return GooglePlaceDetails(
                placeId: placeId,
                name: "山海樓",
                formattedAddress: "Taipei",
                latitude: 25.041,
                longitude: 121.525,
                rating: 4.6,
                priceLevel: 3,
                openingHours: ["Daily: 12:00 – 9:30 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: ["shanhai-1"],
                types: ["restaurant"]
            )
        }

        let shop = makePlace(name: "山海樓", address: "Taipei", lat: 25.041, lon: 121.525)
        let offlineSaved = await PlaceBusinessEnricher.enrich(
            shop,
            service: savedStub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        XCTAssertNil(offlineSaved)
        XCTAssertEqual(savedStub.searchCalls, 1)

        isOffline = false
        let recoveredSavedResult = await PlaceBusinessEnricher.enrich(
            shop,
            service: savedStub,
            mapsPlatformAllowed: true,
            now: now.addingTimeInterval(5),
            sessionCache: cache
        )
        let recoveredSaved = try XCTUnwrap(recoveredSavedResult)
        XCTAssertEqual(recoveredSaved.googlePlaceId, "ChIJ_recovered_shop")
        XCTAssertEqual(recoveredSaved.googleRating, 4.6)
        XCTAssertEqual(savedStub.searchCalls, 2)

        // 2. Unsaved POI candidate opened while offline -> recovers once online
        isOffline = true
        let poiStub = CountingGooglePlacesStub()
        poiStub.searchHandler = savedStub.searchHandler
        poiStub.detailsHandler = savedStub.detailsHandler
        let candidate = SaveMapCandidate(
            id: "poi-offline",
            title: "山海樓",
            subtitle: "Selected on map",
            latitude: 25.041,
            longitude: 121.525,
            category: .food,
            sourcePlatform: .other
        )
        let offlinePOI = await PlaceBusinessEnricher.enrichedCandidate(
            candidate,
            service: poiStub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        XCTAssertNil(offlinePOI)
        XCTAssertEqual(poiStub.searchCalls, 1)

        isOffline = false
        let recoveredPOIResult = await PlaceBusinessEnricher.enrichedCandidate(
            candidate,
            service: poiStub,
            mapsPlatformAllowed: true,
            now: now.addingTimeInterval(5),
            sessionCache: cache
        )
        let recoveredPOI = try XCTUnwrap(recoveredPOIResult)
        XCTAssertEqual(recoveredPOI.rating, 4.6)
        XCTAssertEqual(poiStub.searchCalls, 2)
    }

    func testConcurrentRefreshPhotosDoesNotJoinMetadataOnlyFlight() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.artificialDelayNanoseconds = 40_000_000
        stub.detailsHandler = { placeId, includePhotos in
            GooglePlaceDetails(
                placeId: placeId,
                name: "雙月食品社",
                formattedAddress: "Taipei",
                latitude: 25.044,
                longitude: 121.523,
                rating: 4.5,
                priceLevel: 2,
                openingHours: ["Daily: 11:00 AM – 8:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: includePhotos ? ["shuangyue-recovered-1"] : nil,
                types: ["restaurant"]
            )
        }

        // Place has a broken/existing free sourceImageUrl so automatic enrichment runs with includePhotos: false,
        // while a concurrent explicit refreshPhotos: true repair MUST still fetch photos!
        var place = makePlace(name: "雙月食品社", address: "Taipei", lat: 25.044, lon: 121.523)
        place.googlePlaceId = "ChIJ_shuangyue"
        place.sourceImageUrl = "https://cdn.instagram.example/broken-cover.jpg"

        let metaTask = Task { @MainActor in
            await PlaceBusinessEnricher.enrich(
                place,
                service: stub,
                refreshPhotos: false,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
        }
        let refreshTask = Task { @MainActor in
            await PlaceBusinessEnricher.enrich(
                place,
                service: stub,
                refreshPhotos: true,
                mapsPlatformAllowed: true,
                now: now,
                sessionCache: cache
            )
        }

        let metaRaw = await metaTask.value
        let refreshRaw = await refreshTask.value
        let metaResult = try XCTUnwrap(metaRaw)
        let refreshResult = try XCTUnwrap(refreshRaw)

        XCTAssertEqual(Set(stub.detailIncludePhotosHistory), Set([false, true]))
        XCTAssertEqual(metaResult.businessPhotoUrls, nil, "Metadata-only flight must not append paid photos")
        XCTAssertEqual(
            refreshResult.businessPhotoUrls?.first,
            "https://places.googleapis.com/v1/places/ChIJstub/photos/shuangyue-recovered-1/media?maxWidthPx=900",
            "Concurrent refreshPhotos: true must not inherit photo-less metadata-only flight"
        )
    }

    func testStaleProviderIDRecoveryPreservesZeroCostPhotoSuppressionForFreeAmapAndSourceCovers() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.searchHandler = { _, _, _ in
            [
                GooglePlaceMatch(
                    id: "ChIJ_fresh_id",
                    name: "靜安小館",
                    address: "Taipei",
                    latitude: 25.041,
                    longitude: 121.525,
                    rating: 4.5,
                    photoReference: "paid-recovery-photo"
                )
            ]
        }
        stub.detailsHandler = { placeId, _ in
            guard placeId == "ChIJ_fresh_id" else {
                throw GooglePlacesError.noResults
            }
            return GooglePlaceDetails(
                placeId: placeId,
                name: "靜安小館",
                formattedAddress: "Taipei",
                latitude: 25.041,
                longitude: 121.525,
                rating: 4.5,
                priceLevel: 2,
                openingHours: ["Daily: 11:00 AM – 9:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: ["paid-recovery-photo"],
                types: ["restaurant"]
            )
        }

        // Place with a free AMap photo (no sourceImageUrl) and a stale googlePlaceId:
        // stale ID recovery repairs googlePlaceId + hours while keeping includePhotos == false!
        var amapPlace = makePlace(name: "靜安小館", address: "Taipei", lat: 25.041, lon: 121.525)
        amapPlace.googlePlaceId = "ChIJ_stale_id"
        amapPlace.businessPhotoUrls = ["https://store.is.autonavi.com/showpic/free-amap-cover.jpg"]

        let recoveredRaw = await PlaceBusinessEnricher.enrich(
            amapPlace,
            service: stub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let recovered = try XCTUnwrap(recoveredRaw)
        XCTAssertEqual(recovered.googlePlaceId, "ChIJ_fresh_id")
        XCTAssertEqual(stub.searchIncludePhotosHistory, [false])
        XCTAssertEqual(stub.detailIncludePhotosHistory, [false, false])
        XCTAssertEqual(stub.photoURLCalls, 0)
        XCTAssertEqual(recovered.businessPhotoURLStrings, ["https://store.is.autonavi.com/showpic/free-amap-cover.jpg"])
    }

    func testEditingSavedPlaceIdentityInvalidatesSessionCacheEntry() async throws {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let cache = PlaceEnrichmentSessionCache()
        let stub = CountingGooglePlacesStub()
        stub.searchHandler = { query, _, _ in
            if query.contains("老店麵攤") {
                return [GooglePlaceMatch(id: "ChIJ_old_noodle", name: "老店麵攤", address: "1 Old Rd", latitude: 25.033, longitude: 121.545, rating: 4.1)]
            }
            return [GooglePlaceMatch(id: "ChIJ_new_bistro", name: "新開餐酒館", address: "99 New Blvd", latitude: 25.033, longitude: 121.545, rating: 4.8)]
        }
        stub.detailsHandler = { placeId, _ in
            GooglePlaceDetails(
                placeId: placeId,
                name: placeId == "ChIJ_old_noodle" ? "老店麵攤" : "新開餐酒館",
                formattedAddress: placeId == "ChIJ_old_noodle" ? "1 Old Rd" : "99 New Blvd",
                latitude: 25.033,
                longitude: 121.545,
                rating: placeId == "ChIJ_old_noodle" ? 4.1 : 4.8,
                priceLevel: 2,
                openingHours: ["Daily: 11:00 AM – 9:00 PM"],
                phoneNumber: nil,
                websiteUrl: nil,
                photoReferences: nil,
                types: ["restaurant"]
            )
        }

        let sharedID = UUID()
        let original = makePlace(id: sharedID, name: "老店麵攤", address: "1 Old Rd", lat: 25.033, lon: 121.545)
        let firstRaw = await PlaceBusinessEnricher.enrich(
            original,
            service: stub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let first = try XCTUnwrap(firstRaw)
        XCTAssertEqual(first.googlePlaceId, "ChIJ_old_noodle")
        XCTAssertEqual(first.googleRating, 4.1)

        // User edits the saved place's name & address (same UUID, enrichedAt nil) -> must NOT reuse ChIJ_old_noodle!
        let edited = makePlace(id: sharedID, name: "新開餐酒館", address: "99 New Blvd", lat: 25.033, lon: 121.545)
        let secondRaw = await PlaceBusinessEnricher.enrich(
            edited,
            service: stub,
            mapsPlatformAllowed: true,
            now: now,
            sessionCache: cache
        )
        let second = try XCTUnwrap(secondRaw)
        XCTAssertEqual(second.googlePlaceId, "ChIJ_new_bistro")
        XCTAssertEqual(second.googleRating, 4.8)
        XCTAssertEqual(stub.searchCalls, 2)
    }

    func testGalleryFallbackHydrationTriggersOnceWhenLastFreeBusinessCoverFails() throws {
        let free1 = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/expired-free-1.jpg"))
        let free2 = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/healthy-free-2.jpg"))
        let item1 = LivePlaceDetailGallery.PhotoItem(id: free1.absoluteString, kind: .remote(free1), requiresGoogleAttribution: false)
        let item2 = LivePlaceDetailGallery.PhotoItem(id: free2.absoluteString, kind: .remote(free2), requiresGoogleAttribution: false)

        // Single healthy free photo -> no fallback hydration
        XCTAssertFalse(LivePlaceDetailGallery.shouldTriggerFallbackHydration(items: [item1], failedItemIDs: [], alreadyTriggered: false))
        // Single free photo fails -> triggers bounded fallback hydration
        XCTAssertTrue(LivePlaceDetailGallery.shouldTriggerFallbackHydration(items: [item1], failedItemIDs: [item1.id], alreadyTriggered: false))
        // Already triggered -> never loops
        XCTAssertFalse(LivePlaceDetailGallery.shouldTriggerFallbackHydration(items: [item1], failedItemIDs: [item1.id], alreadyTriggered: true))
        // Multi-photo gallery with one surviving photo -> does not trigger fallback
        XCTAssertFalse(LivePlaceDetailGallery.shouldTriggerFallbackHydration(items: [item1, item2], failedItemIDs: [item1.id], alreadyTriggered: false))
        // Multi-photo gallery where all fail -> triggers fallback once
        XCTAssertTrue(LivePlaceDetailGallery.shouldTriggerFallbackHydration(items: [item1, item2], failedItemIDs: [item1.id, item2.id], alreadyTriggered: false))
    }
}
#endif
