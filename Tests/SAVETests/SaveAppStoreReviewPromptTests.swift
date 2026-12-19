import Foundation
import XCTest
@testable import SAVE

final class SaveAppStoreReviewPromptTests: XCTestCase {

    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "savvy.tests.reviewPrompt.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)!
    }

    override func tearDown() {
        if let defaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        }
        defaults = nil
        defaultsSuiteName = nil
        super.tearDown()
    }

    // MARK: - Policy Invariants & Boundary Counterexamples

    func testConfirmedMapStampRequiresMilestoneBoundary() {
        let baseDate = Date(timeIntervalSince1970: 1_797_000_000)

        for count in [-5, -1, 0, 1, 2, 3, 4] {
            let decision = SaveAppStoreReviewPolicy.evaluate(
                trigger: .confirmedMapStamp(totalConfirmedPlaces: count),
                currentVersion: "1.0.1",
                lastPromptedVersion: nil,
                lastPromptedAt: nil,
                now: baseDate
            )
            XCTAssertEqual(
                decision,
                .ineligibleBelowMilestone(requiredPlaces: SaveAppStoreReviewPolicy.minimumConfirmedPlaces),
                "Expected count \(count) to stay below milestone"
            )
        }

        XCTAssertEqual(SaveAppStoreReviewPolicy.minimumConfirmedPlaces, 5)
        XCTAssertLessThan(
            SaveNearbyWakeupPolicy.proactivePromptSavedPlacesCount,
            SaveAppStoreReviewPolicy.minimumConfirmedPlaces,
            "3-place nearby wakeup alert must be staggered before the 5-place App Store review prompt"
        )

        for count in [5, 6, 15, 100] {
            let decision = SaveAppStoreReviewPolicy.evaluate(
                trigger: .confirmedMapStamp(totalConfirmedPlaces: count),
                currentVersion: "1.0.1",
                lastPromptedVersion: nil,
                lastPromptedAt: nil,
                now: baseDate
            )
            XCTAssertEqual(decision, .eligible, "Expected count \(count) to qualify")
        }
    }

    func testVisitedStampQualifiesImmediatelyAsDelightMoment() {
        let decision = SaveAppStoreReviewPolicy.evaluate(
            trigger: .visitedStamp,
            currentVersion: "1.0.1",
            lastPromptedVersion: nil,
            lastPromptedAt: nil,
            now: Date(timeIntervalSince1970: 1_797_000_000)
        )
        XCTAssertEqual(decision, .eligible)
    }

    func testReviewerDemoAndAutomatedTestsAndBlankVersionsFailClosed() {
        let baseDate = Date(timeIntervalSince1970: 1_797_000_000)

        XCTAssertEqual(
            SaveAppStoreReviewPolicy.evaluate(
                trigger: .visitedStamp,
                currentVersion: "1.0.1",
                lastPromptedVersion: nil,
                lastPromptedAt: nil,
                now: baseDate,
                isReviewerDemo: true
            ),
            .ineligibleReviewerDemo
        )

        XCTAssertEqual(
            SaveAppStoreReviewPolicy.evaluate(
                trigger: .visitedStamp,
                currentVersion: "1.0.1",
                lastPromptedVersion: nil,
                lastPromptedAt: nil,
                now: baseDate,
                isAutomatedTestRun: true
            ),
            .ineligibleAutomatedTest
        )

        for badVersion in [nil, "", "   ", "\n\t"] {
            XCTAssertEqual(
                SaveAppStoreReviewPolicy.evaluate(
                    trigger: .visitedStamp,
                    currentVersion: badVersion,
                    lastPromptedVersion: nil,
                    lastPromptedAt: nil,
                    now: baseDate
                ),
                .ineligibleInvalidVersion
            )
        }
    }

    func testOncePerVersionAndCrossVersionCooldownAndBackwardsClockSkew() {
        let firstPrompt = Date(timeIntervalSince1970: 1_797_000_000)

        // Same version never prompts twice even after 365 days.
        let oneYearLater = firstPrompt.addingTimeInterval(365 * 86_400)
        XCTAssertEqual(
            SaveAppStoreReviewPolicy.evaluate(
                trigger: .visitedStamp,
                currentVersion: "1.0.1",
                lastPromptedVersion: "1.0.1",
                lastPromptedAt: firstPrompt,
                now: oneYearLater
            ),
            .ineligibleAlreadyPromptedForVersion("1.0.1")
        )

        // Rapid hotfix release within 60 days is blocked by cooldown.
        let twoDaysLater = firstPrompt.addingTimeInterval(2 * 86_400)
        let hotfixDecision = SaveAppStoreReviewPolicy.evaluate(
            trigger: .visitedStamp,
            currentVersion: "1.0.2",
            lastPromptedVersion: "1.0.1",
            lastPromptedAt: firstPrompt,
            now: twoDaysLater
        )
        if case .ineligibleCooldownActive(let remaining) = hotfixDecision {
            XCTAssertEqual(remaining, 58 * 86_400, accuracy: 1.0)
        } else {
            XCTFail("Expected cooldown active for rapid hotfix, got \(hotfixDecision)")
        }

        // Backwards clock skew fails closed instead of bypassing cooldown.
        let backwardsClock = firstPrompt.addingTimeInterval(-3_600)
        let skewDecision = SaveAppStoreReviewPolicy.evaluate(
            trigger: .visitedStamp,
            currentVersion: "1.0.2",
            lastPromptedVersion: "1.0.1",
            lastPromptedAt: firstPrompt,
            now: backwardsClock
        )
        if case .ineligibleCooldownActive = skewDecision {
            // pass
        } else {
            XCTFail("Expected backwards clock skew to fail closed, got \(skewDecision)")
        }

        // New version after full 60-day cooldown is eligible again.
        let afterCooldown = firstPrompt.addingTimeInterval(SaveAppStoreReviewPolicy.cooldownSeconds)
        XCTAssertEqual(
            SaveAppStoreReviewPolicy.evaluate(
                trigger: .visitedStamp,
                currentVersion: "1.1.0",
                lastPromptedVersion: "1.0.1",
                lastPromptedAt: firstPrompt,
                now: afterCooldown
            ),
            .eligible
        )
    }

    // MARK: - Coordinator Persistence Guarantees

    @MainActor
    private final class CoordinatorTestState {
        var now = Date(timeIntervalSince1970: 1_797_000_000)
        var version = "1.0.1"
        var canPresent = false
        var presentationCount = 0
    }

    @MainActor
    func testCoordinatorRecordsOnlyWhenPresentationSucceeds() {
        let state = CoordinatorTestState()

        let prompt = SaveAppStoreReviewPrompt(
            defaults: defaults,
            versionProvider: { state.version },
            nowProvider: { state.now },
            automatedTestProvider: { false },
            settleDelayNanoseconds: 0,
            presentReview: {
                guard state.canPresent else { return false }
                state.presentationCount += 1
                return true
            }
        )

        // Scene unavailable -> presenter returns false -> must NOT burn the prompt slot.
        XCTAssertEqual(prompt.requestImmediatelyIfEligible(for: .visitedStamp), .eligible)
        XCTAssertEqual(state.presentationCount, 0)

        // Scene becomes active -> presents once and records version + timestamp.
        state.canPresent = true
        XCTAssertEqual(prompt.requestImmediatelyIfEligible(for: .visitedStamp), .eligible)
        XCTAssertEqual(state.presentationCount, 1)

        // Second call on same version is suppressed.
        XCTAssertEqual(
            prompt.requestImmediatelyIfEligible(for: .confirmedMapStamp(totalConfirmedPlaces: 5)),
            .ineligibleAlreadyPromptedForVersion("1.0.1")
        )
        XCTAssertEqual(state.presentationCount, 1)

        // New version after 61 days prompts once more.
        state.version = "1.1.0"
        state.now = state.now.addingTimeInterval(61 * 86_400)
        XCTAssertEqual(prompt.requestImmediatelyIfEligible(for: .visitedStamp), .eligible)
        XCTAssertEqual(state.presentationCount, 2)
    }

    @MainActor
    func testCompetingNearbyPromptDefersReviewWithoutBurningPromptSlot() async {
        let state = CoordinatorTestState()
        state.canPresent = true
        var nearbyPromptActive = true

        let prompt = SaveAppStoreReviewPrompt(
            defaults: defaults,
            versionProvider: { state.version },
            nowProvider: { state.now },
            automatedTestProvider: { false },
            competingPromptActiveProvider: { nearbyPromptActive },
            settleDelayNanoseconds: 0,
            presentReview: {
                state.presentationCount += 1
                return true
            }
        )

        // Returning user with >= 5 saved places whose save queued the nearby alert
        // must NOT see both prompts simultaneously, and must NOT burn the review slot.
        XCTAssertEqual(
            prompt.requestImmediatelyIfEligible(for: .confirmedMapStamp(totalConfirmedPlaces: 8)),
            .ineligibleCompetingPromptActive
        )
        XCTAssertEqual(state.presentationCount, 0)

        // Even if a delayed review task was already in flight when the nearby prompt queued,
        // `cancelPendingRequest()` cancels it before presentation.
        nearbyPromptActive = false
        let scheduledPrompt = SaveAppStoreReviewPrompt(
            defaults: defaults,
            versionProvider: { state.version },
            nowProvider: { state.now },
            automatedTestProvider: { false },
            competingPromptActiveProvider: { nearbyPromptActive },
            settleDelayNanoseconds: 50_000_000,
            presentReview: {
                state.presentationCount += 1
                return true
            }
        )
        XCTAssertEqual(
            scheduledPrompt.requestIfEligible(for: .confirmedMapStamp(totalConfirmedPlaces: 8)),
            .eligible
        )
        scheduledPrompt.cancelPendingRequest()
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(state.presentationCount, 0)

        // Once the nearby prompt clears, the next eligible save presents the review prompt.
        XCTAssertEqual(
            prompt.requestImmediatelyIfEligible(for: .confirmedMapStamp(totalConfirmedPlaces: 9)),
            .eligible
        )
        XCTAssertEqual(state.presentationCount, 1)
    }
}
