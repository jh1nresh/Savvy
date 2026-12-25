import Foundation
import XCTest
@testable import SAVE

final class SavvyAIChatHistoryStoreTests: XCTestCase {
    private var tempDirectoryURL: URL!
    private var store: SavvyAIChatHistoryStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SavvyAIChatHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tempDirectoryURL = root
        store = SavvyAIChatHistoryStore(directoryURL: root)
    }

    override func tearDownWithError() throws {
        if let tempDirectoryURL {
            try? FileManager.default.removeItem(at: tempDirectoryURL)
        }
        store = nil
        tempDirectoryURL = nil
        try super.tearDownWithError()
    }

    // MARK: - 1. Full Round-Trip Encoding & Decoding (Zero Data Loss)

    func testRoundTripPreservesAllTurnFieldsAcrossRestart() {
        let userId = "did:privy:user-roundtrip-001"
        let matchedPlace1 = UUID()
        let matchedPlace2 = UUID()
        let taxiPlaceID = UUID()
        let threadID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_765_000_123.456)
        let updatedAt = Date(timeIntervalSince1970: 1_765_000_987.654)

        let groundingPlaces = [
            SavvyAIChatGroundingPlaceRecord(
                title: "Fuglen Tokyo",
                uri: "https://maps.google.com/?cid=12345",
                placeId: "ChIJ-fuglen-tokyo"
            ),
            SavvyAIChatGroundingPlaceRecord(
                title: "Koffee Mameya",
                uri: "https://maps.google.com/?cid=67890",
                placeId: nil
            ),
        ]

        let taxiCard = SavvyAIChatTaxiCardRecord(
            placeID: taxiPlaceID,
            localName: "フグレン トウキョウ",
            localAddress: "東京都渋谷区富ヶ谷1-16-11"
        )

        let turns: [SavvyAIChatTurnRecord] = [
            SavvyAIChatTurnRecord(
                id: UUID(),
                role: .user,
                text: "Plan a relaxed Shibuya coffee morning and taxi card for Fuglen"
            ),
            SavvyAIChatTurnRecord(
                id: UUID(),
                role: .assistant,
                text: "Start at Fuglen Tokyo, then walk to Koffee Mameya.",
                matchedPlaceIDs: [matchedPlace1, matchedPlace2],
                groundingPlaces: groundingPlaces,
                taxiCard: taxiCard,
                detectedURL: "https://instagram.com/p/C9abc123",
                isError: false,
                retryQuery: nil,
                isDailyAILimitReached: false,
                dailyAILimit: nil
            ),
            SavvyAIChatTurnRecord(
                id: UUID(),
                role: .assistant,
                text: "Daily AI limit reached (10/10).",
                matchedPlaceIDs: [],
                groundingPlaces: [],
                taxiCard: nil,
                detectedURL: nil,
                isError: true,
                retryQuery: "Add a dinner spot nearby",
                isDailyAILimitReached: true,
                dailyAILimit: 10
            ),
        ]

        let savedThread = SavvyAIChatThreadRecord(
            id: threadID,
            title: "Shibuya coffee morning",
            cityRawValue: "tokyo",
            createdAt: createdAt,
            updatedAt: updatedAt,
            turns: turns
        )

        let afterUpsert = store.upsertThread(savedThread, for: userId)
        XCTAssertEqual(afterUpsert, [savedThread])

        // Simulate app relaunch with a brand-new store instance pointing at the same directory.
        let reloadedStore = SavvyAIChatHistoryStore(directoryURL: tempDirectoryURL)
        let loaded = reloadedStore.loadThreads(for: userId)

        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0], savedThread)
        XCTAssertEqual(loaded[0].turns[1].matchedPlaceIDs, [matchedPlace1, matchedPlace2])
        XCTAssertEqual(loaded[0].turns[1].groundingPlaces, groundingPlaces)
        XCTAssertEqual(loaded[0].turns[1].groundingPlaces[0].id, "ChIJ-fuglen-tokyo")
        XCTAssertEqual(loaded[0].turns[1].groundingPlaces[1].id, "https://maps.google.com/?cid=67890")
        XCTAssertEqual(loaded[0].turns[1].taxiCard, taxiCard)
        XCTAssertEqual(loaded[0].turns[1].detectedURL, "https://instagram.com/p/C9abc123")
        XCTAssertEqual(loaded[0].turns[2].isError, true)
        XCTAssertEqual(loaded[0].turns[2].retryQuery, "Add a dinner spot nearby")
        XCTAssertEqual(loaded[0].turns[2].isDailyAILimitReached, true)
        XCTAssertEqual(loaded[0].turns[2].dailyAILimit, 10)
    }

    // MARK: - 2. 30-Thread Cap, Ordering & Upsert Refresh

    func testUpsertEnforces30ThreadCapAndEvictsOldest() {
        let userId = "did:privy:user-cap-30"
        let baseDate = Date(timeIntervalSince1970: 1_760_000_000)

        var createdIDs: [UUID] = []
        for index in 0..<35 {
            let id = UUID()
            createdIDs.append(id)
            let timestamp = baseDate.addingTimeInterval(Double(index) * 60)
            let thread = SavvyAIChatThreadRecord(
                id: id,
                title: "Thread #\(index)",
                cityRawValue: "taipei",
                createdAt: timestamp,
                updatedAt: timestamp,
                turns: [SavvyAIChatTurnRecord(role: .user, text: "Prompt \(index)")]
            )
            store.upsertThread(thread, for: userId)
        }

        let loaded = store.loadThreads(for: userId)
        XCTAssertEqual(loaded.count, SavvyAIChatHistoryStore.maxThreads)
        XCTAssertEqual(loaded.count, 30)

        // Newest 30 (indices 34 down to 5) must be kept in descending updatedAt order.
        let expectedIDs = Array(createdIDs[5..<35].reversed())
        XCTAssertEqual(loaded.map(\.id), expectedIDs)

        // Oldest 5 (indices 0..<5) must have been evicted.
        let keptSet = Set(loaded.map(\.id))
        for evictedIndex in 0..<5 {
            XCTAssertFalse(keptSet.contains(createdIDs[evictedIndex]))
        }

        // Updating an older retained thread (index 5) without manually bumping updatedAt
        // must automatically refresh its updatedAt and float it to the top.
        var revived = loaded.last!
        XCTAssertEqual(revived.id, createdIDs[5])
        revived.turns.append(SavvyAIChatTurnRecord(role: .assistant, text: "Follow-up reply"))
        let afterUpdate = store.upsertThread(revived, for: userId)

        XCTAssertEqual(afterUpdate.count, 30)
        XCTAssertEqual(afterUpdate.first?.id, createdIDs[5])
        XCTAssertEqual(afterUpdate.first?.turns.count, 2)
        XCTAssertGreaterThan(afterUpdate.first!.updatedAt, revived.updatedAt)
    }

    // MARK: - 3. Strict Cross-Account Isolation (userA vs userB vs guest)

    func testStrictCrossAccountIsolationBetweenUsersAndGuest() {
        let userA = "did:privy:account-alpha"
        let userB = "did:privy:account-beta"
        let literalGuestUser = "guest"

        let threadA = SavvyAIChatThreadRecord(
            title: "Alpha secret Taipei spots",
            cityRawValue: "taipei",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Alpha private query")]
        )
        let threadB = SavvyAIChatThreadRecord(
            title: "Beta Tokyo ramen",
            cityRawValue: "tokyo",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Beta private query")]
        )
        let guestThread = SavvyAIChatThreadRecord(
            title: "Guest exploration",
            cityRawValue: "seoul",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Guest query")]
        )
        let literalGuestUserThread = SavvyAIChatThreadRecord(
            title: "Signed-in user literally named guest",
            cityRawValue: "london",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Signed-in guest user query")]
        )

        store.upsertThread(threadA, for: userA)
        store.upsertThread(threadB, for: userB)
        store.upsertThread(guestThread, for: nil)
        store.upsertThread(literalGuestUserThread, for: literalGuestUser)

        // Each bucket sees strictly its own threads.
        XCTAssertEqual(store.loadThreads(for: userA), [threadA])
        XCTAssertEqual(store.loadThreads(for: "  \(userA)\n"), [threadA]) // trimmed equivalently
        XCTAssertEqual(store.loadThreads(for: userB), [threadB])
        XCTAssertEqual(store.loadThreads(for: nil), [guestThread])
        XCTAssertEqual(store.loadThreads(for: ""), [guestThread])
        XCTAssertEqual(store.loadThreads(for: "   \t\n "), [guestThread])
        XCTAssertEqual(store.loadThreads(for: literalGuestUser), [literalGuestUserThread])

        // SHA-256 filenames must be 64-hex + ".json", all distinct, and never leak raw userId.
        let fileA = SavvyAIChatHistoryStore.bucketFileName(for: userA)
        let fileB = SavvyAIChatHistoryStore.bucketFileName(for: userB)
        let fileGuest = SavvyAIChatHistoryStore.bucketFileName(for: nil)
        let fileLiteralGuest = SavvyAIChatHistoryStore.bucketFileName(for: literalGuestUser)

        XCTAssertEqual(Set([fileA, fileB, fileGuest, fileLiteralGuest]).count, 4)
        for fileName in [fileA, fileB, fileGuest, fileLiteralGuest] {
            XCTAssertTrue(fileName.hasSuffix(".json"))
            XCTAssertEqual(fileName.count, 64 + 5)
            XCTAssertFalse(fileName.contains("alpha"))
            XCTAssertFalse(fileName.contains("beta"))
            XCTAssertFalse(fileName.contains("privy"))
        }
    }

    // MARK: - 4. Single Delete & Account-Scoped ClearAll

    func testDeleteSingleThreadAndClearAllAreStrictlyAccountScoped() {
        let userA = "did:privy:delete-user-a"
        let userB = "did:privy:delete-user-b"

        let a1 = SavvyAIChatThreadRecord(
            title: "A1",
            createdAt: Date(timeIntervalSince1970: 1_760_000_100),
            turns: [SavvyAIChatTurnRecord(role: .user, text: "First A")]
        )
        let a2 = SavvyAIChatThreadRecord(
            title: "A2",
            createdAt: Date(timeIntervalSince1970: 1_760_000_200),
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Second A")]
        )
        let b1 = SavvyAIChatThreadRecord(
            title: "B1",
            createdAt: Date(timeIntervalSince1970: 1_760_000_300),
            turns: [SavvyAIChatTurnRecord(role: .user, text: "First B")]
        )

        store.upsertThread(a1, for: userA)
        store.upsertThread(a2, for: userA)
        store.upsertThread(b1, for: userB)

        // Deleting a non-existent ID is a safe no-op.
        let afterUnknownDelete = store.deleteThread(id: UUID(), for: userA)
        XCTAssertEqual(afterUnknownDelete.map(\.id), [a2.id, a1.id])

        // Deleting a1 removes only a1 from userA; userB is untouched.
        let afterDeleteA1 = store.deleteThread(id: a1.id, for: userA)
        XCTAssertEqual(afterDeleteA1, [a2])
        XCTAssertEqual(store.loadThreads(for: userA), [a2])
        XCTAssertEqual(store.loadThreads(for: userB), [b1])

        // clearAll(for: userA) wipes only userA's file; userB remains intact.
        store.clearAll(for: userA)
        XCTAssertEqual(store.loadThreads(for: userA), [])
        XCTAssertEqual(store.loadThreads(for: userB), [b1])

        // Deleting the last thread in userB also removes its bucket file cleanly.
        let afterDeleteB1 = store.deleteThread(id: b1.id, for: userB)
        XCTAssertEqual(afterDeleteB1, [])
        XCTAssertEqual(store.loadThreads(for: userB), [])
        if let fileB = store.storageFileURL(for: userB) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: fileB.path))
        }
    }

    // MARK: - 5. Corrupted & Missing File Recovery

    func testCorruptedOrEmptyJSONFileGracefullyReturnsEmptyAndSelfHealsOnUpsert() throws {
        let userId = "did:privy:corrupt-recovery"
        let fileURL = try XCTUnwrap(store.storageFileURL(for: userId))

        // 1. Missing file -> []
        XCTAssertEqual(store.loadThreads(for: userId), [])

        // 2. Invalid/truncated JSON -> []
        try Data("{not valid json!!!".utf8).write(to: fileURL)
        XCTAssertEqual(store.loadThreads(for: userId), [])

        // 3. Empty 0-byte file -> []
        try Data().write(to: fileURL)
        XCTAssertEqual(store.loadThreads(for: userId), [])

        // 4. Wrong JSON shape -> []
        try Data("{\"unexpected\": 123}".utf8).write(to: fileURL)
        XCTAssertEqual(store.loadThreads(for: userId), [])

        // 5. Subsequent upsert self-heals the bucket cleanly.
        let healthy = SavvyAIChatThreadRecord(
            title: "Recovered chat",
            cityRawValue: "tokyo",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "Best matcha in Kyoto")]
        )
        let result = store.upsertThread(healthy, for: userId)
        XCTAssertEqual(result, [healthy])
        XCTAssertEqual(store.loadThreads(for: userId), [healthy])
    }

    // MARK: - 6. Title Derivation Edge Cases

    func testDerivedTitleHandlesWhitespaceCJKTruncationAndEmptyTurns() {
        // Empty turns -> empty title
        XCTAssertEqual(SavvyAIChatThreadRecord.derivedTitle(from: []), "")

        // Assistant-only or whitespace-only user turns -> skips to first non-empty user turn
        let skippedTurns = [
            SavvyAIChatTurnRecord(role: .assistant, text: "Hello! How can I help?"),
            SavvyAIChatTurnRecord(role: .user, text: "   \n\t  "),
            SavvyAIChatTurnRecord(role: .user, text: "  Best   late-night\nramen\tin  Shinjuku  "),
        ]
        XCTAssertEqual(
            SavvyAIChatThreadRecord.derivedTitle(from: skippedTurns),
            "Best late-night ramen in Shinjuku"
        )

        // Exact 42-char boundary does NOT add ellipsis
        let exact42 = String(repeating: "a", count: 42)
        XCTAssertEqual(
            SavvyAIChatThreadRecord.derivedTitle(from: [SavvyAIChatTurnRecord(role: .user, text: exact42)]),
            exact42
        )

        // 43+ chars truncates cleanly at 42 chars + ellipsis
        let over42 = String(repeating: "b", count: 50)
        XCTAssertEqual(
            SavvyAIChatThreadRecord.derivedTitle(from: [SavvyAIChatTurnRecord(role: .user, text: over42)]),
            String(repeating: "b", count: 42) + "…"
        )

        // CJK truncation at 42 grapheme clusters + ellipsis (no split UTF-8 bytes)
        let longCJK = "幫我安排明天在台北大安區和中山區的一日散步行程，要有手沖咖啡廳、安靜的獨立書店、晚餐吃拉麵，晚上再去微醺酒吧坐坐看夜景"
        XCTAssertGreaterThan(longCJK.count, 42)
        let derivedCJK = SavvyAIChatThreadRecord.derivedTitle(
            from: [SavvyAIChatTurnRecord(role: .user, text: "  \n\(longCJK)\n  ")]
        )
        XCTAssertTrue(derivedCJK.hasSuffix("…"))
        XCTAssertEqual(derivedCJK.count, 43) // 42 CJK chars + "…"
        XCTAssertEqual(String(derivedCJK.dropLast()), String(longCJK.prefix(42)))

        // Thread initializer auto-derives title when omitted or blank
        let autoTitled = SavvyAIChatThreadRecord(
            title: "   ",
            cityRawValue: "taipei",
            turns: [SavvyAIChatTurnRecord(role: .user, text: "大安區咖啡廳推薦")]
        )
        XCTAssertEqual(autoTitled.title, "大安區咖啡廳推薦")
    }
}

