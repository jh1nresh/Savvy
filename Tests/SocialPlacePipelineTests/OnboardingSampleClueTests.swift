import XCTest
@testable import SAVE

final class OnboardingSampleClueTests: XCTestCase {
    @MainActor
    func testLegacyDraftRequiresSignInAndNonemptyText() {
        let link = "https://www.instagram.com/reel/ABC123/"
        for owner in ["", "account-a"] {
            XCTAssertFalse(PendingOnboardingClueAccess.isAvailable(
                text: link, ownerUserID: owner, currentUserID: nil
            ))
            for blank in ["", "  ", "\t\r\n"] {
                XCTAssertFalse(PendingOnboardingClueAccess.isAvailable(
                    text: blank, ownerUserID: owner, currentUserID: "account-a"
                ))
            }
        }
    }

    @MainActor
    func testPendingClueIsVisibleOnlyToItsOwnerAfterClaiming() {
        XCTAssertTrue(PendingOnboardingClueAccess.isAvailable(
            text: "鼎泰豐 信義店",
            ownerUserID: "",
            currentUserID: "account-a"
        ))
        XCTAssertTrue(PendingOnboardingClueAccess.isAvailable(
            text: "鼎泰豐 信義店",
            ownerUserID: "account-a",
            currentUserID: "account-a"
        ))
        XCTAssertFalse(PendingOnboardingClueAccess.isAvailable(
            text: "鼎泰豐 信義店",
            ownerUserID: "account-a",
            currentUserID: "account-b"
        ))
    }

    @MainActor
    func testOnlyTheOwnerCanMutateAnOwnedPendingClue() {
        XCTAssertTrue(PendingOnboardingClueAccess.canMutate(
            ownerUserID: "",
            currentUserID: "account-b"
        ))
        XCTAssertTrue(PendingOnboardingClueAccess.canMutate(
            ownerUserID: "account-a",
            currentUserID: "account-a"
        ))
        XCTAssertFalse(PendingOnboardingClueAccess.canMutate(
            ownerUserID: "account-a",
            currentUserID: "account-b"
        ))
        XCTAssertEqual(PendingOnboardingClueAccess.ownerAfterMutation(
            newText: "Account A edited draft",
            ownerUserID: "",
            currentUserID: "account-a"
        ), "account-a")
    }

    @MainActor
    func testDemoStagesAreLocalizedAndHaveNoPlacePayload() {
        XCTAssertEqual(OnboardingPostDemo.Stage.allCases, [.post, .finding, .pin])
        for language in AppLanguage.allCases {
            let labels = OnboardingPostDemo.Stage.allCases.map { $0.caption(language) }
            XCTAssertEqual(Set(labels).count, 3)
            for label in labels {
                XCTAssertFalse(label.isEmpty)
                XCTAssertFalse(label.contains("http"))
                XCTAssertFalse(label.contains("instagram.com"))
            }
        }
    }
}
