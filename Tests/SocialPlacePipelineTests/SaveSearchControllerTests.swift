import XCTest
import MapKit
import CoreLocation
import SwiftUI
import UIKit
@testable import SAVE

final class SaveSearchControllerTests: XCTestCase {
    @MainActor
    func testHomeCityReadinessWaitsForSuccessfulOwnerCollection() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        auth.authState = .authenticated(userId: "did:privy:city-loading-owner")
        defer { auth.authState = previous }
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-city-load-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let service = RecordingSupabaseService()
        service.fetchPlacesError = NSError(domain: "test-offline", code: 1)
        let map = MapViewModel(
            supabaseService: service,
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: true
        )
        XCTAssertFalse(map.isSavedCollectionReady)
        await map.loadPlaces()
        XCTAssertFalse(map.isSavedCollectionReady, "A failed fetch cannot prove the selected city was deleted")
        service.fetchPlacesError = nil
        await map.loadPlaces(force: true)
        XCTAssertTrue(map.isSavedCollectionReady)
        XCTAssertTrue(map.places.isEmpty)
        auth.authState = .authenticated(userId: "did:privy:other-city-owner")
        XCTAssertFalse(map.isSavedCollectionReady, "Readiness belongs only to the loaded account session")
    }

    @MainActor
    func testForegroundRetryAfterFailedPlacesLoadMarksCollectionReady() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        auth.authState = .authenticated(userId: "did:privy:city-retry-owner")
        defer { auth.authState = previous }
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-city-retry-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let service = RecordingSupabaseService()
        service.fetchPlacesError = NSError(domain: "test-offline", code: 1)
        let map = MapViewModel(
            supabaseService: service,
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: true
        )
        await map.loadPlaces()
        XCTAssertFalse(map.isSavedCollectionReady, "A failed initial fetch must not mark the collection ready")
        XCTAssertEqual(service.fetchPlacesCalls, 0, "RecordingSupabaseService does not count a thrown fetchPlaces")
        service.fetchPlacesError = nil
        await map.handleSceneDidBecomeActive()
        XCTAssertEqual(service.fetchPlacesCalls, 1)
        XCTAssertTrue(
            map.isSavedCollectionReady,
            "A successful foreground /places retry must mark the collection ready"
        )
        XCTAssertTrue(map.places.isEmpty)
    }

    @MainActor
    func testLocalForegroundReloadAfterFailedVaultReadMarksCollectionReady() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-local-retry-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        try Data("not-json".utf8).write(to: vaultURL)
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        await map.loadPlaces()
        XCTAssertFalse(map.isSavedCollectionReady, "A failed local vault read must not mark the collection ready")
        XCTAssertTrue(map.places.isEmpty)
        try Data("[]".utf8).write(to: vaultURL)
        await map.handleSceneDidBecomeActive()
        XCTAssertTrue(
            map.isSavedCollectionReady,
            "A successful local foreground vault reload must mark the collection ready"
        )
        XCTAssertTrue(map.places.isEmpty)
    }

    @MainActor
    func testReviewNextStepUsesEvidenceWithoutPromotingClues() {
        XCTAssertEqual(SaveReviewNextStep(pending: true, savable: false, address: "", city: nil, missingInfo: []), .pendingAnalysis)
        XCTAssertEqual(SaveReviewNextStep(pending: false, savable: false, address: " ", city: " ", missingInfo: []), .addCity)
        XCTAssertEqual(SaveReviewNextStep(pending: false, savable: false, address: "", city: "Taipei", missingInfo: []), .addAddress)
        XCTAssertEqual(SaveReviewNextStep(pending: false, savable: false, address: "1 Fixture Road", city: nil, missingInfo: []), .locatePlace)
        XCTAssertEqual(SaveReviewNextStep(pending: false, savable: true, address: "1 Fixture Road", city: nil, missingInfo: []), .confirm)
        XCTAssertEqual(SaveReviewNextStep(pending: false, savable: true, address: "1 Fixture Road", city: nil,
            missingInfo: ["Choose the correct map candidate"]), .chooseMatch)
    }

    @MainActor
    func testSavesRowDetailKeepsKnownEvidenceWithNextStep() {
        let savable = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Harbor Oven Pizza",
            address: "Berth 73, San Pedro, Los Angeles, CA 90731",
            city: "Los Angeles",
            latitude: 33.7405,
            longitude: -118.2807,
            evidence: [
                "Source URL: https://www.instagram.com/p/harborovenpizza/",
                "Creator handle: @la.harbor.eats",
            ],
            confidence: 0.84,
            missingInfo: ["User confirmation required"],
            status: "review",
            createdAt: Date(),
            sourceHandle: "la.harbor.eats"
        )
        let savableDetail = SaveReviewCandidateSavesRowDetail(candidate: savable)
        XCTAssertEqual(savableDetail.knownEvidenceEnglish, "From la.harbor.eats")
        XCTAssertEqual(savableDetail.nextStep, .confirm)
        XCTAssertEqual(
            savableDetail.english,
            "From la.harbor.eats. Check the name and address before confirming."
        )
        XCTAssertEqual(
            savableDetail.traditionalChinese,
            "來自 la.harbor.eats。確認前，請核對名稱和地址。"
        )

        let pending = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Unresolved Instagram clue",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: ["Source URL: https://www.instagram.com/reel/UnresolvedClue/"],
            confidence: 0,
            missingInfo: ["Analysis pending"],
            status: "source_only",
            createdAt: Date()
        )
        let pendingDetail = SaveReviewCandidateSavesRowDetail(candidate: pending)
        XCTAssertEqual(pendingDetail.knownEvidenceEnglish, "Source saved; analysis pending")
        XCTAssertEqual(pendingDetail.nextStep, .pendingAnalysis)
        XCTAssertEqual(pendingDetail.english, "Source saved; analysis pending")
        XCTAssertFalse(pendingDetail.english.contains("analysis still needs to finish"))

        let sourceClue = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Caption-only cafe",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: ["Caption: Quiet pour-over near the park"],
            confidence: 0,
            missingInfo: ["Exact place"],
            status: "source_only",
            createdAt: Date()
        )
        let sourceDetail = SaveReviewCandidateSavesRowDetail(candidate: sourceClue)
        XCTAssertEqual(sourceDetail.knownEvidenceEnglish, "Missing exact place")
        XCTAssertEqual(sourceDetail.nextStep, .addCity)
        XCTAssertEqual(
            sourceDetail.english,
            "Missing exact place. Search for this place with a city, address, or map link."
        )

        let addressed = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Named venue",
            address: "1 Fixture Road",
            city: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            evidence: [],
            confidence: 0.7,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        let addressedDetail = SaveReviewCandidateSavesRowDetail(candidate: addressed)
        XCTAssertEqual(addressedDetail.knownEvidenceEnglish, "Taipei")

        let amap = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "柳州肥姨妈大骨螺蛳粉(青大店)",
            address: "金家岭街道香港东路18号6号楼3号1层",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: [
                "Amap POI id: B0FFFAKEQINGDAO",
                "Amap reference coordinates (GCJ-02): 36.064812, 120.421421",
                "Provider map URL: https://uri.amap.com/marker?position=120.421421,36.064812&name=qingdao&src=save",
            ],
            confidence: 0.8,
            missingInfo: ["WGS84 coordinates for the unified Atlas map"],
            status: "review",
            createdAt: Date()
        )
        XCTAssertFalse(amap.hasReliableCoordinates)
        XCTAssertTrue(amap.hasSavableLocation)
        XCTAssertFalse(SaveHomeReviewQueue.isSourceClue(amap))
        let amapDetail = SaveReviewCandidateSavesRowDetail(candidate: amap)
        XCTAssertNotEqual(amapDetail.knownEvidenceEnglish, "Missing exact place")
        XCTAssertEqual(amapDetail.nextStep, .confirm)
        XCTAssertEqual(
            addressedDetail.english,
            "Taipei. Check the name and address before confirming."
        )

        let polluted = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Harbor Oven Pizza",
            address: "Berth 73, San Pedro, Los Angeles, CA 90731",
            city: "Los Angeles",
            latitude: 33.7405,
            longitude: -118.2807,
            evidence: [
                "Source URL: https://www.google.com/maps/place/Harbor+Oven+Pizza/@33.7405,-118.2807,17z/data=!3m1",
                "Creator handle: @la.harbor.eats",
                "Source handle: @la.harbor.eats",
            ],
            confidence: 0.84,
            missingInfo: ["User confirmation required"],
            status: "review",
            createdAt: Date(),
            sourceHandle: "33.7405"
        )
        let pollutedDetail = SaveReviewCandidateSavesRowDetail(candidate: polluted)
        XCTAssertEqual(pollutedDetail.knownEvidenceEnglish, "From la.harbor.eats")
        XCTAssertFalse(pollutedDetail.english.contains("33.7405"))
        XCTAssertTrue(pollutedDetail.english.contains("Check the name and address before confirming."))
    }

    @MainActor
    func testSourceHandleExtractionRejectsMapCoordinateFragments() {
        let mapURL = "https://www.google.com/maps/place/Harbor+Oven+Pizza/@33.7405,-118.2807,17z/data=!3m1"
        XCTAssertNil(SaveSourceHandle.normalized("33.7405"))
        XCTAssertNil(SaveSourceHandle.normalized("@33.7405"))
        XCTAssertNil(SaveSourceHandle.normalized("-118.2807"))
        XCTAssertNil(SaveSourceHandle.normalized("33.7405,-118.2807"))
        XCTAssertEqual(SaveSourceHandle.normalized("12345"), "12345")
        XCTAssertEqual(SaveSourceHandle.normalized("吃货小王"), "吃货小王")
        XCTAssertEqual(SaveSourceHandle.normalized("@台北美食筆記"), "台北美食筆記")
        XCTAssertEqual(SaveSourceHandle.normalized("la.harbor.eats"), "la.harbor.eats")
        XCTAssertEqual(SaveSourceHandle.resolved("33.7405", extracted: "la.harbor.eats"), "la.harbor.eats")

        XCTAssertNil(
            SocialPlaceStructuredHighlights.extracted(from: [mapURL], sourceURL: mapURL).sourceHandle
        )
        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(
                from: [
                    mapURL,
                    "Creator handle: @la.harbor.eats",
                    "Source handle: @la.harbor.eats",
                ],
                sourceURL: mapURL
            ).sourceHandle,
            "la.harbor.eats"
        )

        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Harbor Oven Pizza",
            address: "Berth 73, San Pedro, Los Angeles, CA 90731",
            city: nil,
            latitude: 33.7405,
            longitude: -118.2807,
            evidence: [mapURL],
            confidence: 0.8,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        XCTAssertNil(candidate.sourceHandle)
        XCTAssertFalse(
            SaveReviewCandidateSavesRowDetail(candidate: candidate).english.contains("From 33.7405")
        )
    }

    @MainActor
    func testSourceHandleDecodeKeepsCJKNumericAndCoordinateStorage() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let cjk = try decoder.decode(SaveCardPlace.self, from: sourceHandleFixture("source-handle-cjk-xiaohongshu.json"))
        XCTAssertEqual(cjk.sourceHandle, "吃货小王")
        XCTAssertEqual(SaveSourceHandle.normalized(cjk.sourceHandle), "吃货小王")

        let numeric = try decoder.decode(SaveCardPlace.self, from: sourceHandleFixture("source-handle-numeric-id.json"))
        XCTAssertEqual(numeric.sourceHandle, "12345")
        XCTAssertEqual(SaveSourceHandle.normalized(numeric.sourceHandle), "12345")

        let coordinate = try decoder.decode(SaveCardPlace.self, from: sourceHandleFixture("source-handle-coordinate.json"))
        XCTAssertEqual(coordinate.sourceHandle, "33.7405")
        XCTAssertNil(SaveSourceHandle.normalized(coordinate.sourceHandle))
        XCTAssertEqual(
            SaveSourceHandle.resolved(coordinate.sourceHandle, extracted: "la.harbor.eats"),
            "la.harbor.eats"
        )

        let record = try decoder.decode(SaveMemoryRecord.self, from: sourceHandleFixture("source-handle-cjk-memory-record.json"))
        XCTAssertEqual(record.sourceHandle, "台北美食筆記")
        XCTAssertEqual(SaveSourceHandle.normalized(record.sourceHandle), "台北美食筆記")

        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(
                from: ["Creator handle: @吃货小王"],
                sourceURL: "https://www.xiaohongshu.com/explore/65abc123"
            ).sourceHandle,
            "吃货小王"
        )
        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(from: ["Creator handle: @12345"]).sourceHandle,
            "12345"
        )
        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(
                from: ["Creator handle: @抖音探店王"],
                sourceURL: "https://www.douyin.com/video/734001122233"
            ).sourceHandle,
            "抖音探店王"
        )
        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(
                from: ["Creator handle: @204912345678"],
                sourceURL: "https://www.douyin.com/video/734001122233"
            ).sourceHandle,
            "204912345678"
        )
        XCTAssertEqual(
            PendingReviewCandidate(
                candidateName: "夜市小吃",
                address: "",
                category: "food",
                sourceURL: "https://www.douyin.com/video/734001122233",
                sourceText: "Creator handle: @抖音探店王",
                evidence: ["Creator handle: @抖音探店王"],
                confidence: 0.7,
                missingInfo: [],
                savedAt: Date(),
                sourceHandle: "抖音探店王"
            ).sourceHandle,
            "抖音探店王"
        )
        XCTAssertEqual(
            SocialPlaceStructuredHighlights.extracted(
                from: ["Caption: saved from @台北美食筆記 tonight"]
            ).sourceHandle,
            "台北美食筆記"
        )

        let mapURL = "https://www.google.com/maps/place/Harbor+Oven+Pizza/@33.7405,-118.2807,17z/data=!3m1"
        let pending = PendingReviewCandidate(
            candidateName: "Harbor Oven Pizza",
            address: "",
            category: "food",
            latitude: 33.7405,
            longitude: -118.2807,
            sourceURL: mapURL,
            sourceText: "Creator handle: @la.harbor.eats\n\(mapURL)",
            evidence: [
                "Source URL: \(mapURL)",
                "Verified coordinates: 33.7405, -118.2807"
            ],
            confidence: 0.84,
            missingInfo: ["User confirmation required"],
            savedAt: Date()
        )
        XCTAssertEqual(pending.sourceHandle, "la.harbor.eats")

        let encodedCJK = try JSONEncoder().encode(PendingReviewCandidate(
            candidateName: "大安手冲",
            address: "Taipei",
            category: "food",
            sourceURL: "https://www.xiaohongshu.com/explore/65abc123",
            sourceText: "Creator handle: @吃货小王",
            evidence: ["Creator handle: @吃货小王"],
            confidence: 0.7,
            missingInfo: [],
            savedAt: Date(),
            sourceHandle: "吃货小王"
        ))
        let decodedCJK = try JSONDecoder().decode(PendingReviewCandidate.self, from: encodedCJK)
        XCTAssertEqual(decodedCJK.sourceHandle, "吃货小王")
    }

    @MainActor
    func testLegacyDecodeBackfillsHandleFromEvidenceWithoutOverwritingExplicit() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let labeledCard = try decoder.decode(
            SaveCardPlace.self,
            from: sourceHandleFixture("source-handle-legacy-labeled.json")
        )
        XCTAssertEqual(labeledCard.sourceHandle, "la.harbor.eats")

        let coordinateCard = try decoder.decode(
            SaveCardPlace.self,
            from: sourceHandleFixture("source-handle-legacy-coordinates.json")
        )
        XCTAssertNil(coordinateCard.sourceHandle)

        let labeledRecord = try decoder.decode(
            SaveMemoryRecord.self,
            from: sourceHandleFixture("source-handle-legacy-memory-labeled.json")
        )
        XCTAssertEqual(labeledRecord.sourceHandle, "la.harbor.eats")

        let coordinateRecord = try decoder.decode(
            SaveMemoryRecord.self,
            from: sourceHandleFixture("source-handle-legacy-memory-coordinates.json")
        )
        XCTAssertNil(coordinateRecord.sourceHandle)

        let pendingJSON = """
        {
          "candidateName": "Harbor Oven Pizza",
          "address": "Berth 73, San Pedro, Los Angeles, CA 90731",
          "category": "food",
          "sourceURL": "https://www.instagram.com/p/harborovenpizza/",
          "sourceText": "Creator handle: @la.harbor.eats",
          "evidence": ["Creator handle: @la.harbor.eats"],
          "confidence": 0.84,
          "missingInfo": ["User confirmation required"],
          "savedAt": 1700000000
        }
        """.data(using: .utf8)!
        let pending = try JSONDecoder().decode(PendingReviewCandidate.self, from: pendingJSON)
        XCTAssertEqual(pending.sourceHandle, "la.harbor.eats")

        let pendingCoordsJSON = """
        {
          "candidateName": "Harbor Oven Pizza",
          "address": "",
          "category": "food",
          "sourceURL": "https://www.google.com/maps/place/Harbor+Oven+Pizza/@33.7405,-118.2807,17z/data=!3m1",
          "evidence": [
            "Source URL: https://www.google.com/maps/place/Harbor+Oven+Pizza/@33.7405,-118.2807,17z/data=!3m1",
            "Verified coordinates: 33.7405, -118.2807"
          ],
          "confidence": 0.84,
          "missingInfo": ["User confirmation required"],
          "savedAt": 1700000000
        }
        """.data(using: .utf8)!
        let pendingCoords = try JSONDecoder().decode(PendingReviewCandidate.self, from: pendingCoordsJSON)
        XCTAssertNil(pendingCoords.sourceHandle)

        let candidateJSON = """
        {
          "id": "4c8e2a71-6b0d-4f3a-9e55-2d1b8c0a7f44",
          "name": "Harbor Oven Pizza",
          "address": "Berth 73, San Pedro, Los Angeles, CA 90731",
          "evidence": ["Creator handle: @la.harbor.eats"],
          "missingInfo": [],
          "status": "review",
          "createdAt": 1700000000
        }
        """.data(using: .utf8)!
        let candidate = try JSONDecoder().decode(PlaceReviewCandidate.self, from: candidateJSON)
        XCTAssertEqual(candidate.sourceHandle, "la.harbor.eats")

        let explicitCoordinate = try decoder.decode(
            SaveCardPlace.self,
            from: sourceHandleFixture("source-handle-coordinate.json")
        )
        XCTAssertEqual(explicitCoordinate.sourceHandle, "33.7405")
        XCTAssertNil(SaveSourceHandle.normalized("https://www.xiaohongshu.com/user/profile/12345"))
        XCTAssertNil(SaveSourceHandle.normalized("www.douyin.com/user/204912345678"))
    }

    private func sourceHandleFixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(name)
        return try Data(contentsOf: url)
    }

    @MainActor
    func testReviewSourceReceiptPresentationKeepsXiaohongshuProvenance() throws {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Taipei cafe clue",
            address: "",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: [
                "Corroboration URL: https://maps.google.com/?q=Da%27an+Forest+Park",
                "Source URL: https://www.xiaohongshu.com/explore/65abc123",
                "Creator handle: @taipei.cafe.hop",
                "Caption: Quiet pour-over cafe near Da'an Forest Park",
                "Evidence tier: source only",
            ],
            confidence: 0.42,
            missingInfo: ["Verified address", "Verified coordinates"],
            status: "source_only",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let presentation = ReviewSourceReceiptPresentation(candidate: candidate)

        XCTAssertEqual(presentation.sourcePlatform, .xiaohongshu)
        XCTAssertEqual(presentation.domain, "xiaohongshu.com")
        XCTAssertEqual(presentation.handle, "@taipei.cafe.hop")
        XCTAssertEqual(presentation.summary, "Quiet pour-over cafe near Da'an Forest Park")
        XCTAssertEqual(presentation.sourceURL?.absoluteString, "https://www.xiaohongshu.com/explore/65abc123")
    }

    @MainActor
    func testReviewSourceReceiptPresentationIgnoresAmbiguousDerivedContent() {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Soba clue",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: [
                "Source URL: https://www.instagram.com/reel/example/",
                "Venue handle: @tokyo.noodles",
                "Location clue: Shibuya",
                "Address clue: 1-2-3 Jingumae",
                "Diagnostic: parser guessed a cafe",
            ],
            confidence: nil,
            missingInfo: ["Exact place"],
            status: "source_only",
            createdAt: Date(),
            placeHighlights: ["Handmade soba and a quiet courtyard"],
            sourceHandle: "tokyo.noodles"
        )

        let presentation = ReviewSourceReceiptPresentation(candidate: candidate)

        XCTAssertEqual(presentation.sourcePlatform, .instagram)
        XCTAssertEqual(presentation.domain, "instagram.com")
        XCTAssertNil(presentation.handle)
        XCTAssertNil(presentation.summary)
    }

    @MainActor
    func testReviewSourceReceiptPresentationUsesExplicitSourceFieldsAndCapsSummary() {
        let longCaption = String(repeating: "a", count: 180)
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Cafe clue",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: [
                "Source handle: taipei.cafe.hop",
                "Caption snippet: \(longCaption)",
            ],
            confidence: nil,
            missingInfo: ["Exact place"],
            status: "source_only",
            createdAt: Date()
        )

        let presentation = ReviewSourceReceiptPresentation(candidate: candidate)

        XCTAssertNil(presentation.sourceURL)
        XCTAssertEqual(presentation.sourcePlatform, .other)
        XCTAssertNil(presentation.domain)
        XCTAssertEqual(presentation.handle, "@taipei.cafe.hop")
        XCTAssertEqual(presentation.summary?.count, 148)
        XCTAssertTrue(presentation.summary?.hasSuffix("…") == true)
    }

    @MainActor
    func testFollowedFriendDecodesPublicProfileProjection() throws {
        let data = Data(#"{"items":[{"id":"follow-1","displayName":"Memo Friend","handle":"memo-friend","avatarUrl":null}],"nextCursor":"cursor-2"}"#.utf8)
        let page = try JSONDecoder().decode(SaveFollowedFriendsPage.self, from: data)
        let friend = try XCTUnwrap(page.items.first)

        XCTAssertEqual(friend.id, "follow-1")
        XCTAssertEqual(friend.displayName, "Memo Friend")
        XCTAssertEqual(friend.handleLabel, "@memo-friend")
        XCTAssertEqual(page.nextCursor, "cursor-2")
    }

    @MainActor
    func testFollowedFriendsPathSafelyEncodesSearchAndCursor() throws {
        let path = SupabaseService.followedFriendsPath(
            query: "Amy & 李",
            cursor: "cursor+/=value",
            limit: 80
        )
        let components = try XCTUnwrap(URLComponents(string: path))
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })

        XCTAssertEqual(components.path, "/v0/follows")
        XCTAssertEqual(values["q"], "Amy & 李")
        XCTAssertEqual(values["cursor"], "cursor+/=value")
        XCTAssertEqual(values["limit"], "50")
    }

    @MainActor
    func testPlaceActionResolutionIsStateSafe() {
        let weakCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Unverified brunch reel",
            address: "",
            city: "Irvine",
            latitude: nil,
            longitude: nil,
            evidence: ["Source clue only"],
            confidence: 0.42,
            missingInfo: ["Verified address", "Verified coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let weakAction = SavePlaceActionResolution(candidate: weakCandidate)

        XCTAssertEqual(weakAction.kind, .runRecovery)
        XCTAssertEqual(weakAction.title, "Find exact place")
        XCTAssertFalse(weakAction.confirmsMapStamp)

        let staleSavePlaceCandidate = SaveSearchResult(
            id: UUID().uuidString,
            objectType: .pendingCandidate,
            userState: .waitingReview,
            title: "Unverified brunch reel",
            subtitle: "Irvine",
            statusLabel: "Review Candidate",
            sourceURL: "https://www.instagram.com/reel/example",
            sourcePlatform: .instagram,
            category: .cafe,
            cityOrArea: "Irvine",
            latitude: nil,
            longitude: nil,
            rating: nil,
            reviewCount: nil,
            confidence: 0.42,
            missingInfo: ["Verified address", "Verified coordinates"],
            evidence: ["Source clue only"],
            recoveryQueries: ["Unverified brunch reel Irvine"],
            createdAt: Date(),
            canRunRecovery: true,
            isRecommendationShell: false,
            primaryAction: .savePlace
        )
        let staleAction = SavePlaceActionResolution(result: staleSavePlaceCandidate)

        XCTAssertEqual(staleAction.kind, .runRecovery)
        XCTAssertFalse(staleAction.confirmsMapStamp)

        let mapReadyCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Quarter Sheets",
            address: "1305 Portia St",
            city: "Los Angeles",
            latitude: 34.083,
            longitude: -118.254,
            evidence: ["Google Places match", "Verified coordinates"],
            confidence: 0.86,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )
        let mapReadyAction = SavePlaceActionResolution(candidate: mapReadyCandidate)

        XCTAssertEqual(mapReadyAction.kind, .confirmMapStamp)
        XCTAssertEqual(mapReadyAction.title, "Confirm Map Stamp")
        XCTAssertTrue(mapReadyAction.confirmsMapStamp)

        let savedPlace = place(
            name: "Saved Cafe",
            address: "Irvine, CA",
            category: .cafe
        )
        let savedAction = SavePlaceActionResolution(place: savedPlace)
        XCTAssertEqual(savedAction.kind, .recommendOrder)
    }

    @MainActor
    func testSavePlaceDrawerPresentationMapsCoreStates() {
        let savedPlace = place(
            name: "Bright Coffee Bar",
            address: "Irvine, CA",
            category: .cafe
        )
        let savedPresentation = SavePlaceDrawerPresentation(place: savedPlace)

        XCTAssertEqual(savedPresentation.state, .mapStamp)
        XCTAssertEqual(savedPresentation.eyebrow, "Map Stamp · From your Savvy")
        XCTAssertEqual(savedPresentation.trustLine, "Saved to your place memory.")
        XCTAssertEqual(savedPresentation.primaryActionTitle, "What should I order?")

        let reviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Quarter Sheets",
            address: "1305 Portia St",
            city: "Los Angeles",
            latitude: 34.083,
            longitude: -118.254,
            evidence: ["Google Places match"],
            confidence: 0.86,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )
        let reviewPresentation = SavePlaceDrawerPresentation(reviewCandidate: reviewCandidate)

        XCTAssertEqual(reviewPresentation.state, .reviewCandidate)
        XCTAssertEqual(reviewPresentation.eyebrow, "Review Candidate · Check before saving")
        XCTAssertEqual(reviewPresentation.trustLine, "Savvy found a likely place. Review the evidence before stamping it to your map.")
        XCTAssertEqual(reviewPresentation.primaryActionTitle, "Confirm Map Stamp")

        let sourceClue = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Brunch reel",
            address: "",
            city: "Irvine",
            latitude: nil,
            longitude: nil,
            evidence: ["Instagram source clue"],
            confidence: 0.42,
            missingInfo: ["Confirm address", "Confirm coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let cluePresentation = SavePlaceDrawerPresentation(reviewCandidate: sourceClue)

        XCTAssertEqual(cluePresentation.state, .clue)
        XCTAssertEqual(cluePresentation.eyebrow, "Clue · Needs exact place")
        XCTAssertEqual(cluePresentation.trustLine, "Savvy found a source, but not enough proof for a place yet.")
        XCTAssertEqual(cluePresentation.primaryActionTitle, "Find exact place")

        let orderDraftPresentation = SavePlaceDrawerPresentation.menuOrderDraft(
            title: "Bright Coffee Bar",
            contextLine: "Saved coffee place from your map memory."
        )

        XCTAssertEqual(orderDraftPresentation.state, .menuOrderDraft)
        XCTAssertEqual(orderDraftPresentation.eyebrow, "Order draft · From your Savvy")
        XCTAssertEqual(orderDraftPresentation.primaryActionTitle, "Draft order idea")
    }

    @MainActor
    func testSavePlaceDrawerPresentationLabelsUnsavedMapCandidatesSeparately() {
        let candidate = SaveMapCandidate(
            title: "Costco Wholesale",
            subtitle: "Selected on map",
            latitude: 33.69,
            longitude: -117.83,
            category: .shopping,
            distanceMeters: 1_700,
            evidence: ["Apple Maps POI"]
        )

        let presentation = SavePlaceDrawerPresentation(mapCandidate: candidate)

        XCTAssertEqual(presentation.state, .unsavedMapCandidate)
        XCTAssertEqual(presentation.eyebrow, "Public discovery · Not saved yet")
        XCTAssertEqual(presentation.primaryActionTitle, "Save this place")
        XCTAssertTrue(presentation.contextLine.contains("Shopping"))
        XCTAssertTrue(presentation.contextLine.contains("1.7 km away"))
        XCTAssertFalse(presentation.trustLine.contains("Map Stamp"))
    }

    @MainActor
    func testSavedPlaceMatchesUnderlyingMapPOI() {
        let savedPlace = place(
            name: "Bright Coffee Bar",
            address: "Irvine, CA",
            category: .cafe,
            latitude: 33.6849,
            longitude: -117.8262
        )

        XCTAssertTrue(savedPlace.matchesMapFeature(
            title: "Bright Coffee Bar",
            coordinate: CLLocationCoordinate2D(latitude: 33.68491, longitude: -117.82619)
        ))
        XCTAssertFalse(savedPlace.matchesMapFeature(
            title: "Different Coffee",
            coordinate: CLLocationCoordinate2D(latitude: 33.6858, longitude: -117.8262)
        ))
    }

    @MainActor
    func testMapCandidateKeepsMultipleBusinessPhotosForPreview() {
        let candidate = SaveMapCandidate(
            title: "Bright Coffee Bar",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            photoURL: "https://example.com/photo-1.jpg",
            businessPhotoURLs: [
                "https://example.com/photo-1.jpg",
                "https://example.com/photo-2.jpg",
                "https://example.com/photo-3.jpg"
            ]
        )

        XCTAssertEqual(candidate.businessPhotoURLStrings, [
            "https://example.com/photo-1.jpg",
            "https://example.com/photo-2.jpg",
            "https://example.com/photo-3.jpg"
        ])
    }

    @MainActor
    func testCategoryInferenceUsesPOIAndAvoidsSubstringFalsePositives() {
        XCTAssertEqual(PlaceCategory.inferred(from: "Heritage Barbecue Chicken"), .food)
        XCTAssertEqual(PlaceCategory.inferred(from: "Bright Barber Shop"), .shopping)
        XCTAssertEqual(PlaceCategory.inferred(from: "Disneyland Park"), .attraction)
        XCTAssertEqual(
            PlaceCategory.inferredMapCategory(
                title: "Kung Fu Foot Massage",
                subtitle: "Westminster, CA",
                pointOfInterestCategory: "MKPOICategorySpa",
                fallback: .food
            ),
            .shopping
        )
        XCTAssertEqual(
            PlaceCategory.inferredMapCategory(
                title: "Sushi Gen",
                subtitle: "Little Tokyo",
                pointOfInterestCategory: "MKPOICategoryRestaurant",
                fallback: .attraction
            ),
            .food
        )
    }

    @MainActor
    func testChineseMilkTeaQueryUnderstandsCafeDrinkIntent() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "今天想喝奶茶",
            places: [
                place(
                    name: "Sunright Tea Studio",
                    address: "Irvine, CA",
                    category: .cafe,
                    note: "Brown sugar boba and milk tea"
                ),
                place(name: "Sushi Gen", address: "Los Angeles, CA", category: .food)
            ],
            localRecords: []
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Sunright Tea Studio"])
        XCTAssertEqual(response.fromYourSave.results.first?.category, .cafe)
        XCTAssertEqual(response.newRecommendations.results.count, 0)
    }

    @MainActor
    func testMilkTeaQueryMatchesSavedBobaEvidenceBeforeGenericCafe() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "milk tea",
            places: [
                place(name: "Generic Coffee", address: "Taipei, Taiwan", category: .cafe),
                place(
                    name: "Half and Half Tea Express",
                    address: "San Gabriel, CA",
                    category: .cafe,
                    extractedDishes: ["honey boba", "milk tea"]
                )
            ],
            localRecords: []
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Half and Half Tea Express"])
        XCTAssertTrue(response.fromYourSave.results.first?.evidence.contains { $0.contains("milk tea") } == true)
    }

    @MainActor
    func testHotPotQueryRequiresSpecificHotPotEvidence() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "推薦我附近火鍋",
            places: [
                place(
                    name: "Generic Dinner",
                    address: "Irvine, CA",
                    category: .food,
                    note: "Modern American dinner"
                ),
                place(
                    name: "Happy Lamb Hot Pot",
                    address: "Irvine, CA",
                    category: .food,
                    note: "Mongolian hot pot"
                )
            ],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Fonda Moderna",
                    subtitle: "1705 Flight Way, Tustin, CA",
                    latitude: 33.6846,
                    longitude: -117.8265,
                    category: .food,
                    rating: 4.4,
                    reviewCount: 200,
                    distanceMeters: 520,
                    evidence: ["Google Places result", "Search: hot pot"]
                ),
                SaveMapCandidate(
                    title: "All That Shabu",
                    subtitle: "Irvine, CA",
                    latitude: 33.6848,
                    longitude: -117.8266,
                    category: .food,
                    rating: 4.7,
                    reviewCount: 800,
                    distanceMeters: 700,
                    evidence: ["Google Places result", "Search: hot pot"]
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Happy Lamb Hot Pot"])
        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["All That Shabu"])
        XCTAssertFalse(response.fromYourSave.results.map(\.title).contains("Generic Dinner"))
        XCTAssertFalse(response.newRecommendations.results.map(\.title).contains("Fonda Moderna"))
        XCTAssertEqual(controller.specialtyMapCandidateQuery(for: "推薦我附近火鍋"), "hot pot")
    }

    @MainActor
    func testNewRecommendationQueryShowsUnsavedShellWhenNoSavedMatch() throws {
        let controller = SaveSearchController()
        let response = controller.search(query: "推薦新的奶茶店", places: [], localRecords: [])

        XCTAssertEqual(response.fromYourSave.results.count, 0)
        let shell = try XCTUnwrap(response.newRecommendations.results.first)
        XCTAssertEqual(shell.objectType, .newRecommendation)
        XCTAssertEqual(shell.userState, .unsaved)
        XCTAssertEqual(shell.category, .cafe)
        XCTAssertTrue(shell.isRecommendationShell)
        XCTAssertTrue(shell.evidence.contains { $0.contains("no map pin or saved memory") })
    }

    @MainActor
    func testCoffeeCravingQueryReturnsNearbyUnsavedCafeCandidate() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "找附近新的咖啡廳",
            places: [],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Quiet Coffee",
                    subtitle: "Irvine, CA",
                    latitude: 33.6846,
                    longitude: -117.8265,
                    category: .cafe,
                    rating: 4.2,
                    reviewCount: 80,
                    sourceURL: "https://maps.google.com/?q=Quiet+Coffee",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map"]
                ),
                SaveMapCandidate(
                    title: "Bright Coffee Bar",
                    subtitle: "Irvine, CA",
                    latitude: 33.6849,
                    longitude: -117.8262,
                    category: .cafe,
                    rating: 4.8,
                    reviewCount: 1200,
                    sourceURL: "https://maps.google.com/?q=Bright+Coffee+Bar",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map"]
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.count, 0)
        XCTAssertEqual(response.newRecommendations.results.first?.title, "Bright Coffee Bar")
        XCTAssertEqual(response.newRecommendations.results.first?.objectType, .mapVisibleUnsavedPlace)
        XCTAssertEqual(response.newRecommendations.results.first?.primaryAction, .savePlace)
        XCTAssertEqual(response.newRecommendations.results.first?.rating, 4.8)
        XCTAssertEqual(response.newRecommendations.results.first?.reviewCount, 1200)
    }

    @MainActor
    func testMapCandidatePreparationRecognizesPlaceSearchIntent() {
        let controller = SaveSearchController()

        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "附近咖啡廳"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "咖啡廳"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "餐廳"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "我想找餐廳"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "find restaurants"))
        XCTAssertFalse(controller.shouldPrepareMapCandidates(for: "New York"))
        XCTAssertFalse(controller.shouldPrepareMapCandidates(for: "date night"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "A Cheng Goose"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "search A Cheng Goose"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "A Cheng Goose No. 105號 Jilin Rd Zhongshan District"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "Aki matcha bar"))
        XCTAssertEqual(controller.exactMapCandidateQuery(for: "search A Cheng Goose"), "A Cheng Goose")
        XCTAssertEqual(controller.exactMapCandidateQuery(for: "Aki matcha bar"), "Aki matcha bar")
        XCTAssertEqual(controller.exactMapCandidateQuery(for: "A Cheng Goose No. 105號 Jilin Rd Zhongshan District"), "A Cheng Goose No. 105號 Jilin Rd Zhongshan District")
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "Search nearby unsaved cafes"))
        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "找附近新的咖啡廳"))
        XCTAssertEqual(controller.mapCandidateCategories(for: "咖啡廳"), [.cafe])
        XCTAssertEqual(controller.mapCandidateCategories(for: "search nearby unsaved candidates for 我今天想喝咖啡推薦一家"), [.cafe])
    }

    @MainActor
    func testNearbyCafeRecommendationIsSavedFirstBeforeUnsavedSearch() {
        let controller = SaveSearchController()

        XCTAssertTrue(controller.shouldPrepareMapCandidates(for: "推薦我附近咖啡"))
        XCTAssertFalse(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "推薦我附近咖啡"))
        XCTAssertFalse(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "附近咖啡廳"))

        XCTAssertTrue(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "search nearby unsaved cafes"))
        XCTAssertTrue(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "找附近新的咖啡廳"))
    }

    @MainActor
    func testDrawerRegularRecommendationPreparesPublicCandidatesWithoutPublicOnlyIntent() {
        let drawer = AIDrawerViewModel(groundedAnswerClient: nil)

        XCTAssertTrue(drawer.shouldPrepareMapCandidates(for: "推薦我咖啡廳"))
        XCTAssertFalse(drawer.shouldSearchNearbyUnsavedCandidates(for: "推薦我咖啡廳"))
    }

    @MainActor
    func testPlainCafeSearchReturnsSavedAndUnsavedCandidatesWhenPrepared() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "咖啡廳",
            places: [
                place(
                    name: "Saved Coffee",
                    address: "Irvine, CA",
                    category: .cafe
                )
            ],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Unsaved Coffee",
                    subtitle: "Irvine, CA",
                    latitude: 33.6846,
                    longitude: -117.8265,
                    category: .cafe,
                    rating: 4.6,
                    reviewCount: 420,
                    sourceURL: "https://maps.apple.com/?q=Unsaved+Coffee",
                    sourcePlatform: .other,
                    photoURL: "https://example.com/coffee.jpg",
                    distanceMeters: 350,
                    evidence: ["Apple Maps result", "Search: coffee"]
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Saved Coffee"])
        XCTAssertEqual(response.fromYourSave.results.first?.userState.displayName, "Saved")
        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Unsaved Coffee"])
        XCTAssertEqual(response.newRecommendations.results.first?.objectType, .mapVisibleUnsavedPlace)
        XCTAssertEqual(response.newRecommendations.results.first?.userState, .unsaved)
        XCTAssertEqual(response.newRecommendations.results.first?.photoURL, "https://example.com/coffee.jpg")
        XCTAssertEqual(response.newRecommendations.results.first?.distanceLabel, "350 m away")
        XCTAssertTrue(response.assistantMessage?.contains("Saved") == true)
        XCTAssertTrue(response.assistantMessage?.contains("unsaved") == true)
        XCTAssertEqual(response.resolvedAgentAnswer?.source, .deterministic)
        XCTAssertEqual(
            response.resolvedAgentAnswer?.grounding.allowedResultIDs,
            response.fromYourSave.results.map(\.id) + response.newRecommendations.results.map(\.id)
        )
        XCTAssertEqual(SharedPlaceData.from(result: try XCTUnwrap(response.newRecommendations.results.first))?.photoURLs, ["https://example.com/coffee.jpg"])
    }

    @MainActor
    func testDrawerResetClearsPreparedMapCandidates() {
        let drawer = AIDrawerViewModel()
        drawer.query = "咖啡廳"
        drawer.mapCandidates = [
            SaveMapCandidate(
                title: "Unsaved Coffee",
                subtitle: "Irvine, CA",
                latitude: 33.6846,
                longitude: -117.8265,
                category: .cafe
            )
        ]

        drawer.reset()

        XCTAssertEqual(drawer.drawerState, .idle)
        XCTAssertEqual(drawer.query, "")
        XCTAssertTrue(drawer.mapCandidates.isEmpty)
    }

    @MainActor
    func testDrawerNearbyRecommendationUsesGroundedAnswerClient() async {
        let client = StubGroundedAnswerClient(answer: "I would pick Saved Coffee because it matches your saved cafe memory. What budget are you thinking?")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let savedPlace = place(
            name: "Saved Coffee",
            address: "1 Main St, Irvine, CA",
            category: .cafe
        )
        drawer.places = [savedPlace]
        drawer.query = "coffee"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(response.agentAnswer?.message, client.answer)
        XCTAssertEqual(response.agentAnswer?.source, .groundedLLM)
        XCTAssertEqual(response.agentAnswer?.grounding.allowedResultIDs, ["place-\(savedPlace.id.uuidString)"])
        XCTAssertEqual(client.requests.map(\.query), ["coffee"])
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["place-\(savedPlace.id.uuidString)"])
    }

    @MainActor
    func testDrawerPublicOnlyNearbyRecommendationKeepsDeterministicAnswerAndList() async {
        let client = StubGroundedAnswerClient(answer: "Bad Gemini one-place answer")
        let drawer = AIDrawerViewModel(
            locationService: StubAIDrawerLocationProvider(
                currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265)
            ),
            groundedAnswerClient: client
        )
        drawer.places = []
        drawer.mapCandidates = [
            SaveMapCandidate(
                title: "Tea Maru - Housemade Boba",
                subtitle: "Santa Ana, CA",
                latitude: 33.6900,
                longitude: -117.8200,
                category: .cafe,
                rating: 3.6,
                reviewCount: 37,
                distanceMeters: 1_100,
                evidence: ["Google Places result", "Search: boba milk tea"]
            ),
            SaveMapCandidate(
                title: "Omomo Tea Shoppe",
                subtitle: "Irvine, CA",
                latitude: 33.6920,
                longitude: -117.8190,
                category: .cafe,
                rating: 4.5,
                reviewCount: 1_200,
                distanceMeters: 1_800,
                evidence: ["Google Places result", "boba milk tea"]
            )
        ]
        drawer.query = "推薦我附近奶茶"

        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertTrue(client.requests.isEmpty)
        XCTAssertEqual(response.resolvedAgentAnswer?.source, .deterministic)
        XCTAssertTrue(response.assistantMessage?.contains("下面找到 2 個附近公開選項") == true)
        XCTAssertFalse(response.assistantMessage?.contains("Tea Maru") == true)
        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Omomo Tea Shoppe", "Tea Maru - Housemade Boba"])
    }

    @MainActor
    func testPublicDiscoveryRankingPrefersQualityBeforeRawDistance() {
        let service = SaveLocationIntentRecommendationService()
        let response = service.recommendationSearchResponse(
            for: "推薦我附近奶茶",
            places: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Near Low Rated Boba",
                    subtitle: "Santa Ana, CA",
                    latitude: 33.6900,
                    longitude: -117.8200,
                    category: .cafe,
                    rating: 3.6,
                    reviewCount: 37,
                    distanceMeters: 500,
                    evidence: ["boba milk tea"]
                ),
                SaveMapCandidate(
                    title: "Better Boba",
                    subtitle: "Irvine, CA",
                    latitude: 33.6920,
                    longitude: -117.8190,
                    category: .cafe,
                    rating: 4.5,
                    reviewCount: 1_200,
                    distanceMeters: 1_800,
                    evidence: ["boba milk tea"]
                )
            ],
            currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265),
            outputLanguage: .traditionalChinese
        )

        XCTAssertEqual(response?.newRecommendations.results.map(\.title), ["Better Boba", "Near Low Rated Boba"])
        XCTAssertTrue(response?.assistantMessage?.contains("下面找到 2 個附近公開選項") == true)
    }

    @MainActor
    func testDrawerExactSavedPlaceSearchFiltersPinsWithoutAI() async {
        let client = StubGroundedAnswerClient(answer: "Invented public answer.")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let saved = place(
            name: "Rise Bagels",
            address: "Irvine, CA",
            category: .cafe
        )
        drawer.places = [saved]
        drawer.mapCandidates = [
            SaveMapCandidate(
                title: "Public Bagel Shop",
                subtitle: "Irvine, CA",
                latitude: 33.6846,
                longitude: -117.8265,
                category: .cafe,
                evidence: ["Visible on public map"]
            )
        ]
        drawer.query = "Rise Bagels"

        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected grounded saved search results")
        }
        XCTAssertEqual(client.requests.count, 0)
        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Rise Bagels"])
        XCTAssertTrue(response.newRecommendations.results.isEmpty)
        XCTAssertEqual(drawer.mapAction?.type, .filterPins)
        XCTAssertEqual(drawer.mapAction?.placeIds, [saved.id.uuidString])
    }

    @MainActor
    func testDrawerUsesLLMParsedIntentWhenDeterministicParserMissesCategory() async {
        let parsedIntent = SaveSearchIntent(
            rawText: "where should i go for a hearty morning meal nearby",
            normalizedText: "where should i go for a hearty morning meal nearby",
            kind: .categoryRecommendation,
            requiredCategories: [.food],
            optionalCategories: [],
            locationMode: .currentLocation(radiusMeters: 2_000),
            sourceScope: .savedFirstAllowPublicFallback,
            mustMatchCategory: true,
            mustMatchLocation: true,
            confidence: 0.84,
            unsupportedCategoryLabel: nil,
            categoryNeedles: ["brunch"]
        )
        let client = StubGroundedAnswerClient(
            answer: "I would pick Saved Brunch because it is nearby and already in your Savvy memory.",
            parsedIntent: parsedIntent
        )
        let drawer = AIDrawerViewModel(
            locationService: StubAIDrawerLocationProvider(
                currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265)
            ),
            groundedAnswerClient: client
        )
        let brunch = place(
            name: "Saved Brunch",
            address: "1 Main St, Irvine, CA",
            category: .food,
            latitude: 33.6848,
            longitude: -117.8267
        )
        let cafe = place(
            name: "Saved Coffee",
            address: "2 Main St, Irvine, CA",
            category: .cafe,
            latitude: 33.6847,
            longitude: -117.8266
        )
        drawer.places = [cafe, brunch]
        drawer.query = "where should i go for a hearty morning meal nearby"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(client.intentRequests.map(\.query), ["where should i go for a hearty morning meal nearby"])
        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Saved Brunch"])
        XCTAssertFalse(response.fromYourSave.results.map(\.title).contains("Saved Coffee"))
        XCTAssertEqual(response.agentAnswer?.source, .groundedLLM)
        XCTAssertEqual(client.requests.first?.intent.requiredCategories, [.food])
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["place-\(brunch.id.uuidString)"])
    }

    @MainActor
    func testDrawerPlansTripFromSavedMapStampsBeforeSearchResults() async {
        let drawer = AIDrawerViewModel(
            aiService: SaveAIService(apiKey: ""),
            groundedAnswerClient: nil
        )
        let taco = place(
            name: "Los Angeles Taco",
            address: "Los Angeles, CA",
            category: .food,
            latitude: 34.0522,
            longitude: -118.2437
        )
        let coffee = place(
            name: "LA Coffee",
            address: "Los Angeles, CA",
            category: .cafe,
            latitude: 34.0450,
            longitude: -118.2500
        )
        drawer.places = [taco, coffee]
        drawer.query = "幫我規劃 LA 兩天行程"

        await drawer.submit()

        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected trip planning response, not search results")
        }
        XCTAssertEqual(response.componentType, .tripItinerary)
        XCTAssertEqual(response.mapAction?.type, .showRoute)
        XCTAssertEqual(Set(response.placeIds), Set([taco.id.uuidString, coffee.id.uuidString]))

        drawer.returnToCommands()

        XCTAssertEqual(drawer.drawerState, .idle)
        XCTAssertEqual(drawer.mapAction?.type, .resetPins)
    }

    @MainActor
    func testTripPublicDiscoveryUsesScopedTripAnchorBeforeCurrentLocation() async throws {
        let mapSearch = RecordingMapCandidateSearchService(candidates: [
            SaveMapCandidate(
                id: "public-la-activity",
                title: "Griffith Observatory",
                subtitle: "Los Angeles, CA",
                latitude: 34.1184,
                longitude: -118.3004,
                category: .attraction
            )
        ])
        let drawer = AIDrawerViewModel(
            aiService: SaveAIService(apiKey: ""),
            locationService: StubAIDrawerLocationProvider(currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265)),
            mapCandidateSearchService: mapSearch,
            groundedAnswerClient: nil
        )
        drawer.places = [
            place(
                name: "Los Angeles Taco",
                address: "Los Angeles, CA",
                category: .food,
                latitude: 34.0522,
                longitude: -118.2437
            ),
            place(
                name: "LA Coffee",
                address: "Los Angeles, CA",
                category: .cafe,
                latitude: 34.0450,
                longitude: -118.2500
            )
        ]
        drawer.query = "幫我規劃 LA 兩天行程"

        await drawer.submit(outputLanguage: .traditionalChinese)

        let firstSearch = try XCTUnwrap(mapSearch.matchingRequests.first)
        let coordinate = try XCTUnwrap(firstSearch.coordinate)
        XCTAssertEqual(firstSearch.query, "Los Angeles 景點")
        XCTAssertEqual(coordinate.latitude, 34.0522, accuracy: 0.001)
        XCTAssertEqual(coordinate.longitude, -118.2437, accuracy: 0.001)
    }

    @MainActor
    func testTripIntentClientReceivesQueryAndSavedAreasOnly() async {
        let client = StubTripIntentClient(behaviour: .returns(
            TripPlanningIntent(days: 1, searchTerms: ["los angeles"], rawMessage: "幫我規劃 LA 行程")
        ))
        let drawer = AIDrawerViewModel(aiService: SaveAIService(apiKey: ""), groundedAnswerClient: client)
        drawer.places = [
            place(name: "Los Angeles Taco", address: "Los Angeles, CA", category: .food, latitude: 34.0522, longitude: -118.2437),
            place(name: "LA Coffee", address: "Los Angeles, CA", category: .cafe, latitude: 34.0450, longitude: -118.2500)
        ]
        drawer.query = "幫我規劃 LA 行程"

        await drawer.submit(outputLanguage: .traditionalChinese)

        XCTAssertEqual(client.tripIntentRequests.count, 1)
        let request = client.tripIntentRequests[0]
        XCTAssertEqual(request.query, "幫我規劃 LA 行程")
        XCTAssertEqual(request.savedAreaHints, ["Los Angeles"])
        // No place names, notes, or coordinates travel with the request.
        XCTAssertFalse(request.savedAreaHints.contains { $0.contains("Taco") || $0.contains("Coffee") })
    }

    @MainActor
    func testTripPlanningFallsBackToLiteralReadingWhenLLMFails() async {
        let client = StubTripIntentClient(behaviour: .fails)
        let drawer = AIDrawerViewModel(aiService: SaveAIService(apiKey: ""), groundedAnswerClient: client)
        drawer.places = [
            place(name: "Los Angeles Taco", address: "Los Angeles, CA", category: .food, latitude: 34.0522, longitude: -118.2437),
            place(name: "LA Coffee", address: "Los Angeles, CA", category: .cafe, latitude: 34.0450, longitude: -118.2500)
        ]
        drawer.query = "幫我規劃 LA 2 天行程"

        await drawer.submit(outputLanguage: .traditionalChinese)

        // An unreachable extractor must not cost the user their itinerary.
        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected an itinerary despite the failed extraction")
        }
        XCTAssertEqual(response.componentType, .tripItinerary)
        XCTAssertEqual(response.itineraryDays.count, 2)
    }

    @MainActor
    func testTripPlanningDoesNotWaitIndefinitelyOnTheLLM() async {
        // Timed against the extraction alone. Timing the whole submit() would
        // also be timing whatever else the drawer does, so the bound would fail
        // for reasons that have nothing to do with the timeout under test.
        let client = StubTripIntentClient(behaviour: .hangs)
        let drawer = AIDrawerViewModel(aiService: SaveAIService(apiKey: ""), groundedAnswerClient: client)
        drawer.places = [
            place(name: "Los Angeles Taco", address: "Los Angeles, CA", category: .food, latitude: 34.0522, longitude: -118.2437)
        ]

        let started = Date()
        let intent = await drawer.tripPlanningIntent(
            for: "幫我規劃 LA 2 天行程",
            planner: DeterministicTripPlanner()
        )
        let elapsed = Date().timeIntervalSince(started)

        // The stub sleeps 60s. The user waits for the timeout, then gets the
        // literal reading — which is good enough to plan the trip they asked for.
        XCTAssertLessThan(elapsed, AIDrawerViewModel.tripIntentTimeout + 2)
        XCTAssertEqual(intent.days, 2)
    }

    @MainActor
    func testSavedAreaHintsRankDenserAreasFirst() {
        let places = [
            place(name: "A", address: "Los Angeles, CA", category: .food, latitude: 34.05, longitude: -118.24),
            place(name: "B", address: "Los Angeles, CA", category: .cafe, latitude: 34.04, longitude: -118.25),
            place(name: "C", address: "Irvine, CA", category: .food, latitude: 33.68, longitude: -117.82)
        ]

        XCTAssertEqual(AIDrawerViewModel.savedAreaHints(from: places), ["Los Angeles", "Irvine"])
    }

    @MainActor
    func testDrawerPlansImmediatelyWhenTripDurationIsUnstated() async {
        let drawer = AIDrawerViewModel(
            aiService: SaveAIService(apiKey: ""),
            groundedAnswerClient: nil
        )
        drawer.places = [
            place(
                name: "Los Angeles Taco",
                address: "Los Angeles, CA",
                category: .food,
                latitude: 34.0522,
                longitude: -118.2437
            ),
            place(
                name: "LA Coffee",
                address: "Los Angeles, CA",
                category: .cafe,
                latitude: 34.0450,
                longitude: -118.2500
            )
        ]
        drawer.query = "幫我規劃 LA 行程"

        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected an itinerary")
        }
        // A trip request without a stated duration is answered with a trip,
        // not with a question back.
        XCTAssertEqual(response.componentType, .tripItinerary)
        XCTAssertFalse(response.itineraryDays.isEmpty)
        XCTAssertNotNil(response.mapAction)
        XCTAssertEqual(response.followUpChoices.map(\.label), [
            "Los Angeles 1 天",
            "Los Angeles 3 天",
            "週末輕鬆",
            "吃喝 + 景點"
        ])
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains("規劃Los Angeles 1 天輕鬆行程"))
    }

    @MainActor
    func testDrawerShowsTripAnchorChoicesWhenRequestedRegionDoesNotMatchSavedPlaces() async {
        let drawer = AIDrawerViewModel(
            aiService: SaveAIService(apiKey: ""),
            groundedAnswerClient: nil
        )
        drawer.places = [
            place(
                name: "Los Angeles Taco",
                address: "Los Angeles, CA",
                category: .food,
                latitude: 34.0522,
                longitude: -118.2437
            ),
            place(
                name: "Irvine Coffee",
                address: "Irvine, CA",
                category: .cafe,
                latitude: 33.6846,
                longitude: -117.8265
            )
        ]
        drawer.query = "規劃加州 5天行程"

        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected bounded anchor message")
        }
        XCTAssertEqual(response.componentType, .message)
        XCTAssertEqual(response.title, "需要行程錨點")
        XCTAssertTrue(response.messageText?.contains("已存地圖章") == true)
        XCTAssertEqual(response.followUpChoices.map(\.label), [
            "Los Angeles 5 天",
            "Irvine 5 天",
            "找公開景點",
            "看已存地點"
        ])
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains("規劃Los Angeles 5 天行程"))
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains("搜尋加州公開景點和活動"))
    }

    @MainActor
    func testDrawerDoesNotPlanWrongCityWhenTripHasNoMatchingMapStamps() async {
        let drawer = AIDrawerViewModel(
            aiService: SaveAIService(apiKey: ""),
            groundedAnswerClient: nil
        )
        drawer.places = [
            place(
                name: "Irvine Dinner",
                address: "Irvine, CA",
                category: .food,
                latitude: 33.6846,
                longitude: -117.8265
            )
        ]
        drawer.query = "Plan a one day Los Angeles trip"

        await drawer.submit()

        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected bounded message")
        }
        XCTAssertEqual(response.componentType, .message)
        XCTAssertTrue(response.messageText?.contains("matching saved Map Stamps") == true)
        XCTAssertTrue(response.followUpChoices.map(\.label).contains("Find public options"))
        XCTAssertNil(response.mapAction)
    }

    @MainActor
    func testDrawerGroundedAnswerUsesSelectedOutputLanguage() async {
        let client = StubGroundedAnswerClient(answer: "我會先選 Saved Coffee，因為它符合你的咖啡記憶。")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let savedPlace = place(
            name: "Saved Coffee",
            address: "1 Main St, Irvine, CA",
            category: .cafe
        )
        drawer.places = [savedPlace]
        drawer.query = "coffee"

        await drawer.submit(outputLanguage: .traditionalChinese)

        XCTAssertEqual(client.requests.first?.query, "coffee")
        XCTAssertEqual(client.requests.first?.outputLanguage, .traditionalChinese)
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["place-\(savedPlace.id.uuidString)"])
    }

    @MainActor
    func testSaveAIServiceNoPlacesMessageUsesSelectedOutputLanguage() async throws {
        let service = SaveAIService(apiKey: "")
        let response = try await service.query(
            "Plan a day",
            places: [],
            outputLanguage: .traditionalChinese
        )

        XCTAssertEqual(response.messageText, "目前還沒有載入地圖章。先保存或匯入地點，再請我幫你規劃。")
    }

    @MainActor
    func testAgentPromptPolicyCarriesSaveSoulAndBoundaries() {
        let policy = SaveAgentPromptPolicy()
        let result = SaveSearchResult(
            id: "place-saved-hot-pot",
            objectType: .savedPlace,
            userState: .wantToGo,
            title: "Happy Lamb Hot Pot",
            subtitle: "Irvine, CA",
            statusLabel: "Map Stamp",
            sourceURL: nil,
            sourcePlatform: .googleMaps,
            category: .food,
            cityOrArea: "Irvine",
            latitude: 33.6846,
            longitude: -117.8265,
            rating: 4.7,
            reviewCount: 800,
            confidence: nil,
            missingInfo: [],
            evidence: ["Saved evidence matches hot pot", "Distance: 700 m", "Search: hot pot"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .recommendOrder,
            distanceMeters: 700
        )
        let request = GroundedAnswerRequest(
            query: "推薦我附近火鍋",
            intent: SaveSearchIntentParser().parse("推薦我附近火鍋")!,
            allowedPlaceIds: [result.id],
            sections: [
                SaveSearchSection(
                    id: "from-your-save-nearby",
                    label: "FROM YOUR Savvy",
                    title: "From your Savvy nearby",
                    subtitle: "Memory first",
                    results: [result]
                )
            ],
            outputLanguage: .traditionalChinese,
            context: GroundedAnswerContext(
                localityHint: "Irvine",
                savedPlaceDigest: ["Happy Lamb Hot Pot — Food, Irvine"],
                recentConversation: ["User: 附近有什麼好吃的", "Savvy: 我會先看 Happy Lamb Hot Pot。"]
            )
        )

        let prompt = policy.groundedAnswerPrompt(for: request)

        XCTAssertTrue(prompt.contains("cute place-memory scout"))
        XCTAssertTrue(prompt.contains("personal place-memory agent"))
        XCTAssertTrue(prompt.contains("private place memory first"))
        XCTAssertTrue(prompt.contains("public discovery second"))
        XCTAssertTrue(prompt.contains("User context (background memory, not results):"))
        XCTAssertTrue(prompt.contains("- Locality: Irvine"))
        XCTAssertTrue(prompt.contains("Happy Lamb Hot Pot — Food, Irvine"))
        XCTAssertTrue(prompt.contains("User: 附近有什麼好吃的"))
        XCTAssertTrue(prompt.contains("Never recommend or cite a place that appears only in the saved place memory sample"))
        XCTAssertTrue(prompt.contains("Name which saved place your answer is based on"))
        XCTAssertTrue(prompt.contains("End with one concrete next step"))
        XCTAssertTrue(prompt.contains("Keep Saved Map Stamps, Review Candidates, Source-only clues, and Public Discovery separate."))
        XCTAssertTrue(prompt.contains("Use ONLY allowed result IDs"))
        XCTAssertTrue(prompt.contains("Do not introduce or invent places outside the allowed results."))
        XCTAssertTrue(prompt.contains("Evidence lines starting with \"Search:\" are retrieval context"))
        XCTAssertTrue(prompt.contains("Do not treat generic restaurants as hot pot matches."))
        XCTAssertTrue(prompt.contains("Answer in the requested output language exactly."))
        XCTAssertTrue(prompt.contains("recommend one unsaved public option by title"))
        XCTAssertTrue(prompt.contains("Do not use parenthetical lists"))
        XCTAssertTrue(prompt.contains("Name no more than two places."))
        XCTAssertTrue(prompt.contains("place-saved-hot-pot"))
        XCTAssertTrue(prompt.contains("Happy Lamb Hot Pot"))
        XCTAssertTrue(prompt.contains("Search: hot pot"))
    }

    @MainActor
    func testGeminiGroundedAnswerDetectsIncompleteDrafts() {
        XCTAssertTrue(GeminiSaveLLMClient.looksIncompleteGroundedAnswer("公開搜尋到的附近選項（"))
        XCTAssertTrue(GeminiSaveLLMClient.looksIncompleteGroundedAnswer("我會先看 Tea Maru，"))
        XCTAssertTrue(GeminiSaveLLMClient.looksIncompleteGroundedAnswer("I would pick Tea Maru (nearby"))
        XCTAssertFalse(GeminiSaveLLMClient.looksIncompleteGroundedAnswer("我會先看 Tea Maru，因為最近且評分高。想喝奶茶還是水果茶？"))
    }

    @MainActor
    func testDrawerContextBuilderKeepsCommaLessStreetAddressesOffDigest() {
        let cjkStreetAddress = place(
            name: "巷弄甜點店",
            address: "台北市大安區忠孝東路四段181巷40號",
            category: .cafe
        )
        let digest = SaveDrawerContextBuilder.savedPlaceDigest(
            query: "甜點",
            places: [cjkStreetAddress],
            currentLocation: nil
        )
        XCTAssertTrue(digest.first?.contains("巷弄甜點店") == true)
        XCTAssertFalse(digest.contains { $0.contains("忠孝東路") })
        XCTAssertNil(SaveDrawerContextBuilder.localityHint(places: [cjkStreetAddress], currentLocation: nil))

        let bareLocality = place(name: "Beach Cafe", address: "Santa Monica", category: .cafe)
        XCTAssertEqual(
            SaveDrawerContextBuilder.localityHint(places: [bareLocality], currentLocation: nil),
            "Santa Monica"
        )
    }

    @MainActor
    func testDrawerContextBuilderSelectsRelevantBoundedPlacesWithoutNotes() {
        var boba = place(
            name: "Omomo Tea Shoppe",
            address: "100 Spectrum Dr, Irvine, CA",
            category: .cafe,
            note: "boba heaven, do not tell anyone"
        )
        boba.createdAt = Date()
        let filler = (1...10).map { index in
            place(
                name: "Generic Diner \(index)",
                address: "\(index) Main St, Irvine, CA",
                category: .food
            )
        }

        let digest = SaveDrawerContextBuilder.savedPlaceDigest(
            query: "boba milk tea",
            places: filler + [boba],
            currentLocation: nil
        )

        XCTAssertEqual(digest.count, SaveDrawerContextBuilder.maxDigestEntries)
        XCTAssertTrue(digest.first?.contains("Omomo Tea Shoppe") == true)
        XCTAssertFalse(digest.contains { $0.contains("do not tell anyone") })
        XCTAssertTrue(digest.allSatisfy { $0.count <= SaveDrawerContextBuilder.maxDigestLineLength })

        let locality = SaveDrawerContextBuilder.localityHint(places: filler + [boba], currentLocation: nil)
        XCTAssertEqual(locality, "Irvine")

        let conversation = SaveDrawerContextBuilder.recentConversation(
            recentQueries: ["奶茶", "coffee", "hot pot", "fourth query is dropped"],
            lastAssistantAnswer: String(repeating: "答", count: 400)
        )
        XCTAssertEqual(conversation.count, SaveDrawerContextBuilder.maxRecentQueries + 1)
        XCTAssertEqual(conversation.first, "User: 奶茶")
        XCTAssertFalse(conversation.contains { $0.contains("fourth query is dropped") })
        XCTAssertTrue(conversation.last?.hasPrefix("Savvy: ") == true)
        XCTAssertLessThanOrEqual(
            conversation.last?.count ?? 0,
            SaveDrawerContextBuilder.maxAssistantAnswerLength + "Savvy: ".count
        )
    }

    @MainActor
    func testLLMRouterTrustsConfidentDeterministicIntentAndDetectsNaturalLanguage() {
        let parser = SaveSearchIntentParser()
        XCTAssertTrue(SaveSearchLLMRouter.shouldTrustDeterministicIntent(parser.parse("coffee nearby")))
        XCTAssertFalse(SaveSearchLLMRouter.shouldTrustDeterministicIntent(nil))
        // Location-only parse has no category and low confidence -> LLM should refine it.
        XCTAssertFalse(SaveSearchLLMRouter.shouldTrustDeterministicIntent(parser.parse("somewhere fun around here")))

        XCTAssertTrue(SaveSearchLLMRouter.isNaturalLanguageQuery("which one is worth it"))
        XCTAssertTrue(SaveSearchLLMRouter.isNaturalLanguageQuery("推薦我附近奶茶"))
        XCTAssertFalse(SaveSearchLLMRouter.isNaturalLanguageQuery("Rise Bagels"))
        XCTAssertFalse(SaveSearchLLMRouter.isNaturalLanguageQuery("Blue Bottle"))
    }

    @MainActor
    func testDrawerSkipsLLMIntentParseWhenDeterministicLexiconIsConfident() async {
        let parsedIntent = SaveSearchIntent.freeformFallback(rawText: "coffee")
        let client = StubGroundedAnswerClient(
            answer: "I would pick Saved Coffee from your Map Stamps. Want me to show it on the map?",
            parsedIntent: parsedIntent
        )
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        drawer.places = [place(name: "Saved Coffee", address: "1 Main St, Irvine, CA", category: .cafe)]
        drawer.query = "coffee"

        await drawer.submit()

        guard case .saveSearchResults = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertTrue(client.intentRequests.isEmpty, "Confident lexicon hit should not pay for an LLM intent parse")
        XCTAssertEqual(client.requests.map(\.query), ["coffee"])
    }

    @MainActor
    func testDrawerGroundedAnswerRetriesOnceAfterTransientFailure() async {
        let client = FlakyGroundedAnswerClient(
            answer: "Saved Coffee is your closest Map Stamp. Want it on the map?",
            failuresBeforeSuccess: 1
        )
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        drawer.places = [place(name: "Saved Coffee", address: "1 Main St, Irvine, CA", category: .cafe)]
        drawer.query = "coffee"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(client.renderCallCount, 2)
        XCTAssertEqual(response.agentAnswer?.source, .groundedLLM)
        XCTAssertEqual(response.agentAnswer?.message, client.answer)
    }

    @MainActor
    func testDrawerGroundedAnswerFallsBackToDeterministicListAfterRepeatedFailures() async {
        let client = FlakyGroundedAnswerClient(
            answer: "never delivered",
            failuresBeforeSuccess: .max
        )
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        drawer.places = [place(name: "Saved Coffee", address: "1 Main St, Irvine, CA", category: .cafe)]
        drawer.query = "coffee"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected deterministic save search results, never a stuck spinner")
        }
        XCTAssertEqual(client.renderCallCount, 2, "Exactly one retry, then give up gracefully")
        XCTAssertNotEqual(response.resolvedAgentAnswer?.source, .groundedLLM)
        XCTAssertTrue(response.groundedAnswerGrounding.allowedResultIDs.contains { $0.hasPrefix("place-") })
    }

    @MainActor
    func testGroundedAnswerValidatorRejectsDigestOnlyPlaceMention() throws {
        let placeID = "place-saved-coffee"
        let result = SaveSearchResult(
            id: placeID,
            objectType: .savedPlace,
            userState: .wantToGo,
            title: "Saved Coffee",
            subtitle: "Irvine",
            statusLabel: "Map Stamp",
            sourceURL: nil,
            sourcePlatform: nil,
            category: .cafe,
            cityOrArea: "Irvine",
            latitude: nil,
            longitude: nil,
            rating: nil,
            reviewCount: nil,
            confidence: nil,
            missingInfo: [],
            evidence: ["Saved clues: latte"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .recommendOrder
        )
        var request = groundedRequest(result: result, allowedIDs: [placeID], query: "coffee")
        request.context = GroundedAnswerContext(savedPlaceDigest: ["Hidden Gem Cafe — Cafe, Irvine"])

        XCTAssertThrowsError(try GroundedAnswerJSONValidator().parseAndValidate(
            "{\"answer\":\"Try Hidden Gem Cafe instead of your saved options.\",\"citedResultIds\":[\"\(placeID)\"]}",
            request: request
        ))

        let answer = try GroundedAnswerJSONValidator().parseAndValidate(
            "{\"answer\":\"Try Saved Coffee from your Map Stamps. Want it on the map?\",\"citedResultIds\":[\"\(placeID)\"]}",
            request: request
        )
        XCTAssertEqual(answer.citedResultIds, [placeID])
    }

    @MainActor
    func testNearbySearchDisplaysPublicDiscoveryBeforeFarSavedWhenNoNearbyMemory() {
        let farSavedResult = SaveSearchResult(
            id: "place-far",
            objectType: .savedPlace,
            userState: .wantToGo,
            title: "Far Saved Place",
            subtitle: "Taipei",
            statusLabel: "Map Stamp",
            sourceURL: nil,
            sourcePlatform: .googleMaps,
            category: .food,
            cityOrArea: "Taipei",
            latitude: 25.0330,
            longitude: 121.5654,
            rating: 4.6,
            reviewCount: nil,
            confidence: nil,
            missingInfo: [],
            evidence: [],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .recommendOrder
        )
        let publicResult = SaveSearchResult(
            id: "map-candidate-nearby",
            objectType: .mapVisibleUnsavedPlace,
            userState: .unsaved,
            title: "Nearby Japanese",
            subtitle: "Irvine, CA",
            statusLabel: "Not saved yet",
            sourceURL: nil,
            sourcePlatform: .other,
            category: .food,
            cityOrArea: "Irvine",
            latitude: 33.6849,
            longitude: -117.8262,
            rating: 4.8,
            reviewCount: 1200,
            confidence: nil,
            missingInfo: [],
            evidence: [],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .savePlace,
            distanceMeters: 180
        )
        let response = SaveSearchResponse(
            query: "推薦我日式餐廳",
            assistantMessage: "我會先看 Nearby Japanese。",
            fromYourSave: SaveSearchSection(
                id: "from-your-save-nearby",
                title: "From your Savvy nearby",
                subtitle: "No nearby saved places.",
                results: []
            ),
            additionalSections: [
                SaveSearchSection(
                    id: "saved-but-not-nearby",
                    label: "SAVED, FAR",
                    title: "Saved but not nearby",
                    subtitle: "Same category, outside radius.",
                    results: [farSavedResult]
                )
            ],
            newRecommendations: SaveSearchSection(
                id: "nearby-unsaved-candidates",
                label: "PUBLIC DISCOVERY",
                title: "Public nearby options",
                subtitle: "Public discovery stays separate.",
                results: [publicResult]
            )
        )

        XCTAssertEqual(response.secondaryDisplaySections.map { $0.id }, ["nearby-unsaved-candidates", "saved-but-not-nearby"])
        XCTAssertEqual(response.groundedAnswerSections.map { $0.id }, ["nearby-unsaved-candidates"])
    }

    @MainActor
    func testJapaneseRestaurantSearchRequiresJapaneseEvidenceForSavedPlaces() {
        let controller = SaveSearchController()
        let ramen = place(
            name: "HiroNori Craft Ramen",
            address: "Irvine, CA",
            category: .food,
            note: "Tonkotsu ramen and Japanese noodles",
            latitude: 33.6846,
            longitude: -117.8265
        )
        let genericFood = place(
            name: "onns shisha bar",
            address: "Taipei",
            category: .food,
            note: "Food and lounge",
            latitude: 25.0330,
            longitude: 121.5654
        )

        let response = controller.search(
            query: "推薦我日式餐廳",
            places: [genericFood, ramen],
            localRecords: [],
            mapCandidates: []
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["HiroNori Craft Ramen"])
        XCTAssertFalse(response.fromYourSave.results.map(\.title).contains("onns shisha bar"))
    }

    @MainActor
    func testJapaneseRestaurantSearchRequiresJapaneseEvidenceForPublicCandidates() {
        let controller = SaveSearchController()
        let sushi = SaveMapCandidate(
            title: "Sushi Gen",
            subtitle: "Little Tokyo · Japanese",
            latitude: 34.0478,
            longitude: -118.2386,
            category: .food,
            rating: 4.6,
            reviewCount: 4100,
            distanceMeters: 520,
            evidence: ["Google Places result"]
        )
        let genericRestaurant = SaveMapCandidate(
            title: "Fonda Moderna",
            subtitle: "Tustin, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .food,
            rating: 4.7,
            reviewCount: 900,
            distanceMeters: 180,
            evidence: ["Google Places result"]
        )

        let response = controller.search(
            query: "推薦我日式餐廳",
            places: [],
            localRecords: [],
            mapCandidates: [genericRestaurant, sushi]
        )

        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Sushi Gen"])
        XCTAssertFalse(response.newRecommendations.results.map(\.title).contains("Fonda Moderna"))
    }

    @MainActor
    func testSpecialtyQueryEvalFixturesRejectGenericCategoryMatches() {
        struct Fixture {
            let query: String
            let positiveTitle: String
            let positiveSubtitle: String
            let negativeTitle: String
            let negativeSubtitle: String
            let category: PlaceCategory
        }

        let fixtures = [
            Fixture(
                query: "推薦我附近韓式餐廳",
                positiveTitle: "Seoul BBQ",
                positiveSubtitle: "Korean BBQ restaurant",
                negativeTitle: "Fonda Moderna",
                negativeSubtitle: "Tustin, CA",
                category: .food
            ),
            Fixture(
                query: "附近泰式",
                positiveTitle: "Thai Kitchen",
                positiveSubtitle: "Thai restaurant",
                negativeTitle: "Aloha Hawaiian BBQ",
                negativeSubtitle: "Tustin, CA",
                category: .food
            ),
            Fixture(
                query: "我今天想吃甜點",
                positiveTitle: "Mochi Donut Bakery",
                positiveSubtitle: "Dessert bakery",
                negativeTitle: "The Lost Bean",
                negativeSubtitle: "Coffee shop",
                category: .cafe
            ),
            Fixture(
                query: "附近安靜咖啡",
                positiveTitle: "Quiet Coffee",
                positiveSubtitle: "Quiet cafe with Wi-Fi",
                negativeTitle: "Generic Coffee",
                negativeSubtitle: "Coffee shop",
                category: .cafe
            )
        ]

        let controller = SaveSearchController()
        for fixture in fixtures {
            let positive = SaveMapCandidate(
                title: fixture.positiveTitle,
                subtitle: fixture.positiveSubtitle,
                latitude: 33.6849,
                longitude: -117.8262,
                category: fixture.category,
                rating: 4.6,
                reviewCount: 400,
                distanceMeters: 520,
                evidence: ["Google Places result"]
            )
            let negative = SaveMapCandidate(
                title: fixture.negativeTitle,
                subtitle: fixture.negativeSubtitle,
                latitude: 33.6850,
                longitude: -117.8270,
                category: fixture.category,
                rating: 4.8,
                reviewCount: 900,
                distanceMeters: 180,
                evidence: ["Google Places result"]
            )

            let response = controller.search(
                query: fixture.query,
                places: [],
                localRecords: [],
                mapCandidates: [negative, positive]
            )

            XCTAssertEqual(response.newRecommendations.results.map { $0.title }, [fixture.positiveTitle], fixture.query)
            XCTAssertFalse(response.newRecommendations.results.map { $0.title }.contains(fixture.negativeTitle), fixture.query)
        }
    }

    @MainActor
    func testAgentPromptPolicyHandlesNoAllowedResultsAsBoundedFollowUp() {
        let policy = SaveAgentPromptPolicy()
        let request = GroundedAnswerRequest(
            query: "推薦我附近奶茶",
            intent: SaveSearchIntentParser().parse("推薦我附近奶茶")!,
            allowedPlaceIds: [],
            sections: [
                SaveSearchSection(
                    id: "nearby-unsaved-candidates",
                    label: "PUBLIC DISCOVERY",
                    title: "Public nearby options",
                    subtitle: "Public discovery is explicit fallback only.",
                    results: [],
                    emptyMessage: "Search public nearby options only if you want places outside your Savvy memory.",
                    showsNearbySearchAction: true
                )
            ],
            outputLanguage: .traditionalChinese
        )

        let prompt = policy.groundedAnswerPrompt(for: request)

        XCTAssertTrue(prompt.contains("Allowed result IDs:\nnone"))
        XCTAssertTrue(prompt.contains("If there are no allowed result IDs, do not name a place."))
        XCTAssertTrue(prompt.contains("ask one bounded follow-up"))
        XCTAssertTrue(prompt.contains("action=can_search_public_nearby"))
        XCTAssertTrue(prompt.contains("Do not treat generic cafes or coffee shops as boba or milk-tea matches."))
    }

    @MainActor
    func testDrawerPreparedPublicDiscoveryUsesGroundedAnswerClient() async {
        let client = StubGroundedAnswerClient(answer: "I would try Bright Coffee Bar first because it is nearby, highly rated, and still unsaved. Want quiet or quick?")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let candidate = SaveMapCandidate(
            title: "Bright Coffee Bar",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.8,
            reviewCount: 1200,
            distanceMeters: 180,
            evidence: ["Apple Maps result"]
        )
        drawer.mapCandidates = [candidate]
        drawer.query = "coffee"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(client.requests.map(\.query), ["coffee"])
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["map-candidate-\(candidate.id)"])
        XCTAssertEqual(client.requests.first?.sections.flatMap(\.results).map(\.objectType), [.mapVisibleUnsavedPlace])
    }

    @MainActor
    func testDrawerSearchFollowUpUsesPreviousGroundedResults() async {
        let client = StubGroundedAnswerClient(answer: "我會先選 Bright Coffee，因為最近、評分高，而且還沒有存進 Savvy。你想要安靜坐一下還是快速外帶？")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let candidate = SaveMapCandidate(
            title: "Bright Coffee",
            subtitle: "Santa Ana, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.8,
            reviewCount: 1200,
            distanceMeters: 180,
            evidence: ["Apple Maps result", "Title mentions coffee"]
        )
        drawer.mapCandidates = [candidate]
        drawer.query = "coffee"

        await drawer.submit(outputLanguage: .traditionalChinese)

        drawer.query = "為什麼推薦這些"
        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected follow-up save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(client.requests.last?.allowedPlaceIds, ["map-candidate-\(candidate.id)"])
        XCTAssertTrue(client.requests.last?.query.contains("Follow-up question: 為什麼推薦這些") == true)
        XCTAssertTrue(client.requests.last?.query.contains("Previous Savvy query: coffee") == true)
        XCTAssertEqual(client.requests.last?.sections.flatMap(\.results).first?.rating, 4.8)
        XCTAssertEqual(client.requests.last?.sections.flatMap(\.results).first?.reviewCount, 1200)
    }

    @MainActor
    func testDrawerQuickChoicePromptUsesPreviousGroundedResults() async {
        let client = StubGroundedAnswerClient(answer: "如果想坐一下，我會先看 Bright Coffee。")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let candidate = SaveMapCandidate(
            title: "Bright Coffee",
            subtitle: "Santa Ana, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.8,
            reviewCount: 1200,
            distanceMeters: 180,
            evidence: ["Apple Maps result", "Title mentions coffee"]
        )
        drawer.mapCandidates = [candidate]
        drawer.query = "coffee"

        await drawer.submit(outputLanguage: .traditionalChinese)

        drawer.query = "幫我比較：哪個咖啡廳比較適合坐一下？"
        await drawer.submit(outputLanguage: .traditionalChinese)

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected follow-up save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(client.requests.last?.allowedPlaceIds, ["map-candidate-\(candidate.id)"])
        XCTAssertTrue(client.requests.last?.query.contains("Follow-up question: 幫我比較") == true)
        XCTAssertTrue(client.requests.last?.query.contains("Previous Savvy query: coffee") == true)
    }

    @MainActor
    func testDrawerPreparedPublicDiscoveryKeepsRecommendationPathBounded() async {
        let client = StubGroundedAnswerClient(answer: "I would start with Saved Coffee, then compare Unsaved Coffee as public discovery.")
        let drawer = AIDrawerViewModel(
            locationService: StubAIDrawerLocationProvider(
                currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265)
            ),
            groundedAnswerClient: client
        )
        let savedPlace = place(
            name: "Saved Coffee",
            address: "1 Main St, Irvine, CA",
            category: .cafe,
            latitude: 33.6847,
            longitude: -117.8266
        )
        let farSavedPlace = place(
            name: "Far Coffee",
            address: "Los Angeles, CA",
            category: .cafe,
            latitude: 34.0522,
            longitude: -118.2437
        )
        let candidate = SaveMapCandidate(
            title: "Unsaved Coffee",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.8,
            reviewCount: 1200,
            distanceMeters: 180,
            evidence: ["Apple Maps result"]
        )
        drawer.places = [farSavedPlace, savedPlace]
        drawer.mapCandidates = [candidate]
        drawer.query = "推薦我附近咖啡"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.fromYourSave.id, "from-your-save-nearby")
        XCTAssertNotEqual(response.fromYourSave.title, "Spatial memory canvas")
        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Saved Coffee"])
        XCTAssertEqual(response.additionalSections.first { $0.id == "saved-but-not-nearby" }?.results.map(\.title), ["Far Coffee"])
        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Unsaved Coffee"])
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["place-\(savedPlace.id.uuidString)"])
        XCTAssertEqual(client.requests.first?.sections.map(\.id), ["from-your-save-nearby"])
    }

    @MainActor
    func testDrawerSourceOnlyRecordSearchResultOpensFallbackDetail() {
        let drawer = AIDrawerViewModel(
            locationService: StubAIDrawerLocationProvider(currentLocation: nil),
            groundedAnswerClient: nil
        )
        let result = SaveSearchResult(
            id: "record-\(UUID().uuidString)",
            objectType: .sourceOnlyClue,
            userState: .sourceOnly,
            title: "Boba reel clue",
            subtitle: "Needs address confirmation",
            statusLabel: "Clue · needs exact place",
            sourceURL: "https://www.instagram.com/reel/boba/",
            sourcePlatform: .instagram,
            category: .cafe,
            cityOrArea: nil,
            latitude: nil,
            longitude: nil,
            rating: nil,
            reviewCount: nil,
            confidence: nil,
            missingInfo: ["exact place", "coordinates"],
            evidence: ["Caption says milk tea near Irvine"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: true,
            isRecommendationShell: false,
            primaryAction: .runRecovery
        )

        drawer.showSearchResult(result)

        guard case .displaying(let response) = drawer.drawerState else {
            return XCTFail("Expected fallback detail message")
        }
        XCTAssertEqual(response.title, "Clue · needs exact place")
        XCTAssertTrue(response.messageText?.contains("Caption says milk tea near Irvine") == true)
        XCTAssertTrue(response.messageText?.contains("Missing: exact place, coordinates") == true)
        XCTAssertTrue(response.messageText?.contains("https://www.instagram.com/reel/boba/") == true)
    }

    @MainActor
    func testDrawerPreparedReviewAndPublicResultsUseGroundedAnswerClient() async {
        let client = StubGroundedAnswerClient(answer: "I would review Review Coffee first, then compare Unsaved Coffee before saving anything. Want a sit-down spot?")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let reviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Review Coffee",
            address: "123 Main St",
            city: "Irvine",
            latitude: 33.6851,
            longitude: -117.8264,
            evidence: ["Instagram caption mentions coffee"],
            confidence: 0.78,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )
        let mapCandidate = SaveMapCandidate(
            title: "Unsaved Coffee",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.6,
            reviewCount: 300,
            distanceMeters: 240,
            evidence: ["Apple Maps result"]
        )
        drawer.mapCandidates = [mapCandidate]
        drawer.query = "coffee"

        await drawer.submit(reviewCandidates: [reviewCandidate])

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(
            Set(client.requests.first?.allowedPlaceIds ?? []),
            Set(["review-candidate-\(reviewCandidate.id.uuidString)", "map-candidate-\(mapCandidate.id)"])
        )
    }

    @MainActor
    func testDrawerReviewOnlyResultsUseGroundedAnswerClient() async {
        let client = StubGroundedAnswerClient(answer: "I found one review candidate: Review Coffee. Confirm the exact place before saving it as a Map Stamp.")
        let drawer = AIDrawerViewModel(groundedAnswerClient: client)
        let reviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Review Coffee",
            address: "123 Main St",
            city: "Irvine",
            latitude: 33.6851,
            longitude: -117.8264,
            evidence: ["Instagram caption mentions coffee"],
            confidence: 0.78,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )
        drawer.query = "coffee"

        await drawer.submit(reviewCandidates: [reviewCandidate])

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, ["review-candidate-\(reviewCandidate.id.uuidString)"])
    }

    @MainActor
    func testDrawerNoResultRecommendationStillUsesBoundedGroundedAnswerClient() async {
        let client = StubGroundedAnswerClient(answer: "I do not have a matching nearby Map Stamp yet. Want me to search public coffee spots around you?")
        let drawer = AIDrawerViewModel(
            locationService: StubAIDrawerLocationProvider(
                currentLocation: CLLocation(latitude: 33.6846, longitude: -117.8265)
            ),
            groundedAnswerClient: client
        )
        drawer.query = "推薦我附近咖啡"

        await drawer.submit()

        guard case .saveSearchResults(let response) = drawer.drawerState else {
            return XCTFail("Expected save search results")
        }
        XCTAssertEqual(response.assistantMessage, client.answer)
        XCTAssertTrue(response.fromYourSave.results.isEmpty)
        XCTAssertTrue(response.newRecommendations.results.isEmpty)
        XCTAssertTrue(response.newRecommendations.showsNearbySearchAction)
        XCTAssertEqual(client.requests.first?.allowedPlaceIds, [])
        let fallbackSection = client.requests.first?.sections.first { $0.id == "nearby-unsaved-candidates" }
        XCTAssertNotNil(fallbackSection)
        XCTAssertTrue(fallbackSection?.showsNearbySearchAction == true)
    }

    @MainActor
    func testMapSearchClearRemovesUnsavedPinsAndCategoryFilter() {
        let map = MapViewModel()
        let candidate = SaveMapCandidate(
            title: "Unsaved Coffee",
            subtitle: "Irvine, CA",
            latitude: 33.6846,
            longitude: -117.8265,
            category: .cafe
        )
        var route = [
            CLLocationCoordinate2D(latitude: 33.6846, longitude: -117.8265),
            CLLocationCoordinate2D(latitude: 33.6850, longitude: -117.8270)
        ]
        map.mapCandidates = [candidate]
        map.selectedMapCandidate = candidate
        map.selectedCategories = [.cafe]
        map.selectedIntentFilters = [.wantToGo, .nearby]
        map.activeFilter = [UUID()]
        map.routeCoordinates = route
        map.calculatedRoute = MKPolyline(coordinates: &route, count: route.count)

        map.clearMapSearchResults()

        XCTAssertTrue(map.mapCandidates.isEmpty)
        XCTAssertNil(map.selectedMapCandidate)
        XCTAssertTrue(map.selectedCategories.isEmpty)
        XCTAssertTrue(map.selectedIntentFilters.isEmpty)
        XCTAssertNil(map.nearbyFilterAnchor)
        XCTAssertNil(map.activeFilter)
        XCTAssertTrue(map.routeCoordinates.isEmpty)
        XCTAssertNil(map.calculatedRoute)
    }

    @MainActor
    func testExactSearchResolutionOnlyRetiresClueForReturnedCandidate() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        _ = try vault.saveSourceOnly(url: URL(string: "https://example.com/original")!, note: "Original source note")
        let clue = try XCTUnwrap(vault.reviewCandidates().first)
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        let returnedCandidate = SaveMapCandidate(
            id: "returned-candidate",
            title: "Review Coffee Xinyi",
            subtitle: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe
        )
        let unrelatedCandidate = SaveMapCandidate(
            id: "unrelated-poi",
            title: "Unrelated Bakery",
            subtitle: "Taipei",
            latitude: 25.041,
            longitude: 121.553,
            category: .food
        )
        map.reviewCandidates = [clue]
        map.mapCandidates = [returnedCandidate]
        map.beginExactSearchResolution(for: clue)

        XCTAssertFalse(map.mapCandidate(unrelatedCandidate, resolvesReviewCandidateID: clue.id))
        XCTAssertTrue(map.mapCandidate(returnedCandidate, resolvesReviewCandidateID: clue.id))
        try await map.saveMapCandidateAsPlace(unrelatedCandidate)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })

        let savedPlace = try await map.saveMapCandidateAsPlace(returnedCandidate)
        XCTAssertEqual(savedPlace.name, returnedCandidate.title)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
        let reloaded = SaveLocalVaultService(overrideVaultURL: vaultURL)
        XCTAssertTrue(try reloaded.reviewCandidates().isEmpty, "Resolved source-only records must stay retired after reload")
        XCTAssertEqual(try reloaded.confirmedPlaces().filter { $0.id == savedPlace.id }.count, 1)
        let persisted = try XCTUnwrap(reloaded.confirmedPlaces().first { $0.id == savedPlace.id })
        XCTAssertTrue(persisted.sourceEvidence.contains("Original source note"))
        XCTAssertTrue(persisted.sourceEvidence.contains("Source URL: https://example.com/original"))
    }

    @MainActor
    func testExactSearchResolutionTreatsDuplicateRetryAsSuccess() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-duplicate-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Retry Coffee",
            address: "Taipei",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: ["Retry after a correction failure"],
            confidence: 0.7,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let returnedCandidate = SaveMapCandidate(
            id: "retry-candidate",
            title: "Retry Coffee Xinyi",
            subtitle: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe
        )
        try await map.saveMapCandidateAsPlace(returnedCandidate)
        map.reviewCandidates = [clue]
        map.mapCandidates = [returnedCandidate]
        map.beginExactSearchResolution(for: clue)

        try await map.saveMapCandidateAsPlace(returnedCandidate)

        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
        XCTAssertFalse(map.mapCandidates.contains { $0.id == returnedCandidate.id })
    }

    @MainActor
    func testNonPlaceQueryClearsStaleExactSearchResults() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-clear-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Old Search",
            address: "Taipei",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: [],
            confidence: 0.5,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let oldCandidate = SaveMapCandidate(
            id: "old-candidate",
            title: "Old Search Result",
            subtitle: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe
        )
        map.reviewCandidates = [clue]
        map.mapCandidates = [oldCandidate]
        map.beginExactSearchResolution(for: clue)

        let results = await map.prepareMapCandidatesForDrawerQuery("date night")
        try await map.saveMapCandidateAsPlace(oldCandidate)

        XCTAssertTrue(results.candidates?.isEmpty == true)
        XCTAssertTrue(map.mapCandidates.isEmpty)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionUsesCurrentClueWithTheSameID() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-current-clue-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        let clueID = UUID()
        let staleClue = PlaceReviewCandidate(
            id: clueID,
            captureId: nil,
            name: "Stale clue name",
            address: "Taipei",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: [],
            confidence: 0.4,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        var currentClue = staleClue
        currentClue.name = "Current clue name"
        let candidate = SaveMapCandidate(
            id: "same-id-candidate",
            title: "Current clue result",
            subtitle: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe
        )
        map.reviewCandidates = [currentClue]
        map.mapCandidates = [candidate]

        map.beginExactSearchResolution(for: staleClue)
        try await map.saveMapCandidateAsPlace(candidate)

        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clueID })
    }

    @MainActor
    func testExactSearchResolutionRetiresClueWhenChoosingSavedPlace() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-saved-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        let clue = Self.correctionClue(overlappingStamp: true)
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        map.places = [stamp]
        let providerCandidate = SaveMapCandidate(
            id: "provider-poi",
            title: "Nearby unsaved cafe",
            subtitle: "Taipei",
            latitude: 25.034,
            longitude: 121.566,
            category: .cafe
        )
        map.reviewCandidates = [clue]
        map.mapCandidates = [providerCandidate]
        map.beginExactSearchResolution(for: clue)

        XCTAssertTrue(map.mapCandidate(providerCandidate, resolvesReviewCandidateID: clue.id))

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertEqual(resolved.id, stamp.id)
        XCTAssertEqual(resolved.createdAt, stamp.createdAt)
        XCTAssertTrue(resolved.sourceEvidence.contains("Must try the bun"))
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertTrue(resolved.sourceEvidence.contains("Source URL: https://www.instagram.com/p/harborovenpizza/"))
        XCTAssertTrue(resolved.sourceEvidence.contains("https://www.xiaohongshu.com/explore/extra-clue"))
        XCTAssertEqual(resolved.sourceUrl, "https://www.instagram.com/p/harborovenpizza/")
        XCTAssertEqual(resolved.sourcePlatform, .instagram)
        XCTAssertEqual(resolved.sourceHandle, "la.harbor.eats")
        XCTAssertEqual(resolved.recommender, "la.harbor.eats")
        XCTAssertEqual(resolved.note, "Must try the bun")
        XCTAssertEqual(ShareRoutePayloadSanitizer.publicNote(resolved.note), "Must try the bun")
        XCTAssertFalse((resolved.note ?? "").contains("Creator handle:"))
        XCTAssertFalse((resolved.note ?? "").contains("Verified coordinates"))
        XCTAssertFalse((resolved.note ?? "").contains("Analysis method:"))
        XCTAssertEqual(resolved.placeHighlights, ["Window seats", "Single-origin pour-over"])
        XCTAssertEqual(resolved.recommendedItems, [
            RecommendedItem(name: "Cortado", price: nil),
            RecommendedItem(name: "Egg tart", price: nil),
        ])
        XCTAssertEqual(resolved.vibeTags, ["quiet", "sunny"])
        XCTAssertEqual(resolved.accessNotes, ["Walk-up", "No reservations"])
        XCTAssertEqual(resolved.sourceEvidence.filter { $0 == "Source URL: https://www.instagram.com/p/harborovenpizza/" }.count, 1)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })

        let reloaded = SaveLocalVaultService(overrideVaultURL: vaultURL)
        XCTAssertTrue(try reloaded.reviewCandidates().isEmpty, "Choosing a saved stamp must retire the Review clue")
        let persisted = try XCTUnwrap(reloaded.confirmedPlaces().first { $0.id == stamp.id })
        XCTAssertEqual(persisted.createdAt, stamp.createdAt)
        XCTAssertTrue(persisted.sourceEvidence.contains("Must try the bun"))
        XCTAssertTrue(persisted.sourceEvidence.contains("Original source note"))
        XCTAssertTrue(persisted.sourceEvidence.contains("Source URL: https://www.instagram.com/p/harborovenpizza/"))
        XCTAssertTrue(persisted.sourceEvidence.contains("https://www.xiaohongshu.com/explore/extra-clue"))
        XCTAssertEqual(persisted.sourceHandle, "la.harbor.eats")
        XCTAssertEqual(persisted.sourcePlatform, .instagram)
        XCTAssertEqual(persisted.note, "Must try the bun")
        XCTAssertEqual(ShareRoutePayloadSanitizer.publicNote(persisted.note), "Must try the bun")
        XCTAssertEqual(persisted.placeHighlights, ["Window seats", "Single-origin pour-over"])
        XCTAssertEqual(persisted.recommendedItems?.map { $0.name }, ["Cortado", "Egg tart"])
    }

    @MainActor
    func testResolvingOneClueKeepsSameNameSiblingByID() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("same-name-sibling-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var resolved = Self.correctionClue(overlappingStamp: true)
        resolved.name = "Harbor Oven Pizza"
        var sibling = Self.correctionClue(overlappingStamp: false)
        sibling.name = "harbor oven pizza"
        sibling.city = "Osaka"
        sibling.address = "Osaka"
        _ = try vault.saveReviewCandidate(resolved)
        _ = try vault.saveReviewCandidate(sibling)
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        map.places = [stamp]
        map.reviewCandidates = [resolved, sibling]
        map.selectedReviewCandidate = sibling
        map.beginExactSearchResolution(for: resolved)

        _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)

        XCTAssertFalse(map.reviewCandidates.contains { $0.id == resolved.id })
        XCTAssertTrue(
            map.reviewCandidates.contains { $0.id == sibling.id },
            "A same-name sibling must stay until it is resolved by id"
        )
        XCTAssertEqual(map.selectedReviewCandidate?.id, sibling.id)
        let leftover = try vault.reviewCandidates()
        XCTAssertFalse(leftover.contains { $0.id == resolved.id })
        XCTAssertTrue(leftover.contains { $0.id == sibling.id })
    }

    @MainActor
    func testExactSearchResolutionPersistsHandleAndDedupesEvidenceRemotely() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-saved-remote-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-saved-remote-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let supabase = RecordingSupabaseService()
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        let runID = UUID()
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = runID
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertEqual(resolved.recommender, "la.harbor.eats")
        XCTAssertEqual(resolved.sourceHandle, "la.harbor.eats")
        XCTAssertEqual(resolved.sourcePlatform, .instagram)
        XCTAssertTrue(resolved.sourceEvidence.contains("Must try the bun"))
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertTrue(resolved.sourceEvidence.contains("Source URL: https://www.instagram.com/p/harborovenpizza/"))
        XCTAssertEqual(resolved.createdAt, stamp.createdAt)
        XCTAssertEqual(resolved.note, "Must try the bun")
        XCTAssertEqual(ShareRoutePayloadSanitizer.publicNote(resolved.note), "Must try the bun")
        XCTAssertEqual(resolved.placeHighlights, ["Window seats", "Single-origin pour-over"])

        let updated = try XCTUnwrap(supabase.updatedPlaces.last)
        XCTAssertEqual(updated.id, stamp.id)
        XCTAssertEqual(updated.recommender, "la.harbor.eats")
        XCTAssertEqual(updated.sourceHandle, "la.harbor.eats")
        XCTAssertEqual(updated.sourcePlatform, .instagram)
        XCTAssertEqual(updated.sourceUrl, "https://www.instagram.com/p/harborovenpizza/")
        XCTAssertEqual(updated.note, "Must try the bun")
        XCTAssertEqual(ShareRoutePayloadSanitizer.publicNote(updated.note), "Must try the bun")
        XCTAssertFalse((updated.note ?? "").contains("Creator handle:"))
        XCTAssertFalse((updated.note ?? "").contains("Verified coordinates"))
        XCTAssertFalse((updated.note ?? "").contains("Analysis method:"))
        XCTAssertFalse((updated.note ?? "").contains("Highlight:"))
        XCTAssertTrue(updated.sourceEvidence.contains("Must try the bun"))
        XCTAssertTrue(updated.sourceEvidence.contains("Original source note"))
        XCTAssertEqual(updated.createdAt, stamp.createdAt)
        XCTAssertEqual(updated.placeHighlights, ["Window seats", "Single-origin pour-over"])
        XCTAssertEqual(updated.extractedDishes, ["Cortado", "Egg tart"])
        XCTAssertEqual(updated.vibeTags, ["quiet", "sunny"])
        XCTAssertEqual(updated.accessNotes, ["Walk-up", "No reservations"])
        let wire = try XCTUnwrap(updated.wireNoteForPersistence())
        XCTAssertEqual(wire, "Must try the bun")
        XCTAssertFalse(wire.hasPrefix("SavvyMemory/"))
        let meta = try XCTUnwrap(updated.memoryMetaForPersistence())
        XCTAssertTrue(meta.evidence?.contains("Original source note") == true)
        XCTAssertEqual(meta.highlights, ["Window seats", "Single-origin pour-over"])
        XCTAssertEqual(meta.vibe, ["quiet", "sunny"])
        XCTAssertEqual(meta.access, ["Walk-up", "No reservations"])
        XCTAssertEqual(meta.recommended?.map(\.name), ["Cortado", "Egg tart"])
        XCTAssertFalse(wire.contains("Single-origin pour-over"))
        XCTAssertFalse(wire.contains("Original source note"))
        XCTAssertEqual(
            updated.sourceEvidence.filter { $0 == "Source URL: https://www.instagram.com/p/harborovenpizza/" }.count,
            1
        )

        let decision = try XCTUnwrap(supabase.recoveryDecisions.last)
        XCTAssertEqual(decision.finalPlaceId, stamp.id)
        XCTAssertNil(decision.finalPlace, "The stamp row already exists; resending final_place 409s")
        XCTAssertFalse(decision.body.keys.contains("final_place"))
        XCTAssertNil(decision.body["final_place"] as? [String: Any])
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionPreservesSecondaryCreatorHandle() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-secondary-handle-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        var stamp = Self.correctionStamp()
        stamp.sourceHandle = "ichiran.official"
        stamp.recommender = "ichiran.official"
        _ = try vault.saveConfirmedPlace(stamp)
        let clue = Self.correctionClue(overlappingStamp: true)
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertEqual(resolved.sourceHandle, "ichiran.official")
        XCTAssertEqual(resolved.recommender, "ichiran.official")
        XCTAssertEqual(resolved.note, "Must try the bun")
        XCTAssertTrue(resolved.sourceEvidence.contains("Creator handle: @la.harbor.eats"))
        XCTAssertFalse((resolved.note ?? "").contains("Creator handle:"))
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })

        var remoteStamp = Self.correctionStamp()
        remoteStamp.sourceHandle = nil
        remoteStamp.recommender = "ichiran.official"
        let remoteMerged = remoteStamp.attachingReviewClue(clue)
        XCTAssertNil(remoteMerged.sourceHandle)
        XCTAssertEqual(remoteMerged.recommender, "ichiran.official")
        XCTAssertEqual(remoteMerged.note, "Must try the bun")
        XCTAssertTrue(remoteMerged.sourceEvidence.contains("Creator handle: @la.harbor.eats"))
    }

    @MainActor
    func testExactSearchResolutionKeepsAddressClueAsEvidence() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-address-clue-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        var stamp = Self.correctionStamp()
        stamp.address = "1-31-15 Nishiikebukuro, Toshima"
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.address = "LA Harbor"
        clue.evidence.append("Address clue: 1111 S. Harbor Blvd, San Pedro")
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertEqual(resolved.address, stamp.address)
        XCTAssertEqual(resolved.note, "Must try the bun")
        XCTAssertEqual(ShareRoutePayloadSanitizer.publicNote(resolved.note), "Must try the bun")
        XCTAssertTrue(resolved.sourceEvidence.contains("Address clue: 1111 S. Harbor Blvd, San Pedro"))
        XCTAssertFalse((resolved.note ?? "").contains("Address clue:"))
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionSerializesSavedResultTaps() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-serialize-taps-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-serialize-taps-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.holdNextUpdatePlace()
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stampA = Self.correctionStamp()
        var stampB = Self.correctionStamp()
        stampB.name = "Other Harbor Stamp"
        _ = try vault.saveConfirmedPlace(stampA)
        _ = try vault.saveConfirmedPlace(stampB)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stampA, stampB]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let first = Task { try await map.resolveExactSearchClue(toSavedPlace: stampA) }
        for _ in 0..<200 where supabase.updatePlaceStarted == 0 {
            await Task.yield()
        }
        XCTAssertEqual(supabase.updatePlaceStarted, 1)

        let secondOpened = await map.chooseSavedStampFromExactSearch(stampB)
        XCTAssertNil(secondOpened, "A claimed correction must not open the second stamp")
        XCTAssertEqual(
            map.correctionDrawerError,
            ReviewCandidateError.correctionInFlight.errorDescription
        )

        supabase.resumeHeldUpdatePlace()
        let resolved = try await first.value
        XCTAssertEqual(resolved.id, stampA.id)
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertEqual(supabase.updatedPlaces.map(\.id), [stampA.id])
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
        XCTAssertNil(map.correctionDrawerError)
    }

    @MainActor
    func testPeekCompletionCannotOpenStampAfterSearchIsClosedOrReplaced() async throws {
        for (replacesWithNewClue, failureMode) in [(false, 0), (true, 0), (false, 1), (true, 1), (false, 2), (true, 2)] {
            let vaultURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("peek-stale-\(UUID().uuidString).json")
            let eventsURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("peek-stale-events-\(UUID().uuidString).json")
            defer {
                try? FileManager.default.removeItem(at: vaultURL)
                try? FileManager.default.removeItem(at: eventsURL)
            }
            let supabase = RecordingSupabaseService()
            supabase.holdNextUpdatePlace()
            if failureMode == 1 { supabase.updatePlaceError = NSError(domain: "peek-stale-write", code: 1) }
            if failureMode == 2 { supabase.recordDecisionError = NSError(domain: "peek-stale-decision", code: 2) }
            let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
            let stamp = Self.correctionStamp()
            _ = try vault.saveConfirmedPlace(stamp)
            var clueA = Self.correctionClue(overlappingStamp: true)
            clueA.workflowRunId = UUID()
            let clueB = PlaceReviewCandidate(
                id: UUID(), captureId: nil, workflowRunId: UUID(),
                name: "Unrelated Bookshop", address: "Tokyo", city: "Tokyo",
                latitude: nil, longitude: nil,
                evidence: ["Source URL: https://example.com/independent-bookshop"],
                confidence: 0.8, missingInfo: ["Exact coordinates"],
                status: "review", createdAt: Date()
            )
            let map = MapViewModel(
                supabaseService: supabase, saveLocalVaultService: vault,
                correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
                usesRemotePersistence: true
            )
            map.places = [stamp]
            map.reviewCandidates = [clueA, clueB]
            supabase.remoteReviewCandidates = [clueA, clueB]
            map.beginExactSearchResolution(for: clueA)
            var presentationID = UUID()
            let launchID = presentationID
            let pending = Task { await SaveDoodleMapPeekOpen.perform(
                place: stamp, mapViewModel: map,
                isExactSearchSessionActive: true, exactSearchClueID: clueA.id,
                restoreResolution: {}, isCurrentRequest: { presentationID == launchID }
            ) }
            for _ in 0..<500 where supabase.updatePlaceStarted == 0 { await Task.yield() }
            guard supabase.updatePlaceStarted == 1 else {
                supabase.resumeHeldUpdatePlace()
                pending.cancel()
                XCTFail("Expected the actual merge write to suspend")
                return
            }
            presentationID = UUID()
            map.clearMapSearchResults()
            if replacesWithNewClue { map.beginExactSearchResolution(for: clueB) }
            supabase.resumeHeldUpdatePlace()
            let outcome = await pending.value
            XCTAssertEqual(outcome, .stayOnSearch)
            XCTAssertTrue(map.reviewCandidates.contains { $0.id == clueB.id })
            XCTAssertEqual(map.activeExactSearchClueID, replacesWithNewClue ? clueB.id : nil)
        }
    }

    @MainActor
    func testExactSearchResolutionRestoresSessionWhenMergeWriteFails() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-restore-session-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-restore-session-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.updatePlaceError = NSError(domain: "test", code: 1)
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let failed = await SaveDoodleMapPeekOpen.perform(
            place: stamp, mapViewModel: map,
            isExactSearchSessionActive: true, exactSearchClueID: clue.id,
            restoreResolution: {}, isCurrentRequest: { true }
        )
        XCTAssertEqual(failed, .stayOnSearch, "A failed PATCH must not open a stamp")
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
        XCTAssertEqual(map.activeExactSearchClueID, clue.id)

        supabase.updatePlaceError = nil
        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertEqual(resolved.note, "Must try the bun")
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionRollsBackLocalStampWhenDecisionFails() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-local-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-local-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.recordDecisionError = NSError(domain: "test", code: 2)
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let opened = await map.chooseSavedStampFromExactSearch(stamp)
        XCTAssertNil(opened, "Drawer tap must not open the stamp after a failed correction")
        XCTAssertEqual(map.correctionDrawerError, supabase.recordDecisionError?.localizedDescription)
        XCTAssertFalse(map.correctionDrawerError?.isEmpty == true)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })

        let local = try XCTUnwrap(map.places.first { $0.id == stamp.id })
        XCTAssertEqual(local.note, "Must try the bun")
        XCTAssertFalse(local.sourceEvidence.contains("Original source note"))
        XCTAssertEqual(local.placeHighlights, stamp.placeHighlights)
        let persisted = try XCTUnwrap(vault.confirmedPlaces().first { $0.id == stamp.id })
        XCTAssertFalse(persisted.sourceEvidence.contains("Original source note"))
        XCTAssertEqual(supabase.updatedPlaces.map(\.id), [stamp.id, stamp.id])
        XCTAssertTrue(supabase.updatedPlaces[0].sourceEvidence.contains("Original source note"))
        XCTAssertFalse(supabase.updatedPlaces[1].sourceEvidence.contains("Original source note"))
        XCTAssertEqual(supabase.updatedPlaces[1].note, "Must try the bun")
        XCTAssertEqual(supabase.updatedPlaces[0].wireNoteForPersistence(), "Must try the bun")
        XCTAssertEqual(supabase.updatedPlaces[1].wireNoteForPersistence(), "Must try the bun")
        XCTAssertFalse((supabase.updatedPlaces[0].wireNoteForPersistence() ?? "").hasPrefix("SavvyMemory/"))

        supabase.recordDecisionError = nil
        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertNil(map.correctionDrawerError)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionSurfacesFailedRollbackAfterRetry() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-retry-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-retry-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.recordDecisionError = NSError(domain: "test", code: 2)
        supabase.failingUpdatePlaceCalls = [2]
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let retried = await map.chooseSavedStampFromExactSearch(stamp)
        XCTAssertNil(retried)
        XCTAssertEqual(supabase.updatePlaceStarted, 3, "Merge plus two rollback attempts")
        XCTAssertEqual(supabase.updatedPlaces.count, 2)
        XCTAssertFalse(supabase.updatedPlaces[1].sourceEvidence.contains("Original source note"))
        XCTAssertEqual(map.correctionDrawerError, supabase.recordDecisionError?.localizedDescription)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionSurfacesRollbackErrorWhenRetryFails() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-fail-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-rollback-fail-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.recordDecisionError = NSError(domain: "test", code: 2)
        supabase.failingUpdatePlaceCalls = [2, 3]
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let opened = await map.chooseSavedStampFromExactSearch(stamp)
        XCTAssertNil(opened)
        XCTAssertEqual(supabase.updatePlaceStarted, 3)
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "Rollback never succeeded, so only the merge PATCH was recorded")
        XCTAssertEqual(map.correctionDrawerError, NSError(domain: "test", code: 3).localizedDescription)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
        let local = try XCTUnwrap(map.places.first { $0.id == stamp.id })
        XCTAssertFalse(local.sourceEvidence.contains("Original source note"))

        let replacementClue = Self.correctionClue(overlappingStamp: false)
        map.beginExactSearchResolution(for: replacementClue)
        XCTAssertEqual(map.activeExactSearchClueID, clue.id, "Failed compensation must retain its original recovery lock")
        var other = Self.correctionStamp()
        other.name = "Other Harbor Stamp"
        let secondOpened = await map.chooseSavedStampFromExactSearch(other)
        XCTAssertNil(secondOpened, "A failed rollback must keep the correction claimed on the first stamp")
        XCTAssertEqual(
            map.correctionDrawerError,
            ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
        )
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "Choosing another stamp must not attach the same clue")

        supabase.recordDecisionError = nil
        supabase.failingUpdatePlaceCalls = []
        try await map.rejectReviewCandidate(clue)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })

        var nextClue = Self.correctionClue(overlappingStamp: true)
        nextClue.workflowRunId = UUID()
        nextClue.name = "Later clue"
        map.reviewCandidates = [nextClue]
        map.beginExactSearchResolution(for: nextClue)
        var laterStamp = Self.correctionStamp()
        laterStamp.name = "Later Harbor Stamp"
        laterStamp.latitude = 25.04
        laterStamp.longitude = 121.57
        let laterOpened = await map.chooseSavedStampFromExactSearch(laterStamp)
        XCTAssertEqual(laterOpened?.id, laterStamp.id)
        XCTAssertNil(map.correctionDrawerError)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == nextClue.id })
    }

    @MainActor
    func testExactSearchMapCandidateMergeLocksOnFailedRollback() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-map-merge-lock-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-map-merge-lock-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.recordDecisionError = NSError(domain: "test", code: 2)
        supabase.failingUpdatePlaceCalls = [2, 3]
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let candidate = SaveMapCandidate(
            id: "duplicate-stamp",
            title: stamp.name,
            subtitle: stamp.address,
            latitude: stamp.latitude,
            longitude: stamp.longitude,
            category: .cafe
        )
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.mapCandidates = [candidate]
        map.beginExactSearchResolution(for: clue)

        do {
            _ = try await map.saveMapCandidateAsPlace(candidate)
            XCTFail("A failed decision must reach the caller")
        } catch {
            XCTAssertEqual((error as NSError).domain, "test")
        }
        XCTAssertEqual(supabase.updatePlaceStarted, 3)
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "Rollback never succeeded, so only the merge PATCH was recorded")
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })

        var other = Self.correctionStamp()
        other.name = "Other Harbor Stamp"
        let secondOpened = await map.chooseSavedStampFromExactSearch(other)
        XCTAssertNil(secondOpened, "A failed map-candidate merge rollback must keep the correction claimed on the first stamp")
        XCTAssertEqual(
            map.correctionDrawerError,
            ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
        )
        XCTAssertEqual(supabase.updatedPlaces.count, 1)
    }

    @MainActor
    func testExactSearchNewRowHonorsFailedRollbackLock() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-new-row-lock-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-new-row-lock-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.recordDecisionError = NSError(domain: "test", code: 2)
        supabase.failingUpdatePlaceCalls = [2, 3]
        var savedPlaces: [Place] = []
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let otherCandidate = SaveMapCandidate(
            id: "other-harbor",
            title: "Other Harbor Cafe",
            subtitle: "Santa Monica",
            latitude: 34.0194,
            longitude: -118.4912,
            category: .cafe
        )
        let map = MapViewModel(
            supabaseService: supabase,
            mapCandidatePlaceSaver: { place, _ in savedPlaces.append(place) },
            mapCandidateUserIDProvider: { "owner" },
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.mapCandidates = [otherCandidate]
        map.beginExactSearchResolution(for: clue)

        do {
            _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)
            XCTFail("A failed decision must reach the caller")
        } catch {
            XCTAssertEqual((error as NSError).domain, "test")
        }
        XCTAssertEqual(supabase.updatedPlaces.count, 1)

        do {
            _ = try await map.saveMapCandidateAsPlace(otherCandidate)
            XCTFail("A failed rollback must not insert a new stamp for the same clue")
        } catch ReviewCandidateError.correctionLockedToPreviousStamp {
            // Expected
        }
        XCTAssertTrue(savedPlaces.isEmpty)
        XCTAssertEqual(supabase.recoveryDecisions.count, 0)
        XCTAssertEqual(supabase.updatedPlaces.count, 1)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
        XCTAssertEqual(
            map.correctionDrawerError,
            ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
        )
    }

    @MainActor
    func testExactSearchNewRowClaimsBeforeAwaitAndBlocksInFlightStampTap() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-new-row-inflight-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-new-row-inflight-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.holdNextUpdatePlace()
        var savedPlaces: [Place] = []
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let otherCandidate = SaveMapCandidate(
            id: "other-harbor",
            title: "Other Harbor Cafe",
            subtitle: "Santa Monica",
            latitude: 34.0194,
            longitude: -118.4912,
            category: .cafe
        )
        let map = MapViewModel(
            supabaseService: supabase,
            mapCandidatePlaceSaver: { place, _ in savedPlaces.append(place) },
            mapCandidateUserIDProvider: { "owner" },
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.mapCandidates = [otherCandidate]
        map.beginExactSearchResolution(for: clue)

        let first = Task { try await map.resolveExactSearchClue(toSavedPlace: stamp) }
        for _ in 0..<200 where supabase.updatePlaceStarted == 0 {
            await Task.yield()
        }
        XCTAssertEqual(supabase.updatePlaceStarted, 1)

        do {
            _ = try await map.saveMapCandidateAsPlace(otherCandidate)
            XCTFail("An in-flight stamp merge must block a new-row save")
        } catch ReviewCandidateError.correctionInFlight {
            // Expected
        }
        XCTAssertTrue(savedPlaces.isEmpty)
        XCTAssertEqual(
            map.correctionDrawerError,
            ReviewCandidateError.correctionInFlight.errorDescription
        )

        supabase.resumeHeldUpdatePlace()
        let resolved = try await first.value
        XCTAssertEqual(resolved.id, stamp.id)
        XCTAssertEqual(supabase.updatedPlaces.map(\.id), [stamp.id])
        XCTAssertEqual(supabase.recoveryDecisions.count, 1)
        XCTAssertTrue(savedPlaces.isEmpty)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionDoesNotRollBackAfterSessionChangeOnCommittedDecision() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-session-commit-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-session-commit-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.onRecordDecision = {
            auth.authState = .authenticated(userId: "other")
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        do {
            _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)
            XCTFail("A session change after commit must abort local continuation")
        } catch ReviewCandidateError.sessionChangedAfterCommit {
            // Expected: remote decision stays, local vault/places are not updated for the new session.
        }
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "A committed decision must not PATCH the stamp back after a session change")
        XCTAssertEqual(supabase.recoveryDecisions.count, 1)
        XCTAssertEqual(supabase.fetchPlacesCalls, 0, "Must not refresh the new account's places after a session change")
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id }, "Must skip post-commit local clue removal for the new session")
    }

    @MainActor
    func testLocalOnlyConfirmDoesNotMirrorIntoANewSession() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner-a")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-only-session-swap-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-only-session-swap-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.onSavePlace = {
            auth.authState = .authenticated(userId: "owner-b")
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            entitlementTierProvider: { .free },
            entitlementResolvedProvider: { true },
            usesRemotePersistence: true
        )
        let parked = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Session Swap Cafe",
            address: "1 Swap Road",
            city: nil,
            latitude: 25.0,
            longitude: 121.0,
            evidence: [],
            confidence: 0.9,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        _ = try vault.saveReviewCandidate(parked)
        map.reviewCandidates = [parked]
        map.places = []

        do {
            _ = try await map.saveReviewCandidateAsPlace(parked)
            XCTFail("a session change after /places must not continue locally")
        } catch ReviewCandidateError.sessionChangedAfterCommit {
            // Account A already saved. Do not write that stamp into B.
        }
        XCTAssertEqual(supabase.savedPlaces.count, 1, "account A already saved on the server")
        XCTAssertEqual(supabase.fetchPlacesCalls, 0, "must not refresh the new account")
        XCTAssertTrue(map.places.isEmpty, "must not insert account A's stamp into the new session")
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == parked.id })
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        XCTAssertEqual(try vault.reviewCandidates().first?.id, parked.id)
    }

    @MainActor
    func testSocialSaveDoesNotMirrorIntoANewSession() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner-a")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("social-session-swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let supabase = RecordingSupabaseService()
        supabase.onSavePlace = {
            auth.authState = .authenticated(userId: "owner-b")
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            entitlementTierProvider: { .free },
            entitlementResolvedProvider: { true },
            usesRemotePersistence: true
        )
        let social = Place(
            id: UUID(),
            name: "Social Session Cafe",
            address: "2 Swap Road",
            latitude: 25.1,
            longitude: 121.1,
            googlePlaceId: "social-session-cafe",
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: "Alex",
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
        map.socialPlaces = [social]
        map.places = []

        do {
            _ = try await map.saveSocialPlaceToMySave(social)
            XCTFail("a session change after /places must not continue locally")
        } catch ReviewCandidateError.sessionChangedAfterCommit {
            // Account A already saved. Do not write that stamp into B.
        }
        XCTAssertEqual(supabase.savedPlaces.count, 1, "account A already saved on the server")
        XCTAssertTrue(map.places.isEmpty, "must not insert account A's stamp into the new session")
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        XCTAssertTrue(try vault.confirmedPlaceRecords().allSatisfy { $0.ownerSubject != "owner-b" })
    }

    @MainActor
    func testTakeoutSaveDoesNotPublishIntoANewSession() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner-a")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("takeout-session-swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let supabase = RecordingSupabaseService()
        supabase.onSavePlace = {
            auth.authState = .authenticated(userId: "owner-b")
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            entitlementTierProvider: { .free },
            entitlementResolvedProvider: { true },
            usesRemotePersistence: true
        )
        map.places = []
        let drafts = [
            ImportedPlaceDraft(
                name: "Takeout Session Cafe",
                address: "3 Swap Road",
                latitude: 25.2,
                longitude: 121.2,
                sourceFile: "Saved Places.json",
                sourceFormat: "json",
                reviewState: .readyToSave
            )
        ]

        do {
            _ = try await map.saveImportedPlaces(drafts)
            XCTFail("a session change after /places must not publish into the new session")
        } catch ReviewCandidateError.sessionChangedAfterCommit {
            // Account A already saved. Do not insert that stamp into B.
        }
        XCTAssertEqual(supabase.savedPlaces.count, 1, "account A already saved on the server")
        XCTAssertTrue(map.places.isEmpty, "must not insert account A's Takeout stamp into the new session")
    }

    @MainActor
    func testLocalOnlyConfirmDoesNotMirrorAfterRefreshSessionChange() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner-a")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-only-refresh-swap-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-only-refresh-swap-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.onFetchPlaces = {
            auth.authState = .authenticated(userId: "owner-b")
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            entitlementTierProvider: { .free },
            entitlementResolvedProvider: { true },
            usesRemotePersistence: true
        )
        let parked = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Refresh Swap Cafe",
            address: "2 Swap Road",
            city: nil,
            latitude: 25.1,
            longitude: 121.1,
            evidence: [],
            confidence: 0.9,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        _ = try vault.saveReviewCandidate(parked)
        map.reviewCandidates = [parked]
        map.places = []

        do {
            _ = try await map.saveReviewCandidateAsPlace(parked)
            XCTFail("a session change during confirmed-place refresh must not continue locally")
        } catch ReviewCandidateError.sessionChangedAfterCommit {
            // Account A already saved. Do not write that stamp into B.
        }
        XCTAssertEqual(supabase.savedPlaces.count, 1)
        XCTAssertEqual(supabase.fetchPlacesCalls, 1)
        XCTAssertTrue(map.places.isEmpty)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == parked.id })
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        XCTAssertEqual(try vault.reviewCandidates().first?.id, parked.id)
    }

    @MainActor
    func testExactSearchResolutionDoesNotRollBackAfterCommittedDecision() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-committed-no-rollback-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-committed-no-rollback-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        vault.removeReviewCandidateError = NSError(domain: "test", code: 4)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "A committed decision must not PATCH the stamp back")
        XCTAssertEqual(supabase.recoveryDecisions.count, 1)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
        XCTAssertNil(map.correctionDrawerError)
    }

    @MainActor
    func testExactSearchResolutionOmitsExistingPlaceFromMapCandidateDecision() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-map-candidate-remote-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-map-candidate-remote-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        let runID = UUID()
        var clue = Self.correctionClue(overlappingStamp: false)
        clue.workflowRunId = runID
        let candidate = SaveMapCandidate(
            id: "returned-candidate",
            title: "Review Coffee Xinyi",
            subtitle: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe
        )
        let map = MapViewModel(
            supabaseService: supabase,
            mapCandidatePlaceSaver: { _, _ in },
            mapCandidateUserIDProvider: { "owner" },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.reviewCandidates = [clue]
        map.mapCandidates = [candidate]
        map.beginExactSearchResolution(for: clue)

        let saved = try await map.saveMapCandidateAsPlace(candidate)
        let decision = try XCTUnwrap(supabase.recoveryDecisions.last)
        XCTAssertEqual(decision.finalPlaceId, saved.id)
        XCTAssertNil(decision.finalPlace, "saveMapCandidateAsPlace already inserted the row")
        XCTAssertFalse(decision.body.keys.contains("final_place"))
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionPersistsEveryRetiredLeftoverBeforeRefresh() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-persist-leftovers-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-persist-leftovers-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        let resolvedID = UUID()
        let leftoverID = UUID()
        let resolved = PlaceReviewCandidate(
            id: resolvedID,
            captureId: nil,
            workflowRunId: UUID(),
            name: "Starbucks",
            address: "123 Sunset Blvd",
            city: "Los Angeles",
            latitude: 34.0979,
            longitude: -118.3287,
            evidence: ["Seed"],
            confidence: 0.6,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        let leftover = PlaceReviewCandidate(
            id: leftoverID,
            captureId: nil,
            workflowRunId: UUID(),
            name: "Starbucks",
            address: "125 Sunset Boulevard",
            city: "Los Angeles",
            latitude: 34.0980,
            longitude: -118.3288,
            evidence: ["Nearby recapture"],
            confidence: 0.6,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        supabase.remoteReviewCandidates = [resolved, leftover]
        let map = MapViewModel(
            supabaseService: supabase,
            mapCandidatePlaceSaver: { _, _ in },
            mapCandidateUserIDProvider: { "owner" },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.reviewCandidates = [resolved, leftover]
        map.mapCandidates = [
            SaveMapCandidate(
                id: "nearby-starbucks",
                title: "Starbucks Sunset",
                subtitle: "Los Angeles, CA",
                latitude: 34.0979,
                longitude: -118.3287,
                category: .cafe
            )
        ]
        map.beginExactSearchResolution(for: resolved)

        let candidate = try XCTUnwrap(map.mapCandidates.first)
        _ = try await map.saveMapCandidateAsPlace(candidate)

        let decidedIDs = Set(supabase.recoveryDecisions.compactMap(\.candidateId))
        XCTAssertEqual(decidedIDs, [resolvedID, leftoverID])
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == resolvedID })
        XCTAssertFalse(
            map.reviewCandidates.contains { $0.id == leftoverID },
            "A leftover within 250 m must stay retired after remote refresh"
        )
    }

    @MainActor
    func testExactSearchSettlesEachRunOnceAndPersistsSameRunAndLegacyLeftovers() async throws {
        try await assertGroupedExactSearchPersistence(failOnce: false)
    }

    @MainActor
    func testExactSearchRetriesPartialCommitWithTheSameDecisionIdentity() async throws {
        try await assertGroupedExactSearchPersistence(failOnce: true)
    }

    @MainActor
    func testClosingPartialCorrectionDoesNotClaimOrdinaryMapActionsAndCanResumeOriginalPlan() async throws {
        try await assertGroupedExactSearchPersistence(failOnce: true, closesBeforeRetry: true)
    }

    @MainActor
    private func assertGroupedExactSearchPersistence(failOnce: Bool, closesBeforeRetry: Bool = false) async throws {
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("grouped-exact-\(UUID()).json")
        let eventsURL = FileManager.default.temporaryDirectory.appendingPathComponent("grouped-events-\(UUID()).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        supabase.enforcesTerminalDecisionIdentity = true
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        clue.captureId = UUID()
        var sameRun = clue
        sameRun.id = UUID()
        var otherRun = clue
        otherRun.id = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        otherRun.workflowRunId = UUID()
        var otherRunSibling = otherRun
        otherRunSibling.id = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        otherRunSibling.address = "Different unresolved address from the same source"
        var legacy = clue
        legacy.id = UUID()
        legacy.workflowRunId = nil
        let all = [sameRun, otherRunSibling, legacy, clue, otherRun]
        supabase.remoteReviewCandidates = all
        if failOnce { supabase.failingDecisionRuns = [try XCTUnwrap(clue.workflowRunId)] }
        let stamp = Self.correctionStamp()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = all
        map.beginExactSearchResolution(for: clue)

        if failOnce {
            do {
                _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)
                XCTFail("The originating run must surface its injected failure")
            } catch ReviewCandidateError.exactSearchPartiallyCommitted {
                // The distinct leftover run already accepted the stamp.
            }
            XCTAssertEqual(map.reviewCandidates.count, all.count)
            XCTAssertEqual(supabase.updatedPlaces.count, 1, "Never roll back a stamp referenced by an accepted decision")
            let previousDecisions = supabase.recoveryDecisions
            if closesBeforeRetry {
                map.clearMapSearchResults()
                XCTAssertFalse(map.hasActiveExactSearchResolution)
                let unclaimed = await map.chooseSavedStampFromExactSearch(stamp)
                XCTAssertNil(unclaimed, "Closing must suspend retained recovery intent")
                XCTAssertEqual(supabase.recoveryDecisions, previousDecisions)
                let ordinary = SaveMapCandidate(id: "ordinary-after-close", title: "Ordinary new stamp", subtitle: "Paris", latitude: 48.8566, longitude: 2.3522, category: .cafe)
                let ordinaryStamp = try await map.saveMapCandidateAsPlace(ordinary)
                XCTAssertEqual(ordinaryStamp.name, "Ordinary new stamp")
                XCTAssertEqual(supabase.recoveryDecisions, previousDecisions)
                XCTAssertEqual(map.reviewCandidates.count, all.count)
                map.beginExactSearchResolution(for: clue)
                XCTAssertTrue(map.hasActiveExactSearchResolution)
                do {
                    _ = try await map.resolveExactSearchClue(toSavedPlace: ordinaryStamp)
                    XCTFail("An explicitly resumed partial plan must retain its original stamp lock")
                } catch ReviewCandidateError.correctionLockedToPreviousStamp {
                    // The original decision snapshots remain available for retry.
                }
            }
            supabase.failingDecisionRuns = []
            try await map.refreshReviewCandidates()
            XCTAssertFalse(map.reviewCandidates.contains { $0.id == otherRun.id })
            XCTAssertTrue(map.reviewCandidates.contains { $0.id == otherRunSibling.id })
            _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)
            XCTAssertTrue(previousDecisions.allSatisfy { supabase.recoveryDecisions.contains($0) })
        } else {
            _ = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        }
        XCTAssertEqual(Set(supabase.recoveryDecisionRuns), Set([clue.workflowRunId!, otherRun.workflowRunId!]))
        XCTAssertEqual(supabase.recoveryDecisions.count, 2, "One terminal decision per run, including retries")
        XCTAssertTrue(supabase.recoveryDecisions.contains { $0.candidateId == clue.id })
        let decidedIDs = Set(supabase.recoveryDecisions.compactMap(\.candidateId))
        let patchedIDs = Set(supabase.candidateStatusUpdates.map { $0.id })
        XCTAssertEqual(decidedIDs.union(patchedIDs), Set(all.map(\.id)))
        XCTAssertTrue(supabase.candidateStatusUpdates.allSatisfy { $0.status == "saved" && $0.placeID == stamp.id })
        XCTAssertTrue(map.reviewCandidates.isEmpty, "Remote refresh must not restore a skipped same-run leftover")
    }

    @MainActor
    func testExactSearchTransportRejectsChangedAccountBeforeSendingPayload() async throws {
        for phase in ExactSearchTransportPhase.allCases {
            try await assertExactSearchTransport(phase, switchesAccount: true)
        }
    }

    @MainActor
    func testExactSearchTransportKeepsSameAccountInsertAndMergeWorking() async throws {
        try await assertExactSearchTransport(.insert, switchesAccount: false)
        try await assertExactSearchTransport(.returnedMerge, switchesAccount: false)
        try await assertExactSearchTransport(.chosenMerge, switchesAccount: false)
    }

    private enum ExactSearchTransportPhase: CaseIterable {
        case insert, returnedMerge, chosenMerge, decision, rollback
        var suspendedTokenCall: Int {
            switch self {
            case .insert, .returnedMerge, .chosenMerge: return 1
            case .decision: return 2
            case .rollback: return 3
            }
        }
    }

    @MainActor
    private func assertExactSearchTransport(
        _ phase: ExactSearchTransportPhase, switchesAccount: Bool
    ) async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        let owner = "did:privy:exact-owner"
        auth.authState = .authenticated(userId: owner)
        let generation = auth.sessionGeneration
        defer { auth.authState = previousAuth }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("exact-token-\(UUID()).json")
        let eventsURL = FileManager.default.temporaryDirectory.appendingPathComponent("exact-token-events-\(UUID()).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
            ExactSearchRequestURLProtocol.reset()
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        // Real workflow transport for the decision/rollback scenarios; simpler
        // legacy status response for the successful insert/merge controls.
        clue.workflowRunId = (phase == .decision || phase == .rollback) ? UUID() : nil
        let candidate = SaveMapCandidate(
            id: "token-result", title: phase == .insert ? "Distant cafe" : stamp.name,
            subtitle: phase == .insert ? "Santa Monica" : stamp.address,
            latitude: phase == .insert ? 34.0194 : stamp.latitude,
            longitude: phase == .insert ? -118.4912 : stamp.longitude, category: .cafe
        )
        ExactSearchRequestURLProtocol.reset()
        ExactSearchRequestURLProtocol.failsDecision = phase == .rollback
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExactSearchRequestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let gate = ExactSearchTokenGate(suspendedCall: phase.suspendedTokenCall)
        let service = SupabaseService(apiBaseURL: "https://exact-search.test", session: session,
            accessTokenProvider: { await gate.token() })
        let map = MapViewModel(
            supabaseService: service,
            mapCandidatePlaceSaver: { place, owner in try await service.savePlace(place, userId: owner) },
            mapCandidateUserIDProvider: { auth.currentUserId },
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.mapCandidates = [candidate]
        map.beginExactSearchResolution(for: clue)
        let pending = Task {
            if phase == .chosenMerge { return try await map.resolveExactSearchClue(toSavedPlace: stamp) }
            return try await map.saveMapCandidateAsPlace(candidate)
        }
        // Real URLSession hops may outlive a fixed number of executor yields.
        // Bound the wait without ever suspending an unscoped background call.
        for _ in 0..<500 where !gate.isSuspended {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard gate.isSuspended else {
            gate.resume()
            pending.cancel()
            XCTFail("Exact-search must propagate its TaskLocal before token lookup at \(phase)")
            return
        }
        XCTAssertEqual(gate.scopes.count, phase.suspendedTokenCall)
        XCTAssertTrue(gate.scopes.allSatisfy { $0.owner == owner && $0.generation == generation })
        let writesBeforeResume = ExactSearchRequestURLProtocol.requests.filter { $0.httpMethod != "GET" }
        XCTAssertEqual(writesBeforeResume.count, phase.suspendedTokenCall - 1)
        var newPlace = Self.correctionStamp()
        newPlace.name = "Other account memory"
        if switchesAccount {
            auth.authState = .authenticated(userId: "did:privy:other")
            map.places = [newPlace]
            map.reviewCandidates = []
            try vault.removeConfirmedPlace(stamp)
            _ = try vault.saveConfirmedPlace(newPlace)
        }
        let vaultBeforeResume = try Data(contentsOf: vaultURL)
        gate.resume()
        if switchesAccount {
            do {
                _ = try await pending.value
                XCTFail("Changed session must cancel before sending the old payload")
            } catch ReviewCandidateError.sessionChangedAfterCommit {}
            let writesAfter = ExactSearchRequestURLProtocol.requests.filter { $0.httpMethod != "GET" }
            XCTAssertEqual(writesAfter.count, writesBeforeResume.count, "No mutation may leave after the token resumes as B")
            XCTAssertFalse(writesAfter.contains { $0.value(forHTTPHeaderField: "Authorization") == "Bearer other-token" })
            if phase == .insert {
                XCTAssertFalse(writesAfter.contains { $0.httpMethod == "POST" && $0.url?.path == "/places" })
            }
            XCTAssertEqual(map.places.map(\.id), [newPlace.id])
            XCTAssertEqual(try Data(contentsOf: vaultURL), vaultBeforeResume)
        } else {
            let saved = try await pending.value
            let writes = ExactSearchRequestURLProtocol.requests.filter { $0.httpMethod != "GET" }
            XCTAssertEqual(writes.count, 2, "A valid session still saves and retires its legacy clue")
            XCTAssertTrue(writes.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer owner-token" })
            let first = try XCTUnwrap(writes.first)
            XCTAssertEqual(first.httpMethod, phase == .insert ? "POST" : "PATCH")
            let body = try XCTUnwrap(first.httpBody)
            let values = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(values["name"] as? String, phase == .insert ? candidate.title : stamp.name)
            XCTAssertTrue(map.places.contains { $0.id == saved.id })
            XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
            XCTAssertTrue(gate.scopes.allSatisfy { $0.owner == owner && $0.generation == generation },
                          "Decisions and readbacks inherit the same session as the save")
        }
    }

    @MainActor
    func testReturnedStampPatchResponsesAfterAccountChangePreserveNewSession() async throws {
        for fails in [false, true] {
            try await assertExactSearchSuspension(.stampPatch, fails: fails)
            try await assertExactSearchSuspension(.stampPatch, fails: fails, signsOut: true)
        }
    }

    @MainActor
    func testOldExactSearchCompletionCannotReleaseNewAccountOperation() async throws {
        try await assertExactSearchSuspension(.stampPatch, startsNewOperation: true)
    }

    @MainActor
    func testExactSearchReadbacksAfterAccountSwitchDoNotMirrorOrFocusOldStamp() async throws {
        try await assertExactSearchSuspension(.existingReadback)
        try await assertExactSearchSuspension(.newReadback)
    }

    @MainActor
    func testExactSearchRollbackResponsesAfterAccountSwitchDoNotRestoreOrRetry() async throws {
        try await assertExactSearchSuspension(.rollback, fails: false)
        try await assertExactSearchSuspension(.rollback, fails: true)
    }

    @MainActor
    func testExactSearchNewSaveFailureAfterAccountSwitchDoesNotRestoreResolution() async throws {
        try await assertExactSearchSuspension(.newSave, fails: true)
    }

    @MainActor
    func testChosenStampLateFailureDoesNotSetNewAccountDrawerError() async throws {
        try await assertExactSearchSuspension(.chosenStamp, fails: true)
    }

    private enum ExactSearchSuspension {
        case stampPatch, existingReadback, newReadback, rollback, newSave, chosenStamp
    }

    @MainActor
    private func assertExactSearchSuspension(
        _ phase: ExactSearchSuspension, fails: Bool = false, signsOut: Bool = false,
        startsNewOperation: Bool = false
    ) async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner")
        defer { auth.authState = previousAuth }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("exact-boundary-\(UUID()).json")
        let eventsURL = FileManager.default.temporaryDirectory.appendingPathComponent("exact-boundary-events-\(UUID()).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let service = RecordingSupabaseService()
        let isNew = phase == .newReadback || phase == .newSave
        let readsBack = phase == .existingReadback || phase == .newReadback
        let heldUpdateCall = phase == .rollback ? 2 : 1
        if readsBack {
            service.holdNextFetchPlaces = true
            service.returnsPersistedPlaces = true
        } else if phase == .newSave {
            service.holdNextSavePlace = true
            service.savePlaceError = NSError(domain: "test.insert", code: 503)
        } else {
            service.heldUpdatePlaceCalls = [heldUpdateCall]
            if fails { service.failingUpdatePlaceCalls = [heldUpdateCall] }
        }
        if phase == .rollback { service.recordDecisionError = NSError(domain: "test.decision", code: 503) }
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        let candidate = SaveMapCandidate(
            id: "returned-result", title: isNew ? "New distant cafe" : stamp.name,
            subtitle: isNew ? "Santa Monica" : stamp.address,
            latitude: isNew ? 34.0194 : stamp.latitude,
            longitude: isNew ? -118.4912 : stamp.longitude, category: .cafe
        )
        let map = MapViewModel(
            supabaseService: service,
            mapCandidatePlaceSaver: { place, owner in try await service.savePlace(place, userId: owner) },
            mapCandidateUserIDProvider: { auth.currentUserId },
            saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.mapCandidates = [candidate]
        map.beginExactSearchResolution(for: clue)
        let pending = Task { () throws -> Place? in
            if phase == .chosenStamp { return await map.chooseSavedStampFromExactSearch(stamp) }
            return try await map.saveMapCandidateAsPlace(candidate)
        }
        func isSuspended() -> Bool {
            if readsBack { return service.fetchPlacesCalls == 1 }
            if phase == .newSave { return service.savePlaceStarted == 1 }
            return service.updatePlaceStarted == heldUpdateCall
        }
        for _ in 0..<500 where !isSuspended() { await Task.yield() }
        guard isSuspended() else {
            service.resumeHeldUpdatePlace()
            service.resumeHeldFetchPlaces()
            service.resumeHeldSavePlace()
            pending.cancel()
            XCTFail("Expected the production exact-search path to suspend at \(phase)")
            return
        }
        auth.authState = signsOut ? .unauthenticated : .authenticated(userId: "other")
        var newPlace = Self.correctionStamp()
        newPlace.name = "New account stamp"
        var newClue = Self.correctionClue(overlappingStamp: false)
        newClue.id = UUID()
        newClue.workflowRunId = UUID()
        let newCandidate = SaveMapCandidate(
            id: "new-account-result", title: newPlace.name, subtitle: newPlace.address,
            latitude: startsNewOperation ? 34.0194 : newPlace.latitude,
            longitude: startsNewOperation ? -118.4912 : newPlace.longitude, category: .cafe
        )
        map.places = [newPlace]
        map.reviewCandidates = [newClue]
        map.mapCandidates = [newCandidate]
        map.selectedMapCandidate = newCandidate
        map.selectedPlace = newPlace
        if phase != .newSave { map.beginExactSearchResolution(for: newClue) }
        var newPending: Task<Place, Error>?
        if startsNewOperation {
            service.holdNextSavePlace = true
            newPending = Task { try await map.saveMapCandidateAsPlace(newCandidate) }
            for _ in 0..<500 where service.savePlaceStarted == 0 { await Task.yield() }
            XCTAssertEqual(service.savePlaceStarted, 1, "The new account can claim its own operation")
        }
        try vault.removeConfirmedPlace(stamp)
        _ = try vault.saveConfirmedPlace(newPlace)
        let vaultBefore = try Data(contentsOf: vaultURL)
        let requestsBefore = service.updatePlaceStarted
        service.resumeHeldUpdatePlace()
        service.resumeHeldFetchPlaces()
        if !startsNewOperation { service.resumeHeldSavePlace() }
        if phase == .chosenStamp {
            let chosen = try await pending.value
            XCTAssertNil(chosen)
        } else {
            do {
                _ = try await pending.value
                XCTFail("An old session must abort its continuation")
            } catch ReviewCandidateError.sessionChangedAfterCommit {}
        }
        XCTAssertEqual(map.places.map(\.id), [newPlace.id])
        XCTAssertEqual(map.reviewCandidates.map(\.id), [newClue.id])
        XCTAssertEqual(map.mapCandidates.map(\.id), [newCandidate.id])
        XCTAssertEqual(map.selectedMapCandidate?.id, newCandidate.id)
        XCTAssertEqual(map.selectedPlace?.id, newPlace.id)
        if phase == .newSave || startsNewOperation {
            XCTAssertFalse(map.hasActiveExactSearchResolution, "An old failure cannot replant its resolution")
        } else {
            XCTAssertTrue(map.mapCandidate(newCandidate, resolvesReviewCandidateID: newClue.id))
        }
        XCTAssertNil(map.correctionDrawerError, "A late failure must not populate B's drawer")
        XCTAssertEqual(try Data(contentsOf: vaultURL), vaultBefore)
        XCTAssertEqual(service.updatePlaceStarted, requestsBefore, "No compensating request may use B's credentials")
        XCTAssertEqual(service.recoveryDecisions.count, readsBack ? 1 : 0)
        if let newPending {
            let blocked = await map.chooseSavedStampFromExactSearch(newPlace)
            XCTAssertNil(blocked)
            XCTAssertEqual(map.correctionDrawerError, ReviewCandidateError.correctionInFlight.errorDescription,
                           "Finishing A must not release B's active operation")
            service.resumeHeldSavePlace()
            let savedForB = try await newPending.value
            XCTAssertTrue(map.places.contains { $0.id == savedForB.id })
        }
    }

    @MainActor
    func testExactSearchSiblingPatchSuccessAfterAccountSwitchDoesNotTouchNewAccount() async throws {
        try await assertSiblingPatchAccountSwitch(fails: false)
    }

    @MainActor
    func testExactSearchSiblingPatchFailureAfterAccountSwitchDoesNotRestoreOldAccount() async throws {
        try await assertSiblingPatchAccountSwitch(fails: true)
    }

    @MainActor
    func testExactSearchSiblingPatchResponsesAfterSignOutDoNotRestoreOldAccount() async throws {
        try await assertSiblingPatchAccountSwitch(fails: false, signsOut: true)
        try await assertSiblingPatchAccountSwitch(fails: true, signsOut: true)
    }

    @MainActor
    private func assertSiblingPatchAccountSwitch(fails: Bool, signsOut: Bool = false) async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner")
        defer { auth.authState = previousAuth }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("patch-session-\(UUID()).json")
        let eventsURL = FileManager.default.temporaryDirectory.appendingPathComponent("patch-events-\(UUID()).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let supabase = RecordingSupabaseService()
        supabase.holdNextCandidateStatusUpdate = true
        if fails { supabase.candidateStatusError = NSError(domain: "test.patch", code: 503) }
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.workflowRunId = UUID()
        var sibling = clue
        sibling.id = UUID()
        let stamp = Self.correctionStamp()
        let map = MapViewModel(
            supabaseService: supabase, saveLocalVaultService: vault,
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.places = [stamp]
        map.reviewCandidates = [clue, sibling]
        map.beginExactSearchResolution(for: clue)
        let pending = Task { try await map.resolveExactSearchClue(toSavedPlace: stamp) }
        for _ in 0..<200 where supabase.candidateStatusStarted == 0 { await Task.yield() }
        XCTAssertEqual(supabase.candidateStatusStarted, 1)
        auth.authState = signsOut ? .unauthenticated : .authenticated(userId: "other")
        // Represent the new account's loaded state while the old PATCH is suspended.
        var newPlace = Self.correctionStamp()
        newPlace.name = "New account place"
        map.places = [newPlace]
        map.reviewCandidates = [sibling]
        try vault.removeConfirmedPlace(stamp)
        _ = try vault.saveConfirmedPlace(newPlace)
        let vaultBeforeResponse = try Data(contentsOf: vaultURL)
        supabase.resumeHeldCandidateStatusUpdate()
        do {
            _ = try await pending.value
            XCTFail("A response for the old account must abort continuation")
        } catch ReviewCandidateError.sessionChangedAfterCommit {}
        XCTAssertEqual(map.places.map(\.id), [newPlace.id])
        XCTAssertEqual(map.reviewCandidates.map(\.id), [sibling.id], "Do not retire new-session rows")
        XCTAssertFalse(map.hasActiveExactSearchResolution, "Do not resurrect the old account's retry plan")
        XCTAssertEqual(try Data(contentsOf: vaultURL), vaultBeforeResponse, "Neither success nor failure may mirror old data")
        XCTAssertEqual(supabase.updatedPlaces.count, 1, "Never roll back under the new account")
        XCTAssertEqual(supabase.fetchPlacesCalls, 0)
    }

    @MainActor
    func testNewRowConfirmStillSendsFinalPlace() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        auth.authState = .authenticated(userId: "owner")
        defer { auth.authState = previousAuth }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("new-row-confirm-\(UUID().uuidString).json")
        let eventsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("new-row-confirm-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
        }
        let supabase = RecordingSupabaseService()
        var clue = Self.correctionClue(overlappingStamp: false)
        clue.name = "Brand New Harbor Cafe"
        clue.address = "100 New Harbor Rd"
        clue.latitude = 34.01
        clue.longitude = -118.49
        clue.workflowRunId = UUID()
        let map = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL),
            usesRemotePersistence: true
        )
        map.reviewCandidates = [clue]

        let saved = try await map.saveReviewCandidateAsPlace(clue)
        let decision = try XCTUnwrap(supabase.recoveryDecisions.last)
        XCTAssertEqual(decision.finalPlaceId, saved.id)
        XCTAssertEqual(decision.finalPlace?.id, saved.id)
        XCTAssertNotNil(decision.finalPlace, "New-row confirm must send final_place so the backend can insert the stamp")
        XCTAssertEqual(decision.body["final_place_id"] as? String, saved.id.uuidString)
        XCTAssertEqual((decision.body["final_place"] as? [String: Any])?["id"] as? String, saved.id.uuidString)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionDropsCoordinateHandleOnSavedStamp() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-coord-handle-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let stamp = Self.correctionStamp()
        _ = try vault.saveConfirmedPlace(stamp)
        var clue = Self.correctionClue(overlappingStamp: true)
        clue.sourceHandle = "33.7405"
        clue.evidence = [
            "Original source note",
            "Source URL: https://www.instagram.com/p/harborovenpizza/",
        ]
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        map.places = [stamp]
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        let resolved = try await map.resolveExactSearchClue(toSavedPlace: stamp)
        XCTAssertNil(resolved.sourceHandle)
        XCTAssertNil(resolved.recommender)
        XCTAssertTrue(resolved.sourceEvidence.contains("Original source note"))
        XCTAssertTrue(resolved.sourceEvidence.contains("Source URL: https://www.instagram.com/p/harborovenpizza/"))
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSearchResolutionIgnoresSavedPlaceWithoutActiveClue() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-search-saved-noop-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        _ = try vault.saveSourceOnly(url: URL(string: "https://example.com/still-pending")!, note: "Keep this clue")
        let clue = try XCTUnwrap(vault.reviewCandidates().first)
        let map = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        let savedPlace = try await map.saveMapCandidateAsPlace(
            SaveMapCandidate(
                id: "unrelated-saved",
                title: "Unrelated Stamp",
                subtitle: "Taipei",
                latitude: 25.033,
                longitude: 121.565,
                category: .cafe
            )
        )
        map.reviewCandidates = [clue]

        let opened = await map.chooseSavedStampFromExactSearch(savedPlace)
        XCTAssertNil(opened, "Without an active correction the drawer tap must not look successful")
        XCTAssertEqual(map.correctionDrawerError, ReviewCandidateError.noActiveCorrectionSession.errorDescription)
        XCTAssertFalse(map.correctionDrawerError?.isEmpty == true)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
        let reloaded = SaveLocalVaultService(overrideVaultURL: vaultURL)
        XCTAssertEqual(try reloaded.reviewCandidates().map(\.id), [clue.id])
    }

    @MainActor
    func testPlainMapSearchUsesExactTextAndNewerResultsWin() async {
        let search = ControlledMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(Self.taipeiViewport)
        let old = Task { await map.searchMapPlaces("old cafe") }
        await search.waitUntilRequested("old cafe")
        let new = Task { await map.searchMapPlaces("new cafe") }
        await search.waitUntilRequested("new cafe")
        let candidate = SaveMapCandidate(id: "new", title: "New Cafe", subtitle: "Taipei", latitude: 25.03, longitude: 121.56, category: .cafe)
        search.complete(query: "new cafe", with: [candidate])
        await new.value
        search.complete(query: "old cafe", with: [])
        await old.value
        XCTAssertEqual(map.mapCandidates.map(\.id), ["new"])
        XCTAssertFalse(map.isLoadingMapCandidates)
        await map.searchMapPlaces("  ")
        XCTAssertTrue(map.mapCandidates.isEmpty)
    }

    @MainActor
    func testOlderMapSearchCannotOverwriteNewerResultsOrResolution() async throws {
        let search = ControlledMapCandidateSearchService()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("map-search-generation-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let oldCandidate = SaveMapCandidate(
            id: "old-result",
            title: "Old Search Result",
            subtitle: "Taipei",
            latitude: 25.03,
            longitude: 121.56,
            category: .cafe
        )
        let newCandidate = SaveMapCandidate(
            id: "new-result",
            title: "New Search Result",
            subtitle: "Taipei",
            latitude: 25.04,
            longitude: 121.57,
            category: .cafe
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "New Search Result",
            address: "Taipei",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: [],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )

        let oldTask = Task { @MainActor in
            await map.prepareMapCandidatesForDrawerQuery("A Cheng Goose")
        }
        await search.waitUntilRequested("A Cheng Goose")
        let newTask = Task { @MainActor in
            await map.prepareMapCandidatesForDrawerQuery("Aki matcha bar")
        }
        await search.waitUntilRequested("Aki matcha bar")

        search.complete(query: "Aki matcha bar", with: [newCandidate])
        guard case .current(let currentCandidates) = await newTask.value else {
            return XCTFail("The newest search must remain current")
        }
        XCTAssertEqual(currentCandidates.map(\.id), [newCandidate.id])
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)

        search.complete(query: "A Cheng Goose", with: [oldCandidate])
        guard case .superseded = await oldTask.value else {
            return XCTFail("The older response must be marked superseded")
        }
        XCTAssertEqual(map.mapCandidates.map(\.id), [newCandidate.id])

        try await map.saveMapCandidateAsPlace(newCandidate)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    @MainActor
    func testExactSaveFailureStaysFailClosedAfterSearchIsInvalidated() async throws {
        let saver = SuspendedMapCandidatePlaceSaver()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-save-failure-\(UUID().uuidString).json")
        let correctionURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-save-failure-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: correctionURL)
        }
        let map = MapViewModel(
            mapCandidatePlaceSaver: { place, userID in
                try await saver.save(place: place, userID: userID)
            },
            mapCandidateUserIDProvider: { "exact-save-test" },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: correctionURL),
            usesRemotePersistence: true
        )
        let fixture = exactSaveFixture()
        map.reviewCandidates = [fixture.clue]
        map.mapCandidates = [fixture.candidate]
        map.beginExactSearchResolution(for: fixture.clue)

        let saveTask = Task { @MainActor in
            try await map.saveMapCandidateAsPlace(fixture.candidate)
        }
        await saver.waitUntilStarted()
        map.clearMapSearchResults()
        saver.fail()

        do {
            try await saveTask.value
            XCTFail("The remote failure must reach the caller")
        } catch is SuspendedMapCandidatePlaceSaver.Failure {
            // Expected.
        }
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == fixture.clue.id })
        XCTAssertTrue(map.places.isEmpty)
    }

    @MainActor
    func testExactSaveSuccessUsesEntrySnapshotAfterSearchIsInvalidated() async throws {
        let saver = SuspendedMapCandidatePlaceSaver()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-save-success-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            mapCandidatePlaceSaver: { place, userID in
                try await saver.save(place: place, userID: userID)
            },
            mapCandidateUserIDProvider: { "exact-save-test" },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        let fixture = exactSaveFixture()
        map.reviewCandidates = [fixture.clue]
        map.mapCandidates = [fixture.candidate]
        map.beginExactSearchResolution(for: fixture.clue)

        let saveTask = Task { @MainActor in
            try await map.saveMapCandidateAsPlace(fixture.candidate)
        }
        await saver.waitUntilStarted()
        map.clearMapSearchResults()
        saver.succeed()
        try await saveTask.value

        XCTAssertFalse(map.reviewCandidates.contains { $0.id == fixture.clue.id })
        XCTAssertEqual(map.places.first?.name, fixture.candidate.title)
    }

    @MainActor
    func testDrawerMapSearchGateRejectsOlderAndCancelledRequests() {
        var gate = MapSearchRequestGate()
        let first = gate.begin()
        let second = gate.begin()

        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))

        gate.cancel()
        XCTAssertFalse(gate.isCurrent(second))
    }

    @MainActor
    func testPlainTextClueImportsWithoutRequiringAURL() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("plain-text-clue-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )

        let importedIDs = try await map.importSharedTextAsReviewCandidates("鼎泰豐 信義店")

        XCTAssertFalse(importedIDs.isEmpty)
        XCTAssertEqual(map.reviewCandidates.first?.id, importedIDs.first)
        XCTAssertFalse(map.reviewCandidates.first?.name.isEmpty ?? true)
    }

    @MainActor
    func testLocalInstagramHandleListImportExcludesOlderClues() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("instagram-handle-list-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        _ = try vault.saveReviewCandidate(ReviewDemoSeed.reviewCandidates()[0])
        let map = MapViewModel(
            saveLocalVaultService: vault,
            usesRemotePersistence: false
        )
        await map.loadPlaces(force: true)
        XCTAssertTrue(map.reviewCandidates.contains { $0.name == ReviewDemoSeed.harborOvenPizzaName })

        let importedIDs = try await map.importSharedTextAsReviewCandidates("""
        The coffee shops in Los Angeles County I always return to
        @theboyandthebearco @stereoscopecoffee @musocoffeela
        @elorea @archives.ofus @fasttimescoffee @est.today.cafe @moducafe
        https://www.instagram.com/reel/DYsbskQyclc/
        """)

        XCTAssertEqual(importedIDs.count, 8)
        let imported = map.reviewCandidates.filter { importedIDs.contains($0.id) }
        XCTAssertEqual(imported.count, 8)
        XCTAssertFalse(imported.contains { $0.name.localizedCaseInsensitiveContains("Harbor Oven") })
        XCTAssertTrue(map.reviewCandidates.contains { $0.name == ReviewDemoSeed.harborOvenPizzaName })
        XCTAssertTrue(imported.contains { $0.name == "Theboyandthebearco" })
        XCTAssertTrue(imported.contains { $0.name == "Moducafe" })
    }

    @MainActor
    func testSavedPlaceHandoffClearsRouteAndRefocusesAlreadySelectedStamp() throws {
        let map = MapViewModel()
        let stamp = place(
            name: "Saved Stop", address: "Taipei", category: .food,
            latitude: 25.04, longitude: 121.54
        )
        var route = [
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
            CLLocationCoordinate2D(latitude: 34.1184, longitude: -118.3004)
        ]
        map.places = [stamp]
        map.selectedPlace = stamp
        map.activeFilter = [UUID()]
        map.routeCoordinates = route
        map.calculatedRoute = MKPolyline(coordinates: &route, count: route.count)
        map.cameraPosition = .region(MKCoordinateRegion(
            center: route[0], span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
        ))

        map.showSavedPlaceOnMap(stamp)

        XCTAssertTrue(map.routeCoordinates.isEmpty)
        XCTAssertNil(map.calculatedRoute)
        XCTAssertNil(map.activeFilter)
        XCTAssertEqual(map.selectedPlace?.id, stamp.id)
        let region = try XCTUnwrap(map.cameraPosition.region)
        XCTAssertEqual(region.center.latitude, stamp.latitude, accuracy: 0.000001)
        XCTAssertEqual(region.center.longitude, stamp.longitude, accuracy: 0.000001)
    }

    @MainActor
    func testMapNonRouteActionsClearStaleTripRoute() {
        let map = MapViewModel()
        var route = [
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
            CLLocationCoordinate2D(latitude: 34.1184, longitude: -118.3004)
        ]
        map.routeCoordinates = route
        map.calculatedRoute = MKPolyline(coordinates: &route, count: route.count)

        map.apply(MapActionData(
            type: .filterPins,
            placeIds: [UUID().uuidString],
            lat: nil,
            lng: nil,
            span: nil
        ))

        XCTAssertTrue(map.routeCoordinates.isEmpty)
        XCTAssertNil(map.calculatedRoute)

        map.routeCoordinates = route
        map.calculatedRoute = MKPolyline(coordinates: &route, count: route.count)
        map.apply(MapActionData(
            type: .focusRegion,
            placeIds: nil,
            lat: 34.0522,
            lng: -118.2437,
            span: 0.03
        ))

        XCTAssertTrue(map.routeCoordinates.isEmpty)
        XCTAssertNil(map.calculatedRoute)
    }

    @MainActor
    func testShortShowRouteActionClearsStaleTripRoute() async {
        let savedPlace = place(name: "Saved Stop", address: "Los Angeles, CA", category: .food)
        let map = MapViewModel()
        var route = [
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
            CLLocationCoordinate2D(latitude: 34.1184, longitude: -118.3004)
        ]
        map.places = [savedPlace]
        map.routeCoordinates = route
        map.calculatedRoute = MKPolyline(coordinates: &route, count: route.count)

        map.apply(MapActionData(
            type: .showRoute,
            placeIds: [savedPlace.id.uuidString, UUID().uuidString],
            lat: nil,
            lng: nil,
            span: nil
        ))
        await Task.yield()

        XCTAssertNil(map.calculatedRoute)
    }

    @MainActor
    func testSelectedApplePOIBecomesEphemeralUnsavedMapCandidateDetail() {
        let map = MapViewModel()
        let coordinate = CLLocationCoordinate2D(latitude: 33.6846, longitude: -117.8265)

        map.selectMapPOI(
            title: "Utopia Euro Caffe",
            coordinate: coordinate,
            pointOfInterestCategory: "MKPOICategoryCafe"
        )

        let candidate = map.selectedMapCandidate
        XCTAssertEqual(candidate?.title, "Utopia Euro Caffe")
        XCTAssertEqual(candidate?.subtitle, "Selected on map")
        XCTAssertEqual(candidate?.category, .cafe)
        XCTAssertTrue(map.mapCandidates.isEmpty)
        XCTAssertTrue(candidate?.evidence.contains("Apple Maps POI") == true)
        XCTAssertNil(map.selectedPlace)
    }

    @MainActor
    func testSelectedApplePOIMatchesSavedPlaceInsteadOfCreatingUnsavedCandidate() {
        let savedPlace = place(
            name: "Utopia Euro Caffe",
            address: "Irvine, CA",
            category: .cafe,
            latitude: 33.6846,
            longitude: -117.8265
        )
        let map = MapViewModel()
        map.places = [savedPlace]

        map.selectMapPOI(
            title: "Utopia Euro Caffe",
            coordinate: CLLocationCoordinate2D(latitude: 33.68461, longitude: -117.82651),
            pointOfInterestCategory: "MKPOICategoryCafe"
        )

        XCTAssertEqual(map.selectedPlace?.id, savedPlace.id)
        XCTAssertNil(map.selectedMapCandidate)
        XCTAssertTrue(map.mapCandidates.isEmpty)
    }

    @MainActor
    func testUnsavedMapCandidatesSortByDistanceWhenScoresTie() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "咖啡廳",
            places: [],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Far Coffee",
                    subtitle: "Irvine, CA",
                    latitude: 33.6800,
                    longitude: -117.8200,
                    category: .cafe,
                    distanceMeters: 1_200,
                    evidence: ["Distance: 1.2 km away"]
                ),
                SaveMapCandidate(
                    title: "Near Coffee",
                    subtitle: "Irvine, CA",
                    latitude: 33.6846,
                    longitude: -117.8265,
                    category: .cafe,
                    distanceMeters: 120,
                    evidence: ["Distance: 120 m away"]
                )
            ]
        )

        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Near Coffee", "Far Coffee"])
    }

    @MainActor
    func testRestaurantSearchReturnsSavedAndUnsavedCandidatesWhenPrepared() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "我想找餐廳",
            places: [
                place(
                    name: "Saved Sushi",
                    address: "Irvine, CA",
                    category: .food
                )
            ],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Unsaved Ramen",
                    subtitle: "Irvine, CA",
                    latitude: 33.6846,
                    longitude: -117.8265,
                    category: .food,
                    rating: 4.6,
                    reviewCount: 420,
                    sourceURL: "https://maps.apple.com/?q=Unsaved+Ramen",
                    sourcePlatform: .other,
                    evidence: ["Apple Maps result", "Search: restaurant"]
                ),
                SaveMapCandidate(
                    title: "Unsaved Coffee",
                    subtitle: "Irvine, CA",
                    latitude: 33.6848,
                    longitude: -117.8267,
                    category: .cafe,
                    rating: 4.8,
                    reviewCount: 1200,
                    sourceURL: "https://maps.apple.com/?q=Unsaved+Coffee",
                    sourcePlatform: .other,
                    evidence: ["Apple Maps result", "Search: coffee"]
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Saved Sushi"])
        XCTAssertEqual(response.newRecommendations.results.map(\.title), ["Unsaved Ramen"])
        XCTAssertEqual(response.newRecommendations.results.first?.objectType, .mapVisibleUnsavedPlace)
        XCTAssertEqual(response.newRecommendations.results.first?.userState, .unsaved)
    }

    @MainActor
    func testRecommendationSearchIncludesReviewCandidatesAndAssistantMessage() throws {
        let controller = SaveSearchController()
        let reviewRestaurant = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Review Ramen",
            address: "123 Main St",
            city: "Irvine",
            latitude: 33.6851,
            longitude: -117.8264,
            evidence: ["Caption says restaurant near Irvine"],
            confidence: 0.78,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )

        let response = controller.search(
            query: "推薦餐廳",
            places: [],
            localRecords: [],
            reviewCandidates: [reviewRestaurant]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.title, "Review Ramen")
        XCTAssertEqual(result.objectType, .pendingCandidate)
        XCTAssertEqual(result.userState, .waitingReview)
        XCTAssertTrue(response.assistantMessage?.contains("Review") == true)
    }

    @MainActor
    func testReviewCandidateMilkTeaMatchStaysReviewScoped() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "珍珠奶茶",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .reviewCandidate,
                    sourceURL: "https://www.instagram.com/reel/boba/",
                    title: "Possible boba place",
                    placeName: "Possible Tea Shop",
                    evidence: ["Caption clue: 珍珠奶茶 with fresh taro"]
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.title, "Possible Tea Shop")
        XCTAssertEqual(result.objectType, .pendingCandidate)
        XCTAssertEqual(result.userState, .waitingReview)
        XCTAssertEqual(result.primaryAction, .runRecovery)
    }

    @MainActor
    func testSourceOnlyMilkTeaClueRequiresRecovery() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "boba",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/boba-source/",
                    title: "Boba reel clue",
                    evidence: ["Caption says boba near Taipei"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://www.instagram.com/reel/boba-source/"],
                        attempts: ["Checked caption text"],
                        missingFields: ["Verified place name", "verified address", "coordinates"],
                        nextBestClue: "Run source recovery search",
                        suggestedSearchQueries: ["boba-source Taipei boba"],
                        recoveryPlan: SocialPlaceEvidenceRecoveryPlan(
                            sourceURL: "https://www.instagram.com/reel/boba-source/",
                            evidenceAtoms: ["source_url: https://www.instagram.com/reel/boba-source/"],
                            queriesToTry: ["boba-source Taipei boba", "Instagram boba-source place"],
                            blockedResultHints: ["creator profile without venue name/address"],
                            requiredEvidence: ["Verified address", "Verified coordinates"],
                            decision: .sourceOnly,
                            allowsDirectSave: false
                        ),
                        rejectedEvidence: [
                            SocialPlaceRejectedEvidence(value: "creator handle", reason: "not venue proof")
                        ]
                    )
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.objectType, .sourceOnlyClue)
        XCTAssertEqual(result.userState, .sourceOnly)
        XCTAssertEqual(result.primaryAction, .runRecovery)
        XCTAssertTrue(result.missingInfo.contains("Verified place name"))
        XCTAssertEqual(result.recoveryQueries, ["boba-source Taipei boba", "Instagram boba-source place"])
        XCTAssertTrue(result.evidence.contains("Recovery status: Source clue"))
        XCTAssertTrue(result.evidence.contains("Next action: Add caption / screenshot / map link"))
        XCTAssertTrue(result.evidence.contains("Recovery decision: sourceOnly; direct save blocked"))
        XCTAssertTrue(result.evidence.contains("Rejected evidence: creator handle — not venue proof"))
    }

    @MainActor
    func testSearchPrioritizesSavedPlacesBeforeRecommendationShell() {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "recommend new food in LA",
            places: [
                place(name: "Quarter Sheets Pizza Club", address: "1305 Portia St, Los Angeles, CA", category: .food)
            ],
            localRecords: []
        )

        XCTAssertEqual(response.fromYourSave.results.map(\.title), ["Quarter Sheets Pizza Club"])
        XCTAssertEqual(response.newRecommendations.results.count, 0)
    }

    @MainActor
    func testVisitedPlaceBecomesTriedMemorySearchResult() {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "visited cafe",
            places: [
                place(name: "Tried Coffee", address: "1 Main St, Taipei, Taiwan", category: .cafe, status: .visited),
                place(name: "Want Coffee", address: "2 Main St, Taipei, Taiwan", category: .cafe, status: .wantToGo)
            ],
            localRecords: []
        )

        XCTAssertEqual(response.fromYourSave.results.count, 1)
        XCTAssertEqual(response.fromYourSave.results.first?.title, "Tried Coffee")
        XCTAssertEqual(response.fromYourSave.results.first?.objectType, .triedMemory)
        XCTAssertEqual(response.fromYourSave.results.first?.userState, .visited)
    }

    @MainActor
    func testUnsavedMapCandidatesStayCollectibleButNotSaved() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "nearby sushi",
            places: [],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Sushi Gen",
                    subtitle: "Little Tokyo · Japanese",
                    latitude: 34.0478,
                    longitude: -118.2386,
                    category: .food,
                    rating: 4.6,
                    reviewCount: 4100,
                    sourceURL: "https://maps.google.com/?q=Sushi+Gen",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map", "Google rating 4.6"]
                )
            ]
        )

        let result = try XCTUnwrap(response.newRecommendations.results.first)
        XCTAssertEqual(result.objectType, .mapVisibleUnsavedPlace)
        XCTAssertEqual(result.userState, .unsaved)
        XCTAssertEqual(result.title, "Sushi Gen")
        XCTAssertEqual(result.rating, 4.6)
        XCTAssertEqual(result.reviewCount, 4100)
        XCTAssertEqual(result.primaryAction, .savePlace)
        XCTAssertFalse(result.isRecommendationShell)
        XCTAssertTrue(result.evidence.contains("Visible on map"))
    }

    @MainActor
    func testUnsavedMapCandidateMakesSaveDraftWithMapEvidence() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "nearby sushi",
            places: [],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Sushi Gen",
                    subtitle: "Little Tokyo · Japanese",
                    latitude: 34.0478,
                    longitude: -118.2386,
                    category: .food,
                    rating: 4.6,
                    reviewCount: 4100,
                    sourceURL: "https://maps.google.com/?q=Sushi+Gen",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map", "Google rating 4.6"]
                )
            ]
        )

        let result = try XCTUnwrap(response.newRecommendations.results.first)
        let draft = try XCTUnwrap(controller.makeSaveDraft(from: result))

        XCTAssertEqual(draft.title, "Sushi Gen")
        XCTAssertEqual(draft.address, "Little Tokyo · Japanese")
        XCTAssertEqual(draft.latitude, 34.0478)
        XCTAssertEqual(draft.longitude, -118.2386)
        XCTAssertEqual(draft.category, .food)
        XCTAssertEqual(draft.sourceURL, "https://maps.google.com/?q=Sushi+Gen")
        XCTAssertEqual(draft.sourcePlatform, .googleMaps)
        XCTAssertEqual(draft.externalRating, 4.6)
        XCTAssertEqual(draft.externalReviewCount, 4100)
        XCTAssertTrue(draft.evidence.contains("Visible on map"))
    }

    @MainActor
    func testSourceOnlyClueCannotMakeSaveDraft() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "instagram",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/example/",
                    title: "Instagram Reel",
                    evidence: ["Source URL: https://www.instagram.com/reel/example/"]
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertNil(controller.makeSaveDraft(from: result))
    }

    @MainActor
    func testSaveDraftBecomesPlaceWithoutPrivateRating() async throws {
        let controller = SaveSearchController()
        let draft = SavePlaceDraft(
            title: "Sushi Gen",
            address: "Little Tokyo · Japanese",
            latitude: 34.0478,
            longitude: -118.2386,
            category: .food,
            sourceURL: "https://maps.google.com/?q=Sushi+Gen",
            sourcePlatform: .googleMaps,
            evidence: ["Visible on map"],
            externalRating: 4.6,
            externalReviewCount: 4100
        )

        let place = try await controller.saveMapCandidate(draft)

        XCTAssertEqual(place.name, "Sushi Gen")
        XCTAssertEqual(place.address, "Little Tokyo · Japanese")
        XCTAssertEqual(place.status, .wantToGo)
        XCTAssertNil(place.rating)
        XCTAssertEqual(place.googleRating, 4.6)
        XCTAssertEqual(place.sourceUrl, "https://maps.google.com/?q=Sushi+Gen")
        XCTAssertEqual(place.sourcePlatform, .googleMaps)
        XCTAssertEqual(place.note, "https://maps.google.com/?q=Sushi+Gen")
        XCTAssertFalse(place.note?.contains("External reviews:") == true)
        XCTAssertEqual(place.cleanMemoryNote, "https://maps.google.com/?q=Sushi+Gen")
        XCTAssertTrue(place.savedAdditionalSourceEvidence.contains("Visible on map"))
        XCTAssertTrue(place.savedAdditionalSourceEvidence.contains("External reviews: 4100"))
    }

    @MainActor
    func testSaveDraftKeepsMapProviderDiagnosticsOutOfSavedMemory() throws {
        let controller = SaveSearchController()
        let draft = SavePlaceDraft(
            title: "Harbor Oven Pizza",
            address: "San Pedro",
            latitude: 33.7405,
            longitude: -118.2807,
            category: .food,
            sourceURL: "https://maps.google.com/?q=Harbor+Oven",
            sourcePlatform: .googleMaps,
            evidence: [
                "Google Places result",
                "Search: harbor oven pizza",
                "Distance: 120 m away",
            ],
            externalReviewCount: 4100
        )

        let place = try controller.makeSavedPlace(from: draft)

        XCTAssertEqual(place.cleanMemoryNote, "https://maps.google.com/?q=Harbor+Oven")
        XCTAssertEqual(place.note, "https://maps.google.com/?q=Harbor+Oven")
        XCTAssertEqual(
            place.savedAdditionalSourceEvidence,
            [
                "Google Places result",
                "Search: harbor oven pizza",
                "Distance: 120 m away",
                "External reviews: 4100",
            ]
        )
    }

    @MainActor
    func testNewSavesFromGooglePlacesAndSocialCandidatesNeverPolluteNoteWithDebugMetadata() throws {
        // 1. Google Places search save without sourceURL (exact Image 3 evidence lines) must leave note nil.
        let controller = SaveSearchController()
        let googleDraft = SavePlaceDraft(
            title: "雞soup",
            address: "台北市中正區羅斯福路3段280號1樓",
            latitude: 25.0159,
            longitude: 121.5332,
            category: .food,
            sourceURL: nil,
            sourcePlatform: .googleMaps,
            evidence: [
                "Google Places result",
                "Coordinate system: WGS84",
                "Search: 雞 soup",
                "Distance: 4.3 km away",
                "Price: $$",
                "Hours: 星期一: 11:30 – 14:00, 17:30 – 20:00",
                "External reviews: 262",
            ],
            externalRating: 4.5,
            externalReviewCount: 262
        )

        let googlePlace = try controller.makeSavedPlace(from: googleDraft)
        XCTAssertNil(googlePlace.note, "Provider/search metadata must never pollute Place.note on new saves")
        XCTAssertNil(googlePlace.cleanMemoryNote)

        // 2. Social link candidate save without sourceURL (exact Image 1/2 evidence lines + Intent + User note)
        // keeps ONLY the user's real note cleanly unwrapped and strips all pipeline diagnostics.
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "鮑福記鮑魚雞湯火鍋",
            address: "臺北市中正區金山南路一段8號",
            city: "台北市",
            latitude: 25.0423534,
            longitude: 121.5292885,
            evidence: [
                "Address clue: 臺北市中正區金山南路一段8號",
                "Category clue: Evidence tier: likely",
                "Category clue: Evidence tier: weakCandidate",
                "Location clue: 臺北市中正區金山南路一段8號",
                "Analysis pipeline: collected metadata/caption/OCR anchors, scored candidate evidence, and kept unresolved fields for review",
                "Evidence tier: likely",
                "Google Places refined match: 鮑福記鮑魚雞湯火鍋",
                "Google Places address: 100023台灣臺北市中正區金山南路一段8號",
                "Google Places coordinates: 25.0423534, 121.5292885",
                "Intent: visited",
                "User note: 週末記得先訂位",
            ],
            confidence: 0.9,
            missingInfo: [],
            status: "review",
            createdAt: Date(),
            googlePlaceId: "gp-baofuji",
            category: .food
        )

        let socialPlace = Place.from(candidate)
        XCTAssertEqual(socialPlace.status, .visited)
        XCTAssertEqual(socialPlace.note, "週末記得先訂位")
        XCTAssertEqual(socialPlace.cleanMemoryNote, "週末記得先訂位")
        for forbidden in [
            "Address clue:", "Category clue:", "Location clue:",
            "Analysis pipeline:", "Evidence tier:", "Google Places",
            "Intent:", "User note:"
        ] {
            XCTAssertFalse(
                (socialPlace.note ?? "").contains(forbidden),
                "New social candidate save leaked '\(forbidden)' into Place.note"
            )
        }
    }

    @MainActor
    func testSavedMapCandidateSearchesFromYourSaveAfterSave() async throws {
        let controller = SaveSearchController()
        let draft = SavePlaceDraft(
            title: "Sushi Gen",
            address: "Little Tokyo · Japanese",
            latitude: 34.0478,
            longitude: -118.2386,
            category: .food,
            sourceURL: "https://maps.google.com/?q=Sushi+Gen",
            sourcePlatform: .googleMaps,
            evidence: ["Visible on map"],
            externalRating: 4.6,
            externalReviewCount: 4100
        )
        let place = try await controller.saveMapCandidate(draft)

        let response = controller.search(query: "sushi", places: [place], localRecords: [], mapCandidates: [])
        let result = try XCTUnwrap(response.fromYourSave.results.first)

        XCTAssertEqual(response.newRecommendations.results.count, 0)
        XCTAssertEqual(result.title, "Sushi Gen")
        XCTAssertEqual(result.objectType, .savedPlace)
        XCTAssertEqual(result.userState, .wantToGo)
        XCTAssertEqual(result.userState.displayName, "Saved")
        XCTAssertEqual(result.primaryAction, .recommendOrder)
        XCTAssertEqual(result.rating, 4.6)
    }

    @MainActor
    func testSourceOnlyAndReviewRecordsStayReviewScoped() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "instagram review taipei",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/example/",
                    title: "Instagram Reel",
                    evidence: ["Source URL: https://www.instagram.com/reel/example/"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Instagram source"],
                        attempts: ["Checked public metadata"],
                        missingFields: ["place name", "verified address", "coordinates"],
                        nextBestClue: "Share a screenshot with the venue tag"
                    )
                ),
                SaveMemoryRecord(
                    state: .reviewCandidate,
                    sourceURL: "https://www.instagram.com/reel/taipei/",
                    title: "Possible place found",
                    placeName: "東京家庭義大利麵 士林店",
                    address: "Taipei · near Shilin Station",
                    evidence: ["Place name detected from caption"]
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.count, 1)
        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.title, "東京家庭義大利麵 士林店")
        XCTAssertEqual(result.objectType, .pendingCandidate)
        XCTAssertEqual(result.objectType.displayName, "Review Candidate")
        XCTAssertEqual(result.statusLabel, "Review Candidate")
        XCTAssertEqual(result.userState, .waitingReview)
        XCTAssertNil(result.confidence)
        XCTAssertFalse(result.isRecommendationShell)
    }

    @MainActor
    func testReviewDraftDefaultsToPrivateAndReceiptReadyWithoutChainWrite() {
        let draft = SavePrivateReviewDraft(
            placeId: UUID(),
            rating: 4.5,
            tags: ["date-night"],
            note: "Would go back.",
            proofRefs: [
                SaveReceiptProofRef(
                    kind: .receiptCommitment,
                    label: "Receipt commitment placeholder",
                    url: nil,
                    commitmentHash: "sha256-placeholder"
                )
            ]
        )

        XCTAssertEqual(draft.visibility, .privateOnly)
        XCTAssertEqual(draft.proofRefs.first?.kind, .receiptCommitment)
        XCTAssertEqual(draft.proofRefs.first?.commitmentHash, "sha256-placeholder")
    }

    @MainActor
    func testAgentActionDrawerAdaptsToPlaceMemoryState() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "",
            places: [
                place(
                    name: "Kato",
                    address: "777 S Alameda St, Los Angeles, CA",
                    category: .food,
                    sourceUrl: "https://www.instagram.com/reel/kato/"
                )
            ],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/source-only/",
                    title: "Pasta reel clue",
                    evidence: ["Caption says best pasta in LA"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Instagram source"],
                        attempts: ["Parsed caption"],
                        missingFields: ["exact place", "coordinates"],
                        nextBestClue: "Find tagged venue profile"
                    )
                ),
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "javascript:alert(1)",
                    title: "Malformed source clue",
                    evidence: ["Invalid source URL should not render as a link"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source text"],
                        attempts: ["Parsed source"],
                        missingFields: ["valid source URL"],
                        nextBestClue: "Share the original link"
                    )
                ),
                SaveMemoryRecord(
                    state: .reviewCandidate,
                    sourceURL: "https://www.instagram.com/reel/review-place/",
                    title: "Possible cafe found",
                    placeName: "Dayglow Coffee",
                    address: "Los Angeles, CA",
                    evidence: ["Place name detected from caption"]
                ),
                SaveMemoryRecord(
                    state: .reviewCandidate,
                    sourceURL: "https://maps.google.com/?q=Quarter+Sheets",
                    title: "Map ready candidate",
                    placeName: "Quarter Sheets",
                    address: "1305 Portia St, Los Angeles, CA",
                    evidence: ["Google Places match", "Verified coordinates"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Google Places match", "Verified coordinates"],
                        attempts: ["Checked Google Places"],
                        missingFields: [],
                        nextBestClue: "Confirm map match"
                    ),
                    latitude: 34.083,
                    longitude: -118.254
                )
            ],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Sushi Gen",
                    subtitle: "Little Tokyo · Japanese",
                    latitude: 34.0478,
                    longitude: -118.2386,
                    category: .food,
                    rating: 4.6,
                    reviewCount: 4100,
                    sourceURL: "https://maps.google.com/?q=Sushi+Gen",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map", "Google rating 4.6"]
                )
            ]
        )

        let sourceOnly = try XCTUnwrap(response.fromYourSave.results.first { $0.title == "Pasta reel clue" })
        XCTAssertEqual(sourceOnly.objectType.displayName, "Clue")
        XCTAssertEqual(sourceOnly.agentDrawer.primaryAction.kind, .runRecovery)
        XCTAssertEqual(sourceOnly.agentDrawer.heading, "Source clue")
        XCTAssertEqual(sourceOnly.agentDrawer.contextLine, "Savvy found a source, but not enough proof for a place yet.")
        XCTAssertTrue(sourceOnly.agentDrawer.secondaryActions.map(\.kind).contains(.openSource))
        XCTAssertTrue(sourceOnly.agentDrawer.secondaryActions.map(\.kind).contains(.addNote))
        XCTAssertTrue(sourceOnly.agentDrawer.secondaryActions.map(\.kind).contains(.saveClue))
        XCTAssertTrue(sourceOnly.agentDrawer.evidenceSummary.contains("Missing: exact place, coordinates"))

        let malformedSource = try XCTUnwrap(response.fromYourSave.results.first { $0.title == "Malformed source clue" })
        XCTAssertFalse(malformedSource.agentDrawer.secondaryActions.map(\.kind).contains(.openSource))

        let weakReviewCandidate = try XCTUnwrap(response.fromYourSave.results.first { $0.title == "Dayglow Coffee" })
        XCTAssertEqual(weakReviewCandidate.agentDrawer.heading, "Review before stamping")
        XCTAssertEqual(weakReviewCandidate.agentDrawer.primaryAction.kind, .runRecovery)
        XCTAssertEqual(weakReviewCandidate.agentDrawer.primaryAction.label, "Find exact place")

        let mapReadyCandidate = try XCTUnwrap(response.fromYourSave.results.first { $0.title == "Quarter Sheets" })
        XCTAssertEqual(mapReadyCandidate.agentDrawer.heading, "Review before stamping")
        XCTAssertEqual(mapReadyCandidate.agentDrawer.primaryAction.kind, .confirmMapStamp)
        XCTAssertEqual(mapReadyCandidate.agentDrawer.primaryAction.label, "Confirm Map Stamp")

        let savedPlace = try XCTUnwrap(response.fromYourSave.results.first { $0.objectType == .savedPlace })
        XCTAssertEqual(savedPlace.objectType.displayName, "Map Stamp")
        XCTAssertEqual(savedPlace.agentDrawer.heading, "Saved to your place memory")
        XCTAssertEqual(savedPlace.agentDrawer.contextLine, "Ask what to order, plan around it, or add private notes later.")
        XCTAssertEqual(savedPlace.agentDrawer.primaryAction.kind, .recommendOrder)
        XCTAssertTrue(savedPlace.agentDrawer.secondaryActions.map(\.kind).contains(.openSource))
        XCTAssertTrue(savedPlace.agentDrawer.secondaryActions.map(\.kind).contains(.addToTrip))
        XCTAssertTrue(savedPlace.agentDrawer.secondaryActions.map(\.kind).contains(.planAround))
        XCTAssertTrue(savedPlace.agentDrawer.secondaryActions.map(\.kind).contains(.addNote))

        let unsavedMapPlace = try XCTUnwrap(response.newRecommendations.results.first { $0.objectType == .mapVisibleUnsavedPlace })
        XCTAssertEqual(unsavedMapPlace.objectType.displayName, "Not saved yet")
        XCTAssertEqual(unsavedMapPlace.agentDrawer.primaryAction.kind, .savePlace)
        XCTAssertEqual(unsavedMapPlace.agentDrawer.heading, "Not saved yet")
        XCTAssertTrue(unsavedMapPlace.agentDrawer.secondaryActions.map(\.kind).contains(.planAround))
        XCTAssertTrue(unsavedMapPlace.agentDrawer.secondaryActions.map(\.kind).contains(.openSource))
    }

    @MainActor
    func testSourceOnlyEvidenceDrawerIncludesMissingFieldsAndRecoveryQuery() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "pasta",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/pasta/",
                    title: "Best pasta reel",
                    evidence: [
                        "Caption says best pasta in LA",
                        "Confidence reason: Raw source was preserved, but Savvy found no verified place identity yet."
                    ],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://www.instagram.com/reel/pasta/"],
                        attempts: ["Checked public metadata/caption text"],
                        missingFields: ["exact venue", "address", "coordinates"],
                        nextBestClue: "Run source recovery search",
                        suggestedSearchQueries: ["best pasta LA instagram reel"]
                    )
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        let drawer = result.evidenceDrawer

        XCTAssertEqual(result.objectType, .sourceOnlyClue)
        XCTAssertEqual(drawer.sourcePlatform, .instagram)
        XCTAssertEqual(drawer.missingFields, ["exact venue", "address", "coordinates"])
        XCTAssertEqual(drawer.recoveryQueries, ["best pasta LA instagram reel"])
        XCTAssertEqual(drawer.candidateExplanation, "Why Savvy guessed this: Raw source was preserved, but Savvy found no verified place identity yet.")
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .caption && $0.value.contains("best pasta in LA") })
    }

    @MainActor
    func testXiaohongshuSourceOnlySearchAddsRecoveryChoiceChips() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "Xiaohongshu",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.xiaohongshu.com/explore/65abc123",
                    title: "Xiaohongshu link",
                    evidence: [
                        "Xiaohongshu note id: 65abc123",
                        "Readable metadata/caption/OCR: present but no verified address/map link"
                    ],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://www.xiaohongshu.com/explore/65abc123"],
                        attempts: ["Detected blocked or generic Xiaohongshu metadata shell instead of usable caption text"],
                        missingFields: [
                            "Verified place name",
                            "Readable Xiaohongshu caption or screenshot OCR",
                            "Xiaohongshu map link or copied place address"
                        ],
                        nextBestClue: "Share a Xiaohongshu screenshot/OCR frame, copied caption, or map link so Savvy can turn this source into a Review Candidate.",
                        suggestedSearchQueries: ["xiaohongshu 65abc123 place"]
                    )
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.objectType, .sourceOnlyClue)
        XCTAssertEqual(result.sourcePlatform, .xiaohongshu)
        XCTAssertEqual(response.followUpChoices.map(\.id), [
            "xhs-paste-caption",
            "xhs-add-screenshot",
            "xhs-share-map-link"
        ])
        XCTAssertEqual(response.followUpChoices.map(\.label), [
            "貼 caption",
            "加截圖/OCR",
            "貼地圖連結"
        ])
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains { $0.contains("Review Candidate") })
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains { $0.contains("截圖") })
        XCTAssertTrue(response.followUpChoices.map(\.prompt).contains { $0.contains("地圖連結") })
    }

    @MainActor
    func testNonXiaohongshuSourceOnlyDoesNotShowXHSRecoveryChoiceChips() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "pasta",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/pasta/",
                    title: "Best pasta reel",
                    evidence: ["Caption says best pasta in LA"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://www.instagram.com/reel/pasta/"],
                        attempts: ["Checked public metadata/caption text"],
                        missingFields: ["exact venue", "address", "coordinates"],
                        nextBestClue: "Run source recovery search",
                        suggestedSearchQueries: ["best pasta LA instagram reel"]
                    )
                )
            ]
        )

        XCTAssertEqual(response.fromYourSave.results.first?.sourcePlatform, .instagram)
        XCTAssertTrue(response.followUpChoices.isEmpty)
    }

    @MainActor
    func testSourceOnlyEvidenceDrawerIgnoresMidLineConfidenceReasonToken() throws {
        let controller = SaveSearchController()
        let midLineEvidence = "Caption says pasta in LA. Confidence reason: this is user caption text, not resolver metadata."
        let response = controller.search(
            query: "pasta",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://www.instagram.com/reel/pasta-midline/",
                    title: "Mid-line pasta clue",
                    evidence: [midLineEvidence],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://www.instagram.com/reel/pasta-midline/"],
                        attempts: ["Checked public metadata/caption text"],
                        missingFields: ["exact venue", "address", "coordinates"],
                        nextBestClue: "Run source recovery search",
                        suggestedSearchQueries: ["pasta midline LA instagram reel"]
                    )
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        let drawer = result.evidenceDrawer

        XCTAssertEqual(result.objectType, .sourceOnlyClue)
        XCTAssertEqual(drawer.missingFields, ["exact venue", "address", "coordinates"])
        XCTAssertEqual(drawer.recoveryQueries, ["pasta midline LA instagram reel"])
        XCTAssertEqual(drawer.candidateExplanation, "Savvy is preserving the source clue without creating a Map Stamp.")
        XCTAssertFalse(drawer.candidateExplanation?.contains("Confidence reason:") == true)
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .caption && $0.value == midLineEvidence })
    }

    @MainActor
    func testUnsavedMapCandidateEvidenceDrawerShowsMapEvidenceWithoutMemoryClaim() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "nearby sushi",
            places: [],
            localRecords: [],
            mapCandidates: [
                SaveMapCandidate(
                    title: "Sushi Gen",
                    subtitle: "Little Tokyo · Japanese",
                    latitude: 34.0478,
                    longitude: -118.2386,
                    category: .food,
                    rating: 4.6,
                    reviewCount: 4100,
                    sourceURL: "https://maps.google.com/?q=Sushi+Gen",
                    sourcePlatform: .googleMaps,
                    evidence: ["Visible on map"]
                )
            ]
        )

        let result = try XCTUnwrap(response.newRecommendations.results.first)
        let drawer = result.evidenceDrawer

        XCTAssertEqual(result.objectType, .mapVisibleUnsavedPlace)
        XCTAssertEqual(result.userState, .unsaved)
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .rating && $0.value == "4.6" })
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .reviewCount && $0.value == "4100" })
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .coordinates && $0.value == "present" })
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .receipt && $0.value == "Unsaved; not a Map Stamp" })
        XCTAssertEqual(drawer.candidateExplanation, "This is an unsaved candidate, not a Map Stamp yet.")
    }

    @MainActor
    func testSavedPlaceEvidenceDrawerIncludesSourcePlatformAndAddress() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "kato",
            places: [
                place(
                    name: "Kato",
                    address: "777 S Alameda St, Los Angeles, CA",
                    category: .food,
                    sourceUrl: "https://www.instagram.com/reel/kato/"
                )
            ],
            localRecords: []
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        let drawer = result.evidenceDrawer

        XCTAssertEqual(result.objectType, .savedPlace)
        XCTAssertEqual(drawer.sourcePlatform, .instagram)
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.label == "Platform" && $0.value == "Instagram" })
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .address && $0.value == "777 S Alameda St, Los Angeles, CA" })
        XCTAssertTrue(drawer.evidenceAtoms.contains { $0.kind == .receipt && $0.value == "Saved Map Stamp" })
    }

    @MainActor
    func testEvidenceDrawerDoesNotTrustLookalikeSourceHost() throws {
        let controller = SaveSearchController()
        let response = controller.search(
            query: "lookalike",
            places: [],
            localRecords: [
                SaveMemoryRecord(
                    state: .sourceOnly,
                    sourceURL: "https://notinstagram.com/reel/source/",
                    title: "Lookalike source",
                    evidence: ["Caption says cafe"],
                    evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                        found: ["Source URL: https://notinstagram.com/reel/source/"],
                        attempts: ["Checked public metadata"],
                        missingFields: ["verified source platform"],
                        nextBestClue: "Share the original social link"
                    )
                )
            ]
        )

        let result = try XCTUnwrap(response.fromYourSave.results.first)
        XCTAssertEqual(result.sourcePlatform, .other)
        XCTAssertNotEqual(result.evidenceDrawer.sourcePlatform, .instagram)
        XCTAssertFalse(result.evidenceDrawer.evidenceAtoms.contains { $0.label == "Platform" && $0.value == "Instagram" })
    }

    @MainActor
    func testSavedPlaceShareTextIncludesPlaceBasicsAndLinks() throws {
        let savedPlace = place(
            name: "Kato",
            address: "777 S Alameda St, Los Angeles, CA",
            category: .food,
            sourceUrl: "https://www.instagram.com/reel/kato/",
            note: "Try the tasting menu"
        )

        let shareText = savedPlace.shareText

        XCTAssertTrue(shareText.contains("Savvy Map Stamp"))
        XCTAssertTrue(shareText.contains("Kato"))
        XCTAssertTrue(shareText.contains("777 S Alameda St, Los Angeles, CA"))
        XCTAssertTrue(shareText.contains("Source: https://www.instagram.com/reel/kato/"))
        XCTAssertTrue(shareText.contains("Open in Savvy: https://savvy.jeezlabs.io/p/"))
        XCTAssertFalse(shareText.contains("Map fallback: https://maps.apple.com"))
        XCTAssertEqual(savedPlace.saveShareURL?.host, "savvy.jeezlabs.io")
        XCTAssertTrue(savedPlace.saveShareURL?.path.hasPrefix("/p/") == true)
    }

    @MainActor
    func testSavedPlaceShareLinkOmitsInternalDiagnosticsAndPrivateNoteByDefault() throws {
        let savedPlace = place(
            name: "FUGU Japanese Gastropub",
            address: "110台灣臺北市信義區中興里嘉興街30號",
            category: .food,
            sourceUrl: "https://www.instagram.com/reel/DWBZBZFkSyV/",
            note: """
            Source URL: https://www.instagram.com/reel/DWBZBZFkSyV/
            Venue name: FUGU Japanese Gastropub
            Address clue: 110臺北市信義區嘉興街30號
            Analysis pipeline: collected metadata/caption/OCR anchors, scored candidate evidence, and kept unresolved fields for review
            Evidence tier: likely
            Google Places refined match: FUGU Japanese Gastropub
            Google Places coordinates: 25.0318009, 121.5581535
            Bring friends here for izakaya night
            """,
            latitude: 25.0318009,
            longitude: 121.5581535
        )

        let shareText = savedPlace.shareText
        let shareURL = try XCTUnwrap(savedPlace.saveShareURL)
        let payload = try XCTUnwrap(SharedPlaceData.from(url: shareURL))

        XCTAssertFalse(shareText.contains("Bring friends here for izakaya night"))
        XCTAssertFalse(shareText.contains("Analysis pipeline:"))
        XCTAssertFalse(shareText.contains("Google Places coordinates:"))
        XCTAssertNil(payload.note)
        XCTAssertFalse(shareURL.absoluteString.contains("QW5hbHlzaXM"))
        XCTAssertLessThan(shareURL.absoluteString.count, 700)
    }

    @MainActor
    func testUnsavedMapCandidateShareTextIncludesRatingReviewsAndMapLink() throws {
        let candidate = SaveMapCandidate(
            title: "Bright Coffee Bar",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.8,
            reviewCount: 1200,
            sourceURL: "https://maps.google.com/?q=Bright+Coffee+Bar&token=private",
            sourcePlatform: .googleMaps,
            evidence: ["Visible on map"]
        )

        let shareText = candidate.shareText

        XCTAssertTrue(shareText.contains("Savvy Map Result"))
        XCTAssertTrue(shareText.contains("Bright Coffee Bar"))
        XCTAssertTrue(shareText.contains("Rating: 4.8"))
        XCTAssertTrue(shareText.contains("Reviews: 1200"))
        XCTAssertFalse(shareText.contains("google.com"))
        XCTAssertFalse(shareText.contains("token=private"))
        XCTAssertFalse(candidate.saveShareURL?.absoluteString.contains("token=private") == true)
        XCTAssertTrue(shareText.contains("Open in Savvy: https://savvy.jeezlabs.io/p/"))
        XCTAssertFalse(shareText.contains("Map fallback: https://maps.apple.com"))
        XCTAssertEqual(candidate.saveShareURL?.host, "savvy.jeezlabs.io")
        XCTAssertTrue(candidate.saveShareURL?.path.hasPrefix("/p/") == true)
    }

    @MainActor
    func testPOICategoryWinsOverTextFallback() {
        XCTAssertEqual(
            PlaceCategory.poiFirst(
                pointOfInterestCategory: .restaurant,
                fallbackText: "Coffee Lab"
            ),
            .food
        )
        XCTAssertEqual(
            PlaceCategory.poiFirst(
                pointOfInterestCategory: .cafe,
                fallbackText: "Dinner Bar"
            ),
            .cafe
        )
        XCTAssertEqual(PlaceCategory.from(googleTypes: ["tourist_attraction"]), .attraction)
        XCTAssertEqual(PlaceCategory.from(googleTypes: ["school", "point_of_interest"]), .attraction)
    }

    @MainActor
    func testGooglePlaceTypesDriveSavedReviewCandidateCategory() {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Bright Coffee Bar",
            address: "123 Main St",
            city: "Irvine",
            latitude: 33.7,
            longitude: -117.8,
            evidence: ["Google Places match"],
            confidence: 0.91,
            missingInfo: [],
            status: "confirmed",
            createdAt: Date()
        )
        let match = GooglePlaceMatch(
            id: "bright-coffee-bar",
            name: "Bright Coffee Bar",
            address: "123 Main St",
            latitude: 33.7,
            longitude: -117.8,
            rating: 4.8,
            priceLevel: 2,
            types: ["cafe", "food", "point_of_interest"]
        )

        let place = Place.from(candidate, refinedMatch: match)

        XCTAssertEqual(place.category, .cafe)
    }

    @MainActor
    func testReviewCandidateNameOverrideWinsOverRefinedGoogleMatch() {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Wrong parsed caption name",
            address: "123 Main St",
            city: "Irvine",
            latitude: nil,
            longitude: nil,
            evidence: ["Google Places match"],
            confidence: 0.91,
            missingInfo: [],
            status: "confirmed",
            createdAt: Date()
        )
        let match = GooglePlaceMatch(
            id: "google-place-id",
            name: "Google Places Business Name",
            address: "123 Main St",
            latitude: 33.7,
            longitude: -117.8,
            rating: 4.8,
            priceLevel: 2,
            types: ["restaurant", "food", "point_of_interest"]
        )

        let place = Place.from(candidate, refinedMatch: match, nameOverride: "My corrected display name")

        XCTAssertEqual(place.name, "My corrected display name")
        XCTAssertEqual(place.googlePlaceId, "google-place-id")
        XCTAssertEqual(place.address, "123 Main St")
    }

    @MainActor
    func testBlankReviewCandidateNameOverrideFallsBackToRefinedGoogleMatch() {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Wrong parsed caption name",
            address: "123 Main St",
            city: "Irvine",
            latitude: nil,
            longitude: nil,
            evidence: ["Google Places match"],
            confidence: 0.91,
            missingInfo: [],
            status: "confirmed",
            createdAt: Date()
        )
        let match = GooglePlaceMatch(
            id: "google-place-id",
            name: "Google Places Business Name",
            address: "123 Main St",
            latitude: 33.7,
            longitude: -117.8,
            rating: 4.8,
            priceLevel: 2,
            types: ["restaurant", "food", "point_of_interest"]
        )

        let place = Place.from(candidate, refinedMatch: match, nameOverride: "   ")

        XCTAssertEqual(place.name, "Google Places Business Name")
    }

    @MainActor
    func testPassportStatsDeriveFromSavedPlaces() {
        let profile = UserProfile.empty
        let places = [
            place(name: "Irvine Coffee", address: "1 Main St, Irvine, CA", category: .cafe, status: .visited),
            place(name: "Irvine Dinner", address: "2 Main St, Irvine, CA", category: .food),
            place(name: "Tokyo Ramen", address: "Shibuya, Tokyo, Japan", category: .food, status: .visited)
        ]

        let stats = PassportStats(profile: profile, savedPlaces: places, waitingClues: 2)

        XCTAssertEqual(stats.savedCount, 3)
        XCTAssertEqual(stats.visitedCount, 2)
        XCTAssertEqual(stats.citiesCount, 2)
        XCTAssertEqual(stats.cityNames, ["Irvine", "Tokyo"])
        XCTAssertEqual(stats.waitingClues, 2)
        XCTAssertTrue(stats.usesSavedPlaces)
    }

    @MainActor
    func testPassportStatsCollapseTaiwanAddressesToCityStamp() {
        let profile = UserProfile.empty
        let places = [
            place(name: "台北咖啡", address: "10491 台灣臺北市中山區中山北路二段 59 巷 67 號", category: .cafe),
            place(name: "台北晚餐", address: "106 台灣臺北市大安區復興南路一段 308 巷 42 號", category: .food),
            place(name: "台南牛肉湯", address: "700 台灣臺南市中西區民族路三段 222 號", category: .food)
        ]

        let stats = PassportStats(profile: profile, savedPlaces: places, waitingClues: 0)

        XCTAssertEqual(stats.citiesCount, 2)
        XCTAssertEqual(stats.cityNames, ["臺北市", "臺南市"])
    }

    @MainActor
    func testPassportTodayCatalogHidesWhenNoLiveMissionsApply() {
        let missions = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [],
            followedFriends: [SaveFollowedFriend(id: "ada", displayName: "Ada", handle: "ada", avatarUrl: nil)],
            hasSharedInvite: true,
            inviteURLAvailable: true
        )

        XCTAssertTrue(missions.isEmpty)
    }

    @MainActor
    func testPassportTodayCatalogOrdersConfirmShareInviteAndCapsAtThree() {
        var privateStamp = place(name: "Private Cafe", address: "Irvine, CA", category: .cafe)
        privateStamp.visibility = .privateMemory
        privateStamp.status = .visited
        var publicGuide = place(name: "Origin Card", address: "Irvine, CA", category: .food)
        publicGuide.visibility = .publicGuide
        publicGuide.status = .visited

        let missions = SavePassportTodayCatalog.missions(
            waitingClues: 2,
            savedPlaces: [publicGuide, privateStamp],
            followedFriends: [],
            hasSharedInvite: false,
            inviteURLAvailable: true
        )

        XCTAssertEqual(
            missions.map(\.id),
            [.confirmWaitingClue, .shareRecommendation, .inviteOrFollowFriend]
        )
        XCTAssertEqual(missions.count, SavePassportTodayCatalog.missionCap)
        XCTAssertEqual(
            SavePassportTodayCatalog.firstShareEligiblePlace(in: [publicGuide, privateStamp])?.name,
            "Private Cafe"
        )
    }

    @MainActor
    func testPassportTodayShareMissionSkipsOriginConsumedPublicGuideStamps() {
        var friendsOnly = place(name: "Friends Dinner", address: "Irvine, CA", category: .food)
        friendsOnly.visibility = .friends
        var publicGuide = place(name: "Already Shared", address: "Irvine, CA", category: .cafe)
        publicGuide.visibility = .publicGuide

        friendsOnly.status = .visited
        publicGuide.status = .visited
        let shareOnly = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [publicGuide, friendsOnly],
            followedFriends: [SaveFollowedFriend(id: "ada", displayName: "Ada", handle: "ada", avatarUrl: nil)],
            hasSharedInvite: true,
            inviteURLAvailable: true
        )
        XCTAssertEqual(shareOnly.map(\.id), [.shareRecommendation])
        XCTAssertEqual(
            SavePassportTodayCatalog.firstShareEligiblePlace(in: [publicGuide, friendsOnly])?.name,
            "Friends Dinner"
        )

        let none = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [publicGuide],
            followedFriends: [SaveFollowedFriend(id: "ada", displayName: "Ada", handle: "ada", avatarUrl: nil)],
            hasSharedInvite: true,
            inviteURLAvailable: true
        )
        XCTAssertTrue(none.isEmpty)
    }

    @MainActor
    func testPassportTodayInviteMissionUsesEmptyFriendsOrNeverSharedInvite() {
        let friend = SaveFollowedFriend(id: "ada", displayName: "Ada", handle: "ada", avatarUrl: nil)

        let emptyFriends = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [],
            followedFriends: [],
            hasSharedInvite: true,
            inviteURLAvailable: false
        )
        XCTAssertEqual(emptyFriends.map(\.id), [.inviteOrFollowFriend])

        let neverShared = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [],
            followedFriends: [friend],
            hasSharedInvite: false,
            inviteURLAvailable: true
        )
        XCTAssertEqual(neverShared.map(\.id), [.inviteOrFollowFriend])

        let noInviteURL = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [],
            followedFriends: [friend],
            hasSharedInvite: false,
            inviteURLAvailable: false
        )
        XCTAssertTrue(noInviteURL.isEmpty)
    }

    @MainActor
    func testPassportTodayAccessibilityIdentifiersStayStable() {
        XCTAssertEqual(
            SavePassportTodayMissionID.confirmWaitingClue.accessibilityIdentifier,
            "profile.today.confirmWaitingClue"
        )
        XCTAssertEqual(
            SavePassportTodayMissionID.markVisitedStamp.accessibilityIdentifier,
            "profile.today.markVisitedStamp"
        )
        XCTAssertEqual(
            SavePassportTodayMissionID.shareRecommendation.accessibilityIdentifier,
            "profile.today.shareRecommendation"
        )
        XCTAssertEqual(
            SavePassportTodayMissionID.inviteOrFollowFriend.accessibilityIdentifier,
            "profile.today.inviteFriend"
        )
        XCTAssertEqual(SavePassportTodayMissionID.confirmWaitingClue.rawValue, "confirm_waiting_clue")
        XCTAssertEqual(SavePassportTodayMissionID.markVisitedStamp.rawValue, "mark_visited_stamp")
        XCTAssertEqual(SavePassportTodayMissionID.shareRecommendation.rawValue, "share_recommendation")
        XCTAssertEqual(SavePassportTodayMissionID.inviteOrFollowFriend.rawValue, "invite_or_follow_friend")
    }


    @MainActor
    func testPassportInviteShareStoreIsLocalFlagNotAGrantPath() {
        let suite = "save.passport.today.invite.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SavePassportInviteShareStore(defaults: defaults)

        XCTAssertFalse(store.hasSharedInvite)
        store.markShared()
        XCTAssertTrue(store.hasSharedInvite)
        defaults.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testPassportTodayCatalogIncludesMarkVisitedReturnMission() {
        var wantToGo = place(name: "Unvisited Noodle", address: "Irvine, CA", category: .food)
        wantToGo.status = .wantToGo
        wantToGo.visibility = .privateMemory

        let missions = SavePassportTodayCatalog.missions(
            waitingClues: 0,
            savedPlaces: [wantToGo],
            followedFriends: [SaveFollowedFriend(id: "ada", displayName: "Ada", handle: "ada", avatarUrl: nil)],
            hasSharedInvite: true,
            inviteURLAvailable: true
        )

        XCTAssertEqual(missions.map(\.id), [.markVisitedStamp, .shareRecommendation])
        XCTAssertEqual(
            SavePassportTodayMissionID.markVisitedStamp.accessibilityIdentifier,
            "profile.today.markVisitedStamp"
        )
    }

    @MainActor
    func testPassportFieldStreakStoreCountsOnlyRecordedFieldDays() {
        let suite = "save.passport.fieldStreak." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        func day(_ value: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 9, day: value, hour: 12))!
        }
        var now = day(1)
        let store = SavePassportFieldStreakStore(defaults: defaults, calendar: calendar, now: { now })
        XCTAssertEqual(store.currentStreak, 0)
        XCTAssertFalse(store.hasFieldActionToday)
        XCTAssertTrue(store.recordFieldAction(at: now))
        XCTAssertFalse(store.recordFieldAction(at: now))
        XCTAssertEqual(store.currentStreak, 1)
        now = day(2)
        XCTAssertEqual(store.currentStreak, 1, "Yesterday remains active until today's opportunity ends")
        XCTAssertFalse(store.hasFieldActionToday)
        XCTAssertTrue(store.recordFieldAction(at: now))
        XCTAssertEqual(store.currentStreak, 2)
        XCTAssertEqual(store.recentActivity, [false, false, false, false, false, true, true])
        now = day(4)
        XCTAssertEqual(store.currentStreak, 0, "Missing a full calendar day breaks the streak")
        XCTAssertTrue(store.recordFieldAction(at: now))
        XCTAssertEqual(store.currentStreak, 1)
        let reloaded = SavePassportFieldStreakStore(defaults: defaults, calendar: calendar, now: { now })
        XCTAssertEqual(reloaded.currentStreak, 1)
        XCTAssertTrue(reloaded.hasFieldActionToday)
        XCTAssertEqual(reloaded.recentActivity, [false, false, false, true, true, false, true])
        XCTAssertTrue(SavePassportFieldStreakStore.countsVisit(previous: .wantToGo, updated: .visited))
        XCTAssertFalse(SavePassportFieldStreakStore.countsVisit(previous: .visited, updated: .visited))
        XCTAssertFalse(SavePassportFieldStreakStore.countsVisit(previous: .visited, updated: .wantToGo))
    }

    @MainActor
    func testMapFilterActionDoesNotHideSavedPins() {
        let focusedPlace = place(name: "Focused Stop", address: "Irvine, CA", category: .cafe)
        let otherSavedPlace = place(name: "Other Saved", address: "Irvine, CA", category: .food)
        let map = MapViewModel()
        map.places = [focusedPlace, otherSavedPlace]

        map.apply(MapActionData(type: .filterPins, placeIds: [focusedPlace.id.uuidString], lat: nil, lng: nil, span: nil))

        XCTAssertEqual(Set(map.filteredPlaces.map(\.id)), Set([focusedPlace.id, otherSavedPlace.id]))
    }

    @MainActor
    private func place(
        name: String,
        address: String,
        category: PlaceCategory,
        status: PlaceStatus = .wantToGo,
        sourceUrl: String? = nil,
        note: String? = nil,
        extractedDishes: [String]? = nil,
        latitude: Double = 34.0522,
        longitude: Double = -118.2437
    ) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: nil,
            category: category,
            status: status,
            rating: nil,
            note: note,
            sourceUrl: sourceUrl,
            sourcePlatform: .instagram,
            sourceImageUrl: nil,
            extractedDishes: extractedDishes,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
    }

    @MainActor
    func testGroundedAnswerValidatorRejectsUnknownCitationAndMarkdownJSON() throws {
        let placeID = "place-\(UUID().uuidString)"
        let result = SaveSearchResult(
            id: placeID,
            objectType: .savedPlace,
            userState: .wantToGo,
            title: "Saved Coffee",
            subtitle: "Irvine",
            statusLabel: "Map Stamp",
            sourceURL: nil,
            sourcePlatform: nil,
            category: .cafe,
            cityOrArea: "Irvine",
            latitude: nil,
            longitude: nil,
            rating: nil,
            reviewCount: nil,
            confidence: nil,
            missingInfo: [],
            evidence: ["Saved clues: latte"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .recommendOrder
        )
        let request = groundedRequest(result: result, allowedIDs: [placeID], query: "coffee")

        XCTAssertThrowsError(try GroundedAnswerJSONValidator().parseAndValidate(
            "```json\n{\"answer\":\"Try Saved Coffee.\",\"citedResultIds\":[\"\(placeID)\"]}\n```",
            request: request
        ))
        XCTAssertThrowsError(try GroundedAnswerJSONValidator().parseAndValidate(
            "{\"answer\":\"Try Ghost Cafe.\",\"citedResultIds\":[\"ghost\"]}",
            request: request
        ))
    }

    @MainActor
    func testGroundedAnswerValidatorRequiresPublicDiscoveryLabel() throws {
        let id = "map-candidate-public"
        let result = SaveSearchResult(
            id: id,
            objectType: .mapVisibleUnsavedPlace,
            userState: .unsaved,
            title: "Bright Coffee Bar",
            subtitle: "Irvine",
            statusLabel: "Unsaved Candidate · not memory",
            sourceURL: nil,
            sourcePlatform: nil,
            category: .cafe,
            cityOrArea: "Irvine",
            latitude: nil,
            longitude: nil,
            rating: 4.7,
            reviewCount: 120,
            confidence: nil,
            missingInfo: [],
            evidence: ["Google Places result"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .savePlace
        )
        let request = groundedRequest(result: result, allowedIDs: [id], query: "new coffee")

        XCTAssertThrowsError(try GroundedAnswerJSONValidator().parseAndValidate(
            "{\"answer\":\"Bright Coffee Bar is a great Map Stamp from your saved memory.\",\"citedResultIds\":[\"\(id)\"]}",
            request: request
        ))
        let answer = try GroundedAnswerJSONValidator().parseAndValidate(
            "{\"answer\":\"Savvy has no nearby saved Map Stamp, but Bright Coffee Bar is an unsaved Public Discovery option.\",\"citedResultIds\":[\"\(id)\"]}",
            request: request
        )
        XCTAssertEqual(answer.citedResultIds, [id])
    }

    @MainActor
    func testPlaceFromReviewCandidatePreservesFoodIntelligenceOnConfirmation() throws {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Mume",
            address: "No. 28, Siwei Rd, Taipei",
            city: "Taipei",
            latitude: 25.033,
            longitude: 121.548,
            evidence: [
                "Source URL: https://www.instagram.com/reel/food123/",
                "Creator/provenance: @taipeieats",
                "Highlight: Recommended item: Uni Toast $480",
                "Highlight: Open kitchen and date-night vibe",
                "Highlight: 5 min walk from MRT"
            ],
            confidence: 0.92,
            missingInfo: [],
            status: "pending",
            createdAt: Date()
        )

        let place = Place.from(candidate)

        XCTAssertEqual(place.sourceUrl, "https://www.instagram.com/reel/food123/")
        XCTAssertEqual(place.sourcePlatform, .instagram)
        XCTAssertEqual(place.extractedDishes, ["Uni Toast"])
        XCTAssertEqual(place.recommendedItems?.map(\.displayText), ["Uni Toast $480"])
        XCTAssertTrue(place.placeHighlights?.contains("Open kitchen and date-night vibe") == true)
        XCTAssertEqual(place.accessNotes, ["5 min walk from MRT"])
        XCTAssertEqual(place.sourceHandle, "taipeieats")
        XCTAssertEqual(place.recommender, "taipeieats")
        XCTAssertEqual(place.visibility, .privateMemory)
    }

    @MainActor
    func testPlaceFromReviewCandidateKeepsPrefixLikeCaptionEvidence() {
        let candidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Harbor Oven Pizza",
            address: "San Pedro",
            city: "Los Angeles",
            latitude: 33.7405,
            longitude: -118.2807,
            evidence: [
                "Recommender: Alice suggested the curry",
                "Analysis method: I asked the barista",
                SavvyGeneratedLine.marking("Analysis method: classified the shared URL/platform and canonical post id before trusting content"),
            ],
            confidence: 0.8,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )

        let place = Place.from(candidate)

        XCTAssertEqual(
            place.note,
            "Recommender: Alice suggested the curry\nAnalysis method: I asked the barista"
        )
        XCTAssertEqual(place.cleanMemoryNote, place.note)
        XCTAssertFalse((place.note ?? "").contains("classified the shared URL"))
        XCTAssertFalse(place.savedAdditionalSourceEvidence.contains { $0.contains("classified the shared URL") })
    }

    @MainActor
    func testFoodPlaceInsightServiceUsesSavedPrivateStructuredMemoryAndIgnoresPublicShell() {
        let saved = place(
            name: "Known Noodle",
            address: "Taipei",
            category: .food,
            note: "Highlight: Recommended item: Beef noodle $220"
        )
        var enriched = saved
        enriched.recommendedItems = [RecommendedItem(name: "Beef noodle", price: "$220")]
        enriched.placeHighlights = ["Rich broth"]
        enriched.vibeTags = ["Recommended"]
        enriched.accessNotes = ["Near MRT"]
        enriched.sourceHandle = "taipeieats"
        enriched.sourceUrl = "https://www.instagram.com/reel/noodle/"

        let insight = FoodPlaceInsightService().insight(for: enriched)
        XCTAssertEqual(insight?.headline, "Try Beef noodle $220")
        XCTAssertEqual(insight?.isFromSavedPrivateMemory, true)
        XCTAssertEqual(insight?.sourceHandle, "taipeieats")

        let publicResult = SaveSearchResult(
            id: "new-recommendation-shell-test",
            objectType: .newRecommendation,
            userState: .unsaved,
            title: "Search new places for ramen",
            subtitle: "Recommendation only",
            statusLabel: "Recommendation · unsaved",
            sourceURL: nil,
            sourcePlatform: nil,
            category: .food,
            cityOrArea: nil,
            latitude: nil,
            longitude: nil,
            rating: nil,
            reviewCount: nil,
            confidence: nil,
            missingInfo: [],
            evidence: ["Recommendation only; no map pin or saved memory was created"],
            recoveryQueries: [],
            createdAt: Date(),
            canRunRecovery: false,
            isRecommendationShell: true,
            primaryAction: .none
        )
        XCTAssertNil(FoodPlaceInsightService().insight(for: publicResult))
    }

    @MainActor
    func testShowPlanAroundSavedPlaceBuildsTripItineraryWithoutLLMWhenUnconfigured() async {
        let anchor = place(name: "Sushi Gen", address: "Los Angeles", category: .food, latitude: 34.0478, longitude: -118.2386)
        let coffee = place(name: "Maru Coffee", address: "Los Angeles", category: .cafe, latitude: 34.0356, longitude: -118.2296)
        let viewModel = AIDrawerViewModel(aiService: SaveAIService(apiKey: ""), groundedAnswerClient: nil)
        viewModel.places = [anchor, coffee]

        await viewModel.showPlanAround(anchor: anchor, outputLanguage: .english)

        guard case .displaying(let response) = viewModel.drawerState else {
            return XCTFail("Expected deterministic plan response")
        }
        XCTAssertEqual(response.componentType, .tripItinerary)
        XCTAssertTrue(response.itineraryDays[0].stops.map(\.placeName).contains("Sushi Gen"))
        XCTAssertTrue(response.itineraryDays[0].stops.map(\.placeName).contains("Maru Coffee"))
        XCTAssertEqual(response.mapAction?.type, .showRoute)
    }


    @MainActor
    func testPublicDiscoveryRequiresExplicitUnsavedOrNewLanguage() {
        let controller = SaveSearchController()

        XCTAssertFalse(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "推薦我附近咖啡"))
        XCTAssertFalse(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "附近咖啡廳"))
        XCTAssertTrue(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "search nearby unsaved cafes"))
        XCTAssertTrue(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "find new coffee near me"))
        XCTAssertTrue(controller.shouldSearchNearbyUnsavedCandidatesImmediately(for: "找附近新的咖啡廳"))
    }

    @MainActor
    func testFoodPlaceAnalysisServiceRecommendsOnlySavedRecommendedItems() {
        var saved = place(
            name: "Known Noodle",
            address: "Taipei",
            category: .food,
            note: "Creator said to order beef noodle."
        )
        saved.recommendedItems = [RecommendedItem(name: "Beef noodle", price: "$220")]
        saved.placeHighlights = ["Rich broth"]
        saved.sourceHandle = "taipeieats"
        saved.sourceUrl = "https://www.instagram.com/reel/noodle/"

        let response = FoodPlaceAnalysisService().whatShouldIOrder(at: saved)
        let message = response.aiMessage ?? ""

        XCTAssertEqual(response.componentType, .message)
        XCTAssertEqual(response.placeIds, [saved.id.uuidString])
        XCTAssertEqual(response.navigationPlaceId, saved.id.uuidString)
        XCTAssertTrue(message.contains("Beef noodle $220"))
        XCTAssertTrue(message.contains("Rich broth"))
        XCTAssertTrue(message.contains("@taipeieats"))
        XCTAssertFalse(message.lowercased().contains("ramen"))
        XCTAssertFalse(message.lowercased().contains("dumpling"))
    }

    @MainActor
    func testFoodPlaceAnalysisServiceRefusesToInventDishWhenNoSavedItemExists() {
        var saved = place(
            name: "Broth Bar",
            address: "Taipei",
            category: .food,
            note: "Saved for cozy late-night soup."
        )
        saved.placeHighlights = ["Cozy late-night soup"]
        saved.vibeTags = ["Comfort food"]

        let analysis = FoodPlaceAnalysisService().orderAnalysis(for: saved)

        XCTAssertTrue(analysis.recommendedItems.isEmpty)
        XCTAssertTrue(analysis.message.contains("will not invent"))
        XCTAssertTrue(analysis.message.contains("Cozy late-night soup"))
        XCTAssertFalse(analysis.message.lowercased().contains("ramen"))
        XCTAssertFalse(analysis.message.lowercased().contains("beef noodle"))
        XCTAssertFalse(analysis.message.lowercased().contains("dumpling"))
    }

    @MainActor
    func testShowFoodPlaceAnalysisBypassesGroundedLLMAndUsesSavedItem() {
        var saved = place(
            name: "Known Noodle",
            address: "Taipei",
            category: .food
        )
        saved.recommendedItems = [RecommendedItem(name: "Beef noodle", price: "$220")]
        saved.placeHighlights = ["Rich broth"]

        let client = StubGroundedAnswerClient(answer: "Order invented lobster.")
        let viewModel = AIDrawerViewModel(groundedAnswerClient: client)
        viewModel.places = [saved]

        viewModel.showFoodPlaceAnalysis(for: saved)

        guard case .displaying(let response) = viewModel.drawerState else {
            return XCTFail("Expected deterministic food analysis response")
        }

        XCTAssertEqual(client.requests.count, 0)
        XCTAssertTrue(response.aiMessage?.contains("Beef noodle $220") == true)
        XCTAssertFalse(response.aiMessage?.contains("invented lobster") == true)
    }

    static let taipeiViewport = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )

    @MainActor
    private func exactSaveFixture() -> (clue: PlaceReviewCandidate, candidate: SaveMapCandidate) {
        (
            PlaceReviewCandidate(
                id: UUID(),
                captureId: nil,
                name: "Snapshot Coffee",
                address: "Taipei",
                city: "Taipei",
                latitude: nil,
                longitude: nil,
                evidence: ["User requested an exact branch"],
                confidence: 0.7,
                missingInfo: ["Exact coordinates"],
                status: "pending",
                createdAt: Date()
            ),
            SaveMapCandidate(
                id: "snapshot-candidate",
                title: "Snapshot Coffee Xinyi",
                subtitle: "Taipei",
                latitude: 25.033,
                longitude: 121.565,
                category: .cafe
            )
        )
    }

    @MainActor
    private func groundedRequest(
        result: SaveSearchResult,
        allowedIDs: [String],
        query: String
    ) -> GroundedAnswerRequest {
        let intent = SaveSearchIntent(
            rawText: query,
            normalizedText: SaveSearchIntentParser.normalize(query),
            kind: .categoryRecommendation,
            requiredCategories: result.category.map { [$0] } ?? [],
            optionalCategories: [],
            locationMode: .unspecified,
            sourceScope: .savedFirstAllowPublicFallback,
            mustMatchCategory: false,
            mustMatchLocation: false,
            confidence: 0.8,
            unsupportedCategoryLabel: nil,
            categoryNeedles: []
        )
        return GroundedAnswerRequest(
            query: query,
            intent: intent,
            allowedPlaceIds: allowedIDs,
            sections: [SaveSearchSection(id: "test", title: "Test", subtitle: "", results: [result])],
            outputLanguage: .english
        )
    }

    private static func correctionStamp() -> Place {
        Place(
            id: UUID(),
            name: "Review Coffee Xinyi",
            address: "Taipei",
            latitude: 25.033,
            longitude: 121.565,
            category: .cafe,
            status: .wantToGo,
            note: "Must try the bun",
            sourcePlatform: .other,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            placeHighlights: ["Window seats"],
            recommendedItems: [RecommendedItem(name: "Cortado", price: nil)],
            vibeTags: ["quiet"],
            accessNotes: ["Walk-up"]
        )
    }

    @MainActor
    private static func correctionClue(overlappingStamp: Bool) -> PlaceReviewCandidate {
        PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Coffee clue",
            address: "Taipei",
            city: "Taipei",
            latitude: nil,
            longitude: nil,
            evidence: [
                "Original source note",
                "Source URL: https://www.instagram.com/p/harborovenpizza/",
                "Creator handle: @la.harbor.eats",
                "https://www.xiaohongshu.com/explore/extra-clue",
                "Source URL: https://www.instagram.com/p/harborovenpizza/",
            ],
            confidence: 0.8,
            missingInfo: ["Exact coordinates"],
            status: "review",
            createdAt: Date(),
            placeHighlights: overlappingStamp ? ["Window seats", "Single-origin pour-over"] : ["Single-origin pour-over"],
            recommendedItems: overlappingStamp
                ? [RecommendedItem(name: "Cortado", price: nil), RecommendedItem(name: "Egg tart", price: nil)]
                : [RecommendedItem(name: "Egg tart", price: nil)],
            vibeTags: overlappingStamp ? ["quiet", "sunny"] : ["sunny"],
            accessNotes: overlappingStamp ? ["Walk-up", "No reservations"] : ["No reservations"],
            sourceHandle: "la.harbor.eats"
        )
    }
}

private final class StubTripIntentClient: SaveLLMClient {
    enum Behaviour {
        case returns(TripPlanningIntent)
        case fails
        case hangs
    }

    let behaviour: Behaviour
    private(set) var tripIntentRequests: [TripIntentParseRequest] = []

    init(behaviour: Behaviour) {
        self.behaviour = behaviour
    }

    func parseIntent(_ request: IntentParseRequest) async throws -> SaveSearchIntent {
        throw SaveSearchIntentValidationError.malformedJSON
    }

    func renderGroundedAnswer(_ request: GroundedAnswerRequest) async throws -> GroundedLLMAnswer {
        throw SAVEGeminiTransportError.upstreamStatus(503)
    }

    func parseTripIntent(_ request: TripIntentParseRequest) async throws -> TripPlanningIntent {
        tripIntentRequests.append(request)
        switch behaviour {
        case .returns(let intent):
            return intent
        case .fails:
            throw SAVEGeminiTransportError.upstreamStatus(503)
        case .hangs:
            try await Task.sleep(nanoseconds: UInt64(60 * 1_000_000_000))
            throw SaveSearchIntentValidationError.malformedJSON
        }
    }
}

private final class StubGroundedAnswerClient: SaveLLMClient {
    let answer: String
    let parsedIntent: SaveSearchIntent?
    private(set) var requests: [GroundedAnswerRequest] = []
    private(set) var intentRequests: [IntentParseRequest] = []

    init(answer: String, parsedIntent: SaveSearchIntent? = nil) {
        self.answer = answer
        self.parsedIntent = parsedIntent
    }

    func parseIntent(_ request: IntentParseRequest) async throws -> SaveSearchIntent {
        intentRequests.append(request)
        guard let parsedIntent else {
            throw SaveSearchIntentValidationError.malformedJSON
        }
        return parsedIntent
    }

    func renderGroundedAnswer(_ request: GroundedAnswerRequest) async throws -> GroundedLLMAnswer {
        requests.append(request)
        return GroundedLLMAnswer(message: answer, citedResultIds: Array(request.allowedPlaceIds.prefix(1)))
    }
}

private final class FlakyGroundedAnswerClient: SaveLLMClient {
    let answer: String
    let failuresBeforeSuccess: Int
    private(set) var renderCallCount = 0

    init(answer: String, failuresBeforeSuccess: Int) {
        self.answer = answer
        self.failuresBeforeSuccess = failuresBeforeSuccess
    }

    func parseIntent(_ request: IntentParseRequest) async throws -> SaveSearchIntent {
        throw SaveSearchIntentValidationError.malformedJSON
    }

    func renderGroundedAnswer(_ request: GroundedAnswerRequest) async throws -> GroundedLLMAnswer {
        renderCallCount += 1
        guard renderCallCount > failuresBeforeSuccess else {
            throw SAVEGeminiTransportError.upstreamStatus(503)
        }
        return GroundedLLMAnswer(message: answer, citedResultIds: Array(request.allowedPlaceIds.prefix(1)))
    }
}

private struct StubAIDrawerLocationProvider: AIDrawerLocationProviding {
    let currentLocation: CLLocation?

    func requestCurrentLocation() async -> CLLocation? {
        currentLocation
    }
}

private final class RecordingMapCandidateSearchService: MapCandidateSearchServiceProtocol {
    struct MatchingRequest {
        let query: String
        let coordinate: CLLocationCoordinate2D?
        let near: CLLocationCoordinate2D?
        let span: MKCoordinateSpan?
    }

    private(set) var matchingRequests: [MatchingRequest] = []
    var nextMatchingResults: [SaveMapCandidate]

    init(candidates: [SaveMapCandidate] = []) {
        nextMatchingResults = candidates
    }

    func searchCandidates(
        near coordinate: CLLocationCoordinate2D,
        span: MKCoordinateSpan,
        excluding savedPlaces: [Place],
        categories: Set<PlaceCategory>
    ) async -> [SaveMapCandidate] {
        []
    }

    func searchCandidates(
        matching query: String,
        near coordinate: CLLocationCoordinate2D?,
        span: MKCoordinateSpan?,
        excluding savedPlaces: [Place]
    ) async -> [SaveMapCandidate] {
        matchingRequests.append(
            MatchingRequest(query: query, coordinate: coordinate, near: coordinate, span: span)
        )
        return nextMatchingResults
    }
}

private final class ControlledMapCandidateSearchService: MapCandidateSearchServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var searches: [String: CheckedContinuation<[SaveMapCandidate], Never>] = [:]
    private var requestWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func searchCandidates(
        near coordinate: CLLocationCoordinate2D,
        span: MKCoordinateSpan,
        excluding savedPlaces: [Place],
        categories: Set<PlaceCategory>
    ) async -> [SaveMapCandidate] {
        []
    }

    func searchCandidates(
        matching query: String,
        near coordinate: CLLocationCoordinate2D?,
        span: MKCoordinateSpan?,
        excluding savedPlaces: [Place]
    ) async -> [SaveMapCandidate] {
        await withCheckedContinuation { continuation in
            lock.lock()
            searches[query] = continuation
            let waiters = requestWaiters.removeValue(forKey: query) ?? []
            lock.unlock()
            waiters.forEach { $0.resume() }
        }
    }

    func waitUntilRequested(_ query: String) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if searches[query] != nil {
                lock.unlock()
                continuation.resume()
            } else {
                requestWaiters[query, default: []].append(continuation)
                lock.unlock()
            }
        }
    }

    func complete(query: String, with candidates: [SaveMapCandidate]) {
        lock.lock()
        let continuation = searches.removeValue(forKey: query)
        lock.unlock()
        continuation?.resume(returning: candidates)
    }
}

private final class SuspendedMapCandidatePlaceSaver: @unchecked Sendable {
    struct Failure: Error, Sendable {}

    private let lock = NSLock()
    private var saveContinuation: CheckedContinuation<Void, Error>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func save(place: Place, userID: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            saveContinuation = continuation
            let waiters = startWaiters
            startWaiters = []
            lock.unlock()
            waiters.forEach { $0.resume() }
        }
    }

    func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if saveContinuation != nil {
                lock.unlock()
                continuation.resume()
            } else {
                startWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func succeed() {
        takeSaveContinuation()?.resume()
    }

    func fail() {
        takeSaveContinuation()?.resume(throwing: Failure())
    }

    private func takeSaveContinuation() -> CheckedContinuation<Void, Error>? {
        lock.lock()
        let continuation = saveContinuation
        saveContinuation = nil
        lock.unlock()
        return continuation
    }
}

@MainActor
final class MapReviewLocationRepairTests: XCTestCase {
    private let taipei = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)
    private let osaka = CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023)
    private let usVenue = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)

    func testGenericCategorySearchUsesViewportNotSavedUSVenue() async throws {
        for query in ["奶茶", "酒吧", "咖啡", "museum"] {
            let search = RecordingMapCandidateSearchService()
            let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
            map.places = [savedPlace(name: "Ferry Building", address: "San Francisco", coordinate: usVenue)]
            map.selectedPlace = map.places[0]
            map.updateVisibleMapRegion(region(around: taipei))

            await map.searchMapPlaces(query)

            let request = try XCTUnwrap(search.matchingRequests.last)
            XCTAssertEqual(request.query, query)
            let near = try XCTUnwrap(request.near)
            XCTAssertEqual(near.latitude, taipei.latitude, accuracy: 0.0001)
            XCTAssertEqual(near.longitude, taipei.longitude, accuracy: 0.0001)
            XCTAssertNotEqual(near.latitude, usVenue.latitude, accuracy: 0.5)
        }
    }

    func testPanningViewportChangesGenericSearchAnchor() async {
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.places = [savedPlace(name: "Ferry Building", address: "San Francisco", coordinate: usVenue)]
        map.updateVisibleMapRegion(region(around: taipei))
        await map.searchMapPlaces("咖啡")
        map.updateVisibleMapRegion(region(around: osaka))
        await map.searchMapPlaces("咖啡")

        XCTAssertEqual(search.matchingRequests.count, 2)
        XCTAssertEqual(search.matchingRequests[0].near?.latitude ?? 0, taipei.latitude, accuracy: 0.0001)
        XCTAssertEqual(search.matchingRequests[1].near?.latitude ?? 0, osaka.latitude, accuracy: 0.0001)
    }

    func testGenericSearchWithoutAnchorKeepsCameraAndAsksForCity() async {
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.places = [savedPlace(name: "Ferry Building", address: "San Francisco", coordinate: usVenue)]
        let before = cameraCenter(map)

        await map.searchMapPlaces("奶茶")

        XCTAssertTrue(search.matchingRequests.isEmpty)
        XCTAssertTrue(map.mapCandidates.isEmpty)
        XCTAssertTrue(map.mapSearchNeedsLocationHint)
        XCTAssertEqual(cameraCenter(map)?.latitude ?? 0, before?.latitude ?? 1, accuracy: 0.0001)
        XCTAssertEqual(cameraCenter(map)?.longitude ?? 0, before?.longitude ?? 1, accuracy: 0.0001)
    }

    func testNamedTaipeiQueryCanSearchAwayFromViewport() async throws {
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        await map.searchMapPlaces("咖啡 臺北")

        let request = try XCTUnwrap(search.matchingRequests.last)
        XCTAssertNil(request.near)
        XCTAssertEqual(request.query, "咖啡 臺北")
    }

    func testNamedAreaCategoryDrawerSearchUsesAreaQueryWithoutLocalAnchor() async throws {
        let candidate = SaveMapCandidate(
            id: "taipei-coffee",
            title: "Taipei Coffee",
            subtitle: "Taipei",
            latitude: taipei.latitude,
            longitude: taipei.longitude,
            category: .cafe
        )
        let unrelated = SaveMapCandidate(
            id: "taipei-hotel", title: "Taipei Hotel", subtitle: "Taipei",
            latitude: taipei.latitude, longitude: taipei.longitude, category: .stay
        )
        let search = RecordingMapCandidateSearchService(candidates: [candidate, unrelated])
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        let result = await map.prepareMapCandidatesForDrawerQuery("咖啡 臺北")

        let request = try XCTUnwrap(search.matchingRequests.last)
        XCTAssertEqual(request.query, "咖啡 臺北")
        XCTAssertNil(request.near)
        XCTAssertNil(request.span)
        XCTAssertEqual(result.candidates?.map(\.id), [candidate.id])
    }

    func testNamedAreaExactDrawerSearchIgnoresViewportAndFitsDestination() async throws {
        let query = "coffee in Taipei"
        XCTAssertNotNil(SaveSearchController().exactMapCandidateQuery(for: query))
        XCTAssertEqual(SaveSearchIntentParser().parse(query)?.locationMode, .namedArea("Taipei"))
        let candidate = SaveMapCandidate(id: "named-city", title: "Taipei Coffee", subtitle: "Taipei",
            latitude: taipei.latitude, longitude: taipei.longitude, category: .cafe)
        let search = RecordingMapCandidateSearchService(candidates: [candidate])
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        let result = await map.prepareMapCandidatesForDrawerQuery(query)

        let request = try XCTUnwrap(search.matchingRequests.last)
        XCTAssertNil(request.near)
        XCTAssertNil(request.span)
        XCTAssertEqual(result.candidates?.map(\.id), [candidate.id])
        XCTAssertEqual(cameraCenter(map)?.latitude ?? 0, taipei.latitude, accuracy: 0.001)
    }

    func testNamedCityInCategoryFreeReviewAddressIgnoresViewport() async throws {
        let query = "A Cheng Goose No. 105 Jilin Rd Taipei"
        XCTAssertNotNil(SaveSearchController().exactMapCandidateQuery(for: query))
        XCTAssertNil(SaveSearchIntentParser().parse(query))
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        _ = await map.prepareMapCandidatesForDrawerQuery(query)

        let request = try XCTUnwrap(search.matchingRequests.last)
        XCTAssertNil(request.near)
        XCTAssertNil(request.span)
    }

    func testExactVenueWithoutNamedCityRetainsViewportBias() async throws {
        let query = "search A Cheng Goose"
        XCTAssertNotNil(SaveSearchController().exactMapCandidateQuery(for: query))
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        _ = await map.prepareMapCandidatesForDrawerQuery(query)

        let request = try XCTUnwrap(search.matchingRequests.last)
        XCTAssertEqual(request.near?.latitude ?? 0, osaka.latitude, accuracy: 0.001)
        XCTAssertNotNil(request.span)
    }

    func testSearchDoesNotRequestDistanceLocation() async {
        var requests = 0
        let map = MapViewModel(mapCandidateDistanceLocationProvider: {
            requests += 1
            return nil
        }, mapCandidateSearchService: RecordingMapCandidateSearchService(), usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: osaka))

        await map.searchMapPlaces("coffee")
        _ = await map.prepareMapCandidatesForDrawerQuery("coffee in Taipei")

        XCTAssertEqual(requests, 0, "Search must use viewport or known location without prompting")
    }

    func testDistanceHydrationRequestsLocationWithoutSearchAnchor() async throws {
        var requests = 0
        let location = CLLocation(latitude: taipei.latitude, longitude: taipei.longitude)
        let candidate = SaveMapCandidate(id: "distance", title: "Coffee", subtitle: "Taipei",
            latitude: 25.034, longitude: 121.5654, category: .cafe)
        let map = MapViewModel(mapCandidateDistanceLocationProvider: {
            requests += 1
            return location
        }, usesRemotePersistence: false)
        map.mapCandidates = [candidate]
        map.selectedMapCandidate = candidate

        await map.hydrateSelectedMapCandidateDistance(candidate)
        await map.hydrateSelectedMapCandidateDistance(candidate)

        XCTAssertEqual(requests, 1)
        let distance = try XCTUnwrap(map.selectedMapCandidate?.distanceMeters)
        XCTAssertGreaterThan(distance, 50)
        XCTAssertLessThan(distance, 200)
        XCTAssertEqual(map.mapCandidates.first?.distanceMeters, distance)
        XCTAssertEqual(map.selectedMapCandidate?.evidence.filter { $0.hasPrefix("Distance:") }.count, 1)
        XCTAssertNil(map.visibleMapRegion, "Distance hydration must not change the search viewport")
    }

    func testDistanceHydrationLeavesUnknownDistanceWhenLocationUnavailable() async {
        let candidate = SaveMapCandidate(id: "denied", title: "Coffee", subtitle: "Taipei",
            latitude: taipei.latitude, longitude: taipei.longitude, category: .cafe)
        for location in [nil, CLLocation(latitude: 0, longitude: 0)] as [CLLocation?] {
            let map = MapViewModel(mapCandidateDistanceLocationProvider: { location }, usesRemotePersistence: false)
            map.selectedMapCandidate = candidate
            await map.hydrateSelectedMapCandidateDistance(candidate)
            XCTAssertNil(map.selectedMapCandidate?.distanceMeters)
            XCTAssertFalse(map.selectedMapCandidate?.evidence.contains { $0.hasPrefix("Distance:") } ?? true)
        }
    }

    func testDelayedDistanceDoesNotHydrateDifferentSelection() async {
        let first = SaveMapCandidate(id: "first", title: "First", subtitle: "Taipei",
            latitude: taipei.latitude, longitude: taipei.longitude, category: .cafe)
        let second = SaveMapCandidate(id: "second", title: "Second", subtitle: "Osaka",
            latitude: osaka.latitude, longitude: osaka.longitude, category: .cafe)
        weak var weakMap: MapViewModel?
        let location = CLLocation(latitude: taipei.latitude, longitude: taipei.longitude)
        let map = MapViewModel(mapCandidateDistanceLocationProvider: {
            await Task.yield()
            weakMap?.selectedMapCandidate = second
            return location
        }, usesRemotePersistence: false)
        weakMap = map
        map.mapCandidates = [first, second]
        map.selectedMapCandidate = first

        await map.hydrateSelectedMapCandidateDistance(first)

        XCTAssertEqual(map.selectedMapCandidate?.id, second.id)
        XCTAssertNil(map.selectedMapCandidate?.distanceMeters)
        XCTAssertTrue(map.mapCandidates.allSatisfy { $0.distanceMeters == nil })
    }

    func testLocalResultsIgnoreUSOutlierAndInvalidCoordinates() async throws {
        let search = RecordingMapCandidateSearchService()
        search.nextMatchingResults = [
            SaveMapCandidate(id: "local", title: "Local Tea", subtitle: "Taipei", latitude: 25.034, longitude: 121.564, category: .cafe),
            SaveMapCandidate(id: "us", title: "US Tea", subtitle: "San Francisco", latitude: usVenue.latitude, longitude: usVenue.longitude, category: .cafe),
            SaveMapCandidate(id: "nan", title: "Broken", subtitle: "Nowhere", latitude: .nan, longitude: 121, category: .cafe),
            SaveMapCandidate(id: "zero", title: "Null Island", subtitle: "Ocean", latitude: 0, longitude: 0, category: .cafe),
        ]
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: taipei))
        await map.searchMapPlaces("奶茶")

        XCTAssertEqual(map.mapCandidates.map(\.id), ["local"])
        let focused = try XCTUnwrap(cameraCenter(map))
        let distanceToTaipei = MapSearchGeography.distanceMeters(from: focused, to: taipei)
        let distanceToUS = MapSearchGeography.distanceMeters(from: focused, to: usVenue)
        XCTAssertEqual(focused.latitude, 25.034, accuracy: 0.02)
        XCTAssertLessThan(distanceToTaipei, 8_000)
        XCTAssertGreaterThan(distanceToUS, 8_000_000)
    }

    func testDatelineOppositesDoNotCreateContinentalFit() throws {
        let west = CLLocationCoordinate2D(latitude: 21.3, longitude: 179.8)
        let east = CLLocationCoordinate2D(latitude: 21.3, longitude: -179.8)
        let region = try XCTUnwrap(
            MapSearchGeography.cameraRegion(for: [west, east], around: nil)
        )
        XCTAssertLessThan(region.span.longitudeDelta, 10)
        XCTAssertEqual(region.center.latitude, 21.3, accuracy: 0.05)
        XCTAssertGreaterThan(abs(region.center.longitude), 170)
    }

    func testEmptyOrInvalidCoordinatesPreserveNoRegion() {
        let empty = MapSearchGeography.cameraRegion(for: [], around: taipei)
        let invalid = MapSearchGeography.cameraRegion(
            for: [CLLocationCoordinate2D(latitude: .nan, longitude: .infinity)],
            around: taipei
        )
        let placeholder = MapSearchGeography.cameraRegion(
            for: [CLLocationCoordinate2D(latitude: 0, longitude: 0)],
            around: taipei
        )
        let distant = MapSearchGeography.cameraRegion(
            for: [CLLocationCoordinate2D(latitude: usVenue.latitude, longitude: usVenue.longitude)],
            around: taipei
        )
        XCTAssertNil(empty)
        XCTAssertNil(invalid)
        XCTAssertNil(placeholder)
        XCTAssertNil(distant)
    }

    func testReliableReviewMapFocusDoesNotSearch() async throws {
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        let candidate = reviewClue(
            name: "Known Cafe",
            address: "Xinyi",
            latitude: taipei.latitude,
            longitude: taipei.longitude,
            status: "review"
        )
        map.reviewCandidates = [candidate]
        XCTAssertTrue(map.reviewCandidatesOnMap.isEmpty)
        let focused = map.focusReviewCandidateOnMap(candidate)

        XCTAssertTrue(focused)
        XCTAssertEqual(map.reviewCandidatesOnMap.map(\.id), [candidate.id])
        map.clearSelectedMapObject()
        XCTAssertEqual(map.reviewCandidatesOnMap.map(\.id), [candidate.id])
        map.selectReviewCandidate(candidate)
        XCTAssertTrue(search.matchingRequests.isEmpty)
        XCTAssertEqual(map.selectedReviewCandidate?.id, candidate.id)
        let focusedRegion = try XCTUnwrap(map.cameraPosition.region)
        XCTAssertEqual(focusedRegion.center.latitude, taipei.latitude, accuracy: 0.0001)
        XCTAssertEqual(focusedRegion.center.longitude, taipei.longitude, accuracy: 0.0001)
    }

    func testReviewFocusOnlyExposesOneEligibleCandidateUntilNextSearch() async {
        let map = MapViewModel(mapCandidateSearchService: RecordingMapCandidateSearchService(), usesRemotePersistence: false)
        let first = reviewClue(name: "First", address: "Taipei", latitude: taipei.latitude, longitude: taipei.longitude, status: "review")
        let second = reviewClue(name: "Second", address: "Osaka", latitude: osaka.latitude, longitude: osaka.longitude, status: "review")
        let source = reviewClue(name: "Source", address: "Taipei", latitude: taipei.latitude, longitude: taipei.longitude, status: "source_only")
        map.reviewCandidates = [first, second, source]
        map.selectReviewCandidate(first)
        XCTAssertTrue(map.reviewCandidatesOnMap.isEmpty)
        XCTAssertFalse(map.focusReviewCandidateOnMap(source))
        XCTAssertTrue(map.focusReviewCandidateOnMap(first))
        XCTAssertTrue(map.focusReviewCandidateOnMap(second))
        XCTAssertEqual(map.reviewCandidatesOnMap.map(\.id), [second.id])
        XCTAssertTrue(map.places.isEmpty)
        await map.searchMapPlaces("coffee")
        XCTAssertTrue(map.reviewCandidatesOnMap.isEmpty)
        XCTAssertEqual(map.reviewCandidates.count, 3)
    }

    func testSourceOnlyReviewMapFocusDoesNotPinOrSearch() async {
        let search = RecordingMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        let clue = reviewClue(name: "Caption only", address: "", latitude: nil, longitude: nil, status: "source_only")
        map.reviewCandidates = [clue]

        XCTAssertFalse(map.focusReviewCandidateOnMap(clue))
        XCTAssertTrue(search.matchingRequests.isEmpty)
        XCTAssertTrue(map.reviewCandidatesOnMap.isEmpty)
    }

    func testExactSearchEmptyRefineThenSaveRetiresClue() async throws {
        let search = RecordingMapCandidateSearchService()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-refine-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let clue = reviewClue(name: "Snapshot Coffee", address: "Taipei", latitude: nil, longitude: nil, status: "pending")
        map.reviewCandidates = [clue]
        map.updateVisibleMapRegion(region(around: taipei))
        map.beginExactSearchResolution(for: clue)

        let empty = await map.prepareMapCandidatesForDrawerQuery(
            "Snapshot Coffee Taipei",
            preservesExactSearchClue: true
        )
        XCTAssertEqual(empty.candidates?.isEmpty, true)

        search.nextMatchingResults = [
            SaveMapCandidate(
                id: "refined",
                title: "Snapshot Coffee Xinyi",
                subtitle: "110台灣臺北市信義區",
                latitude: taipei.latitude,
                longitude: taipei.longitude,
                category: .cafe
            )
        ]
        await map.searchMapPlaces(
            "Snapshot Coffee Xinyi",
            preservesExactSearchClue: true
        )
        let refined = try XCTUnwrap(map.mapCandidates.first)
        XCTAssertTrue(map.mapCandidate(refined, resolvesReviewCandidateID: clue.id))

        let place = try await map.saveMapCandidateAsPlace(refined)
        XCTAssertEqual(place.name, "Snapshot Coffee Xinyi")
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    func testPlainMapSearchCannotResolveAnExistingReviewClue() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("plain-search-does-not-resolve-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let candidate = SaveMapCandidate(
            id: "plain-coffee",
            title: "Plain Coffee",
            subtitle: "Taipei",
            latitude: taipei.latitude,
            longitude: taipei.longitude,
            category: .cafe
        )
        let search = RecordingMapCandidateSearchService(candidates: [candidate])
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let clue = reviewClue(
            name: "Exact Coffee",
            address: "Taipei",
            latitude: nil,
            longitude: nil,
            status: "pending"
        )
        map.reviewCandidates = [clue]
        map.beginExactSearchResolution(for: clue)
        map.updateVisibleMapRegion(region(around: taipei))

        await map.searchMapPlaces("coffee")
        XCTAssertFalse(map.mapCandidate(candidate, resolvesReviewCandidateID: clue.id))

        try await map.saveMapCandidateAsPlace(candidate)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
    }

    func testUnrelatedLaterSaveDoesNotRetirePriorClue() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("unrelated-save-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        let clue = reviewClue(name: "Keep me", address: "Taipei", latitude: nil, longitude: nil, status: "pending")
        let linked = SaveMapCandidate(id: "linked", title: "Linked", subtitle: "Taipei", latitude: 25.03, longitude: 121.56, category: .cafe)
        let later = SaveMapCandidate(id: "later", title: "Later", subtitle: "Taipei", latitude: 25.04, longitude: 121.57, category: .cafe)
        map.reviewCandidates = [clue]
        map.mapCandidates = [linked]
        map.beginExactSearchResolution(for: clue)
        map.clearMapSearchResults()
        map.mapCandidates = [later]

        try await map.saveMapCandidateAsPlace(later)
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })
    }

    func testSameDisplayNameDifferentAddressesDoNotMerge() async throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("name-only-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        map.places = [
            savedPlace(
                name: "Snapshot Coffee",
                address: "台北市大安區",
                coordinate: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.543)
            )
        ]
        let other = SaveMapCandidate(
            id: "other-branch",
            title: "Snapshot Coffee",
            subtitle: "台北市信義區",
            latitude: 25.036,
            longitude: 121.567,
            category: .cafe
        )
        let saved = try await map.saveMapCandidateAsPlace(other)
        XCTAssertEqual(map.places.count, 2)
        XCTAssertNotEqual(saved.id, map.places[1].id)
        XCTAssertEqual(saved.address, "台北市信義區")
        XCTAssertEqual(map.places[1].address, "台北市大安區")
    }

    func testPersistFailureKeepsClueAndRetrySucceeds() async throws {
        let saver = SuspendedMapCandidatePlaceSaver()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("retry-save-\(UUID().uuidString).json")
        let correctionURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("retry-save-events-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: correctionURL)
        }
        let map = MapViewModel(
            mapCandidatePlaceSaver: { place, userID in
                try await saver.save(place: place, userID: userID)
            },
            mapCandidateUserIDProvider: { "retry-save" },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: correctionURL),
            usesRemotePersistence: false
        )
        let clue = reviewClue(name: "Retry Coffee", address: "Taipei", latitude: nil, longitude: nil, status: "pending")
        let candidate = SaveMapCandidate(
            id: "retry-candidate",
            title: "Retry Coffee Xinyi",
            subtitle: "Taipei",
            latitude: taipei.latitude,
            longitude: taipei.longitude,
            category: .cafe
        )
        map.reviewCandidates = [clue]
        map.mapCandidates = [candidate]
        map.beginExactSearchResolution(for: clue)

        let failing = Task { @MainActor in
            try await map.saveMapCandidateAsPlace(candidate)
        }
        await saver.waitUntilStarted()
        saver.fail()
        do {
            try await failing.value
            XCTFail("Remote failure must reach the caller")
        } catch is SuspendedMapCandidatePlaceSaver.Failure {
            // expected
        }
        XCTAssertTrue(map.reviewCandidates.contains { $0.id == clue.id })

        let retry = Task { @MainActor in
            try await map.saveMapCandidateAsPlace(candidate)
        }
        await saver.waitUntilStarted()
        saver.succeed()
        _ = try await retry.value
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == clue.id })
    }

    func testStaleSearchDoesNotStealCameraAfterCancel() async {
        let search = ControlledMapCandidateSearchService()
        let map = MapViewModel(mapCandidateSearchService: search, usesRemotePersistence: false)
        map.updateVisibleMapRegion(region(around: taipei))
        let first = Task { await map.searchMapPlaces("old cafe") }
        await search.waitUntilRequested("old cafe")
        map.clearMapSearchResults()
        let cameraAfterCancel = cameraCenter(map)
        search.complete(
            query: "old cafe",
            with: [SaveMapCandidate(id: "stale", title: "Stale", subtitle: "Lagos", latitude: 6.5, longitude: 3.4, category: .cafe)]
        )
        await first.value
        XCTAssertTrue(map.mapCandidates.isEmpty)
        XCTAssertEqual(cameraCenter(map)?.latitude ?? 0, cameraAfterCancel?.latitude ?? 1, accuracy: 0.0001)
        XCTAssertEqual(cameraCenter(map)?.longitude ?? 0, cameraAfterCancel?.longitude ?? 1, accuracy: 0.0001)
    }

    func testReviewHeroAndExactSearchWiringStaySplit() throws {
        let drawer = try source(at: "SAV-E/Views/Drawer/AIDrawerView.swift")
        let content = try source(at: "SAV-E/App/ContentView.swift")
        let mapModel = try source(at: "SAV-E/ViewModels/MapViewModel.swift")
        XCTAssertTrue(drawer.contains("if candidate.hasReliableCoordinates"))
        XCTAssertTrue(drawer.contains("onFocusOnMap ?? onFindExactPlace"))
        XCTAssertTrue(drawer.contains("Investigate"))
        XCTAssertTrue(drawer.contains("onInvestigateMore"))
        XCTAssertTrue(content.contains("focusReviewCandidateOnMap"))
        XCTAssertTrue(content.contains("openExactSearchRefine"))
        XCTAssertTrue(content.contains("preservesExactSearchClue: true"))
        XCTAssertFalse(content.contains("openMapSearch(initialQuery: query)"))
        XCTAssertTrue(content.contains("chooseSavedStampFromExactSearch"))
        XCTAssertTrue(content.contains("preservesExactSearchClue: false"))
        XCTAssertTrue(
            content.contains("onOpenPlace: openSavedPlaceFromMapSearch")
                || content.contains("openSavedPlaceFromMapSearch($0)")
        )
        XCTAssertTrue(content.contains("endCanceledExactSearchCorrection()"))
        XCTAssertTrue(content.contains("saveMapCandidateAndEndExactSearchIfNeeded"))
        XCTAssertTrue(content.contains("clearResolvedExactSearchSession()"))
        XCTAssertTrue(content.contains("preservesExactSearchClue: isExactSearchSessionActive"))
        XCTAssertFalse(content.contains(".id(isExactSearchSessionActive)"))
        XCTAssertTrue(content.contains("SaveDoodleMapPeekOpen.perform"))
        XCTAssertFalse(content.contains("let shouldResolveClue = isExactSearchSessionActive"))
        XCTAssertTrue(content.contains("|| exactSearchClueID != nil"))
        XCTAssertTrue(content.contains("hasActiveExactSearchResolution"))
        let peekHelper = try source(at: "SAV-E/Views/Drawer/SaveMapSearchContent.swift")
        XCTAssertTrue(peekHelper.contains("let shouldResolve = isExactSearchSessionActive"))
        XCTAssertTrue(peekHelper.contains("chooseSavedStampFromExactSearch"))
        XCTAssertTrue(content.contains("activateExactSearchSession"))
        XCTAssertTrue(content.contains("restoreExactSearchResolutionIfNeeded"))
        XCTAssertTrue(content.contains("preserveExactSearchClue"))
        XCTAssertTrue(content.contains("exactSearchClueID"))
        XCTAssertTrue(content.contains("if endsExactSearch"))
        XCTAssertFalse(content.contains("onClose: collapseMapPanel"))
        XCTAssertTrue(drawer.contains("onClearMapSearchResults(true)"))
        XCTAssertTrue(drawer.contains("onClearMapSearchResults(false)"))
        XCTAssertTrue(mapModel.contains("removeReviewCandidateAfterRemoteConfirm"))
        XCTAssertTrue(mapModel.contains("Unplaced cleanup must succeed"))
        XCTAssertTrue(mapModel.contains("retireResolvedReviewClue"))
        XCTAssertFalse(mapModel.contains("retireSameNameReviewClues"))
        XCTAssertTrue(content.contains("mapDrawerPresentedActionError"))
        XCTAssertTrue(content.contains("MapDrawerActionErrorAlert"))
        XCTAssertTrue(content.contains("map.drawer.actionError"))
    }

    @MainActor
    func testMapDrawerActionErrorAlertAppearsOnScreen() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(
            rootView: Color.clear
                .frame(width: 390, height: 844)
                .modifier(MapDrawerActionErrorAlert(
                    title: "Couldn’t finish that action",
                    okTitle: "OK",
                    isEnabled: true,
                    message: .constant("Couldn’t roll that stamp back.")
                ))
        )
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        let deadline = Date().addingTimeInterval(1)
        while host.presentedViewController == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let alert = host.presentedViewController as? UIAlertController
        XCTAssertNotNil(alert, "The drawer error alert must appear on screen")
        XCTAssertEqual(alert?.title, "Couldn’t finish that action")
        XCTAssertEqual(alert?.message, "Couldn’t roll that stamp back.")
    }

    func testTaipeiAndTaibeiMatchBothWaysWithoutRewriting() {
        let traditionalMode = SaveSearchIntentParser().parse("咖啡 臺北")?.locationMode
        let simplifiedMode = SaveSearchIntentParser().parse("咖啡 台北")?.locationMode
        let traditionalMatch = SaveSearchTextMatch.matchesSavedPlace("臺北市信義區松壽路11號", query: "台北")
        let simplifiedMatch = SaveSearchTextMatch.matchesSavedPlace("台北市大安區", query: "臺北")
        let folded = SaveSearchTextMatch.foldedForTaiwanCityMatch("臺北市")
        XCTAssertEqual(traditionalMode, .namedArea("Taipei"))
        XCTAssertEqual(simplifiedMode, .namedArea("Taipei"))
        XCTAssertTrue(traditionalMatch)
        XCTAssertTrue(simplifiedMatch)
        XCTAssertEqual(folded, "台北市")
        XCTAssertEqual("臺北市信義區", "臺北市信義區")
    }

    func testCloseDrawerContentEndsExactSearchWithoutVisibleResults() throws {
        let drawer = try source(at: "SAV-E/Views/Drawer/AIDrawerView.swift")
        let closer = try XCTUnwrap(
            drawer.components(separatedBy: "private func closeDrawerContent()").last?
                .components(separatedBy: "private func closeMapSearchResults()").first
        )
        XCTAssertTrue(closer.contains("onClearMapSearchResults(true)"))
        XCTAssertFalse(
            closer.contains("hasVisibleMapSearchResults"),
            "Pending or failed exact search has empty candidates and must still end"
        )
    }

    func testRetireResolvedReviewClueDoesNotUseNameAndCityAlone() throws {
        let map = try source(at: "SAV-E/ViewModels/MapViewModel.swift")
        XCTAssertTrue(map.contains("sharesReviewSourceIdentity"))
        XCTAssertFalse(map.contains("leftoverCity == resolvedCity"))
        XCTAssertTrue(map.contains("not name and city alone"))
        let distance = try XCTUnwrap(
            map.components(separatedBy: "private func reviewClueDistanceMeters(").last?
                .components(separatedBy: "private func clearExactSearchResolution").first
        )
        XCTAssertTrue(distance.contains("hasReliableCoordinates"))
    }

    @MainActor
    func testRetireResolvedReviewClueKeepsSameNameCityLeftoverWithoutCoordinates() async throws {
        let search = RecordingMapCandidateSearchService()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("retire-leftover-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let resolved = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Starbucks",
            address: "Los Angeles",
            city: "Los Angeles",
            latitude: nil,
            longitude: nil,
            evidence: ["Synthetic public fixture"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let leftover = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Starbucks",
            address: "Los Angeles",
            city: "Los Angeles",
            latitude: nil,
            longitude: nil,
            evidence: ["Another branch"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        map.reviewCandidates = [resolved, leftover]
        map.updateVisibleMapRegion(region(around: taipei))
        map.beginExactSearchResolution(for: resolved)
        search.nextMatchingResults = [
            SaveMapCandidate(
                id: "resolved-starbucks",
                title: "Starbucks Sunset",
                subtitle: "Los Angeles, CA",
                latitude: 34.0979,
                longitude: -118.3287,
                category: .cafe
            )
        ]
        await map.searchMapPlaces("Starbucks Sunset", preservesExactSearchClue: true)
        let candidate = try XCTUnwrap(map.mapCandidates.first)
        _ = try await map.saveMapCandidateAsPlace(candidate)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == resolved.id })
        XCTAssertTrue(
            map.reviewCandidates.contains { $0.id == leftover.id },
            "A second coordinate-less Starbucks in the same city must stay"
        )
    }

    @MainActor
    func testRetireResolvedReviewClueIgnoresPlaceholderCoordinates() async throws {
        let search = RecordingMapCandidateSearchService()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("retire-placeholder-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let resolved = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Starbucks",
            address: "Los Angeles",
            city: "Los Angeles",
            latitude: 0,
            longitude: 0,
            evidence: ["Placeholder coordinates"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let leftover = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Starbucks",
            address: "Chicago",
            city: "Chicago",
            latitude: 0,
            longitude: 0,
            evidence: ["Unrelated branch"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        XCTAssertFalse(resolved.hasReliableCoordinates)
        XCTAssertFalse(leftover.hasReliableCoordinates)
        map.reviewCandidates = [resolved, leftover]
        map.updateVisibleMapRegion(region(around: taipei))
        map.beginExactSearchResolution(for: resolved)
        search.nextMatchingResults = [
            SaveMapCandidate(
                id: "placeholder-starbucks",
                title: "Starbucks Sunset",
                subtitle: "Los Angeles, CA",
                latitude: 34.0979,
                longitude: -118.3287,
                category: .cafe
            )
        ]
        await map.searchMapPlaces("Starbucks Sunset", preservesExactSearchClue: true)
        let candidate = try XCTUnwrap(map.mapCandidates.first)
        _ = try await map.saveMapCandidateAsPlace(candidate)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == resolved.id })
        XCTAssertTrue(
            map.reviewCandidates.contains { $0.id == leftover.id },
            "(0, 0) is not a 0 m match; an unrelated same-name clue must stay"
        )
    }

    @MainActor
    func testRetireResolvedReviewClueStillCollapsesSharedCaptureLeftover() async throws {
        let search = RecordingMapCandidateSearchService()
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("retire-shared-capture-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            mapCandidateSearchService: search,
            usesRemotePersistence: false
        )
        let capture = UUID()
        let resolved = PlaceReviewCandidate(
            id: UUID(),
            captureId: capture,
            name: "Starbucks",
            address: "Los Angeles",
            city: "Los Angeles",
            latitude: nil,
            longitude: nil,
            evidence: ["Seed"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        let leftover = PlaceReviewCandidate(
            id: UUID(),
            captureId: capture,
            name: "Starbucks",
            address: "Los Angeles",
            city: "Los Angeles",
            latitude: nil,
            longitude: nil,
            evidence: ["Recapture"],
            confidence: 0.6,
            missingInfo: ["Exact coordinates"],
            status: "pending",
            createdAt: Date()
        )
        map.reviewCandidates = [resolved, leftover]
        map.updateVisibleMapRegion(region(around: taipei))
        map.beginExactSearchResolution(for: resolved)
        search.nextMatchingResults = [
            SaveMapCandidate(
                id: "shared-capture-starbucks",
                title: "Starbucks Sunset",
                subtitle: "Los Angeles, CA",
                latitude: 34.0979,
                longitude: -118.3287,
                category: .cafe
            )
        ]
        await map.searchMapPlaces("Starbucks Sunset", preservesExactSearchClue: true)
        let candidate = try XCTUnwrap(map.mapCandidates.first)
        _ = try await map.saveMapCandidateAsPlace(candidate)
        XCTAssertFalse(map.reviewCandidates.contains { $0.id == resolved.id })
        XCTAssertFalse(
            map.reviewCandidates.contains { $0.id == leftover.id },
            "A recapture that shares captureId is the same source identity"
        )
    }

    func testSavedPlaceSearchMatchesTaipeiVariants() {
        let map = MapViewModel(usesRemotePersistence: false)
        map.places = [
            savedPlace(name: "信義咖啡", address: "臺北市信義區", coordinate: taipei)
        ]
        let matchesSimplifiedQuery = SaveSearchTextMatch.matchesSavedPlace(map.places[0].address, query: "台北")
        let matchesTraditionalQuery = SaveSearchTextMatch.matchesSavedPlace(map.places[0].address, query: "臺北")
        XCTAssertTrue(matchesSimplifiedQuery)
        XCTAssertTrue(matchesTraditionalQuery)
        XCTAssertEqual(map.places[0].address, "臺北市信義區")
    }

    func testStrictClipConfirmationRejectsRealUnconfiguredNoOpServiceForNewAndDuplicatePlaces() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        defer { auth.authState = previous }
        auth.authState = .authenticated(userId: "clip-noop-owner")
        for duplicate in [false, true] {
            let service = SupabaseService(apiBaseURL: nil)
            let place = savedPlace(name: "Pending Cafe", address: "Taipei", coordinate: taipei)
            // Demonstrate the real contract: these calls do not throw without configuration.
            try await service.savePlace(place, userId: "clip-noop-owner")
            try await service.updatePlace(place, previous: place)
            let remote = try await service.fetchPlaces(for: "clip-noop-owner")
            XCTAssertTrue(remote.isEmpty)
            let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-noop-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: vaultURL) }
            let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
            if duplicate { _ = try vault.saveConfirmedPlace(place, ownerSubject: "clip-noop-owner") }
            let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
            if duplicate { map.places = [place] }
            let beforePlaces = map.places.map(\.id)
            let beforeVault = try vault.confirmedPlaces().map(\.id)
            let suite = "clip-noop-journal.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let journal = PendingSharePayload(kind: .place, shareCode: nil, placeId: place.id.uuidString,
                                              listId: nil, sender: nil, url: "https://example.com/p/pending")
            XCTAssertTrue(PendingShareStore.write(journal, to: defaults))
            var acknowledged = false
            do {
                _ = try await map.saveSharedPlaceReceipt(.embedded(SharedPlaceData.from(place: place)), requiringAuthenticatedSession: true)
                acknowledged = PendingShareStore.clear(ifUnchanged: journal, from: defaults)
                XCTFail("A nonthrowing offline service must never acknowledge Clip confirmation")
            } catch SupabaseError.notConfigured {}
            XCTAssertFalse(acknowledged)
            XCTAssertEqual(PendingShareStore.load(from: defaults), journal)
            XCTAssertEqual(map.places.map(\.id), beforePlaces)
            XCTAssertEqual(try vault.confirmedPlaces().map(\.id), beforeVault)
            XCTAssertNil(map.selectedPlace, "No saved-place reveal on refusal")
        }
    }

    func testClipShortCodeReceiptAlwaysUsesVerifiedSaveAndNeverFallsBack() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        defer { auth.authState = previous }
        auth.authState = .authenticated(userId: "clip-receipt-owner")
        for failureStatus: Int? in [nil, 410, 403] {
            let service = RecordingSupabaseService()
            var receiptCalls = 0
            service.friendSaveHandler = { place, code, owner in
                receiptCalls += 1
                XCTAssertEqual(code, "abc123")
                XCTAssertEqual(owner, "clip-receipt-owner")
                XCTAssertNil(place.note)
                XCTAssertNil(place.rating)
                if let failureStatus {
                    throw SupabaseError.apiError(failureStatus, failureStatus == 410 ? "expired" : "self_share")
                }
                return FriendSharedPlaceSaveResult(place: place, outcome: .saved)
            }
            let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-receipt-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: vaultURL) }
            let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
            let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
            var senderPlace = savedPlace(name: "Receipt Cafe", address: "Taipei", coordinate: taipei)
            senderPlace.note = "Private sender note"
            senderPlace.rating = 5
            let receipt = SharedPlaceReceipt(code: "abc123", payload: SharedPlaceData.from(place: senderPlace),
                                            sourcePlaceID: senderPlace.id.uuidString, expiresAt: nil, sender: nil)
            do {
                _ = try await map.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: true)
                XCTAssertNil(failureStatus)
            } catch SupabaseError.apiError(let status, _) {
                XCTAssertEqual(status, failureStatus)
            }
            XCTAssertEqual(receiptCalls, 1)
            XCTAssertEqual(service.savePlaceStarted, 0, "Never use ordinary /places semantics for a receipt")
            XCTAssertEqual(map.places.count, failureStatus == nil ? 1 : 0)
            XCTAssertEqual(try vault.confirmedPlaces().count, failureStatus == nil ? 1 : 0)
        }
    }

    func testFullAppClipConfirmationRequiresAuthenticationAndBackend() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        let place = savedPlace(name: "Pending Cafe", address: "Taipei", coordinate: taipei)
        let receipt = SharedPlaceReceipt.embedded(SharedPlaceData.from(place: place))
        let list = SaveCollaborativeList(title: "Pending", items: [SaveListItem.from(place: place)])
        for signedIn in [false, true] {
            auth.authState = signedIn ? .authenticated(userId: "clip-owner") : .unauthenticated
            let service = RecordingSupabaseService()
            service.savePlaceError = SupabaseError.notConfigured
            let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-confirm-auth-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: vaultURL) }
            let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
            let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
            do {
                _ = try await map.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: true)
                XCTFail("No confirmation success without a real authenticated backend save")
            } catch SupabaseError.notAuthenticated { XCTAssertFalse(signedIn) }
              catch SupabaseError.notConfigured { XCTAssertTrue(signedIn) }
            do {
                _ = try await map.saveClipListHandoff(list, requiringAuthenticatedSession: true)
                XCTFail("List confirmation cannot fall back to a local stamp")
            } catch SupabaseError.notAuthenticated { XCTAssertFalse(signedIn) }
              catch SupabaseError.notConfigured { XCTAssertTrue(signedIn) }
            XCTAssertTrue(map.places.isEmpty)
            XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        }
    }

    func testSavedPullReadsOnceAndPreservesNewerChangesAndFailedReads() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        auth.authState = .authenticated(userId: "saved-refresh-owner")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("saved-refresh-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = RecordingSupabaseService()
        let map = MapViewModel(supabaseService: service, saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: url))
        let remote = savedPlace(name: "Cafe", address: "Taipei", coordinate: taipei)
        let newer = savedPlace(name: "Ramen", address: "Osaka", coordinate: osaka)
        let gate = ClipHandoffSuspension()
        service.fetchPlacesHandler = { _ in await gate.suspend(); return [remote] }
        let pending = Task { await map.refreshSavedPlaces() }
        await gate.waitUntilStarted()
        await map.refreshSavedPlaces()
        XCTAssertEqual(service.fetchPlacesCalls, 1)
        map.places = [newer]
        gate.resume()
        await pending.value
        XCTAssertEqual(map.places.map(\.id), [newer.id])

        service.fetchPlacesHandler = { _ in [remote] }
        await map.refreshSavedPlaces()
        XCTAssertEqual(map.places.map(\.id), [remote.id])
        XCTAssertTrue(map.isSavedCollectionReady)
        service.fetchPlacesError = URLError(.notConnectedToInternet)
        await map.refreshSavedPlaces()
        XCTAssertEqual(map.places.map(\.id), [remote.id])

        service.fetchPlacesError = nil
        service.onFetchPlaces = { auth.authState = .authenticated(userId: "other-owner") }
        service.fetchPlacesHandler = { _ in [newer] }
        await map.refreshSavedPlaces()
        XCTAssertFalse(map.places.contains { $0.id == newer.id })
        XCTAssertTrue(service.savedPlaces.isEmpty)
    }

    func testConfirmedPlaceReadbackCannotApplyAfterAccountSwitch() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        auth.authState = .authenticated(userId: "clip-owner-a")
        let gate = ClipHandoffSuspension()
        let service = RecordingSupabaseService()
        let place = savedPlace(name: "Pending Cafe", address: "Taipei", coordinate: taipei)
        service.fetchPlacesHandler = { _ in await gate.suspend(); return [place] }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-confirm-read-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
        let receipt = SharedPlaceReceipt.embedded(SharedPlaceData.from(place: place))
        let task = Task { try await map.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: true) }
        await gate.waitUntilStarted()
        auth.authState = .authenticated(userId: "clip-owner-b")
        gate.resume()
        do { _ = try await task.value; XCTFail("Prior account confirmation must cancel") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertTrue(map.places.isEmpty)
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        XCTAssertNil(service.clipOwner, "No mutation may follow a stale initial read")
    }

    func testConfirmedPlaceUsesTapSnapshotWhenNewJournalArrivesDuringInitialRead() async throws {
        let auth = PrivyAuthService.shared
        let originalAuth = auth.authState
        let defaults = try XCTUnwrap(UserDefaults(suiteName: PendingShareStore.suiteName))
        let originalJournal = defaults.object(forKey: PendingShareStore.key)
        defer {
            auth.authState = originalAuth
            if let originalJournal { defaults.set(originalJournal, forKey: PendingShareStore.key) }
            else { defaults.removeObject(forKey: PendingShareStore.key) }
        }
        auth.authState = .authenticated(userId: "clip-snapshot-owner")
        let place = savedPlace(name: "Pending Cafe", address: "Taipei", coordinate: taipei)
        let receipt = SharedPlaceReceipt.embedded(SharedPlaceData.from(place: place))
        let selected = PendingConfirmedPlace(placeId: "tap-a", name: place.name, address: place.address,
                                             latitude: place.latitude, longitude: place.longitude, category: "cafe",
                                             sourceURL: nil, coordinateSystem: "WGS84", locationProvider: "google_places",
                                             providerMapUrl: "https://maps.google.com/?q=tap-a", googlePlaceId: "ChIJTapA")
        let confirmed = PendingSharePayload(kind: .place, shareCode: nil, placeId: "tap-a", listId: nil,
                                            sender: nil, url: "https://example.com/p/tap-a", confirmedPlaces: [selected])
        var replacement = confirmed
        replacement.placeId = "new-b"
        replacement.url = "https://example.com/p/new-b"
        replacement.confirmedPlaces?[0].googlePlaceId = "ChIJNewB"
        replacement.confirmedPlaces?[0].coordinateSystem = "GCJ-02"
        replacement.confirmedPlaces?[0].providerMapUrl = "https://example.com/new-b-map"
        let gate = ClipHandoffSuspension()
        let service = RecordingSupabaseService()
        service.fetchPlacesHandler = { _ in await gate.suspend(); return [] }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-confirm-snapshot-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let map = MapViewModel(supabaseService: service,
                               saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
                               usesRemotePersistence: true)
        let task = Task { try await map.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: true,
                                                              confirmedJournal: confirmed) }
        await gate.waitUntilStarted()
        XCTAssertTrue(PendingShareStore.write(replacement))
        gate.resume()
        _ = try await task.value
        let saved = try XCTUnwrap(service.savedPlaces.first)
        XCTAssertEqual(saved.googlePlaceId, "ChIJTapA")
        XCTAssertEqual(saved.coordinateSystem, .wgs84)
        XCTAssertEqual(saved.providerMapUrl, selected.providerMapUrl)
        XCTAssertEqual(PendingShareStore.load(), replacement)
        XCTAssertFalse(PendingShareStore.clear(ifUnchanged: confirmed))
        XCTAssertEqual(PendingShareStore.load(), replacement, "B still needs its own confirmation")
    }

    func testConfirmedPlaceWriteCannotStampAfterSignOut() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        defer { auth.authState = previous }
        auth.authState = .authenticated(userId: "clip-write-owner")
        let service = RecordingSupabaseService()
        service.holdNextSavePlace = true
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-confirm-write-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
        let place = savedPlace(name: "Pending Cafe", address: "Taipei", coordinate: taipei)
        let receipt = SharedPlaceReceipt.embedded(SharedPlaceData.from(place: place))
        let task = Task { try await map.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: true) }
        let deadline = Date().addingTimeInterval(2)
        while service.savePlaceStarted == 0 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard service.savePlaceStarted > 0 else {
            task.cancel()
            XCTFail("Confirmation never reached the controlled save boundary")
            return
        }
        auth.authState = .unauthenticated
        service.resumeHeldSavePlace()
        do { _ = try await task.value; XCTFail("Old account completion must not stamp") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertTrue(map.places.isEmpty)
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
    }

    func testClipHandoffResponseCannotMutateAnotherAccountOrSignedOutVault() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        for (signOut, notConfigured) in [(false, false), (true, false), (false, true), (true, true)] {
            auth.authState = .authenticated(userId: "clip-owner-a")
            let gate = ClipHandoffSuspension()
            let service = RecordingSupabaseService()
            let item = SaveListItem.from(place: savedPlace(name: "A Cafe", address: "Taipei", coordinate: taipei))
            service.clipSaveHandler = { _ in
                await gate.suspend()
                if notConfigured { throw SupabaseError.notConfigured }
                return (201, try self.clipSavedResponse(item))
            }
            let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-response-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: vaultURL) }
            let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
            let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
            let task = Task { try await map.saveClipListHandoff(SaveCollaborativeList(title: "A", items: [item])) }
            await gate.waitUntilStarted()
            XCTAssertEqual(service.clipOwner, "clip-owner-a")
            auth.authState = signOut ? .unauthenticated : .authenticated(userId: "clip-owner-b")
            gate.resume()
            do { _ = try await task.value; XCTFail("Old account response must cancel") }
            catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
            XCTAssertTrue(map.places.isEmpty)
            XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
            XCTAssertEqual(service.fetchPlacesCalls, 0)
        }
    }

    func testClipHandoffRefreshCannotApplyAnotherAccountsRows() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        auth.authState = .authenticated(userId: "clip-owner-a")
        let gate = ClipHandoffSuspension()
        let service = RecordingSupabaseService()
        let place = savedPlace(name: "Existing A", address: "Taipei", coordinate: taipei)
        let item = SaveListItem.from(place: place)
        service.clipSaveHandler = { _ in
            (201, Data(#"{"newly_saved":0,"already_saved":1,"over_cap":0,"remaining":49,"limit":50,"saved":[]}"#.utf8))
        }
        service.fetchPlacesHandler = { _ in await gate.suspend(); return [place] }
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-refresh-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let map = MapViewModel(supabaseService: service, saveLocalVaultService: vault, usesRemotePersistence: true)
        let task = Task { try await map.saveClipListHandoff(SaveCollaborativeList(title: "A", items: [item])) }
        await gate.waitUntilStarted()
        auth.authState = .authenticated(userId: "clip-owner-b")
        gate.resume()
        do { _ = try await task.value; XCTFail("Old refresh must cancel") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertTrue(map.places.isEmpty)
        XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
    }

    func testClipHandoffRequiresSeparateConfirmationForBWhileAIsSuspended() async throws {
        let auth = PrivyAuthService.shared
        let original = auth.authState
        defer { auth.authState = original }
        auth.authState = .authenticated(userId: "clip-owner")
        for firstFails in [false, true] {
            let gate = ClipHandoffSuspension()
            let service = RecordingSupabaseService()
            let a = SaveCollaborativeList(title: "A", items: [SaveListItem.from(place: savedPlace(name: "A Cafe", address: "Taipei", coordinate: taipei))])
            let b = SaveCollaborativeList(title: "B", items: [SaveListItem.from(place: savedPlace(name: "B Cafe", address: "Osaka", coordinate: osaka))])
            var requests: [String] = []
            service.clipSaveHandler = { items in
                let name = items.first?["name"] as? String ?? ""
                requests.append(name)
                if name == "A Cafe" {
                    await gate.suspend()
                    if firstFails { throw SupabaseError.notAuthenticated }
                }
                return (201, try self.clipSavedResponse(name == "A Cafe" ? a.items[0] : b.items[0]))
            }
            let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-drain-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: vaultURL) }
            let map = MapViewModel(supabaseService: service, saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL), usesRemotePersistence: true)
            let coordinator = ClipListHandoffAttempt()
            var pending: SaveCollaborativeList? = a
            var completed: [UUID] = []
            let runner = Task { @MainActor in
                await coordinator.runConfirmed(pending: { pending }, save: { try await map.saveClipListHandoff($0) },
                    succeeded: { list, _ in completed.append(list.id); pending = nil },
                    failed: { XCTFail("Superseded A cannot fail B: \($0)") })
            }
            await gate.waitUntilStarted()
            pending = b
            await coordinator.runConfirmed(pending: { pending }, save: { try await map.saveClipListHandoff($0) },
                succeeded: { _, _ in XCTFail("Second caller must coalesce") }, failed: { _ in XCTFail("Second caller must coalesce") })
            XCTAssertEqual(requests, ["A Cafe"])
            gate.resume()
            await runner.value
            XCTAssertEqual(requests, ["A Cafe"], "A confirmation cannot silently save replacement B")
            XCTAssertTrue(completed.isEmpty)
            XCTAssertEqual(pending, b)
            XCTAssertFalse(map.places.contains { $0.name == "B Cafe" })
            await coordinator.runConfirmed(pending: { pending }, save: { try await map.saveClipListHandoff($0) },
                succeeded: { list, _ in completed.append(list.id); pending = nil }, failed: { XCTFail("B confirmation failed: \($0)") })
            XCTAssertEqual(requests, ["A Cafe", "B Cafe"])
            XCTAssertEqual(completed, [b.id])
            XCTAssertNil(pending)
            XCTAssertFalse(coordinator.isSaving)
            XCTAssertFalse(coordinator.canRetry)
        }
    }

    private func clipSavedResponse(_ item: SaveListItem) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "newly_saved": 1, "already_saved": 0, "over_cap": 0, "remaining": 49, "limit": 50,
            "saved": [["id": UUID().uuidString, "provider_place_id": item.sourceID,
                       "name": item.title, "latitude": item.latitude, "longitude": item.longitude]]
        ])
    }

    private func cameraCenter(_ map: MapViewModel) -> CLLocationCoordinate2D? {
        map.cameraPosition.region?.center
    }

    private func region(around center: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )
    }

    private func savedPlace(name: String, address: String, coordinate: CLLocationCoordinate2D) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: address,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
    }

    private func source(at relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func reviewClue(
        name: String,
        address: String,
        latitude: Double?,
        longitude: Double?,
        status: String
    ) -> PlaceReviewCandidate {
        PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: name,
            address: address,
            city: "Taipei",
            latitude: latitude,
            longitude: longitude,
            evidence: ["Synthetic public fixture"],
            confidence: 0.6,
            missingInfo: latitude == nil ? ["Exact coordinates"] : [],
            status: status,
            createdAt: Date()
        )
    }
}

@MainActor
final class MapPlaceVisibilityMutationTests: XCTestCase {
    func testLateVisibilityFailureAfterReorderOnlyRollsBackItsField() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        service.visibilityHandler = { _, _ in await gate.suspend(); throw VisibilityFailure.failed }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        let other = place("Other")
        map.places = [target, other]
        map.selectedPlace = target
        let request = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await gate.waitUntilStarted()
        var edited = map.places[0]
        edited.name = "Edited while waiting"
        edited.note = "New private note"
        map.places = [other, edited]
        map.selectedPlace = edited
        gate.resume()
        await expectFailure(request)

        XCTAssertEqual(map.places.map(\.id), [other.id, target.id])
        XCTAssertEqual(map.places[0], other)
        XCTAssertEqual(map.places[1].visibility, .privateMemory)
        XCTAssertEqual(map.places[1].name, edited.name)
        XCTAssertEqual(map.places[1].note, edited.note)
        XCTAssertEqual(map.selectedPlace?.name, edited.name)
        XCTAssertEqual(map.selectedPlace?.note, edited.note)
        XCTAssertEqual(map.selectedPlace?.visibility, .privateMemory)
    }

    func testLateVisibilityFailureAfterRemovalDoesNotRestoreOrCrash() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        service.visibilityHandler = { _, _ in await gate.suspend(); throw VisibilityFailure.failed }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        let survivor = place("Survivor")
        map.places = [survivor, target]
        map.selectedPlace = target
        let request = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await gate.waitUntilStarted()
        map.places = [survivor]
        map.selectedPlace = survivor
        gate.resume()
        await expectFailure(request)

        XCTAssertEqual(map.places, [survivor])
        XCTAssertEqual(map.selectedPlace, survivor)
    }

    func testLateVisibilityFailureCannotTouchAnotherOwnerWithSamePlaceID() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        service.visibilityHandler = { _, _ in await gate.suspend(); throw VisibilityFailure.failed }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let original = place("Original owner")
        map.places = [original]
        let request = Task { try await map.updatePlaceVisibility(original, visibility: .friends) }
        await gate.waitUntilStarted()
        PrivyAuthService.shared.applyRestoredAuthenticationForTests(userId: "visibility-other-owner")
        var replacement = original
        replacement.name = "Other owner's record"
        replacement.note = "Other owner's private note"
        replacement.visibility = .publicGuide
        map.places = [replacement]
        map.selectedPlace = replacement
        gate.resume()
        await expectFailure(request)

        XCTAssertEqual(map.places, [replacement])
        XCTAssertEqual(map.selectedPlace, replacement)
    }

    func testOldSessionFailureCannotClearNewSameOwnerMutationTicket() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let oldGate = ClipHandoffSuspension()
        let newGate = ClipHandoffSuspension()
        var calls = 0
        service.visibilityHandler = { _, _ in
            calls += 1
            if calls == 1 { await oldGate.suspend() } else { await newGate.suspend() }
            throw VisibilityFailure.failed
        }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        map.places = [target]
        let old = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await oldGate.waitUntilStarted()
        let auth = PrivyAuthService.shared
        let oldGeneration = auth.sessionGeneration
        auth.authState = .unauthenticated
        auth.applyRestoredAuthenticationForTests(userId: "visibility-fixture-owner")
        XCTAssertNotEqual(auth.sessionGeneration, oldGeneration)
        map.places = [target]
        let new = Task { try await map.updatePlaceVisibility(target, visibility: .publicLink) }
        await newGate.waitUntilStarted()
        oldGate.resume()
        await expectFailure(old)
        XCTAssertEqual(map.places.first?.visibility, .publicLink)
        newGate.resume()
        await expectFailure(new)
        XCTAssertEqual(map.places.first?.visibility, .privateMemory,
                       "The old completion must not remove the new request's rollback authority")
    }

    func testBusyVisibilityRequestsRequireExplicitRetryAfterFirstCompletes() async throws {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        var calls = 0
        service.visibilityHandler = { _, _ in
            calls += 1
            if calls == 1 { await gate.suspend(); throw VisibilityFailure.failed }
        }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        map.places = [target]
        map.selectedPlace = target
        let old = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await gate.waitUntilStarted()
        for visibility in [PlaceVisibility.publicLink, .friends] {
            do {
                try await map.updatePlaceVisibility(target, visibility: visibility)
                XCTFail("A same-session request must not use an uncommitted rollback baseline")
            } catch PlaceVisibilityUpdateError.inProgress {
                // Busy is an explicit rejection, not a reported save or queued write.
            }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(map.places.first?.visibility, .friends)
        gate.resume()
        await expectFailure(old)
        XCTAssertEqual(map.places.first?.visibility, .privateMemory)

        try await map.updatePlaceVisibility(target, visibility: .publicLink)
        try await map.updatePlaceVisibility(target, visibility: .friends)

        XCTAssertEqual(calls, 3)
        XCTAssertEqual(map.places.first?.visibility, .friends)
        XCTAssertEqual(map.selectedPlace?.visibility, .friends)
    }

    func testTwoKnownFailuresSerializeAndRestoreServerBaselineAfterReopenedSheet() async throws {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let firstGate = ClipHandoffSuspension()
        let retryGate = ClipHandoffSuspension()
        defer { firstGate.resume(); retryGate.resume() }
        var calls = 0
        var retryIsExplicit = false
        service.visibilityHandler = { _, _ in
            calls += 1
            if calls == 1 { await firstGate.suspend() }
            else if retryIsExplicit { await retryGate.suspend() }
            throw VisibilityFailure.failed
        }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        var serverPlace = place("Server public-link setting")
        serverPlace.visibility = .publicLink
        map.places = [serverPlace]
        map.selectedPlace = serverPlace
        let first = Task { try await map.updatePlaceVisibility(serverPlace, visibility: .privateMemory) }
        await firstGate.waitUntilStarted()
        let reopenedSheetPlace = try XCTUnwrap(map.places.first)
        XCTAssertEqual(reopenedSheetPlace.visibility, .privateMemory)

        do {
            try await map.updatePlaceVisibility(reopenedSheetPlace, visibility: .friends)
            XCTFail("Reopening the sheet must not bypass the in-flight mutation")
        } catch PlaceVisibilityUpdateError.inProgress {}
        catch { XCTFail("Expected a busy rejection before a second backend write: \(error)") }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(map.places.first?.visibility, .privateMemory)
        firstGate.resume()
        await expectFailure(first)
        XCTAssertEqual(map.places.first?.visibility, .publicLink)

        // Retrying is a new explicit tap, using the now-restored server baseline.
        retryIsExplicit = true
        let retry = Task { try await map.updatePlaceVisibility(reopenedSheetPlace, visibility: .friends) }
        await retryGate.waitUntilStarted()
        XCTAssertEqual(map.places.first?.visibility, .friends)
        retryGate.resume()
        await expectFailure(retry)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(map.places.first?.visibility, .publicLink)
        XCTAssertEqual(map.selectedPlace?.visibility, .publicLink)
    }

    func testDifferentPlacesCanUpdateIndependentlyInTheSameSession() async throws {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        defer { gate.resume() }
        let firstPlace = place("First place")
        let otherPlace = place("Other place")
        var writes: [UUID] = []
        service.visibilityHandler = { _, id in
            writes.append(id)
            if id == firstPlace.id { await gate.suspend(); throw VisibilityFailure.failed }
        }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        map.places = [firstPlace, otherPlace]
        let pending = Task { try await map.updatePlaceVisibility(firstPlace, visibility: .friends) }
        await gate.waitUntilStarted()
        try await map.updatePlaceVisibility(otherPlace, visibility: .publicLink)
        XCTAssertEqual(writes, [firstPlace.id, otherPlace.id])
        gate.resume()
        await expectFailure(pending)
        XCTAssertEqual(map.places.first?.visibility, .privateMemory)
        XCTAssertEqual(map.places.last?.visibility, .publicLink)
    }

    func testPrivacyBusyFeedbackSupportsEnglishAndTraditionalChinese() {
        let error = PlaceVisibilityUpdateError.inProgress
        XCTAssertTrue(error.message(language: .english).contains("try again"))
        XCTAssertTrue(error.message(language: .traditionalChinese).contains("再試一次"))
    }

    func testPrivacyRequestAndItsSocialReadsCarryOwnerSessionScope() async throws {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let owner = PrivyAuthService.shared.currentUserId
        let generation = PrivyAuthService.shared.sessionGeneration
        var writeScope: (String?, Int?)?
        var readScope: (String?, Int?)?
        service.visibilityHandler = { _, _ in
            writeScope = (SAVEPendingImportSessionScope.current?.owner, SAVEPendingImportSessionScope.current?.generation)
        }
        service.socialSignalsHandler = { _ in
            readScope = (SAVEPendingImportSessionScope.current?.owner, SAVEPendingImportSessionScope.current?.generation)
            return []
        }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        map.places = [target]

        try await map.updatePlaceVisibility(target, visibility: .friends)

        XCTAssertEqual(writeScope?.0, owner)
        XCTAssertEqual(writeScope?.1, generation)
        XCTAssertEqual(readScope?.0, owner)
        XCTAssertEqual(readScope?.1, generation)
        XCTAssertEqual(map.places.first?.visibility, .friends)
    }

    func testLateSocialRankingAfterSessionChangeCannotPublishOldOwnerSignals() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        let oldSignal = place("Old shared recommendation")
        let newSignal = place("New owner's shared recommendation")
        service.socialSignalsHandler = { _ in [oldSignal] }
        service.memoryPreferencesHandler = { await gate.suspend(); return [] }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        map.places = [target]
        let request = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await gate.waitUntilStarted()
        PrivyAuthService.shared.applyRestoredAuthenticationForTests(userId: "visibility-other-owner")
        map.places = []
        map.socialPlaces = [newSignal]
        gate.resume()
        do { try await request.value; XCTFail("Changed session must not complete the old UI operation") }
        catch {}

        XCTAssertEqual(map.socialPlaces, [newSignal])
        XCTAssertTrue(map.places.isEmpty)
    }

    func testCancellationDuringSocialRefreshDoesNotUndoAcknowledgedPrivacyWrite() async {
        let previous = authenticate()
        defer { PrivyAuthService.shared.authState = previous }
        let service = RecordingSupabaseService()
        let gate = ClipHandoffSuspension()
        service.memoryPreferencesHandler = { await gate.suspend(); return [] }
        let map = MapViewModel(supabaseService: service, usesRemotePersistence: false)
        let target = place("Target")
        map.places = [target]
        let request = Task { try await map.updatePlaceVisibility(target, visibility: .friends) }
        await gate.waitUntilStarted()
        request.cancel()
        gate.resume()
        do { try await request.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(map.places.first?.visibility, .friends)
    }

    private func authenticate() -> AuthState {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        auth.applyRestoredAuthenticationForTests(userId: "visibility-fixture-owner")
        return previous
    }

    private func place(_ name: String) -> Place {
        Place(id: UUID(), name: name, address: "Redacted fixture address", latitude: 25.03, longitude: 121.54,
              category: .cafe, status: .wantToGo, sourcePlatform: .other,
              createdAt: Date(timeIntervalSince1970: 1_700_000_000), visibility: .privateMemory)
    }

    private func expectFailure(_ task: Task<Void, Error>, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await task.value; XCTFail("Expected fixture failure", file: file, line: line) }
        catch { XCTAssertTrue(error is VisibilityFailure, "Original error must be preserved: \(error)", file: file, line: line) }
    }

    private enum VisibilityFailure: Error { case failed }
}

#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
@MainActor
final class LiveMapConfirmationTests: XCTestCase {
    func testOrdinarySaveHeldTokenRejectsOwnerAndGenerationChangesBeforePlacesPOST() async throws {
        for changesOwner in [true, false] {
            let auth = PrivyAuthService.shared
            let previous = auth.authState
            let owner = "did:privy:live-confirmation-fixture"
            auth.applyRestoredAuthenticationForTests(userId: owner)
            let generation = auth.sessionGeneration
            defer { auth.authState = previous }
            let fixture = makeTransportFixture()
            defer { fixture.cleanup() }
            let pending = Task {
                try await LiveMapConfirmation.save(self.candidate, using: fixture.map,
                    ownerSubject: owner, sessionGeneration: generation)
            }
            guard await waitForToken(fixture.gate) else {
                pending.cancel(); fixture.gate.resume()
                XCTFail("Ordinary save did not carry its session into the actual token provider")
                return
            }
            XCTAssertTrue(mutations.isEmpty)
            if changesOwner {
                auth.applyRestoredAuthenticationForTests(userId: "did:privy:live-other-fixture")
            } else {
                auth.authState = .unknown
                auth.applyRestoredAuthenticationForTests(userId: owner)
                XCTAssertNotEqual(auth.sessionGeneration, generation)
            }
            fixture.gate.resume()
            do { _ = try await pending.value; XCTFail("Changed session must not confirm a place") }
            catch ReviewCandidateError.sessionChangedAfterCommit {}

            XCTAssertTrue(mutations.isEmpty, "No /places POST may leave after a held token resumes in another session")
            XCTAssertTrue(fixture.map.places.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.vaultURL.path),
                           "A stale ordinary save must not fall back to a local stamp")
            XCTAssertFalse(fixture.gate.scopes.isEmpty)
            XCTAssertTrue(fixture.gate.scopes.allSatisfy { $0.owner == owner && $0.generation == generation })
        }
    }

    func testOrdinarySaveSuccessUsesScopedRealURLSessionPOSTAndCanonicalStamp() async throws {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        let owner = "did:privy:live-confirmation-fixture"
        auth.applyRestoredAuthenticationForTests(userId: owner)
        let generation = auth.sessionGeneration
        defer { auth.authState = previous }
        let fixture = makeTransportFixture()
        defer { fixture.cleanup() }
        let pending = Task {
            try await LiveMapConfirmation.save(self.candidate, using: fixture.map,
                ownerSubject: owner, sessionGeneration: generation)
        }
        guard await waitForToken(fixture.gate) else {
            pending.cancel(); fixture.gate.resume()
            XCTFail("Expected a scoped save token request")
            return
        }
        XCTAssertTrue(mutations.isEmpty)
        fixture.gate.resume()
        let saved = try await pending.value

        XCTAssertEqual(mutations.count, 1)
        let request = try XCTUnwrap(mutations.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/places")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer owner-token")
        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["name"] as? String, candidate.title)
        XCTAssertEqual(saved.name, candidate.title)
        XCTAssertEqual(fixture.map.places.map(\.id), [saved.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.vaultURL.path))
        XCTAssertFalse(fixture.gate.scopes.isEmpty)
        XCTAssertTrue(fixture.gate.scopes.allSatisfy { $0.owner == owner && $0.generation == generation })
    }

    func testInvalidSessionAndCancellationRejectBeforeCanonicalSaveStarts() async {
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        defer { auth.authState = previous }
        var saves = 0
        let map = MapViewModel(supabaseService: RecordingSupabaseService(),
            mapCandidatePlaceSaver: { _, _ in saves += 1 }, usesRemotePersistence: false)
        auth.authState = .unauthenticated
        do {
            _ = try await LiveMapConfirmation.save(candidate, using: map, ownerSubject: "fixture-owner",
                                                   sessionGeneration: auth.sessionGeneration)
            XCTFail("Sign-in is required")
        } catch ReviewCandidateError.signInRequired {} catch { XCTFail("Unexpected error: \(error)") }
        auth.applyRestoredAuthenticationForTests(userId: "fixture-owner")
        do {
            _ = try await LiveMapConfirmation.save(candidate, using: map, ownerSubject: "other-owner",
                                                   sessionGeneration: auth.sessionGeneration)
            XCTFail("Wrong owner must be rejected")
        } catch ReviewCandidateError.sessionChangedAfterCommit {} catch { XCTFail("Unexpected error: \(error)") }
        do {
            _ = try await LiveMapConfirmation.save(candidate, using: map, ownerSubject: "fixture-owner",
                                                   sessionGeneration: auth.sessionGeneration - 1)
            XCTFail("Old generation must be rejected")
        } catch ReviewCandidateError.sessionChangedAfterCommit {} catch { XCTFail("Unexpected error: \(error)") }
        let generation = auth.sessionGeneration
        let cancelled = Task {
            try await LiveMapConfirmation.save(self.candidate, using: map, ownerSubject: "fixture-owner",
                                               sessionGeneration: generation)
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled confirmation must not start") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(map.places.isEmpty)
    }

    private var candidate: SaveMapCandidate {
        SaveMapCandidate(id: "ordinary-live-candidate", title: "Redacted fixture cafe", subtitle: "Fixture address",
                         latitude: 25.03, longitude: 121.54, category: .cafe)
    }

    private var mutations: [URLRequest] {
        ExactSearchRequestURLProtocol.requests.filter { $0.httpMethod != "GET" }
    }

    private func waitForToken(_ gate: ExactSearchTokenGate) async -> Bool {
        for _ in 0..<500 where !gate.isSuspended {
            do { try await Task.sleep(nanoseconds: 10_000_000) } catch { return false }
        }
        return gate.isSuspended
    }

    @MainActor
    private struct TransportFixture {
        let map: MapViewModel
        let gate: ExactSearchTokenGate
        let session: URLSession
        let vaultURL: URL
        let eventsURL: URL

        func cleanup() {
            gate.resume()
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: vaultURL)
            try? FileManager.default.removeItem(at: eventsURL)
            ExactSearchRequestURLProtocol.reset()
        }
    }

    private func makeTransportFixture() -> TransportFixture {
        ExactSearchRequestURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExactSearchRequestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let gate = ExactSearchTokenGate(suspendedCall: 1)
        let service = SupabaseService(apiBaseURL: "https://live-map-confirmation.test", session: session,
                                      accessTokenProvider: { await gate.token() })
        let vaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("live-confirmation-\(UUID()).json")
        let eventsURL = FileManager.default.temporaryDirectory.appendingPathComponent("live-confirmation-events-\(UUID()).json")
        let map = MapViewModel(supabaseService: service,
            mapCandidatePlaceSaver: { place, owner in try await service.savePlace(place, userId: owner) },
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            correctionEventStore: SavePlaceCorrectionEventStore(overrideURL: eventsURL), usesRemotePersistence: true)
        return TransportFixture(map: map, gate: gate, session: session, vaultURL: vaultURL, eventsURL: eventsURL)
    }
}
#endif

private final class RecordingSupabaseService: SupabaseServiceProtocol {
    var isConfigured: Bool { true }
    private(set) var updatedPlaces: [Place] = []
    private(set) var recoveryDecisions: [PlaceRecoveryDecisionDraft] = []
    private(set) var recoveryDecisionRuns: [UUID] = []
    private(set) var candidateStatusUpdates: [(id: UUID, status: String, placeID: UUID?)] = []
    var holdNextCandidateStatusUpdate = false
    private(set) var candidateStatusStarted = 0
    var candidateStatusError: Error?
    private var resumeCandidateStatus: (() -> Void)?

    func resumeHeldCandidateStatusUpdate() {
        resumeCandidateStatus?()
        resumeCandidateStatus = nil
    }

    var enforcesTerminalDecisionIdentity = false
    var failingDecisionRuns: Set<UUID> = []
    private var committedDecisionBodies: [UUID: Data] = [:]
    private(set) var updatePlaceStarted = 0
    var updatePlaceError: Error?
    var visibilityHandler: (@MainActor (PlaceVisibility, UUID) async throws -> Void)?
    var socialSignalsHandler: (@MainActor (SaveSocialLens) async throws -> [Place])?
    var memoryPreferencesHandler: (@MainActor () async throws -> [SaveMemoryPreference])?
    var failingUpdatePlaceCalls: Set<Int> = []
    var heldUpdatePlaceCalls: Set<Int> = []
    var recordDecisionError: Error?
    var onRecordDecision: (() -> Void)?
    var onSavePlace: (() -> Void)?
    private var holdUpdatePlace = false
    private var resumeUpdatePlace: (() -> Void)?

    func holdNextUpdatePlace() {
        holdUpdatePlace = true
    }

    func resumeHeldUpdatePlace() {
        resumeUpdatePlace?()
        resumeUpdatePlace = nil
    }

    var clipSaveHandler: (@MainActor ([[String: Any]]) async throws -> (Int, Data))?
    var fetchPlacesHandler: (@MainActor (String) async throws -> [Place])?
    private(set) var clipOwner: String?
    var holdNextFetchPlaces = false
    var returnsPersistedPlaces = false
    private var resumeFetchPlaces: (() -> Void)?
    func resumeHeldFetchPlaces() {
        resumeFetchPlaces?()
        resumeFetchPlaces = nil
    }
    var holdNextSavePlace = false
    var savePlaceError: Error?
    private(set) var savePlaceStarted = 0
    private var resumeSavePlace: (() -> Void)?
    func resumeHeldSavePlace() {
        resumeSavePlace?()
        resumeSavePlace = nil
    }
    private(set) var fetchPlacesCalls = 0
    private(set) var savedPlaces: [Place] = []
    var remoteReviewCandidates: [PlaceReviewCandidate] = []

    func startAnalysis(id: UUID) async throws -> UUID? { nil }
    func finishAnalysis(_ context: SAVEAnalysisContext, outcome: String?) async {}
    var onFetchPlaces: (() -> Void)?
    var fetchPlacesError: Error?
    func fetchPlaces(for userId: String) async throws -> [Place] {
        if let fetchPlacesError { throw fetchPlacesError }
        if holdNextFetchPlaces {
            holdNextFetchPlaces = false
            await withCheckedContinuation { continuation in
                resumeFetchPlaces = { continuation.resume() }
                fetchPlacesCalls += 1
            }
        } else {
            fetchPlacesCalls += 1
        }
        onFetchPlaces?()
        if let fetchPlacesHandler { return try await fetchPlacesHandler(userId) }
        return returnsPersistedPlaces ? savedPlaces + updatedPlaces : []
    }
    func savePlace(_ place: Place, userId: String) async throws {
        if holdNextSavePlace {
            holdNextSavePlace = false
            await withCheckedContinuation { continuation in
                resumeSavePlace = { continuation.resume() }
                savePlaceStarted += 1
            }
        } else {
            savePlaceStarted += 1
        }
        if let savePlaceError { throw savePlaceError }
        savedPlaces.append(place)
        onSavePlace?()
    }
    func saveClipListPlaces(_ items: [[String: Any]]) async throws -> (Int, Data) {
        clipOwner = SAVEPendingImportSessionScope.current?.owner
        if let clipSaveHandler { return try await clipSaveHandler(items) }
        throw SupabaseError.notConfigured
    }
    var friendSaveHandler: (@MainActor (Place, String, String) async throws -> FriendSharedPlaceSaveResult)?
    func saveFriendSharedPlace(_ place: Place, code: String, userId: String) async throws -> FriendSharedPlaceSaveResult {
        if let friendSaveHandler { return try await friendSaveHandler(place, code, userId) }
        throw SupabaseError.notConfigured
    }
    func updatePlace(_ place: Place, previous: Place?) async throws {
        if holdUpdatePlace || heldUpdatePlaceCalls.contains(updatePlaceStarted + 1) {
            holdUpdatePlace = false
            await withCheckedContinuation { continuation in
                resumeUpdatePlace = { continuation.resume() }
                updatePlaceStarted += 1
            }
        } else {
            updatePlaceStarted += 1
        }
        if failingUpdatePlaceCalls.contains(updatePlaceStarted) {
            throw NSError(domain: "test", code: 3)
        }
        if let updatePlaceError { throw updatePlaceError }
        updatedPlaces.append(place)
    }
    func deletePlace(_ placeId: UUID) async throws {}
    func createMemoryCapture(from candidate: PendingReviewCandidate, userId: String) async throws -> UUID {
        throw SupabaseError.notConfigured
    }
    func createPlaceCandidate(_ candidate: PendingReviewCandidate, captureId: UUID, userId: String, workflowRunId: UUID?) async throws -> UUID {
        throw SupabaseError.notConfigured
    }
    func recoverSourceOnlyReviewCandidates(captureId: UUID, workflowRunId: UUID?, explicitRetry: Bool) async throws -> SourceSearchRecoveryResult {
        SourceSearchRecoveryResult(createdCandidates: [], sourceResolution: nil)
    }
    func fetchReviewCandidates() async throws -> [PlaceReviewCandidate] {
        let decided = Set(recoveryDecisions.compactMap(\.candidateId) + candidateStatusUpdates.map(\.id))
        return remoteReviewCandidates.filter { !decided.contains($0.id) }
    }
    func updatePlaceCandidateStatus(_ candidateId: UUID, status: String, placeId: UUID?) async throws {
        if holdNextCandidateStatusUpdate {
            holdNextCandidateStatusUpdate = false
            await withCheckedContinuation { continuation in
                resumeCandidateStatus = { continuation.resume() }
                candidateStatusStarted += 1
            }
        } else {
            candidateStatusStarted += 1
        }
        if let candidateStatusError { throw candidateStatusError }
        candidateStatusUpdates.append((candidateId, status, placeId))
    }
    func createPlaceRecoveryWorkOrder(sourceURL: String?, sourceType: String?) async throws -> PlaceRecoveryWorkOrder {
        throw SupabaseError.notConfigured
    }
    func createPlaceRecoveryRun(workOrderId: UUID?, sourceURL: String?, sourceType: String?) async throws -> PlaceRecoveryWorkflowRun {
        throw SupabaseError.notConfigured
    }
    func recordPlaceRecoveryResult(_ result: PlaceRecoveryResultDraft, for runId: UUID) async throws -> PlaceRecoveryWorkflowRun {
        throw SupabaseError.notConfigured
    }
    func recordPlaceRecoveryDecision(_ decision: PlaceRecoveryDecisionDraft, for runId: UUID) async throws -> PlaceRecoveryDecisionReceiptResponse {
        onRecordDecision?()
        if let recordDecisionError { throw recordDecisionError }
        if failingDecisionRuns.contains(runId) { throw NSError(domain: "test.decision", code: 503) }
        let body = try JSONSerialization.data(withJSONObject: decision.body.compactMapValues { $0 }, options: [.sortedKeys])
        if enforcesTerminalDecisionIdentity, let previous = committedDecisionBodies[runId], previous != body {
            throw NSError(domain: "test.settled-workflow-different-decision", code: 409)
        }
        if !enforcesTerminalDecisionIdentity || committedDecisionBodies[runId] == nil {
            recoveryDecisions.append(decision)
            recoveryDecisionRuns.append(runId)
        }
        committedDecisionBodies[runId] = body
        return PlaceRecoveryDecisionReceiptResponse(
            run: PlaceRecoveryWorkflowRun(
                id: runId,
                workOrderId: nil,
                workflowId: "fixture",
                listingId: "fixture",
                sourceURL: nil,
                sourceType: "social_url",
                status: "completed",
                resultType: nil,
                confidence: nil,
                evidenceTier: "weak",
                resultEvidenceRefs: [],
                resultCandidateRefs: [],
                creditReserved: 1,
                creditSettlement: "pending",
                receiptId: nil,
                createdAt: nil,
                completedAt: nil
            ),
            receipt: WorkflowReceipt(
                id: UUID(),
                runId: runId,
                workflowId: "fixture",
                verdict: "confirm",
                settlement: "pending",
                evaluatorSummary: "fixture",
                evidenceRefs: [],
                candidateRefs: [],
                receiptHash: "fixture",
                anchorStatus: "none",
                privateURL: nil,
                createdAt: nil
            )
        )
    }
    func fetchTrips(for userId: String) async throws -> [Trip] { [] }
    func saveTrip(_ trip: Trip, userId: String) async throws {}
    func updateTrip(_ trip: Trip) async throws {}
    func deleteTrip(_ tripId: UUID) async throws {}
    func fetchProfile(for userId: String) async throws -> UserProfile? { nil }
    func updateProfile(_ profile: UserProfile) async throws {}
    func fetchFollowedFriends(query: String, cursor: String?, limit: Int) async throws -> SaveFollowedFriendsPage {
        throw SupabaseError.notConfigured
    }
    func followProfile(referralCode: String, lens: SaveSocialLens, source: SaveFollowSource) async throws {}
    func followProfile(target: SaveReferralTarget, source: SaveFollowSource) async throws {}
    func unfollowProfile(followId: String) async throws {}
    func fetchReferralProfile(target: SaveReferralTarget) async throws -> SaveReferralProfile {
        throw SupabaseError.notConfigured
    }
    func fetchSocialSignals(lens: SaveSocialLens) async throws -> [Place] {
        if let socialSignalsHandler { return try await socialSignalsHandler(lens) }
        return []
    }
    func updatePlaceVisibility(_ visibility: PlaceVisibility, for placeId: UUID) async throws {
        try await visibilityHandler?(visibility, placeId)
    }
    func createSharedPlaceLink(payload: SharedPlaceData, sourcePlaceId: UUID?, noteConsentVersion: Int?) async throws -> URL {
        throw SupabaseError.notConfigured
    }
    func recordFriendShareEvent(code: String, event: FriendShareReceiptEvent, failureReason: FriendShareOpenFailureReason?) async throws {}
    func fetchVerifiedPlaceClaims(for placeId: UUID, includePrivateEvidence: Bool) async throws -> [VerifiedPlaceClaim] { [] }
    func createVerifiedPlaceClaim(_ draft: VerifiedPlaceClaimDraft, for placeId: UUID) async throws -> VerifiedPlaceClaim {
        throw SupabaseError.notConfigured
    }
    func fetchPlaceTrustSummary(for placeId: UUID) async throws -> PlaceTrustSummaryResponse {
        throw SupabaseError.notConfigured
    }
    func fetchPlaceMaatAnalysis(for placeId: UUID, includePrivateEvidence: Bool, includePublicWeb: Bool) async throws -> MaatPlaceAnalysisResponse {
        throw SupabaseError.notConfigured
    }
    func recommendPlacesByClaims(_ request: ClaimRecommendationRequest) async throws -> ClaimRecommendationResponse {
        throw SupabaseError.notConfigured
    }
    func recordRecommendationAnalysisReceipt(_ receipt: RecommendationAnalysisReceiptDraft) async throws -> SaveRecommendationAnalysisReceipt {
        throw SupabaseError.notConfigured
    }
    func fetchMemoryPreferences() async throws -> [SaveMemoryPreference] {
        if let memoryPreferencesHandler { return try await memoryPreferencesHandler() }
        return []
    }
    func fetchRecommendationOutcomes() async throws -> [SaveRecommendationOutcome] { [] }
    func recordRecommendationOutcome(_ draft: SaveRecommendationOutcomeDraft) async throws {}
    func createMemoryPreference(_ draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference {
        throw SupabaseError.notConfigured
    }
    func updateMemoryPreference(_ preferenceId: UUID, status: SaveMemoryPreference.Status) async throws -> SaveMemoryPreference {
        throw SupabaseError.notConfigured
    }
    func correctMemoryPreference(_ preferenceId: UUID, draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference {
        throw SupabaseError.notConfigured
    }
    func fetchPublicPlaceCard(cardId: UUID) async throws -> PublicPlaceCard {
        throw SupabaseError.notConfigured
    }
    func createClaimUsageReceipt(_ receipt: ClaimUsageReceiptDraft, requiresAuth: Bool) async throws -> ClaimUsageReceipt {
        throw SupabaseError.notConfigured
    }
    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow] { [] }
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws {}
    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws {}
    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL) {
        throw SupabaseError.notConfigured
    }
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow {
        throw SupabaseError.notConfigured
    }
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow] { [] }
    func removeListMember(listID: UUID, userID: String) async throws {}
    func fetchListShareCodes(listID: UUID) async throws -> [SaveListShareCodeInfoRow] { [] }
    func revokeListShareCode(listID: UUID, code: String) async throws {}
    func fetchMyReferral() async throws -> (code: String, url: URL) {
        throw SupabaseError.notConfigured
    }
}

@MainActor
private final class ClipHandoffSuspension {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func suspend() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let pending = waiters
            waiters = []
            pending.forEach { $0.resume() }
        }
    }

    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
/// The gate suspends only scoped work. Missing propagation produces an explicit
/// bounded fixture failure instead of trapping an unrelated background GET.
@MainActor
private final class ExactSearchTokenGate {
    let suspendedCall: Int
    private(set) var scopes: [(generation: Int, owner: String)] = []
    private var continuation: CheckedContinuation<Void, Never>?
    var isSuspended: Bool { continuation != nil }
    init(suspendedCall: Int) { self.suspendedCall = suspendedCall }
    func token() async -> String {
        guard let scope = SAVEPendingImportSessionScope.current else { return "unscoped-token" }
        scopes.append(scope)
        if scopes.count == suspendedCall {
            await withCheckedContinuation { continuation = $0 }
        }
        return PrivyAuthService.shared.currentUserId == scope.owner ? "owner-token" : "other-token"
    }
    func resume() {
        let pending = continuation
        continuation = nil
        pending?.resume()
    }
}

private final class ExactSearchRequestURLProtocol: URLProtocol {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var requests: [URLRequest] = []
        var failsDecision = false
    }
    private static let state = State()
    static var requests: [URLRequest] { state.lock.withLock { state.requests } }
    static var failsDecision: Bool {
        get { state.lock.withLock { state.failsDecision } }
        set { state.lock.withLock { state.failsDecision = newValue } }
    }
    static func reset() { state.lock.withLock { state.requests = []; state.failsDecision = false } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var recorded = request
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 2048)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            recorded.httpBody = data
        }
        let fails = Self.state.lock.withLock {
            Self.state.requests.append(recorded)
            return Self.state.failsDecision && request.url?.path.hasSuffix("/decision") == true
        }
        let body = request.httpMethod == "GET" ? "[]" : "{}"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: fails ? 503 : 200,
            httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