#if SAVVY_MAIN_APP
import SwiftUI

final class SavvyAICompanionMotionTests: XCTestCase {
    func testRightEdgeMorphingEarShapeGeometryAndConcaveFillets() {
        let rect = CGRect(x: 0, y: 0, width: SavvyAIModeWheelPhysics.earWidth, height: SavvyAIModeWheelPhysics.earHeight)

        // progress == 0: flush hairline strictly at right bezel (zero width)
        let collapsed = RightEdgeMorphingEarShape(progress: 0).path(in: rect).boundingRect
        XCTAssertLessThanOrEqual(collapsed.width, 0.01)
        XCTAssertEqual(collapsed.maxX, rect.maxX, accuracy: 0.01)

        // Negative progress must clamp cleanly without inverting past rect.maxX
        let underflow = RightEdgeMorphingEarShape(progress: -0.5).path(in: rect).boundingRect
        XCTAssertLessThanOrEqual(underflow.width, 0.01)
        XCTAssertEqual(underflow.maxX, rect.maxX, accuracy: 0.01)

        // progress == 1: full 58pt pill + 24pt top & bottom concave outer bezel fillets
        let expanded = RightEdgeMorphingEarShape(progress: 1, cornerRadius: 27, topFillet: 24, bottomFillet: 24)
            .path(in: rect)
            .boundingRect
        XCTAssertEqual(expanded.minX, rect.minX, accuracy: 0.5)
        XCTAssertEqual(expanded.maxX, rect.maxX, accuracy: 0.01)
        XCTAssertLessThanOrEqual(expanded.minY, rect.minY - 23.5, "Top concave outer fillet must extend above rect.minY")
        XCTAssertGreaterThanOrEqual(expanded.maxY, rect.maxY + 23.5, "Bottom concave outer fillet must extend below rect.maxY")

        // Overshoot (> 1): subtle leftward meniscus bulge while right bezel stays strictly locked
        let overshot = RightEdgeMorphingEarShape(progress: 1.06).path(in: rect).boundingRect
        XCTAssertLessThan(overshot.minX, rect.minX)
        XCTAssertEqual(overshot.maxX, rect.maxX, accuracy: 0.01)

        // Monotonic expansion across progress in [0, 1]
        var prevWidth: CGFloat = -1
        for step in [0.0, 0.25, 0.5, 0.75, 1.0] as [CGFloat] {
            let bounds = RightEdgeMorphingEarShape(progress: step).path(in: rect).boundingRect
            XCTAssertGreaterThan(bounds.width, prevWidth)
            XCTAssertEqual(bounds.maxX, rect.maxX, accuracy: 0.01)
            prevWidth = bounds.width
        }

        // AnimatableData round-trip
        var shape = RightEdgeMorphingEarShape(progress: 0.2)
        shape.animatableData = 0.85
        XCTAssertEqual(shape.progress, 0.85, accuracy: 0.0001)

        // Adversarial degenerate inputs must return empty Path safely
        XCTAssertTrue(RightEdgeMorphingEarShape(progress: 1).path(in: .zero).isEmpty)
        XCTAssertTrue(RightEdgeMorphingEarShape(progress: .nan).path(in: rect).isEmpty)
        XCTAssertTrue(RightEdgeMorphingEarShape(progress: .infinity).path(in: rect).isEmpty)
    }

