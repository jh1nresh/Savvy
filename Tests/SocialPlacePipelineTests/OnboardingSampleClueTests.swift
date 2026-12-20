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
    func testCutoutWordSwapCopyAndReduceMotionFreeze() {
        let zh = OnboardingCutoutWordSwap.pairs(language: .traditionalChinese)
        XCTAssertEqual(zh.map(\.struck), ["截圖", "連結", "貼文"])
        XCTAssertEqual(zh.map(\.replacement), ["好店", "地圖", "旅程"])

        let en = OnboardingCutoutWordSwap.pairs(language: .english)
        XCTAssertEqual(en.map(\.struck), ["screenshot", "link", "post"])
        XCTAssertEqual(en.map(\.replacement), ["spot", "café", "trip"])

        // Normal motion wraps modulo count; Reduce Motion freezes deterministically on index 0.
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 0, count: 3, reduceMotion: false), 1)
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 1, count: 3, reduceMotion: false), 2)
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 2, count: 3, reduceMotion: false), 0)
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 0, count: 3, reduceMotion: true), 0)
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 2, count: 3, reduceMotion: true), 0)
        XCTAssertEqual(OnboardingCutoutWordSwap.nextIndex(after: 0, count: 0, reduceMotion: false), 0)
    }
}
