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
    func testSamplePostAndVenueMatchTheSameBundledPlace() throws {
        let snapshot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SAV-E/Resources/CanonicalSocialPackSnapshot.json")
        let data = try Data(contentsOf: snapshot)
        let pack = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let links = try XCTUnwrap(pack["social_links"] as? [[String: Any]])
        let places = try XCTUnwrap(pack["places"] as? [[String: Any]])
        let link = try XCTUnwrap(links.first { $0["canonical_url"] as? String == OnboardingExample.post
            && $0["savvy_place_id"] as? String == "svp_taipei_poi_05776f90" })
        XCTAssertEqual(link["ownership"] as? String, "owned")
        let id = try XCTUnwrap(link["savvy_place_id"] as? String)
        let place = try XCTUnwrap(places.first { $0["savvy_place_id"] as? String == id })
        XCTAssertEqual(place["canonical_name"] as? String, OnboardingExample.venue.nameTraditionalChinese)
        XCTAssertEqual(place["address"] as? String, OnboardingExample.address)
        XCTAssertEqual(OnboardingExample.venue.photoSource, .bundledVenuePhoto("yong-kang.jpg"))
        XCTAssertEqual(OnboardingExampleSpot.curatedCatalog.first, OnboardingExample.venue)
    }
}