    func testCircularWheelWrappedDistanceOpacityAndDetents() {
        let count = SavvyAIMode.allCases.count
        XCTAssertEqual(count, 4)

        // Arbitrary positive & negative fractional offsets stay strictly within [-2, 2)
        for sample in stride(from: -24.75 as CGFloat, through: 24.75 as CGFloat, by: 0.35) {
            for idx in 0..<count {
                let d = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: idx, wheelOffset: sample)
                XCTAssertGreaterThanOrEqual(d, -2.0 - 0.0001)
                XCTAssertLessThanOrEqual(d, 2.0 + 0.0001)
            }
        }

        // At every integer detent: 1 centered active item, 2 adjacent, 1 invisible back-seam item
        for offset in -8...8 {
            let fOffset = CGFloat(offset)
            let distances = (0..<count).map { SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: $0, wheelOffset: fOffset) }
            XCTAssertEqual(distances.filter { abs($0) < 0.001 }.count, 1)
            XCTAssertEqual(distances.filter { abs(abs($0) - 1.0) < 0.001 }.count, 2)
            XCTAssertEqual(distances.filter { abs(abs($0) - 2.0) < 0.001 }.count, 1)

            let centeredIdx = SavvyAIModeWheelPhysics.nearestIndex(for: fOffset)
            let centeredDist = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: centeredIdx, wheelOffset: fOffset)
            XCTAssertEqual(centeredDist, 0, accuracy: 0.0001)
            XCTAssertEqual(SavvyAIModeWheelPhysics.itemOpacity(distance: centeredDist), 1.0, accuracy: 0.0001)
            XCTAssertEqual(SavvyAIModeWheelPhysics.iconScale(distance: centeredDist), 1.12, accuracy: 0.0001)
        }

        // Opacity tapers monotonically and hits 0 strictly before the ±2.0 wrap seam
        var lastOpacity = 1.1
        for d in stride(from: 0.0 as CGFloat, through: 2.0 as CGFloat, by: 0.1) {
            let op = SavvyAIModeWheelPhysics.itemOpacity(distance: d)
            XCTAssertLessThanOrEqual(op, lastOpacity + 0.0001)
            XCTAssertGreaterThanOrEqual(op, 0)
            lastOpacity = op
        }
        XCTAssertEqual(SavvyAIModeWheelPhysics.itemOpacity(distance: 1.72), 0, accuracy: 0.0001)
        XCTAssertEqual(SavvyAIModeWheelPhysics.itemOpacity(distance: 2.0), 0, accuracy: 0.0001)
        XCTAssertEqual(SavvyAIModeWheelPhysics.itemOpacity(distance: -2.0), 0, accuracy: 0.0001)

        // Shortest offset target lands on exact mode in <= 2 steps
        for start in [-3.2 as CGFloat, 0, 1.4, 7.1] {
            for mode in SavvyAIMode.allCases {
                let target = SavvyAIModeWheelPhysics.shortestOffsetTarget(from: start, to: mode.index)
                XCTAssertLessThanOrEqual(abs(target - start), 2.0 + 0.0001)
                XCTAssertEqual(SavvyAIModeWheelPhysics.nearestMode(for: target), mode)
            }
        }
    }

    func testAnimatableWheelItemInterpolatesWheelOffsetAcrossWrapSeam() {
        // AnimatableData must round-trip `wheelOffset` directly so SwiftUI interpolates
        // `wheelOffset` frame-by-frame instead of linearly flying items backwards through center.
        var wheelItem = SavvyAIModeWheelItem(
            item: .foodie,
            wheelOffset: 0.0,
            isSelected: false,
            onSelect: {}
        )
        XCTAssertEqual(wheelItem.animatableData, 0.0, accuracy: 0.0001)
        wheelItem.animatableData = 1.75
        XCTAssertEqual(wheelItem.wheelOffset, 1.75, accuracy: 0.0001)
        XCTAssertEqual(wheelItem.animatableData, 1.75, accuracy: 0.0001)

        // Verify counterexample #1: tapping `.date` from `.explore` (`wheelOffset: 0 -> 1`)
        // wraps `.foodie` (`index = 2`) across the ±2.0 seam while `opacity == 0`,
        // NEVER crossing `y == 0` with nonzero opacity!
        for step in 0...40 {
            let t = CGFloat(step) / 40.0
            wheelItem.animatableData = t
            let d = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: wheelItem.item.index, wheelOffset: wheelItem.wheelOffset)
            let op = SavvyAIModeWheelPhysics.itemOpacity(distance: d)
            if abs(d) < 0.99 {
                XCTFail(".foodie must never pass through center during 0 -> 1 wrap (t=\(t), d=\(d))")
            }
            if d < 0 {
                // Only at t == 0 where d == -2.0; must be completely invisible!
                XCTAssertEqual(op, 0, accuracy: 0.0001)
            }
        }

        // Verify counterexample #3: 2-step flick (`0.1 -> 2.0`) wraps `.planner` (`index = 3`)
        // across the ±2.0 seam while completely invisible, never passing through `d == 0`.
        var plannerItem = SavvyAIModeWheelItem(
            item: .planner,
            wheelOffset: 0.1,
            isSelected: false,
            onSelect: {}
        )
        for step in 0...40 {
            let t = 0.1 + (1.9 * CGFloat(step) / 40.0)
            plannerItem.animatableData = t
            let d = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: plannerItem.item.index, wheelOffset: plannerItem.wheelOffset)
            XCTAssertGreaterThanOrEqual(abs(d), 0.99, ".planner must wrap via ±2.0 seam, never through center (t=\(t), d=\(d))")
        }
    }

    func testWheelMomentumProjectionAndTransitionDirection() {
        // Gentle drag < 0.5 step snaps back to start detent
        XCTAssertEqual(
            SavvyAIModeWheelPhysics.projectedSnapOffset(
                dragStartOffset: 1,
                translationHeight: -12,
                predictedEndTranslationHeight: -14
            ),
            1
        )

        // Drag upward > 0.5 step advances +1 mode
        XCTAssertEqual(
            SavvyAIModeWheelPhysics.projectedSnapOffset(
                dragStartOffset: 0,
                translationHeight: -42,
                predictedEndTranslationHeight: -48
            ),
            1
        )

        // Drag downward > 0.5 step moves -1 mode (wraps to Planner)
        let downSnap = SavvyAIModeWheelPhysics.projectedSnapOffset(
            dragStartOffset: 0,
            translationHeight: 42,
            predictedEndTranslationHeight: 48
        )
        XCTAssertEqual(downSnap, -1)
        XCTAssertEqual(SavvyAIModeWheelPhysics.nearestMode(for: downSnap), .planner)

        // Extreme flick velocity is bounded to <= maxMomentumSteps
        let wildFlick = SavvyAIModeWheelPhysics.projectedSnapOffset(
            dragStartOffset: 0,
            translationHeight: -34,
            predictedEndTranslationHeight: -2000
        )
        XCTAssertLessThanOrEqual(wildFlick, 3)
        XCTAssertGreaterThanOrEqual(wildFlick, 2)

        // Non-finite inputs never produce NaN
        XCTAssertTrue(
            SavvyAIModeWheelPhysics.projectedSnapOffset(
                dragStartOffset: .nan,
                translationHeight: 10,
                predictedEndTranslationHeight: 20
            ).isFinite
        )

        // Circular wrap direction is antisymmetric across reversals
        XCTAssertEqual(SavvyAIModeWheelPhysics.transitionDirection(from: .planner, to: .explore), 1)
        XCTAssertEqual(SavvyAIModeWheelPhysics.transitionDirection(from: .explore, to: .planner), -1)
        XCTAssertEqual(SavvyAIModeWheelPhysics.transitionDirection(from: .explore, to: .date), 1)
        XCTAssertEqual(SavvyAIModeWheelPhysics.transitionDirection(from: .date, to: .explore), -1)
    }

    @MainActor
    func testSavvyAIWelcomeAPIAndSkyContracts() throws {
        XCTAssertEqual(SavvyAISky.starFrameInterval, 1.0 / 60.0, accuracy: 0.0001)
        XCTAssertEqual(SavvyAIWelcome.closeRetractDuration, .milliseconds(150))

        // Verify both legacy 6-arg call site and new 8-arg call site compile cleanly
        struct ProbeHost: View {
            @Namespace private var space
            @State private var mode: SavvyAIMode = .explore
            var body: some View {
                VStack {
                    SavvyAIWelcome(
                        mode: $mode,
                        prompt: "Pick three",
                        namespace: space,
                        onAsk: {},
                        onClose: {},
                        onHistory: nil
                    )
                    SavvyAIWelcome(
                        mode: $mode,
                        prompt: "Pick three",
                        namespace: space,
                        onAsk: {},
                        onClose: {},
                        onHistory: nil,
                        isComposerFocused: true,
                        isRailPresented: false
                    )
                }
            }
        }
        _ = ProbeHost()

        // Source contracts: no `.id(mode)` paired with `.matchedGeometryEffect`, live drag tracking present, no `.clipped()` on ear
        let companionURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyAICompanion.swift")
        let source = try String(contentsOf: companionURL, encoding: .utf8)
        XCTAssertFalse(source.contains(".id(mode)"), "Mode swaps must not recreate a matchedGeometryEffect view with .id(mode)")
        XCTAssertFalse(source.contains(".clipped()"), "Outer concave ear fillets must never be stripped by .clipped()")
        XCTAssertTrue(source.contains(".highPriorityGesture("))
        XCTAssertTrue(source.contains("DragGesture(minimumDistance: 6)"))
        XCTAssertTrue(source.contains(".onChanged {"))
        XCTAssertTrue(source.contains("RightEdgeMorphingEarShape"))
    }
}
#endif
