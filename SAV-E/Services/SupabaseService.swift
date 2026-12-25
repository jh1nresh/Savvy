import Foundation

/// Pins queued imports across token-provider suspension and every nested request.
enum SAVEPendingImportSessionScope {
    @TaskLocal static var current: (generation: Int, owner: String)?
}

// MARK: - Protocol

protocol SupabaseServiceProtocol {
    /// Strict confirmation must reject services whose writes are offline no-ops.
    var isConfigured: Bool { get }
    func startAnalysis(id: UUID) async throws -> UUID?
    func finishAnalysis(_ context: SAVEAnalysisContext, outcome: String?) async

    func fetchPlaces(for userId: String) async throws -> [Place]
    func savePlace(_ place: Place, userId: String) async throws
    func saveClipListPlaces(_ items: [[String: Any]]) async throws -> (Int, Data)
    func saveFriendSharedPlace(_ place: Place, code: String, userId: String) async throws -> FriendSharedPlaceSaveResult
    func updatePlace(_ place: Place, previous: Place?) async throws
    func deletePlace(_ placeId: UUID) async throws
    func deletePlaceGroup(_ placeId: UUID) async throws
    func createMemoryCapture(from candidate: PendingReviewCandidate, userId: String) async throws -> UUID
    func createPlaceCandidate(_ candidate: PendingReviewCandidate, captureId: UUID, userId: String, workflowRunId: UUID?) async throws -> UUID
    func recoverSourceOnlyReviewCandidates(captureId: UUID, workflowRunId: UUID?, explicitRetry: Bool) async throws -> SourceSearchRecoveryResult
    func fetchReviewCandidates() async throws -> [PlaceReviewCandidate]
    func fetchReviewCandidates(captureId: UUID) async throws -> [PlaceReviewCandidate]
    func fetchReviewDuplicateAudit() async throws -> [SaveReviewDuplicateGroup]
    func updatePlaceCandidateStatus(_ candidateId: UUID, status: String, placeId: UUID?) async throws
    func createPlaceRecoveryWorkOrder(sourceURL: String?, sourceType: String?) async throws -> PlaceRecoveryWorkOrder
    func createPlaceRecoveryRun(workOrderId: UUID?, sourceURL: String?, sourceType: String?) async throws -> PlaceRecoveryWorkflowRun
    func recordPlaceRecoveryResult(_ result: PlaceRecoveryResultDraft, for runId: UUID) async throws -> PlaceRecoveryWorkflowRun
    func recordPlaceRecoveryDecision(_ decision: PlaceRecoveryDecisionDraft, for runId: UUID) async throws -> PlaceRecoveryDecisionReceiptResponse
    func fetchTrips(for userId: String) async throws -> [Trip]
    func saveTrip(_ trip: Trip, userId: String) async throws
    func updateTrip(_ trip: Trip) async throws
    func deleteTrip(_ tripId: UUID) async throws
    func fetchProfile(for userId: String) async throws -> UserProfile?
    func updateProfile(_ profile: UserProfile) async throws
    func fetchFollowedFriends(query: String, cursor: String?, limit: Int) async throws -> SaveFollowedFriendsPage
    func followProfile(referralCode: String, lens: SaveSocialLens, source: SaveFollowSource) async throws
    func followProfile(target: SaveReferralTarget, source: SaveFollowSource) async throws
    func unfollowProfile(followId: String) async throws
    func fetchReferralProfile(target: SaveReferralTarget) async throws -> SaveReferralProfile
    func fetchSocialSignals(lens: SaveSocialLens) async throws -> [Place]
    func updatePlaceVisibility(_ visibility: PlaceVisibility, for placeId: UUID) async throws
    func createSharedPlaceLink(
        payload: SharedPlaceData,
        sourcePlaceId: UUID?,
        noteConsentVersion: Int?
    ) async throws -> URL
    func recordFriendShareEvent(
        code: String,
        event: FriendShareReceiptEvent,
        failureReason: FriendShareOpenFailureReason?
    ) async throws
    func fetchVerifiedPlaceClaims(for placeId: UUID, includePrivateEvidence: Bool) async throws -> [VerifiedPlaceClaim]
    func createVerifiedPlaceClaim(_ draft: VerifiedPlaceClaimDraft, for placeId: UUID) async throws -> VerifiedPlaceClaim
    func fetchPlaceTrustSummary(for placeId: UUID) async throws -> PlaceTrustSummaryResponse
    func fetchPlaceMaatAnalysis(for placeId: UUID, includePrivateEvidence: Bool, includePublicWeb: Bool) async throws -> MaatPlaceAnalysisResponse
    func recommendPlacesByClaims(_ request: ClaimRecommendationRequest) async throws -> ClaimRecommendationResponse
    func recordRecommendationAnalysisReceipt(_ receipt: RecommendationAnalysisReceiptDraft) async throws -> SaveRecommendationAnalysisReceipt
    func fetchMemoryPreferences() async throws -> [SaveMemoryPreference]
    func fetchRecommendationOutcomes() async throws -> [SaveRecommendationOutcome]
    func recordRecommendationOutcome(_ draft: SaveRecommendationOutcomeDraft) async throws
    func createMemoryPreference(_ draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference
    func updateMemoryPreference(_ preferenceId: UUID, status: SaveMemoryPreference.Status) async throws -> SaveMemoryPreference
    func correctMemoryPreference(_ preferenceId: UUID, draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference
    func fetchPublicPlaceCard(cardId: UUID) async throws -> PublicPlaceCard
    func createClaimUsageReceipt(_ receipt: ClaimUsageReceiptDraft, requiresAuth: Bool) async throws -> ClaimUsageReceipt
    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow]
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws
    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws
    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL)
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow]
    func removeListMember(listID: UUID, userID: String) async throws
    func fetchListShareCodes(listID: UUID) async throws -> [SaveListShareCodeInfoRow]
    func revokeListShareCode(listID: UUID, code: String) async throws
    func toggleListItemVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse
    func deleteCollaborativeListItem(listID: UUID, itemID: UUID) async throws
    func cloneCollaborativeListToMyMap(listID: UUID, itemIDs: [UUID]?) async throws -> SaveListCloneToMyMapResponse
    func fetchShareAsyncJob(jobId: String) async throws -> ShareAsyncJobStatusResponse
    func registerDevicePushToken(_ deviceToken: String, platform: String, environment: String) async throws
    func unregisterDevicePushToken(_ deviceToken: String) async throws
    func fetchMyReferral() async throws -> (code: String, url: URL)
}

protocol RelatedPlaceSourcesProviding {
    func discoverRelatedSources(
        for placeId: UUID,
        platforms: [RelatedSourcePlatform],
        maxResultsPerPlatform: Int,
        forceRefresh: Bool
    ) async throws -> RelatedPlaceSourcePack
}

protocol AccountDeletionProviding {
    func deleteAccount() async throws
    func deleteAccount(startedBy userId: String, generation: Int) async throws
}

extension AccountDeletionProviding {
    func deleteAccount(startedBy userId: String, generation: Int) async throws {
        try await deleteAccount()
    }
}

// MARK: - Errors

enum SupabaseError: LocalizedError {
    case notConfigured
    case notAuthenticated
    case recordNotFound
    case networkError(Error)
    case apiError(Int, String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Savvy API not configured"
        case .notAuthenticated: return "User not authenticated"
        case .recordNotFound: return "Record not found"
        case .networkError(let error): return "Network error: \(error.localizedDescription)"
        case .apiError(let code, let msg): return "Savvy API error \(code): \(msg)"
        case .invalidResponse(let message): return message
        }
    }
}

// Existing service fakes opt out; production always creates a server session.
extension SupabaseServiceProtocol {
    // Fakes/alternate services must explicitly opt into strict backend confirmation.
    var isConfigured: Bool { false }

    func deletePlaceGroup(_ placeId: UUID) async throws {
        try await deletePlace(placeId)
    }

    func updatePlace(_ place: Place) async throws {
        try await updatePlace(place, previous: nil)
    }
    func recoverSourceOnlyReviewCandidates(captureId: UUID, workflowRunId: UUID?) async throws -> SourceSearchRecoveryResult {
        try await recoverSourceOnlyReviewCandidates(captureId: captureId, workflowRunId: workflowRunId, explicitRetry: false)
    }
    func fetchReviewDuplicateAudit() async throws -> [SaveReviewDuplicateGroup] { [] }
    func fetchReviewCandidates(captureId: UUID) async throws -> [PlaceReviewCandidate] {
        try await fetchReviewCandidates().filter { $0.captureId == captureId }
    }
    func startAnalysis(id: UUID) async throws -> UUID? { nil }
    func finishAnalysis(_ context: SAVEAnalysisContext, outcome: String?) async {}
    func saveClipListPlaces(_ items: [[String: Any]]) async throws -> (Int, Data) {
        throw SupabaseError.notConfigured
    }
    func toggleListItemVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse {
        throw SupabaseError.notConfigured
    }
    func deleteCollaborativeListItem(listID: UUID, itemID: UUID) async throws {
        throw SupabaseError.notConfigured
    }
    func cloneCollaborativeListToMyMap(listID: UUID, itemIDs: [UUID]?) async throws -> SaveListCloneToMyMapResponse {
        throw SupabaseError.notConfigured
    }
    func fetchShareAsyncJob(jobId: String) async throws -> ShareAsyncJobStatusResponse {
        throw SupabaseError.notConfigured
    }
    func registerDevicePushToken(_ deviceToken: String, platform: String = "ios", environment: String) async throws {}
    func unregisterDevicePushToken(_ deviceToken: String) async throws {}
}

// MARK: - Implementation

final class SupabaseService: SupabaseServiceProtocol, RelatedPlaceSourcesProviding, AccountStatusProviding, AccountDeletionProviding {
    static let shared = SupabaseService()

    /// Strict timeout nesting invariant:
    /// backend inner (<=45s) < client HTTP (50s / 55s) < UI outer (65s).
    nonisolated static let extractPlaceCluesTimeoutSeconds: TimeInterval = 50
    nonisolated static let searchRecoveryTimeoutSeconds: TimeInterval = 55

    private let apiBaseURL: String?
    private let session: URLSession
    private let accessTokenProvider: (() async throws -> String)?
    private let aiConsentCheck: () -> Bool

    convenience init() {
        self.init(apiBaseURL: SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]))
    }

    init(
        apiBaseURL: String?,
        session: URLSession = .shared,
        accessTokenProvider: (() async throws -> String)? = nil,
        aiConsentCheck: @escaping () -> Bool = { SaveAIConsentStore.shared.hasConsented }
    ) {
        self.apiBaseURL = apiBaseURL
        self.session = session
        self.accessTokenProvider = accessTokenProvider
        self.aiConsentCheck = aiConsentCheck
    }

    func startAnalysis(id: UUID) async throws -> UUID? {
        let data = try await request(path: "/v0/analysis", method: "POST", body: Self.jsonBody(["id": id.uuidString]))
        struct Started: Decodable { let analysis_id: UUID }
        let started = try JSONDecoder().decode(Started.self, from: data)
        guard started.analysis_id == id else { throw SAVEAnalysisError.denied }
        return started.analysis_id
    }

    func analyzeSocialCaption(caption: String, ocrText: String?) async throws -> SocialSemanticResult {
        guard aiConsentCheck() else {
            throw SaveAIConsentError.consentRequired
        }
        if let context = SAVEAnalysisScope.current {
            try await context.checkAllowed()
            var fields: [String: Any] = ["caption": caption]
            if let ocrText { fields["ocrText"] = ocrText }
            let body = try Self.jsonBody(fields)
            let data = try await request(path: "/v0/analysis/\(context.id.uuidString)/extract-place-clues", method: "POST", body: body)
            let result = try JSONDecoder().decode(SocialSemanticResult.self, from: data)
            if result.status == "analysis_pending", result.reason == "semantic_analysis_unavailable" {
                await context.markProviderFailure()
            }
            return result
        }
        // Intents may run outside the import scope. They still need normal
        // authentication, owned accounting and the same backend extraction.
        let context = SAVEAnalysisContext(id: UUID())
        do {
            _ = try await startAnalysis(id: context.id)
            let result = try await SAVEAnalysisScope.$current.withValue(context) {
                try await analyzeSocialCaption(caption: caption, ocrText: ocrText)
            }
            await finishAnalysis(context, outcome: result.status == "ready" ? "review_candidate" : result.status == "analysis_pending" && result.reason != "source_out_of_bounds" ? "failed" : "source_only")
            return result
        } catch {
            await finishAnalysis(context, outcome: error is CancellationError ? "cancelled" : "failed")
            throw error
        }
    }

    func finishAnalysis(_ context: SAVEAnalysisContext, outcome: String?) async {
        let snapshot = await context.snapshot(outcome: outcome)
        // An unstructured task can finish the receipt even when its import was cancelled.
        await Task {
            struct Events: Encodable {
                let events: [SAVEAnalysisClientEvent]
                let events_truncated: Bool
            }
            _ = try? await request(path: "/v0/analysis/\(context.id.uuidString)/client-events", method: "POST",
                body: JSONEncoder().encode(Events(events: snapshot.events, events_truncated: snapshot.eventsTruncated)))
            _ = try? await request(path: "/v0/analysis/\(context.id.uuidString)/finish", method: "POST",
                body: Self.jsonBody(["outcome": snapshot.outcome, "capture_ids": snapshot.captureIDs.map(\.uuidString)]))
        }.value
    }

    var isConfigured: Bool {
        apiBaseURL != nil
    }

    func fetchUsageQuotaPreview() async throws -> SaveUsageQuotaPreview {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let data = try await request(path: "/v0/usage/quota")
        return try JSONDecoder.supabase.decode(SaveUsageQuotaPreview.self, from: data)
    }

    /// Submit a StoreKit 2 signed transaction for server-side verification.
    ///
    /// Only the opaque JWS is sent. The server reads product, expiry, and
    /// revocation out of Apple's signature, so nothing this client asserts
    /// about its own tier is trusted.
    func fetchPurchaseAccountToken() async throws -> UUID {
        struct TokenResponse: Decodable { let app_account_token: UUID }
        let data = try await request(path: "/v0/entitlements/apple/account-token")
        return try JSONDecoder().decode(TokenResponse.self, from: data).app_account_token
    }

    func registerAppleTransaction(signedTransaction: String) async throws -> SaveEntitlementResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let body = try Self.jsonBody(["signed_transaction": signedTransaction])
        do {
            let data = try await request(path: "/v0/entitlements/apple", method: "POST", body: body)
            return try JSONDecoder.supabase.decode(SaveEntitlementResponse.self, from: data)
        } catch SupabaseError.apiError(let status, let body) {
            if let error = SaveSubscriptionRegistrationError.from(status: status, body: Data(body.utf8)) { throw error }
            throw SupabaseError.apiError(status, body)
        }
    }

    func deleteAccount() async throws {
        let session = await MainActor.run {
            (PrivyAuthService.shared.currentUserId, PrivyAuthService.shared.sessionGeneration)
        }
        guard let owner = session.0 else { throw SupabaseError.notAuthenticated }
        try await deleteAccount(startedBy: owner, generation: session.1)
    }

    func deleteAccount(startedBy userId: String, generation: Int) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }
        try await request(path: "/v0/account", method: "DELETE",
            accountDeletionSession: (generation, userId))
    }

    // MARK: - Referral Rewards

    nonisolated struct SaveReferralSummary: Codable, Equatable, Sendable {
        let code: String
        let invitedCount: Int
        let creditedInvites: Int
        let maxInvites: Int
        let hasRedeemed: Bool
        let bonusPlaces: Int
        let bonusDailyAI: Int
        let effectiveFreePlaceLimit: Int
        let effectiveFreeDailyAILimit: Int
        let perInvitePlaces: Int
        let perInviteDailyAI: Int

        enum CodingKeys: String, CodingKey {
            case code
            case invitedCount = "invited_count"
            case creditedInvites = "credited_invites"
            case maxInvites = "max_invites"
            case hasRedeemed = "has_redeemed"
            case bonusPlaces = "bonus_places"
            case bonusDailyAI = "bonus_daily_ai"
            case effectiveFreePlaceLimit = "effective_free_place_limit"
            case effectiveFreeDailyAILimit = "effective_free_daily_ai_limit"
            case perInvitePlaces = "per_invite_places"
            case perInviteDailyAI = "per_invite_daily_ai"
        }
    }

    nonisolated enum SaveReferralError: LocalizedError, Equatable, Sendable {
        case invalidCode
        case selfReferral
        case alreadyRedeemed
        case unavailable

        static func from(status: Int, body: Data) -> SaveReferralError? {
            struct Payload: Decodable { let code: String? }
            let code = (try? JSONDecoder().decode(Payload.self, from: body))?.code
            switch code {
            case "invalid_code": return .invalidCode
            case "self_referral": return .selfReferral
            case "already_redeemed": return .alreadyRedeemed
            case "referral_unavailable": return .unavailable
            default: return status == 404 ? .invalidCode : nil
            }
        }
    }

    func fetchReferralSummary() async throws -> SaveReferralSummary {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let startedSession = await MainActor.run {
            (PrivyAuthService.shared.sessionGeneration, PrivyAuthService.shared.currentUserId)
        }
        let data = try await request(path: "/v0/referrals/me")
        let summary = try JSONDecoder().decode(SaveReferralSummary.self, from: data)
        try await MainActor.run {
            guard PrivyAuthService.shared.sessionGeneration == startedSession.0,
                  PrivyAuthService.shared.currentUserId == startedSession.1 else {
                throw CancellationError()
            }
            SavePlaceLimitHandoff.syncFreePlaceLimit(
                summary.effectiveFreePlaceLimit,
                expectedOwner: startedSession.1
            )
        }
        return summary
    }

    func redeemReferralCode(_ rawCode: String) async throws -> SaveReferralSummary {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let startedSession = await MainActor.run {
            (PrivyAuthService.shared.sessionGeneration, PrivyAuthService.shared.currentUserId)
        }
        let body = try Self.jsonBody(["code": rawCode.trimmingCharacters(in: .whitespacesAndNewlines)])
        do {
            let data = try await request(path: "/v0/referrals/redeem", method: "POST", body: body)
            let summary = try JSONDecoder().decode(SaveReferralSummary.self, from: data)
            try await MainActor.run {
                guard PrivyAuthService.shared.sessionGeneration == startedSession.0,
                      PrivyAuthService.shared.currentUserId == startedSession.1 else {
                    throw CancellationError()
                }
                SavePlaceLimitHandoff.syncFreePlaceLimit(
                    summary.effectiveFreePlaceLimit,
                    expectedOwner: startedSession.1
                )
            }
            return summary
        } catch SupabaseError.apiError(let status, let bodyText) {
            if let mapped = SaveReferralError.from(status: status, body: Data(bodyText.utf8)) {
                throw mapped
            }
            throw SupabaseError.apiError(status, bodyText)
        }
    }

    // MARK: - Places

    func fetchPlaces(for userId: String) async throws -> [Place] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/places")

        let rows = try JSONDecoder.supabase.decode([PlaceRow].self, from: data)
        // `/places` is already owner-scoped by the resolved profile id. After a
        // Privy login is linked to an existing phone/SMS profile, `userId` is
        // the Privy subject while each row.user_id is that profile id — they
        // are not equal, so do not compare them here.
        return rows.map { $0.toPlace() }
    }

    func savePlace(_ place: Place, userId: String) async throws {
        guard isConfigured else { return }

        let row = PlaceRow.from(place: place, userId: userId)
        let body = try row.encodedForRemoteWrite()

        do {
            try await request(path: "/places", method: "POST", body: body)
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    func saveClipListPlaces(_ items: [[String: Any]]) async throws -> (Int, Data) {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let body = try JSONSerialization.data(withJSONObject: ["places": items])
        let (data, response) = try await requestWithResponse(path: "/places", method: "POST", body: body)
        return (response.statusCode, data)
    }

    func saveFriendSharedPlace(
        _ place: Place,
        code: String,
        userId: String
    ) async throws -> FriendSharedPlaceSaveResult {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let row = PlaceRow.from(place: place, userId: userId, friendShareCode: code)
        let body = try row.encodedForRemoteWrite()
        let data: Data
        do {
            data = try await request(path: "/places", method: "POST", body: body)
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
        let response = try JSONDecoder.supabase.decode(FriendSharedPlaceSaveResponse.self, from: data)
        guard let outcome = FriendSharedPlaceSaveResult.Outcome(rawValue: response.outcome) else {
            throw SupabaseError.invalidResponse("Savvy returned an invalid friend share save outcome")
        }
        return FriendSharedPlaceSaveResult(place: response.place.toPlace(), outcome: outcome)
    }

    func updatePlace(_ place: Place, previous: Place? = nil) async throws {
        guard isConfigured else { return }

        var updates: [String: Any?] = [
            "name": place.name,
            "address": place.address,
            "category": place.category.rawValue,
            "status": place.status.rawValue,
        ]
        // Local-vault fallbacks legitimately omit remote enrichment. Send a
        // field only when it is present on a full write, or when it actually
        // changed versus `previous`. JSON null is reserved for an explicit
        // non-nil-to-nil clear.
        let hasPrevious = previous != nil
        if previous == nil || place.latitude != previous?.latitude {
            updates["latitude"] = place.latitude
        }
        if previous == nil || place.longitude != previous?.longitude {
            updates["longitude"] = place.longitude
        }
        let nextCity = Self.normalizedOptionalString(place.city)
        let previousCity = Self.normalizedOptionalString(previous?.city)
        Self.assignChangedOptional("city", nextCity, previous: previousCity, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("coordinate_system", place.coordinateSystem?.rawValue, previous: previous?.coordinateSystem?.rawValue, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("location_provider", place.locationProvider?.rawValue, previous: previous?.locationProvider?.rawValue, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("provider_place_id", place.providerPlaceId, previous: previous?.providerPlaceId, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("provider_map_url", place.confirmableProviderMapUrl, previous: previous?.confirmableProviderMapUrl, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("rating", place.rating, previous: previous?.rating, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("google_place_id", place.googlePlaceId, previous: previous?.googlePlaceId, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("google_rating", place.googleRating, previous: previous?.googleRating, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("google_price_level", place.googlePriceLevel, previous: previous?.googlePriceLevel, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("price_range", place.priceRange, previous: previous?.priceRange, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional("opening_hours", place.openingHours, previous: previous?.openingHours, hasPrevious: hasPrevious, into: &updates)
        Self.assignChangedOptional(
            "source_image_url",
            GooglePlacesPhotoURL.persistableString(place.sourceImageUrl),
            previous: GooglePlacesPhotoURL.persistableString(previous?.sourceImageUrl),
            hasPrevious: hasPrevious,
            into: &updates
        )
        // `business_photo_urls` is retired. Session photos are not written back.
        // Account-backed attribution lives on `recommender`. Send a handle
        // only when it is displayable and actually changed, so a photo
        // enrichment PATCH cannot rewrite or invent one.
        let nextHandle = SaveSourceHandle.displayable(place.recommender ?? place.sourceHandle)
        let previousHandle = SaveSourceHandle.displayable(previous?.recommender ?? previous?.sourceHandle)
        if previous == nil {
            if let nextHandle { updates["recommender"] = nextHandle }
        } else if nextHandle != previousHandle {
            if let nextHandle {
                updates["recommender"] = nextHandle
            } else {
                let nextRaw = SaveSourceHandle.stored(place.recommender ?? place.sourceHandle)
                // Explicit user clear, or an invalid leftover (coordinate/URL).
                // A normal edit that still has a valid previous handle and a
                // missing local copy omits this key via nextHandle == previousHandle
                // when both displayable values are nil.
                if nextRaw == nil || SaveSourceHandle.looksLikeCoordinate(nextRaw ?? "") || SaveSourceHandle.looksLikeURL(nextRaw ?? "") {
                    updates["recommender"] = NSNull()
                }
            }
        }
        if previous == nil || place.sourcePlatform != previous?.sourcePlatform {
            updates["source_platform"] = place.sourcePlatform.rawValue
        }
        if previous == nil {
            if let sourceUrl = place.sourceUrl { updates["source_url"] = sourceUrl }
        } else if place.sourceUrl != previous?.sourceUrl {
            updates["source_url"] = place.sourceUrl ?? NSNull()
        }
        // `places.note` is the user's plain memory. Extra clue evidence,
        // highlights, vibe, access, and priced recommended items live in
        // `memory_meta`. Rewrite the column with the same user text when extra
        // evidence changes so leftover SavvyMemory envelopes are healed; never
        // dump structured memory into this field. Photo enrichment (unchanged
        // note and memory) omits both. Assign `NSNull` for a cleared note —
        // `[String: Any?]` drops a bare `nil` instead of sending JSON null.
        let previousRawNote = previous?.note
        let previousWasEnvelope = previousRawNote != nil
            && Place.decodedWireNote(previousRawNote).note != previousRawNote
        if previous == nil {
            if let note = place.userFacingNote { updates["note"] = note }
        } else if place.userFacingNote != previous?.userFacingNote
            || previousWasEnvelope
            || place.hasAdditionalEvidence(unlike: previous)
            || place.hasStructuredDetails(unlike: previous) {
            updates["note"] = place.userFacingNote ?? NSNull()
        }
        let nextMeta = place.memoryMetaForPersistence()
        let previousMeta = previous?.memoryMetaForPersistence()
        // Partial callers (photo enrichment) pass `previous` so unchanged
        // structured memory is omitted instead of wiped.
        if previous == nil {
            if let nextMeta, !nextMeta.isEmpty {
                updates["memory_meta"] = try nextMeta.jsonObject()
            }
        } else if nextMeta != previousMeta {
            if let nextMeta, !nextMeta.isEmpty {
                updates["memory_meta"] = try nextMeta.jsonObject()
            } else if previousMeta != nil {
                updates["memory_meta"] = try PlaceMemoryMeta.cleared.jsonObject()
            }
        }
        let nextDishes = place.savedRecommendedItems.map(\.name)
        let previousDishes = previous?.savedRecommendedItems.map(\.name) ?? []
        if previous == nil {
            if !nextDishes.isEmpty { updates["extracted_dishes"] = nextDishes }
        } else if nextDishes != previousDishes {
            updates["extracted_dishes"] = nextDishes
        }
        if place.createdAt > .distantPast {
            updates["created_at"] = SupabaseDateCoding.isoString(from: place.createdAt)
        }
        let body = try Self.jsonBody(updates)

        do {
            try await request(path: "/places/\(place.id)", method: "PATCH", body: body)
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    func deletePlace(_ placeId: UUID) async throws {
        guard isConfigured else { return }
        try await request(path: "/places/\(placeId)", method: "DELETE")
    }

    func deletePlaceGroup(_ placeId: UUID) async throws {
        guard isConfigured else { return }
        try await request(path: "/places/\(placeId)?scope=group", method: "DELETE")
    }

    func updatePlaceVisibility(_ visibility: PlaceVisibility, for placeId: UUID) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody([
            "visibility": visibility.rawValue,
            "allow_friend_signal": visibility.allowsFriendSignal,
            "allow_trending_signal": visibility.allowsTrendingSignal,
        ])
        try await request(path: "/places/\(placeId)/visibility", method: "PATCH", body: body)
    }

    func createSharedPlaceLink(
        payload: SharedPlaceData,
        sourcePlaceId: UUID?,
        noteConsentVersion: Int? = nil
    ) async throws -> URL {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try JSONEncoder.supabase.encode(SharedPlaceLinkCreateBody(
            payload: payload,
            source_place_id: sourcePlaceId?.uuidString,
            note_consent_version: noteConsentVersion
        ))
        let data = try await request(path: "/v0/shared-place-links", method: "POST", body: body)
        let row = try JSONDecoder.supabase.decode(SharedPlaceLinkRow.self, from: data)
        guard let url = URL(string: row.url) else { throw SupabaseError.recordNotFound }
        return url
    }

    func recordFriendShareEvent(
        code: String,
        event: FriendShareReceiptEvent,
        failureReason: FriendShareOpenFailureReason? = nil
    ) async throws {
        guard isConfigured else { return }

        var payload: [String: Any] = [
            "code": code,
            "event_type": event.rawValue,
            "surface": FriendShareReceiptSurface.ios.rawValue,
        ]
        if let failureReason {
            payload["reason_code"] = failureReason.rawValue
        }
        let body = try Self.jsonBody(payload)
        try await request(path: "/v0/friend-share-events", method: "POST", body: body)
    }

    // MARK: - KML Export

    func exportTrekKml(placeIds: [UUID]) async throws -> Data {
        let body = try Self.trekKmlExportRequestBody(placeIds: placeIds)
        let (data, response) = try await requestWithResponse(
            path: "/v0/exports/trek-kml",
            method: "POST",
            body: body
        )
        guard Self.isValidTrekKmlResponse(data, mimeType: response.mimeType) else {
            throw SupabaseError.invalidResponse("Savvy returned an invalid KML file")
        }
        return data
    }

    static func trekKmlExportRequestBody(placeIds: [UUID]) throws -> Data {
        guard (1...100).contains(placeIds.count), Set(placeIds).count == placeIds.count else {
            throw SupabaseError.apiError(422, "KML export requires 1 to 100 unique place IDs")
        }
        return try jsonBody([
            "place_ids": placeIds.map { $0.uuidString.lowercased() }
        ])
    }

    static func isValidTrekKmlResponse(_ data: Data, mimeType: String?) -> Bool {
        guard data.count <= 2_097_152,
              mimeType?.lowercased() == "application/vnd.google-earth.kml+xml" else {
            return false
        }
        let delegate = KmlRootElementParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        return parser.parse() && delegate.rootElementName == "kml"
    }

    static func httpError(statusCode: Int, body: String) -> SupabaseError {
        if SavePlaceLimitError.matchesServerResponse(status: statusCode, body: body) {
            return .apiError(statusCode, body)
        }
        if statusCode == 401 || statusCode == 403 {
            return .notAuthenticated
        }
        return .apiError(statusCode, body)
    }

    // MARK: - Related Public Sources

    func discoverRelatedSources(
        for placeId: UUID,
        platforms: [RelatedSourcePlatform] = RelatedSourcePlatform.allCases,
        maxResultsPerPlatform: Int = 3,
        forceRefresh: Bool = false
    ) async throws -> RelatedPlaceSourcePack {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.relatedPlaceSourcesRequestBody(
            platforms: platforms,
            maxResultsPerPlatform: maxResultsPerPlatform,
            forceRefresh: forceRefresh
        )
        let data = try await request(
            path: "/v0/places/\(placeId.uuidString.lowercased())/related-sources",
            method: "POST",
            body: body,
            additionalHeaders: ["X-Savvy-Related-Sources-Threads-Com": "1"]
        )
        let pack: RelatedPlaceSourcePack
        do {
            pack = try JSONDecoder.supabase.decode(RelatedPlaceSourcePack.self, from: data)
        } catch {
            throw SupabaseError.invalidResponse("Savvy returned an invalid related-source receipt")
        }
        guard pack.place.id == placeId else {
            throw SupabaseError.invalidResponse("Savvy returned a related-source receipt for another place")
        }
        return pack
    }

    static func relatedPlaceSourcesRequestBody(
        platforms: [RelatedSourcePlatform],
        maxResultsPerPlatform: Int,
        forceRefresh: Bool = false
    ) throws -> Data {
        var seen = Set<RelatedSourcePlatform>()
        let uniquePlatforms = platforms.filter { seen.insert($0).inserted }
        guard !uniquePlatforms.isEmpty,
              uniquePlatforms.count <= RelatedSourcePlatform.allCases.count
        else {
            throw RelatedPlaceSourcesClientError.invalidPlatforms
        }
        guard (1...5).contains(maxResultsPerPlatform) else {
            throw RelatedPlaceSourcesClientError.invalidMaxResults
        }

        return try JSONEncoder.supabase.encode(RelatedPlaceSourcesRequestBody(
            platforms: uniquePlatforms.map(\.rawValue),
            maxResultsPerPlatform: maxResultsPerPlatform,
            forceRefresh: forceRefresh
        ))
    }

    // MARK: - Verified Place Claims

    func fetchVerifiedPlaceClaims(for placeId: UUID, includePrivateEvidence: Bool = false) async throws -> [VerifiedPlaceClaim] {
        guard isConfigured else { return [] }

        let suffix = includePrivateEvidence ? "?includePrivateEvidence=true" : ""
        let data = try await request(path: "/v0/places/\(placeId.uuidString)/verified-claims\(suffix)")
        let row = try JSONDecoder.supabase.decode(VerifiedPlaceClaimsResponse.self, from: data)
        return row.claims
    }

    func createVerifiedPlaceClaim(_ draft: VerifiedPlaceClaimDraft, for placeId: UUID) async throws -> VerifiedPlaceClaim {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(draft.body)
        let data = try await request(path: "/v0/places/\(placeId.uuidString)/verified-claims", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(VerifiedPlaceClaim.self, from: data)
    }

    func fetchPlaceTrustSummary(for placeId: UUID) async throws -> PlaceTrustSummaryResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let data = try await request(path: "/v0/places/\(placeId.uuidString)/trust-summary")
        return try JSONDecoder.supabase.decode(PlaceTrustSummaryResponse.self, from: data)
    }

    func fetchPlaceMaatAnalysis(for placeId: UUID, includePrivateEvidence: Bool = false, includePublicWeb: Bool = true) async throws -> MaatPlaceAnalysisResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let queryItems = [
            includePrivateEvidence ? "includePrivateEvidence=true" : nil,
            includePublicWeb ? "includePublicWeb=true" : nil,
        ].compactMap { $0 }
        let suffix = queryItems.isEmpty ? "" : "?\(queryItems.joined(separator: "&"))"
        let data = try await request(path: "/v0/places/\(placeId.uuidString)/maat-analysis\(suffix)")
        return try JSONDecoder.supabase.decode(MaatPlaceAnalysisResponse.self, from: data)
    }

    func recommendPlacesByClaims(_ request: ClaimRecommendationRequest) async throws -> ClaimRecommendationResponse {
        guard isConfigured else { return .empty }

        let body = try Self.jsonBody(request.body)
        let data = try await self.request(path: "/v0/places/recommend-by-claims", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(ClaimRecommendationResponse.self, from: data)
    }

    func recordRecommendationAnalysisReceipt(_ receipt: RecommendationAnalysisReceiptDraft) async throws -> SaveRecommendationAnalysisReceipt {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(receipt.body)
        let data = try await request(path: "/v0/recommendation-analysis-receipts", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(SaveRecommendationAnalysisReceipt.self, from: data)
    }

    // MARK: - Explicit Memory

    func fetchMemoryPreferences() async throws -> [SaveMemoryPreference] {
        guard isConfigured else { return [] }
        let data = try await request(path: "/v0/memory-preferences")
        return try JSONDecoder.supabase.decode([SaveMemoryPreference].self, from: data)
    }

    func fetchRecommendationOutcomes() async throws -> [SaveRecommendationOutcome] {
        guard isConfigured else { return [] }
        let data = try await request(path: "/v0/recommendation-outcomes")
        return try JSONDecoder.supabase.decode([SaveRecommendationOutcome].self, from: data)
    }

    func recordRecommendationOutcome(_ draft: SaveRecommendationOutcomeDraft) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }
        _ = try await request(
            path: "/v0/recommendation-outcomes",
            method: "POST",
            body: try JSONEncoder.supabase.encode(draft)
        )
    }

    func createMemoryPreference(_ draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let data = try await request(
            path: "/v0/memory-preferences",
            method: "POST",
            body: try JSONEncoder.supabase.encode(draft)
        )
        return try JSONDecoder.supabase.decode(SaveMemoryPreference.self, from: data)
    }

    func updateMemoryPreference(_ preferenceId: UUID, status: SaveMemoryPreference.Status) async throws -> SaveMemoryPreference {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let data = try await request(
            path: "/v0/memory-preferences/\(preferenceId.uuidString)",
            method: "PATCH",
            body: try Self.jsonBody(["status": status.rawValue])
        )
        return try JSONDecoder.supabase.decode(SaveMemoryPreference.self, from: data)
    }

    func correctMemoryPreference(_ preferenceId: UUID, draft: SaveMemoryPreferenceDraft) async throws -> SaveMemoryPreference {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let data = try await request(
            path: "/v0/memory-preferences/\(preferenceId.uuidString)/corrections",
            method: "POST",
            body: try JSONEncoder.supabase.encode(draft)
        )
        return try JSONDecoder.supabase.decode(SaveMemoryPreference.self, from: data)
    }

    func fetchPublicPlaceCard(cardId: UUID) async throws -> PublicPlaceCard {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let data = try await request(path: "/public/v0/cards/\(cardId.uuidString)", requiresAuth: false)
        return try JSONDecoder.supabase.decode(PublicPlaceCard.self, from: data)
    }

    func createClaimUsageReceipt(_ receipt: ClaimUsageReceiptDraft, requiresAuth: Bool = true) async throws -> ClaimUsageReceipt {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let path = requiresAuth ? "/v0/claims/usage-receipts" : "/public/v0/claim-usage-receipts"
        let body = try Self.jsonBody(receipt.body)
        let data = try await request(path: path, method: "POST", body: body, requiresAuth: requiresAuth)
        return try JSONDecoder.supabase.decode(ClaimUsageReceipt.self, from: data)
    }

    // MARK: - Memory Candidates

    func createMemoryCapture(from candidate: PendingReviewCandidate, userId: String) async throws -> UUID {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody([
            "analysis_id": SAVEAnalysisScope.current?.id.uuidString,
            "source_type": candidate.sourceURL == nil ? "note" : "url",
            "created_at": SupabaseDateCoding.isoString(from: candidate.savedAt),
            "source_url": candidate.sourceURL,
            "raw_text": candidate.sourceText,
            "title": candidate.candidateName,
            "status": "review",
        ])
        let data = try await request(path: "/memory/captures", method: "POST", body: body)
        let row = try JSONDecoder.supabase.decode(MemoryCaptureRow.self, from: data)
        return row.id
    }

    func createPlaceCandidate(_ candidate: PendingReviewCandidate, captureId: UUID, userId: String, workflowRunId: UUID? = nil) async throws -> UUID {
        guard isConfigured else { throw SupabaseError.notConfigured }

        var sourceEvidence = candidate.evidence
        if let sourceURL = candidate.sourceURL, !sourceURL.isEmpty {
            let marker = "Source URL: \(sourceURL)"
            sourceEvidence = [marker] + sourceEvidence.filter { $0 != marker }
        }
        var evidence: [[String: Any]] = sourceEvidence.map { ["text": $0] }
        if let scope = SaveCorrectionLearning.scopeKey(for: candidate) {
            evidence.append(["correction_scope_v1": scope])
        }
        if !candidate.isSourceOnly, candidate.hasReliableCoordinates,
           let placeID = candidate.googlePlaceId, !placeID.isEmpty {
            evidence.append(["google_place_id": placeID, "google_types": candidate.googleTypes])
        }
        if let quickFactsPayload = PlaceCandidateQuickFactsPayload.from(candidate),
           let quickFactsObject = try? quickFactsPayload.jsonObject() {
            evidence.append(["quick_facts_v1": quickFactsObject])
        }
        if let original = candidate.semanticSource, !original.name.isEmpty, !original.address.isEmpty {
            var fields: [String: Any] = ["name": original.name, "address": original.address]
            if let branch = original.branch { fields["branch"] = branch }
            evidence.append(["semantic_source": fields])
        }
        let body = try Self.jsonBody([
            "capture_id": captureId.uuidString,
            "workflow_run_id": workflowRunId?.uuidString,
            "name": candidate.candidateName,
            "address": candidate.address,
            "city": "",
            "latitude": candidate.latitude,
            "longitude": candidate.longitude,
            "evidence": evidence,
            "confidence": candidate.confidence,
            "missing_info": candidate.missingInfo,
            "status": candidate.isSourceOnly ? "source_only" : "review",
            "created_at": SupabaseDateCoding.isoString(from: candidate.savedAt),
        ])
        do {
            let data = try await request(path: "/memory/candidates", method: "POST", body: body)
            let row = try JSONDecoder.supabase.decode(PlaceCandidateRow.self, from: data)
            return row.id
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    func recoverSourceOnlyReviewCandidates(captureId: UUID, workflowRunId: UUID? = nil, explicitRetry: Bool = false) async throws -> SourceSearchRecoveryResult {
        guard aiConsentCheck() else {
            throw SaveAIConsentError.consentRequired
        }
        try await SAVEAnalysisScope.current?.checkAllowed()
        guard isConfigured else { return SourceSearchRecoveryResult(createdCandidates: [], sourceResolution: nil) }

        let body = try Self.jsonBody([
            "workflow_run_id": workflowRunId?.uuidString,
            "include_media_evidence": true,
            "explicit_retry": explicitRetry,
            "analysis_id": SAVEAnalysisScope.current?.id.uuidString,
        ])
        let data = try await request(
            path: "/memory/captures/\(captureId.uuidString)/search-recovery",
            method: "POST",
            body: body
        )
        return try Self.decodeSourceSearchRecoveryResponse(data)
    }

    static func decodeSourceSearchRecoveryResponse(_ data: Data) throws -> SourceSearchRecoveryResult {
        let row = try JSONDecoder.supabase.decode(SourceSearchRecoveryRow.self, from: data)
        return SourceSearchRecoveryResult(
            createdCandidates: row.createdCandidates.map { $0.toCandidate() },
            sourceResolution: row.sourceResolution,
            failureReason: row.receipt?.failureReason
        )
    }

    func fetchReviewCandidates() async throws -> [PlaceReviewCandidate] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/memory/candidates")
        let rows = try JSONDecoder.supabase.decode([PlaceCandidateRow].self, from: data)
        return rows.map { $0.toCandidate() }
    }

    func fetchReviewCandidates(captureId: UUID) async throws -> [PlaceReviewCandidate] {
        guard isConfigured else { return [] }
        let data = try await request(path: "/memory/candidates?capture_id=\(captureId.uuidString)")
        return try JSONDecoder.supabase.decode([PlaceCandidateRow].self, from: data).map { $0.toCandidate() }
    }

    func fetchReviewDuplicateAudit() async throws -> [SaveReviewDuplicateGroup] {
        let data = try await request(path: "/memory/duplicate-audit")
        struct Audit: Decodable { let groups: [SaveReviewDuplicateGroup] }
        return try JSONDecoder().decode(Audit.self, from: data).groups
    }

    func fetchOriginCaptures() async throws -> [SaveOriginCapture] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/memory/captures")
        return try Self.decodeOriginCaptures(data)
    }

    static func decodeOriginCaptures(_ data: Data) throws -> [SaveOriginCapture] {
        try JSONDecoder.supabase.decode([MemoryCaptureRow].self, from: data).map { $0.toOriginCapture() }
    }

    func updatePlaceCandidateStatus(_ candidateId: UUID, status: String, placeId: UUID? = nil) async throws {
        guard isConfigured else { return }

        var values: [String: Any?] = ["status": status]
        if let placeId {
            values["place_id"] = placeId.uuidString
        }
        let body = try Self.jsonBody(values)
        do {
            try await request(path: "/memory/candidates/\(candidateId)", method: "PATCH", body: body)
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    // MARK: - Place Recovery Workflow

    func createPlaceRecoveryWorkOrder(sourceURL: String?, sourceType: String? = nil) async throws -> PlaceRecoveryWorkOrder {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody([
            "source_url": sourceURL,
            "source_type": sourceType,
            "credit_reserved": 1,
        ])
        let data = try await request(path: "/v0/workflows/place-recovery/work-orders", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(PlaceRecoveryWorkOrder.self, from: data)
    }

    func createPlaceRecoveryRun(workOrderId: UUID? = nil, sourceURL: String?, sourceType: String? = nil) async throws -> PlaceRecoveryWorkflowRun {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody([
            "work_order_id": workOrderId?.uuidString,
            "source_url": sourceURL,
            "source_type": sourceType,
            "credit_reserved": 1,
        ])
        let data = try await request(path: "/v0/workflows/place-recovery/runs", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(PlaceRecoveryWorkflowRun.self, from: data)
    }

    func recordPlaceRecoveryResult(_ result: PlaceRecoveryResultDraft, for runId: UUID) async throws -> PlaceRecoveryWorkflowRun {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(result.body)
        let data = try await request(path: "/v0/workflows/place-recovery/runs/\(runId.uuidString)/result", method: "POST", body: body)
        return try Self.decodePlaceRecoveryResultResponse(data)
    }

    static func decodePlaceRecoveryResultResponse(_ data: Data) throws -> PlaceRecoveryWorkflowRun {
        try JSONDecoder.supabase.decode(PlaceRecoveryResultResponse.self, from: data).run
    }

    func recordPlaceRecoveryDecision(_ decision: PlaceRecoveryDecisionDraft, for runId: UUID) async throws -> PlaceRecoveryDecisionReceiptResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(decision.body)
        do {
            let data = try await request(path: "/v0/workflows/place-recovery/runs/\(runId.uuidString)/decision", method: "POST", body: body)
            return try JSONDecoder.supabase.decode(PlaceRecoveryDecisionReceiptResponse.self, from: data)
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    // MARK: - Trips

    func fetchTrips(for userId: String) async throws -> [Trip] {
        guard isConfigured else { return [] }

        let tripsData = try await request(path: "/trips")

        let rows = try JSONDecoder.supabase.decode([TripRow].self, from: tripsData)
        return rows.map { $0.toTrip() }
    }

    func saveTrip(_ trip: Trip, userId: String) async throws {
        guard isConfigured else { return }

        let row = TripRow.from(trip: trip, userId: userId, includeStops: true)
        let body = try JSONEncoder.supabase.encode(row)
        try await request(path: "/trips", method: "POST", body: body)
    }

    func updateTrip(_ trip: Trip) async throws {
        guard isConfigured else { return }

        // PATCH carries the complete ordered stop snapshot. The backend replaces
        // stops transactionally after verifying every place belongs to this user.
        let row = TripRow.from(trip: trip, userId: "", includeStops: true)
        let body = try JSONEncoder.supabase.encode(row)
        try await request(path: "/trips/\(trip.id)", method: "PATCH", body: body)
    }

    func deleteTrip(_ tripId: UUID) async throws {
        guard isConfigured else { return }
        try await request(path: "/trips/\(tripId)", method: "DELETE")
    }

    // MARK: - Profile

    func fetchAccountStatus(storedAccountRef: String?) async throws -> AccountStatusResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let headers = storedAccountRef.map { ["X-SAVE-Account-Ref": $0] } ?? [:]
        let data = try await request(path: "/v0/account-status", additionalHeaders: headers)
        return try JSONDecoder.supabase.decode(AccountStatusResponse.self, from: data)
    }

    func confirmAccount(expectedAccountRef: String) async throws -> AccountStatusResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }
        let body = try JSONSerialization.data(withJSONObject: ["account_ref": expectedAccountRef])
        let data = try await request(
            path: "/v0/account-status/confirm",
            method: "POST",
            body: body
        )
        return try JSONDecoder.supabase.decode(AccountStatusResponse.self, from: data)
    }

    func fetchProfile(for userId: String) async throws -> UserProfile? {
        guard isConfigured else { return .mock }

        let data = try await request(path: "/profile")

        let row = try JSONDecoder.supabase.decode(ProfileRow.self, from: data)
        return row.toProfile()
    }

    func updateProfile(_ profile: UserProfile) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let updates: [String: Any?] = [
            "display_name": profile.displayName,
            "avatar_url": profile.avatarUrl,
        ]
        let body = try Self.jsonBody(updates)
        try await request(path: "/profile", method: "PATCH", body: body)
    }

    // MARK: - Social Graph

    func fetchFriendRatings(cursor: String? = nil) async throws -> FriendRestaurantRatingsPage {
        var components = URLComponents()
        components.path = "/v0/friend-ratings"
        components.queryItems = [URLQueryItem(name: "limit", value: "20")]
        if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
        let data = try await request(path: components.string ?? "/v0/friend-ratings")
        return try JSONDecoder().decode(FriendRestaurantRatingsPage.self, from: data)
    }

    func fetchOwnRestaurantRatings() async throws -> [OwnRestaurantRating] {
        let data = try await request(path: "/v0/friend-ratings/mine")
        return try JSONDecoder().decode([OwnRestaurantRating].self, from: data)
    }

    func fetchSavedFriendRatingIDs() async throws -> Set<UUID> {
        struct SavedReference: Decodable { let id: UUID }
        let data = try await request(path: "/v0/friend-ratings/saved")
        return Set(try JSONDecoder().decode([SavedReference].self, from: data).map(\.id))
    }

    func putRestaurantRating(placeID: UUID, stars: Double, eaten: Bool, shared: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["stars": stars, "eaten": eaten, "shared": shared])
        try await request(path: "/v0/friend-ratings/\(placeID)", method: "PUT", body: body)
    }

    func withdrawRestaurantRating(placeID: UUID) async throws {
        try await request(path: "/v0/friend-ratings/\(placeID)", method: "DELETE")
    }

    func saveFriendRestaurant(placeID: UUID) async throws -> Place {
        do {
            let data = try await request(path: "/v0/friend-ratings/\(placeID)/save", method: "POST", body: Data("{}".utf8))
            return try JSONDecoder.supabase.decode(PlaceRow.self, from: data).toPlace()
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

#if SAVVY_MAIN_APP
    func fetchPublicDiscovery(viewport: LivePublicDiscoveryViewport, cursor: String?) async throws -> LivePublicDiscoveryPage {
        try await fetchPublicDiscovery(viewport: viewport, cursor: cursor, venue: nil)
    }

    func fetchPublicDiscovery(viewport: LivePublicDiscoveryViewport, cursor: String?,
                              venue: LivePublicDiscoveryVenueKey?) async throws -> LivePublicDiscoveryPage {
        guard let path = Self.publicDiscoveryPostsPath(viewport: viewport, cursor: cursor, venue: venue) else {
            throw SupabaseError.invalidResponse("Invalid map bounds")
        }
        let data = try await request(path: path, additionalHeaders: LivePublicDiscoveryVenueKey.requestHeaders)
        guard data.count <= 6 * 1_024 * 1_024 else { throw SupabaseError.invalidResponse("Discovery response too large") }
        return try JSONDecoder().decode(LivePublicDiscoveryPage.self, from: data)
    }

    static func publicDiscoveryPostsPath(viewport: LivePublicDiscoveryViewport, cursor: String?,
                                         venue: LivePublicDiscoveryVenueKey?) -> String? {
        var components = URLComponents()
        components.path = "/v0/discovery/posts"
        components.queryItems = [URLQueryItem(name: "bbox", value: viewport.queryValue),
                                 URLQueryItem(name: "limit", value: "30")]
        if let venue {
            components.queryItems?.append(URLQueryItem(name: "provider", value: venue.provider))
            components.queryItems?.append(URLQueryItem(name: "placeID", value: venue.id))
        }
        if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
        // The backend query parser treats an unescaped plus as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.string
    }
#endif

    func queryAssistant(_ payload: SaveAssistantQueryRequest) async throws -> SaveAssistantQueryResponse {
        guard aiConsentCheck() else {
            throw SaveAIConsentError.consentRequired
        }
        let body = try JSONEncoder().encode(payload)
        let data: Data
        do {
            data = try await request(path: "/v0/assistant/query", method: "POST", body: body)
        } catch let error as SupabaseError {
            if let dailyLimit = SaveAssistantDailyLimitError.from(error) {
                throw dailyLimit
            }
            throw error
        }
        guard data.count <= 256 * 1_024 else {
            throw SupabaseError.invalidResponse("Assistant response too large")
        }
        return try JSONDecoder().decode(SaveAssistantQueryResponse.self, from: data)
    }

    func importGoogleMapsList(url rawURL: String) async throws -> SaveGoogleMapsListImportResponse {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SupabaseError.invalidResponse("Google Maps list URL is empty")
        }
        let body = try Self.jsonBody(["url": trimmed])
        let data = try await request(path: "/v0/import/google-maps-list", method: "POST", body: body)
        guard data.count <= 4 * 1_024 * 1_024 else {
            throw SupabaseError.invalidResponse("Google Maps list response too large")
        }
        return try JSONDecoder().decode(SaveGoogleMapsListImportResponse.self, from: data)
    }

    // Explicit follower posts, independent of the owner's private place memory.
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage {
        let path = Self.sharedPostsPath(base: mine ? "/v0/shared-posts/mine" : "/v0/shared-posts", filter: filter, cursor: cursor)
        return try JSONDecoder().decode(SharedPlacePostsPage.self, from: await request(path: path))
    }

    func fetchFriendReminderPage(cursor: String?) async throws -> SaveFriendReminderPage {
        let path = Self.sharedPostsPath(base: "/v0/shared-posts/reminders", filter: .all, cursor: cursor)
        return try JSONDecoder().decode(SaveFriendReminderPage.self, from: await request(path: path))
    }

    func fetchSharedPost(id: UUID) async throws -> SharedPlacePost {
        try JSONDecoder().decode(SharedPlacePost.self, from: await request(path: "/v0/shared-posts/\(id)"))
    }

    func fetchSharedPostPhoto(id: UUID, index: Int) async throws -> Data {
        try await request(path: "/v0/shared-posts/\(id)/photos/\(index)")
    }

    func fetchSocialProfileCounts() async throws -> SocialProfileCounts {
        try JSONDecoder().decode(SocialProfileCounts.self, from: await request(path: "/v0/social-profile"))
    }

    func fetchSharedPassport(authorID: String, filter: SharedPostFilter, cursor: String?) async throws -> SharedPassportPage {
        guard let author = authorID.urlPathEncoded else { throw SupabaseError.recordNotFound }
        let path = Self.sharedPostsPath(base: "/v0/passports/\(author)", filter: filter, cursor: cursor)
        return try JSONDecoder().decode(SharedPassportPage.self, from: await request(path: path))
    }

    func putSharedPost(id: UUID, draft: SharedPostDraft) async throws -> SharedPlacePost {
        guard draft.isValid else { throw SupabaseError.invalidResponse("Invalid post") }
        let body = try JSONEncoder().encode(draft)
        return try JSONDecoder().decode(SharedPlacePost.self, from: await request(path: "/v0/shared-posts/\(id)", method: "PUT", body: body))
    }

    func withdrawSharedPost(id: UUID) async throws {
        try await request(path: "/v0/shared-posts/\(id)", method: "DELETE")
    }

    func saveSharedPost(id: UUID) async throws -> Place {
        do {
            let data = try await request(path: "/v0/shared-posts/\(id)/save", method: "POST", body: Data("{}".utf8))
            return try JSONDecoder.supabase.decode(PlaceRow.self, from: data).toPlace()
        } catch {
            throw mappedSavedPlaceLimit(error)
        }
    }

    private func mappedSavedPlaceLimit(_ error: Error) -> Error {
        if error is SavePlaceLimitError { return error }
        if case .apiError(let status, let body) = error as? SupabaseError,
           let limit = SavePlaceLimitError.fromServerResponse(status: status, body: body) {
            return limit
        }
        return error
    }

    func fetchFollowers(cursor: String?) async throws -> SaveFollowedFriendsPage {
        var components = URLComponents()
        components.path = "/v0/followers"
        components.queryItems = [URLQueryItem(name: "limit", value: "50")]
        if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try JSONDecoder().decode(SaveFollowedFriendsPage.self, from: await request(path: components.string!))
    }

    static func sharedPostsPath(base: String, filter: SharedPostFilter, cursor: String?) -> String {
        var components = URLComponents()
        components.path = base
        components.queryItems = [URLQueryItem(name: "limit", value: "24"), URLQueryItem(name: "status", value: filter.rawValue)]
        if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
        return components.string ?? base
    }

    func fetchFollowedFriends(query: String, cursor: String?, limit: Int) async throws -> SaveFollowedFriendsPage {
        guard isConfigured else { return SaveFollowedFriendsPage(items: [], nextCursor: nil) }

        let path = Self.followedFriendsPath(query: query, cursor: cursor, limit: limit)
        let data = try await request(path: path)
        return try JSONDecoder.supabase.decode(SaveFollowedFriendsPage.self, from: data)
    }

    func followProfile(referralCode: String, lens: SaveSocialLens, source: SaveFollowSource) async throws {
        try await followProfile(
            target: SaveReferralTarget(referralCode: referralCode, handle: nil, lens: lens),
            source: source
        )
    }

    func followProfile(target: SaveReferralTarget, source: SaveFollowSource) async throws {
        guard isConfigured else { return }
        guard target.isValid else { throw SupabaseError.recordNotFound }

        let body = try Self.jsonBody([
            "referral_code": target.referralCode,
            "handle": target.handle,
            "lens": target.lens.rawValue,
            "source": source.rawValue,
        ])
        try await request(path: "/follows", method: "POST", body: body)
    }

    func unfollowProfile(followId: String) async throws {
        guard isConfigured else { return }
        guard let encodedId = followId.urlPathEncoded else { throw SupabaseError.recordNotFound }
        try await request(path: "/v0/follows/\(encodedId)", method: "DELETE")
    }

    static func followedFriendsPath(query: String, cursor: String?, limit: Int) -> String {
        var components = URLComponents()
        components.path = "/v0/follows"
        var queryItems = [URLQueryItem(name: "limit", value: String(max(1, min(50, limit))))]
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedQuery.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: normalizedQuery))
        }
        if let cursor = cursor?.trimmingCharacters(in: .whitespacesAndNewlines), !cursor.isEmpty {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = queryItems
        return components.string ?? "/v0/follows?limit=\(max(1, min(50, limit)))"
    }

    func fetchReferralProfile(target: SaveReferralTarget) async throws -> SaveReferralProfile {
        guard isConfigured else { throw SupabaseError.notConfigured }
        guard target.isValid else { throw SupabaseError.recordNotFound }

        let path: String
        if let code = target.referralCode?.urlPathEncoded {
            path = "/referrals/\(code)"
        } else if let handle = target.handle?.urlQueryEncoded {
            path = "/referrals?handle=\(handle)"
        } else {
            throw SupabaseError.recordNotFound
        }

        let data = try await request(path: path, requiresAuth: false)
        let row = try JSONDecoder.supabase.decode(ReferralProfileRow.self, from: data)
        return row.toProfile()
    }

    // MARK: - Collaborative Lists

    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/v0/lists")
        return try JSONDecoder.supabase.decode([SaveCollaborativeListServerRow].self, from: data)
    }

    /// Accepts the client-generated list uuid so offline-first creates stay
    /// idempotent: replays of the same id return the existing row.
    /// Throws `.notConfigured` (instead of the usual write no-op) because
    /// callers use success to flip a list to `serverBacked`.
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try JSONEncoder.supabase.encode(CollaborativeListCreateBody(
            id: id.uuidString.lowercased(),
            title: title,
            note: note
        ))
        try await request(path: "/v0/lists", method: "POST", body: body)
    }

    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws {
        guard isConfigured else { return }

        let body = try JSONEncoder.supabase.encode(CollaborativeListItemCreateBody(payload: payload))
        try await request(path: "/v0/lists/\(listID.uuidString.lowercased())/items", method: "POST", body: body)
    }

    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL) {
        guard isConfigured else { throw SupabaseError.notConfigured }

        // Share codes grant viewer or editor only; the owner role can never be
        // handed out via link, so an owner-role request downgrades to editor.
        let grantRole = role.canEdit ? SaveListRole.editor : .viewer
        let body = try Self.jsonBody(["role": grantRole.rawValue])
        let data = try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/share-codes",
            method: "POST",
            body: body
        )
        let row = try JSONDecoder.supabase.decode(ListShareCodeRow.self, from: data)
        guard let url = URL(string: row.url) else {
            throw SupabaseError.invalidResponse("Savvy returned an invalid list share link")
        }
        return (row.code, url)
    }

    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(["code": code])
        let data = try await request(path: "/v0/list-joins", method: "POST", body: body)
        return try JSONDecoder.supabase.decode(SaveCollaborativeListServerRow.self, from: data)
    }

    /// Member roster for a server-backed list (`GET /v0/lists/:id/members`,
    /// member-only). Degrades to empty when the API is unconfigured so the
    /// manage UI never throws on local-only builds.
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/v0/lists/\(listID.uuidString.lowercased())/members")
        return try JSONDecoder.supabase.decode([SaveListMemberRow].self, from: data)
    }

    /// Removes a member (owner removing others) or leaves the list (non-owner
    /// removing self). `DELETE /v0/lists/:id/members/:memberUserId` → 204.
    func removeListMember(listID: UUID, userID: String) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }
        guard let encodedUserID = userID.urlPathEncoded else { throw SupabaseError.recordNotFound }

        try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/members/\(encodedUserID)",
            method: "DELETE"
        )
    }

    /// Active share codes for a list (`GET /v0/lists/:id/share-codes`,
    /// owner only). Degrades to empty when the API is unconfigured.
    func fetchListShareCodes(listID: UUID) async throws -> [SaveListShareCodeInfoRow] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/v0/lists/\(listID.uuidString.lowercased())/share-codes")
        return try JSONDecoder.supabase.decode([SaveListShareCodeInfoRow].self, from: data)
    }

    /// Revokes one share code (`DELETE /v0/lists/:id/share-codes/:code` → 204,
    /// owner only). Existing members keep their access.
    func revokeListShareCode(listID: UUID, code: String) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }
        guard let encodedCode = code.urlPathEncoded else { throw SupabaseError.recordNotFound }

        try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/share-codes/\(encodedCode)",
            method: "DELETE"
        )
    }

    /// Toggles the caller's heart vote on a collaborative list item
    /// (`POST /v0/lists/:id/items/:itemId/vote` with `{ "toggle": true }`).
    func toggleListItemVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let body = try Self.jsonBody(["toggle": true])
        let data = try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/items/\(itemID.uuidString.lowercased())/vote",
            method: "POST",
            body: body
        )
        return try JSONDecoder.supabase.decode(SaveListItemVoteResponse.self, from: data)
    }

    /// Deletes a collaborative list item (`DELETE /v0/lists/:id/items/:itemId` → 204).
    /// Allowed only for the list owner or the item's `added_by` author.
    func deleteCollaborativeListItem(listID: UUID, itemID: UUID) async throws {
        guard isConfigured else { throw SupabaseError.notConfigured }

        try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/items/\(itemID.uuidString.lowercased())",
            method: "DELETE"
        )
    }

    /// Clones collaborative list items into the caller's personal map
    /// (`POST /v0/lists/:id/clone-to-my-map`), respecting the 15-place free cap.
    func cloneCollaborativeListToMyMap(listID: UUID, itemIDs: [UUID]? = nil) async throws -> SaveListCloneToMyMapResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }

        var payload: [String: Any] = [:]
        if let itemIDs, !itemIDs.isEmpty {
            payload["item_ids"] = itemIDs.map { $0.uuidString.lowercased() }
        }
        let body = try Self.jsonBody(payload)
        let data = try await request(
            path: "/v0/lists/\(listID.uuidString.lowercased())/clone-to-my-map",
            method: "POST",
            body: body
        )
        return try JSONDecoder.supabase.decode(SaveListCloneToMyMapResponse.self, from: data)
    }

    // MARK: - Async Share Extension Jobs & Push Tokens

    /// Fetches status and candidates for an owner-scoped async Share Extension job
    /// (`GET /v0/share-extension/async-jobs/:id`).
    func fetchShareAsyncJob(jobId: String) async throws -> ShareAsyncJobStatusResponse {
        guard isConfigured else { throw SupabaseError.notConfigured }
        guard let normalized = UUID(uuidString: jobId.trimmingCharacters(in: .whitespacesAndNewlines))?.uuidString.lowercased() else {
            throw SupabaseError.recordNotFound
        }
        let data = try await request(path: "/v0/share-extension/async-jobs/\(normalized)")
        return try JSONDecoder.supabase.decode(ShareAsyncJobStatusResponse.self, from: data)
    }

    /// Registers an APNs device token for the authenticated user (`POST /v0/devices/push-token`).
    func registerDevicePushToken(
        _ deviceToken: String,
        platform: String = "ios",
        environment: String
    ) async throws {
        guard isConfigured else { return }
        let trimmed = deviceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let body = try Self.jsonBody([
            "device_token": trimmed,
            "platform": platform,
            "environment": environment,
        ])
        _ = try await request(path: "/v0/devices/push-token", method: "POST", body: body)
    }

    /// Removes an APNs device token on sign-out (`DELETE /v0/devices/push-token`).
    func unregisterDevicePushToken(_ deviceToken: String) async throws {
        guard isConfigured else { return }
        let trimmed = deviceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let body = try Self.jsonBody(["device_token": trimmed])
        _ = try await request(path: "/v0/devices/push-token", method: "DELETE", body: body)
    }

    /// Mints (first call) or returns the caller's own referral code + URL.
    func fetchMyReferral() async throws -> (code: String, url: URL) {
        guard isConfigured else { throw SupabaseError.notConfigured }

        let data = try await request(path: "/v0/me/referral")
        let row = try JSONDecoder.supabase.decode(MyReferralRow.self, from: data)
        guard let url = URL(string: row.url) else {
            throw SupabaseError.invalidResponse("Savvy returned an invalid referral link")
        }
        return (row.code, url)
    }

    func fetchSocialSignals(lens: SaveSocialLens) async throws -> [Place] {
        guard isConfigured else { return [] }

        let data = try await request(path: "/social/signals?lens=\(lens.rawValue)&limit=60")
        let rows = try JSONDecoder.supabase.decode([PlaceRow].self, from: data)
        return rows.map { $0.toPlace() }
    }

#if DEBUG
    /// Raw authenticated GET for the vault-export debug rail. Returns the
    /// verbatim response body so exported files stay a faithful snapshot.
    func debugRawGET(path: String) async throws -> Data {
        try await request(path: path)
    }

    /// Same, but against an explicit base URL. Exists so the legacy-migration
    /// rail can read the pre-rebuild backend with the same live session token,
    /// which never leaves the process.
    func debugRawGET(path: String, baseURL: String) async throws -> Data {
        let (data, _) = try await requestWithResponse(path: path, baseURLOverride: baseURL)
        return data
    }

    /// Raw authenticated POST used by the legacy-migration rail to replay
    /// records into the current backend. The server re-derives ownership from
    /// the token, so a replayed body cannot write into another account.
    func debugRawPOST(path: String, body: Data) async throws -> Data {
        try await request(path: path, method: "POST", body: body)
    }
#endif

    // MARK: - HTTP

    @discardableResult
    private func request(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        requiresAuth: Bool = true,
        additionalHeaders: [String: String] = [:],
        accountDeletionSession: (generation: Int, owner: String)? = nil
    ) async throws -> Data {
#if DEBUG && targetEnvironment(simulator) && SAVVY_MAIN_APP
        // Echo the serialized request only in the isolated, offline first-use UI test.
        if path == "/v0/assistant/query",
           self === SupabaseService.shared,
           SaveAIConsentStore.usesIsolatedUITestConsent,
           aiConsentCheck() {
            guard method == "POST", let body else { throw SupabaseError.notConfigured }
            let query = try JSONDecoder().decode(SaveAssistantQueryRequest.self, from: body).query
            let defaults = ReviewDemoStorage.defaults
            let count = defaults.integer(forKey: "assistantRequestCount") + 1
            defaults.set(count, forKey: "assistantRequestCount")
            return try Self.jsonBody([
                "answer": "Offline request \(count): \(query)", "matchedPlaceIds": [String](), "mode": "fallback"
            ])
        }
#endif
        let (data, _) = try await requestWithResponse(
            path: path,
            method: method,
            body: body,
            requiresAuth: requiresAuth,
            additionalHeaders: additionalHeaders,
            accountDeletionSession: accountDeletionSession
        )
        return data
    }

    private func requestWithResponse(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        requiresAuth: Bool = true,
        additionalHeaders: [String: String] = [:],
        baseURLOverride: String? = nil,
        accountDeletionSession: (generation: Int, owner: String)? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let isSocialRequest = ["/v0/friend-ratings", "/v0/shared-posts", "/v0/passports", "/v0/social-profile", "/v0/follows", "/v0/followers", "/v0/discovery/posts"].contains { path.hasPrefix($0) }
        let isAssistantRequest = path == "/v0/assistant/query"
        let isGoogleMapsListImport = path == "/v0/import/google-maps-list"
        let sessionBound = isSocialRequest || isAssistantRequest || isGoogleMapsListImport || path.hasPrefix("/v0/analysis")
            || path.hasPrefix("/v0/entitlements/") || path == "/v0/usage/quota" || path.hasPrefix("/v0/referrals/")
        let friendSession: (Int, String?)?
        if accountDeletionSession != nil {
            // A successful deletion must still reach owner-scoped local cleanup
            // after the account changes while the response is in flight.
            friendSession = nil
        } else if let importing = SAVEPendingImportSessionScope.current {
            friendSession = (importing.generation, importing.owner)
        } else {
            friendSession = sessionBound
                ? await MainActor.run { (PrivyAuthService.shared.sessionGeneration, PrivyAuthService.shared.currentUserId) } : nil
        }
        guard let base = baseURLOverride ?? apiBaseURL else { throw SupabaseError.notConfigured }

        guard let url = URL(string: "\(base)\(path)") else {
            throw SupabaseError.notConfigured
        }

        var request = URLRequest(url: url)
        if isSocialRequest || isAssistantRequest || isGoogleMapsListImport { request.cachePolicy = .reloadIgnoringLocalCacheData }
        request.httpMethod = method
        if isAssistantRequest || isGoogleMapsListImport { request.timeoutInterval = 25 }
        if path.hasPrefix("/v0/analysis") {
            request.timeoutInterval = path.hasSuffix("/extract-place-clues")
                ? Self.extractPlaceCluesTimeoutSeconds
                : 8
        }
        // Strict timeout nesting invariant:
        // backend inner (<=45s) < client HTTP (50s / 55s) < UI outer (65s).
        if path.hasPrefix("/memory/captures/"), path.hasSuffix("/search-recovery") {
            request.timeoutInterval = Self.searchRecoveryTimeoutSeconds
        }
        request.setValue(SAVEAnalysisScope.current?.id.uuidString, forHTTPHeaderField: "x-save-analysis-id")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in additionalHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if requiresAuth {
            do {
                request.setValue("Bearer \(try await privyAccessToken())", forHTTPHeaderField: "Authorization")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw SupabaseError.notAuthenticated
            }
        }

        if let accountDeletionSession {
            let stillCurrent = await MainActor.run {
                PrivyAuthService.shared.sessionGeneration == accountDeletionSession.generation
                    && PrivyAuthService.shared.currentUserId == accountDeletionSession.owner
            }
            guard stillCurrent else { throw CancellationError() }
            try Task.checkCancellation()
        }

        if let friendSession {
            let stillCurrent = await MainActor.run { PrivyAuthService.shared.sessionGeneration == friendSession.0 && PrivyAuthService.shared.currentUserId == friendSession.1 }
            guard stillCurrent else { throw CancellationError() }
            try Task.checkCancellation()
        }
        if let body { request.httpBody = body }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled {
                throw CancellationError()
            }
            throw SupabaseError.networkError(error)
        }

        if let friendSession {
            let stillCurrent = await MainActor.run { PrivyAuthService.shared.sessionGeneration == friendSession.0 && PrivyAuthService.shared.currentUserId == friendSession.1 }
            guard stillCurrent else { throw CancellationError() }
            try Task.checkCancellation()
        }

        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError.invalidResponse("Savvy returned a non-HTTP response")
        }
        if !(200..<300).contains(http.statusCode) {
            if SAVEAnalysisError.isControlDenial(data) {
                await SAVEAnalysisScope.current?.markDenied()
                throw SAVEAnalysisError.denied
            }
            let body = String(data: data, encoding: .utf8) ?? ""
            throw Self.httpError(statusCode: http.statusCode, body: body)
        }

        return (data, http)
    }

    @MainActor
    private func privyAccessToken() async throws -> String {
        if let accessTokenProvider { return try await accessTokenProvider() }
        return try await PrivyAuthService.shared.accessToken()
    }

    private static func jsonBody(_ values: [String: Any?]) throws -> Data {
        let object = values.mapValues { $0 ?? NSNull() }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private static func normalizedOptionalString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func assignChangedOptional<Value: Equatable>(
        _ key: String,
        _ current: Value?,
        previous: Value?,
        hasPrevious: Bool,
        into updates: inout [String: Any?]
    ) {
        if !hasPrevious {
            if let current {
                updates[key] = current
            }
            return
        }
        if current != previous {
            updates[key] = current ?? NSNull()
        }
    }
}

// MARK: - Row DTOs (snake_case ↔ Swift models)

struct VerifiedPlaceClaim: Codable, Identifiable, Equatable {
    let claimId: UUID
    let placeId: UUID
    let claimType: String
    let claim: String
    let agentUsableSummary: String
    let author: VerifiedPlaceClaimAuthor
    let proofLevel: String
    let confidence: Double
    let visibility: String
    let evidenceSummary: [String]
    let evidenceRefs: [String]?
    let observedAt: String?
    let expiresOrStaleAfter: String?
    let createdAt: String?

    var id: UUID { claimId }

    enum CodingKeys: String, CodingKey {
        case claimId = "claim_id"
        case placeId = "place_id"
        case claimType = "claim_type"
        case claim
        case agentUsableSummary = "agent_usable_summary"
        case author
        case proofLevel = "proof_level"
        case confidence
        case visibility
        case evidenceSummary = "evidence_summary"
        case evidenceRefs = "evidence_refs"
        case observedAt = "observed_at"
        case expiresOrStaleAfter = "expires_or_stale_after"
        case createdAt = "created_at"
    }
}

struct VerifiedPlaceClaimAuthor: Codable, Equatable {
    let authorType: String
    let publicHandle: String?
    let relationship: String

    enum CodingKeys: String, CodingKey {
        case authorType = "author_type"
        case publicHandle = "public_handle"
        case relationship
    }
}

struct VerifiedPlaceClaimDraft: Equatable {
    var claimType: String
    var claim: String
    var agentUsableSummary: String?
    var proofLevel: String
    var evidenceRefs: [String]
    var visibility: String
    var confidence: Double
    var context: [String: Any]
    var ratings: [String: Any]
    var observedAt: String?
    var expiresOrStaleAfter: String?

    var body: [String: Any?] {
        [
            "claim_type": claimType,
            "claim": claim,
            "agent_usable_summary": agentUsableSummary,
            "proof_level": proofLevel,
            "evidence_refs": evidenceRefs,
            "visibility": visibility,
            "confidence": confidence,
            "context": context,
            "ratings": ratings,
            "observed_at": observedAt,
            "expires_or_stale_after": expiresOrStaleAfter,
        ]
    }

    static func == (lhs: VerifiedPlaceClaimDraft, rhs: VerifiedPlaceClaimDraft) -> Bool {
        lhs.claimType == rhs.claimType &&
            lhs.claim == rhs.claim &&
            lhs.agentUsableSummary == rhs.agentUsableSummary &&
            lhs.proofLevel == rhs.proofLevel &&
            lhs.evidenceRefs == rhs.evidenceRefs &&
            lhs.visibility == rhs.visibility &&
            lhs.confidence == rhs.confidence &&
            lhs.observedAt == rhs.observedAt &&
            lhs.expiresOrStaleAfter == rhs.expiresOrStaleAfter
    }
}

private struct VerifiedPlaceClaimsResponse: Codable {
    let place_id: UUID
    let claims: [VerifiedPlaceClaim]
}

struct PlaceTrustSummaryResponse: Codable, Equatable {
    let placeId: UUID
    let trustSummary: PlaceTrustSummary
    let agentAnswer: String

    enum CodingKeys: String, CodingKey {
        case placeId = "place_id"
        case trustSummary = "trust_summary"
        case agentAnswer = "agent_answer"
    }
}

struct PlaceTrustSummary: Codable, Equatable {
    let verifiedClaimCount: Int
    let receiptBackedCount: Int
    let friendVerifiedCount: Int
    let lastObservedAt: String?
    let strongestProofLevel: String
    let confidence: Double
    let reputation: ClaimReputationSummary?
    let recommendedUse: [String]
    let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case verifiedClaimCount = "verified_claim_count"
        case receiptBackedCount = "receipt_backed_count"
        case friendVerifiedCount = "friend_verified_count"
        case lastObservedAt = "last_observed_at"
        case strongestProofLevel = "strongest_proof_level"
        case confidence
        case reputation
        case recommendedUse = "recommended_use"
        case warnings
    }
}

struct ClaimReputationSummary: Codable, Equatable {
    let usageCount: Int
    let acceptedCount: Int
    let score: Double

    enum CodingKeys: String, CodingKey {
        case usageCount = "usage_count"
        case acceptedCount = "accepted_count"
        case score
    }
}

struct MaatPlaceAnalysisResponse: Codable, Equatable {
    let placeId: UUID
    let capability: String
    let status: String
    let title: String
    let summary: String
    let verdict: String
    let confidence: Double
    let strongestProofLevel: String
    let citedClaimIds: [UUID]
    let citedEvidence: [String]
    let warnings: [String]
    let nextActions: [String]
    let restaurantDetails: MaatRestaurantDetails?
    let analysisReceipt: MaatPlaceAnalysisReceipt

    enum CodingKeys: String, CodingKey {
        case placeId = "place_id"
        case capability
        case status
        case title
        case summary
        case verdict
        case confidence
        case strongestProofLevel = "strongest_proof_level"
        case citedClaimIds = "cited_claim_ids"
        case citedEvidence = "cited_evidence"
        case warnings
        case nextActions = "next_actions"
        case restaurantDetails = "restaurant_details"
        case analysisReceipt = "analysis_receipt"
    }
}

struct MaatRestaurantDetails: Codable, Equatable {
    let platformScores: [MaatPlatformScore]
    let mustTry: [MaatDishRecommendation]
    let warnings: [String]
    let criticalReviews: [MaatCriticalReview]
    let priceRange: String?
    let avgCost: String?
    let bestFor: [String]
    let cuisine: String?
    let ambiance: String?
    let serviceRating: String?
    let reservationTips: String?
    let parking: String?
    let evidenceGaps: [String]

    enum CodingKeys: String, CodingKey {
        case platformScores = "platform_scores"
        case mustTry = "must_try"
        case warnings
        case criticalReviews = "critical_reviews"
        case priceRange = "price_range"
        case avgCost = "avg_cost"
        case bestFor = "best_for"
        case cuisine
        case ambiance
        case serviceRating = "service_rating"
        case reservationTips = "reservation_tips"
        case parking
        case evidenceGaps = "evidence_gaps"
    }
}

struct MaatPlatformScore: Codable, Equatable {
    let platform: String
    let score: Double
    let source: String?
}

struct MaatDishRecommendation: Codable, Equatable {
    let name: String
    let description: String?
    let price: String?
    let evidence: String?
}

struct MaatCriticalReview: Codable, Equatable {
    let issue: String
    let source: String?
    let frequency: String?
}

struct MaatPlaceAnalysisReceipt: Codable, Equatable {
    let inputScope: String
    let placeId: UUID
    let claimCount: Int
    let citedClaimCount: Int
    let includesPrivateClaimSummaries: Bool
    let rawPrivateEvidenceIncluded: Bool
    let wholeMapUsed: Bool
    let publicWebUsed: Bool
    let modelUsed: Bool

    enum CodingKeys: String, CodingKey {
        case inputScope = "input_scope"
        case placeId = "place_id"
        case claimCount = "claim_count"
        case citedClaimCount = "cited_claim_count"
        case includesPrivateClaimSummaries = "includes_private_claim_summaries"
        case rawPrivateEvidenceIncluded = "raw_private_evidence_included"
        case wholeMapUsed = "whole_map_used"
        case publicWebUsed = "public_web_used"
        case modelUsed = "model_used"
    }
}

struct ClaimRecommendationRequest: Equatable {
    var intent: String
    var constraints: [String]
    var proofLevelMin: String
    var limit: Int

    var body: [String: Any?] {
        [
            "intent": intent,
            "constraints": constraints,
            "proof_level_min": proofLevelMin,
            "limit": limit,
        ]
    }
}

struct ClaimRecommendationResponse: Codable, Equatable {
    let results: [ClaimRecommendationResult]
    let retrievalReceipt: ClaimRetrievalReceipt
    let agentShackReceiptEnvelope: AgentShackReceiptEnvelope?

    static let empty = ClaimRecommendationResponse(
        results: [],
        retrievalReceipt: ClaimRetrievalReceipt(used: [], skipped: [], publicWebUsed: false),
        agentShackReceiptEnvelope: nil
    )

    enum CodingKeys: String, CodingKey {
        case results
        case retrievalReceipt = "retrieval_receipt"
        case agentShackReceiptEnvelope = "agent_shack_receipt_envelope"
    }
}

struct ClaimRecommendationResult: Codable, Identifiable, Equatable {
    let placeId: UUID
    let name: String
    let why: String
    let proofLevel: String
    let confidence: Double
    let supportingClaims: [UUID]
    let warnings: [String]
    let nextActions: [String]

    var id: UUID { placeId }

    enum CodingKeys: String, CodingKey {
        case placeId = "place_id"
        case name
        case why
        case proofLevel = "proof_level"
        case confidence
        case supportingClaims = "supporting_claims"
        case warnings
        case nextActions = "next_actions"
    }
}

struct ClaimRetrievalReceipt: Codable, Equatable {
    let used: [String]
    let skipped: [String]
    let publicWebUsed: Bool

    enum CodingKeys: String, CodingKey {
        case used
        case skipped
        case publicWebUsed = "public_web_used"
    }
}

struct AgentShackReceiptEnvelope: Codable, Equatable {
    let product: String
    let receiptType: String
    let userId: String
    let agentId: String
    let capability: String
    let inputHash: String
    let outputHash: String
    let privatePayloadRef: String
    let publicSummary: RecommendationAnalysisPublicSummary
    let preferenceSignals: [String]
    let evaluatorVerdict: String
    let settlementState: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case product
        case receiptType = "receipt_type"
        case userId = "user_id"
        case agentId = "agent_id"
        case capability
        case inputHash = "input_hash"
        case outputHash = "output_hash"
        case privatePayloadRef = "private_payload_ref"
        case publicSummary = "public_summary"
        case preferenceSignals = "preference_signals"
        case evaluatorVerdict = "evaluator_verdict"
        case settlementState = "settlement_state"
        case createdAt = "created_at"
    }
}

struct RecommendationAnalysisPublicSummary: Codable, Equatable {
    let summary: String
    let capability: String
    let resultCount: Int
    let savedResultCount: Int
    let publicResultCount: Int
    let proofLevelMin: String?
    let publicWebUsed: Bool

    enum CodingKeys: String, CodingKey {
        case summary
        case capability
        case resultCount = "result_count"
        case savedResultCount = "saved_result_count"
        case publicResultCount = "public_result_count"
        case proofLevelMin = "proof_level_min"
        case publicWebUsed = "public_web_used"
    }
}

struct SaveMemoryPreference: Codable, Identifiable, Equatable, Sendable {
    enum Polarity: String, Codable, CaseIterable, Sendable { case like, dislike, constraint }
    enum Source: String, Codable, Sendable { case explicit, inferred }
    enum Status: String, Codable, Sendable { case proposed, active, corrected, removed }

    let id: UUID
    let preferenceType: String
    let normalizedValue: String
    let context: String
    let polarity: Polarity
    let source: Source
    let evidenceRefs: [String]
    let evidenceCount: Int
    let confidence: Double
    let status: Status
    let correctedFromId: UUID?
    let createdAt: Date
    let updatedAt: Date

    var isActiveForRanking: Bool { status == .active }

    enum CodingKeys: String, CodingKey {
        case id
        case preferenceType = "preference_type"
        case normalizedValue = "normalized_value"
        case context, polarity, source
        case evidenceRefs = "evidence_refs"
        case evidenceCount = "evidence_count"
        case confidence, status
        case correctedFromId = "corrected_from_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct SaveMemoryPreferenceDraft: Codable, Equatable, Sendable {
    var preferenceType: String
    var normalizedValue: String
    var context: String = "general"
    var polarity: SaveMemoryPreference.Polarity
    var source: SaveMemoryPreference.Source = .explicit
    var evidenceRefs: [String] = []
    var evidenceCount: Int = 0
    var confidence: Double = 1
    var status: SaveMemoryPreference.Status = .active

    enum CodingKeys: String, CodingKey {
        case preferenceType = "preference_type"
        case normalizedValue = "normalized_value"
        case context, polarity, source
        case evidenceRefs = "evidence_refs"
        case evidenceCount = "evidence_count"
        case confidence, status
    }
}

extension Notification.Name {
    static let saveMemoryPreferencesDidChange = Notification.Name("saveMemoryPreferencesDidChange")
}

struct SaveRecommendationAnalysisReceipt: Codable, Identifiable, Equatable {
    let id: UUID
    let envelope: AgentShackReceiptEnvelope
    let fullPayloadJSON: String

    var agentShackProjection: AgentShackReceiptEnvelope { envelope }

    enum CodingKeys: String, CodingKey {
        case id
        case envelope
        case fullPayloadJSON = "full_payload_json"
    }
}

struct PublicPlaceCard: Codable, Identifiable, Equatable {
    let cardId: UUID
    let title: String
    let place: PublicPlaceCardPlace
    let summary: String
    let publicClaims: [VerifiedPlaceClaim]
    let trustSummary: PlaceTrustSummary
    let agentActions: [String]

    var id: UUID { cardId }

    enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case title
        case place
        case summary
        case publicClaims = "public_claims"
        case trustSummary = "trust_summary"
        case agentActions = "agent_actions"
    }
}

struct PublicPlaceCardPlace: Codable, Equatable {
    let id: UUID
    let name: String
    let city: String
    let address: String
    let category: String?
}

struct ClaimUsageReceiptDraft: Equatable {
    var claimId: UUID
    var consumerAgentId: String
    var action: String
    var outcome: String

    var body: [String: Any?] {
        [
            "claim_id": claimId.uuidString,
            "consumer_agent_id": consumerAgentId,
            "action": action,
            "outcome": outcome,
        ]
    }
}

struct ClaimUsageReceipt: Codable, Identifiable, Equatable {
    let id: UUID
    let claimId: UUID
    let placeId: UUID
    let consumerAgentId: String
    let consumerUserId: String?
    let action: String
    let outcome: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case claimId = "claim_id"
        case placeId = "place_id"
        case consumerAgentId = "consumer_agent_id"
        case consumerUserId = "consumer_user_id"
        case action
        case outcome
        case createdAt = "created_at"
    }
}

struct PlaceRecoveryWorkOrder: Codable, Identifiable, Equatable {
    let id: UUID
    let workflowId: String
    let listingId: String
    let intent: String
    let inputType: String
    let inputRef: String?
    let sourceURL: String?
    let evaluatorPolicyId: String
    let settlementMode: String
    let status: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case workflowId = "workflow_id"
        case listingId = "listing_id"
        case intent
        case inputType = "input_type"
        case inputRef = "input_ref"
        case sourceURL = "source_url"
        case evaluatorPolicyId = "evaluator_policy_id"
        case settlementMode = "settlement_mode"
        case status
        case createdAt = "created_at"
    }
}

struct PlaceRecoveryWorkflowRun: Codable, Identifiable, Equatable {
    let id: UUID
    let workOrderId: UUID?
    let workflowId: String
    let listingId: String
    let sourceURL: String?
    let sourceType: String
    let status: String
    let resultType: String?
    let confidence: Double?
    let evidenceTier: String
    let resultEvidenceRefs: [String]
    let resultCandidateRefs: [String]
    let creditReserved: Int
    let creditSettlement: String
    let receiptId: UUID?
    let createdAt: String?
    let completedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case workOrderId = "work_order_id"
        case workflowId = "workflow_id"
        case listingId = "listing_id"
        case sourceURL = "source_url"
        case sourceType = "source_type"
        case status
        case resultType = "result_type"
        case confidence
        case evidenceTier = "evidence_tier"
        case resultEvidenceRefs = "result_evidence_refs"
        case resultCandidateRefs = "result_candidate_refs"
        case creditReserved = "credit_reserved"
        case creditSettlement = "credit_settlement"
        case receiptId = "receipt_id"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }
}

struct PlaceRecoveryResultDraft: Equatable {
    var resultType: String
    var evidenceTier: String
    var confidence: Double
    var evidenceRefs: [String]
    var candidateRefs: [String]
    var technicalFailure: Bool
    var failureCode: String? = nil
    var failedStep: String? = nil
    var retryable: Bool? = nil

    var body: [String: Any?] {
        [
            "result_type": resultType,
            "evidence_tier": evidenceTier,
            "confidence": confidence,
            "evidence_refs": evidenceRefs,
            "candidate_refs": candidateRefs,
            "technical_failure": technicalFailure,
            "failure_code": failureCode,
            "failed_step": failedStep,
            "retryable": retryable,
        ]
    }
}

struct PlaceRecoveryDecisionDraft: Equatable {
    var action: String
    var candidateId: UUID? = nil
    var finalPlaceId: UUID? = nil
    var finalPlace: Place? = nil
    var reasonCode: String? = nil
    var editedPayload: [String: Any]
    var reason: String?

    var body: [String: Any?] {
        var payload: [String: Any?] = [
            "action": action,
            "candidate_id": candidateId?.uuidString,
            "final_place_id": finalPlaceId?.uuidString,
            "reason_code": reasonCode,
            "edited_payload": editedPayload,
            "reason": reason,
        ]
        if let finalPlacePayload {
            payload["final_place"] = finalPlacePayload
        }
        return payload
    }

    static func == (lhs: PlaceRecoveryDecisionDraft, rhs: PlaceRecoveryDecisionDraft) -> Bool {
        lhs.action == rhs.action
            && lhs.candidateId == rhs.candidateId
            && lhs.finalPlaceId == rhs.finalPlaceId
            && lhs.finalPlace == rhs.finalPlace
            && lhs.reasonCode == rhs.reasonCode
            && lhs.reason == rhs.reason
    }

    private var finalPlacePayload: [String: Any]? {
        guard let finalPlace else { return nil }
        var payload: [String: Any] = [
            "id": finalPlace.id.uuidString,
            "name": finalPlace.name,
            "address": finalPlace.address,
            "latitude": finalPlace.latitude,
            "longitude": finalPlace.longitude,
            "category": finalPlace.category.rawValue,
            "status": finalPlace.status.rawValue,
            "source_platform": finalPlace.sourcePlatform.rawValue,
            "created_at": SupabaseDateCoding.isoString(from: finalPlace.createdAt),
        ]
        if let value = finalPlace.googlePlaceId { payload["google_place_id"] = value }
        if let value = finalPlace.rating { payload["rating"] = value }
        if let value = finalPlace.note { payload["note"] = value }
        if let value = finalPlace.sourceUrl { payload["source_url"] = value }
        if let value = finalPlace.coordinateSystem { payload["coordinate_system"] = value.rawValue }
        if let value = finalPlace.locationProvider { payload["location_provider"] = value.rawValue }
        if let value = finalPlace.providerPlaceId { payload["provider_place_id"] = value }
        if let value = finalPlace.confirmableProviderMapUrl { payload["provider_map_url"] = value }
        if let value = GooglePlacesPhotoURL.persistableString(finalPlace.sourceImageUrl) {
            payload["source_image_url"] = value
        }
        // `business_photo_urls` is retired; do not send session photo URLs.
        if let value = finalPlace.extractedDishes { payload["extracted_dishes"] = value }
        if let value = finalPlace.priceRange { payload["price_range"] = value }
        if let value = finalPlace.recommender { payload["recommender"] = value }
        if let value = finalPlace.googleRating { payload["google_rating"] = value }
        if let value = finalPlace.googlePriceLevel { payload["google_price_level"] = value }
        if let value = finalPlace.openingHours { payload["opening_hours"] = value }
        if let meta = finalPlace.memoryMetaForPersistence(),
           !meta.isEmpty,
           let encoded = try? meta.jsonObject() {
            payload["memory_meta"] = encoded
        }
        return payload
    }
}

struct PlaceRecoveryDecisionReceiptResponse: Codable, Equatable {
    let run: PlaceRecoveryWorkflowRun
    let receipt: WorkflowReceipt
}

struct PlaceRecoveryResultResponse: Codable, Equatable {
    let run: PlaceRecoveryWorkflowRun
    let receipt: WorkflowReceipt
}

struct WorkflowReceipt: Codable, Identifiable, Equatable {
    let id: UUID
    let runId: UUID
    let workflowId: String
    let verdict: String
    let settlement: String
    let evaluatorSummary: String
    let evidenceRefs: [String]
    let candidateRefs: [String]
    let receiptHash: String
    let anchorStatus: String
    let privateURL: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case runId = "run_id"
        case workflowId = "workflow_id"
        case verdict
        case settlement
        case evaluatorSummary = "evaluator_summary"
        case evidenceRefs = "evidence_refs"
        case candidateRefs = "candidate_refs"
        case receiptHash = "receipt_hash"
        case anchorStatus = "anchor_status"
        case privateURL = "private_url"
        case createdAt = "created_at"
    }
}

struct FriendSharedPlaceSaveResult {
    enum Outcome: String {
        case saved
        case alreadySaved = "already_saved"
    }

    let place: Place
    let outcome: Outcome

    var isDuplicate: Bool { outcome == .alreadySaved }
}

private struct FriendSharedPlaceSaveResponse: Decodable {
    let place: PlaceRow
    let outcome: String
}

private struct PlaceRow: Codable {
    let id: UUID
    let user_id: String
    let name: String
    let address: String
    let city: String?
    let latitude: Double
    let longitude: Double
    let google_place_id: String?
    let category: String
    let status: String
    let rating: Double?
    let note: String?
    let source_url: String?
    let source_platform: String
    let coordinate_system: String?
    let location_provider: String?
    let provider_place_id: String?
    let provider_map_url: String?
    let source_image_url: String?
    let business_photo_urls: [String]?
    let extracted_dishes: [String]?
    let memory_meta: PlaceMemoryMeta?
    let price_range: String?
    let recommender: String?
    let google_rating: Double?
    let google_price_level: Int?
    let opening_hours: String?
    let created_at: String
    let visibility: String?
    let social_signal: PlaceSocialSignalRow?
    let friend_share_code: String?

    func toPlace() -> Place {
        let decoded = Place.decodedWireNote(note)
        let meta = memory_meta
        let fromEnvelope = decoded.highlights.recommendedItems
        let fromDishes = (extracted_dishes ?? []).map { RecommendedItem(name: $0, price: nil) }
        let recommendedItems: [RecommendedItem]?
        if let fromMeta = meta?.recommended {
            if fromMeta.isEmpty {
                recommendedItems = []
            } else {
                var items = fromMeta
                for item in fromEnvelope + fromDishes {
                    if let index = items.firstIndex(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
                        if items[index].price == nil { items[index].price = item.price }
                    } else {
                        items.append(item)
                    }
                }
                recommendedItems = items
            }
        } else {
            var items: [RecommendedItem] = []
            for item in fromEnvelope + fromDishes {
                if let index = items.firstIndex(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
                    if items[index].price == nil { items[index].price = item.price }
                } else {
                    items.append(item)
                }
            }
            recommendedItems = items.isEmpty ? nil : items
        }
        let additional: [String]?
        if let evidence = meta?.evidence {
            additional = evidence.filter { line in
                guard let source_url else { return true }
                return line != "Source URL: \(source_url)"
            }
        } else {
            let lines = decoded.additional.filter { line in
                guard let source_url else { return true }
                return line != "Source URL: \(source_url)"
            }
            additional = lines.isEmpty ? nil : lines
        }
        let highlights = meta?.highlights ?? (decoded.highlights.placeHighlights.isEmpty ? nil : decoded.highlights.placeHighlights)
        let vibe = meta?.vibe ?? (decoded.highlights.vibeTags.isEmpty ? nil : decoded.highlights.vibeTags)
        let access = meta?.access ?? (decoded.highlights.accessNotes.isEmpty ? nil : decoded.highlights.accessNotes)
        return Place(
            id: id,
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: google_place_id,
            category: PlaceCategory(rawValue: category) ?? .food,
            status: PlaceStatus(rawValue: status) ?? .wantToGo,
            rating: rating,
            note: decoded.note,
            sourceUrl: source_url,
            sourcePlatform: SourcePlatform(rawValue: source_platform) ?? .other,
            coordinateSystem: coordinate_system.flatMap(PlaceCoordinateSystem.init(rawValue:)),
            locationProvider: location_provider.flatMap(PlaceMatchProvider.init(rawValue:)),
            providerPlaceId: provider_place_id,
            providerMapUrl: provider_map_url,
            sourceImageUrl: GooglePlacesPhotoURL.persistableString(source_image_url),
            businessPhotoUrls: PlaceBusinessPhotoPersistence.importedRemoteURLs(business_photo_urls),
            extractedDishes: extracted_dishes,
            priceRange: price_range,
            recommender: recommender,
            googleRating: google_rating,
            googlePriceLevel: google_price_level,
            openingHours: opening_hours ?? meta?.weekdayHours?.joined(separator: "\n"),
            createdAt: memoryCollectionDate(created_at),
            visibility: visibility.flatMap(PlaceVisibility.init(rawValue:)),
            socialSignal: social_signal?.toSignal(),
            placeHighlights: highlights,
            recommendedItems: recommendedItems,
            vibeTags: vibe,
            accessNotes: access,
            additionalSourceEvidence: additional,
            city: city,
            openingPeriods: meta?.openingPeriods,
            weekdayHours: meta?.weekdayHours,
            reservable: meta?.reservable,
            bookingUrl: meta?.bookingUrl,
            bookingProvider: meta?.bookingProvider,
            hoursRefreshedAt: meta?.parsedHoursRefreshedAt,
            enrichedAt: meta?.parsedEnrichedAt,
            visitedAt: meta?.parsedVisitedAt,
            mergedSources: meta?.sources
        )
    }

    static func from(place: Place, userId: String, friendShareCode: String? = nil) -> PlaceRow {
        PlaceRow(
            id: place.id,
            user_id: userId,
            name: place.name,
            address: place.address,
            city: {
                let trimmed = place.city?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed?.isEmpty == false) ? trimmed : nil
            }(),
            latitude: place.latitude,
            longitude: place.longitude,
            google_place_id: place.googlePlaceId,
            category: place.category.rawValue,
            status: place.status.rawValue,
            rating: place.rating,
            note: place.userFacingNote,
            source_url: place.sourceUrl,
            source_platform: place.sourcePlatform.rawValue,
            coordinate_system: place.coordinateSystem?.rawValue,
            location_provider: place.locationProvider?.rawValue,
            provider_place_id: place.providerPlaceId,
            provider_map_url: place.confirmableProviderMapUrl,
            source_image_url: GooglePlacesPhotoURL.persistableString(place.sourceImageUrl),
            business_photo_urls: PlaceBusinessPhotoPersistence.importedRemoteURLs(place.businessPhotoUrls),
            extracted_dishes: place.extractedDishes,
            memory_meta: place.memoryMetaForPersistence(),
            price_range: place.priceRange,
            recommender: place.recommender,
            google_rating: place.googleRating,
            google_price_level: place.googlePriceLevel,
            opening_hours: place.openingHours,
            created_at: SupabaseDateCoding.isoString(from: place.createdAt),
            visibility: place.visibility?.rawValue,
            social_signal: nil,
            friend_share_code: friendShareCode
        )
    }

    /// Omits `business_photo_urls` entirely. JSON `null` would still be a
    /// writable field on insert; founder cleanup owns clearing existing rows.
    func encodedForRemoteWrite() throws -> Data {
        let data = try JSONEncoder.supabase.encode(self)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: [],
                    debugDescription: "Place write body was not a JSON object"
                )
            )
        }
        object.removeValue(forKey: "business_photo_urls")
        return try JSONSerialization.data(withJSONObject: object)
    }
}

private struct PlaceSocialSignalRow: Codable {
    let kind: String
    let lens: String
    let friendNames: [String]?
    let friendCount: Int?
    let saveCount: Int?
    let trendingRank: Int?
    let categoryRank: Int?
    let sourceLabel: String?
    let referrerId: String?
    let referralCode: String?

    func toSignal() -> PlaceSocialSignal {
        PlaceSocialSignal(
            kind: PlaceSocialSignalKind(rawValue: kind) ?? .friendSaved,
            lens: SaveSocialLens(rawValue: lens) ?? .friends,
            friendNames: friendNames ?? [],
            friendCount: friendCount ?? 0,
            saveCount: saveCount ?? 0,
            trendingRank: trendingRank,
            categoryRank: categoryRank,
            sourceLabel: sourceLabel ?? "Savvy",
            referrerId: referrerId,
            referralCode: referralCode
        )
    }
}

private struct ReferralProfileRow: Codable {
    let referrerId: String
    let handle: String
    let displayName: String
    let referralCode: String
    let lens: String
    let featuredPlaces: [PlaceRow]

    func toProfile() -> SaveReferralProfile {
        SaveReferralProfile(
            referrerId: referrerId,
            handle: handle,
            displayName: displayName,
            referralCode: referralCode,
            lens: SaveSocialLens(rawValue: lens) ?? .friends,
            featuredPlaces: featuredPlaces.map { $0.toPlace() }
        )
    }
}

private struct MemoryCaptureRow: Codable {
    let id: UUID
    let source_url: String?
    let raw_text: String?
    let title: String?
    let created_at: String?

    func toOriginCapture() -> SaveOriginCapture {
        SaveOriginCapture(
            id: id,
            sourceURL: source_url,
            rawText: raw_text,
            title: title,
            createdAt: SaveCollaborativeList.serverDate(created_at) ?? .distantPast
        )
    }
}

struct SourceSearchRecoveryResult {
    let createdCandidates: [PlaceReviewCandidate]
    let sourceResolution: SourceResolution?
    var failureReason: SourceSearchFailureReason? = nil
}

struct SourceResolution: Codable, Equatable {
    enum Status: String, Codable {
        case resolved
        case blockedLogin = "blocked_login"
        case expired
        case opaqueUnresolved = "opaque_unresolved"
    }

    let originalURL: String
    let resolvedURL: String
    let redirectChain: [String]
    let canonicalContentID: String?
    let status: Status
    let title: String?
    let caption: String?
    let thumbnailURL: String?

    enum CodingKeys: String, CodingKey {
        case originalURL = "original_url"
        case resolvedURL = "resolved_url"
        case redirectChain = "redirect_chain"
        case canonicalContentID = "canonical_content_id"
        case status, title, caption
        case thumbnailURL = "thumbnail_url"
    }
}

private struct SourceSearchRecoveryRow: Codable {
    struct Receipt: Codable { let failureReason: SourceSearchFailureReason? }
    let receipt: Receipt?
    let createdCandidates: [PlaceCandidateRow]
    let sourceResolution: SourceResolution?

    enum CodingKeys: String, CodingKey {
        case receipt
        case createdCandidates = "created_candidates"
        case sourceResolution = "source_resolution"
    }
}

private struct PlaceCandidateRow: Codable {
    let superseded_by_candidate_id: UUID?
    let superseded_by_candidate_ids: [UUID]?
    let id: UUID
    let capture_id: UUID?
    let workflow_run_id: UUID?
    let name: String
    let address: String?
    let city: String?
    let latitude: Double?
    let longitude: Double?
    let evidence: [PlaceCandidateEvidenceRow]?
    let confidence: Double?
    let missing_info: [String]?
    let status: String
    let created_at: String

    func toCandidate() -> PlaceReviewCandidate {
        var candidate = PlaceReviewCandidate(
            id: id,
            captureId: capture_id,
            workflowRunId: workflow_run_id,
            name: name,
            address: address ?? "",
            city: city,
            latitude: latitude,
            longitude: longitude,
            evidence: (evidence ?? []).compactMap(\.text),
            confidence: confidence,
            missingInfo: missing_info ?? [],
            status: status,
            createdAt: memoryCollectionDate(created_at)
        )
        // Provider metadata is structured evidence, never parsed from quoted captions.
        let identities = (evidence ?? []).filter { $0.google_place_id?.isEmpty == false }
        if candidate.hasReliableCoordinates, candidate.status != "source_only",
           Set(identities.compactMap(\.google_place_id)).count == 1,
           let identity = identities.first {
            candidate.googlePlaceId = identity.google_place_id
            candidate.category = PlaceCategory.from(googleTypes: Array(Set(identities.flatMap { $0.google_types ?? [] })).sorted())
        }
        let originals = Set((evidence ?? []).compactMap(\.semantic_source))
        if originals.count == 1, Set(identities.compactMap(\.google_place_id)).count <= 1 {
            candidate.semanticSource = originals.first
        }
        let scopes = Set((evidence ?? []).compactMap(\.correction_scope_v1))
        if scopes.count == 1, let scope = scopes.first, SaveCorrectionLearning.validScope(scope) {
            candidate.correctionScopeKey = scope
        }
        if let quickFacts = (evidence ?? []).compactMap(\.quick_facts_v1).last {
            candidate.openingHours = quickFacts.openingHours
            candidate.weekdayHours = quickFacts.weekdayHours
            candidate.openingPeriods = quickFacts.openingPeriods
            candidate.reservable = quickFacts.reservable
            candidate.bookingUrl = quickFacts.bookingUrl
            candidate.bookingProvider = quickFacts.bookingProvider
            candidate.hoursRefreshedAt = PlaceMetaDateCoder.decode(quickFacts.hoursRefreshedAt)
        }
        candidate.supersededByCandidateID = superseded_by_candidate_id
        candidate.supersededByCandidateIDs = superseded_by_candidate_ids ?? []
        return candidate
    }
}

private struct PlaceCandidateQuickFactsPayload: Codable {
    var openingHours: String?
    var weekdayHours: [String]?
    var openingPeriods: [SavePlaceOpeningPeriod]?
    var reservable: Bool?
    var bookingUrl: String?
    var bookingProvider: String?
    var hoursRefreshedAt: String?

    static func from(_ candidate: PendingReviewCandidate) -> PlaceCandidateQuickFactsPayload? {
        let hasAny = candidate.openingHours != nil
            || candidate.weekdayHours?.isEmpty == false
            || candidate.openingPeriods?.isEmpty == false
            || candidate.reservable != nil
            || candidate.bookingUrl != nil
            || candidate.bookingProvider != nil
            || candidate.hoursRefreshedAt != nil
        guard hasAny else { return nil }
        return PlaceCandidateQuickFactsPayload(
            openingHours: candidate.openingHours,
            weekdayHours: candidate.weekdayHours,
            openingPeriods: candidate.openingPeriods,
            reservable: candidate.reservable,
            bookingUrl: candidate.bookingUrl,
            bookingProvider: candidate.bookingProvider,
            hoursRefreshedAt: candidate.hoursRefreshedAt.map(PlaceMetaDateCoder.encode)
        )
    }

    func jsonObject() throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}

private struct PlaceCandidateEvidenceRow: Codable {
    let correction_scope_v1: String?
    let text: String?
    let google_place_id: String?
    let google_types: [String]?
    let semantic_source: SemanticSourceIdentity?
    let quick_facts_v1: PlaceCandidateQuickFactsPayload?
}

private struct TripRow: Codable {
    let id: UUID
    let user_id: String
    let name: String
    let city: String
    let start_date: String?
    let end_date: String?
    let is_optimized: Bool
    let created_at: String
    let trip_stops: [TripStopPersistRow]?

    func toTrip() -> Trip {
        return Trip(
            id: id,
            name: name,
            city: city,
            startDate: start_date.flatMap { SupabaseDateCoding.parseDay($0) },
            endDate: end_date.flatMap { SupabaseDateCoding.parseDay($0) },
            // A deleted or legacy-null place is no longer a confirmed Map Stamp,
            // so it must not be fabricated into the Trip Pack with a random ID.
            places: (trip_stops ?? []).compactMap { $0.toStop() },
            isOptimized: is_optimized,
            createdAt: SupabaseDateCoding.parseISO(created_at) ?? Date()
        )
    }

    static func from(trip: Trip, userId: String, includeStops: Bool = false) -> TripRow {
        return TripRow(
            id: trip.id,
            user_id: userId,
            name: trip.name,
            city: trip.city,
            start_date: trip.startDate.map { SupabaseDateCoding.dayString(from: $0) },
            end_date: trip.endDate.map { SupabaseDateCoding.dayString(from: $0) },
            is_optimized: trip.isOptimized,
            created_at: SupabaseDateCoding.isoString(from: trip.createdAt),
            trip_stops: includeStops ? trip.places.map { TripStopPersistRow.from(stop: $0, tripId: trip.id) } : nil
        )
    }
}

private struct TripStopPersistRow: Codable {
    let id: UUID
    let trip_id: UUID
    let place_id: UUID?
    let place_name: String
    let day: Int
    let order_index: Int
    let start_time: String?
    let duration: Int?
    let note: String?

    func toStop() -> TripStop? {
        guard let place_id else { return nil }
        return TripStop(
            id: id,
            placeId: place_id,
            placeName: place_name,
            day: day,
            orderIndex: order_index,
            startTime: start_time,
            duration: duration,
            note: note
        )
    }

    static func from(stop: TripStop, tripId: UUID) -> TripStopPersistRow {
        TripStopPersistRow(
            id: stop.id,
            trip_id: tripId,
            place_id: stop.placeId,
            place_name: stop.placeName,
            day: stop.day,
            order_index: stop.orderIndex,
            start_time: stop.startTime,
            duration: stop.duration,
            note: stop.note
        )
    }
}

private struct ProfileRow: Codable {
    let id: String
    let display_name: String
    let email: String?
    let avatar_url: String?
    let is_premium: Bool
    let created_at: String
    let saved_count: Int?
    let visited_count: Int?
    let cities_count: Int?

    func toProfile() -> UserProfile {
        UserProfile(
            id: id,
            displayName: display_name,
            email: email,
            avatarUrl: avatar_url,
            savedCount: saved_count ?? 0,
            visitedCount: visited_count ?? 0,
            citiesCount: cities_count ?? 0,
            isPremium: is_premium,
            collections: [],
            createdAt: SupabaseDateCoding.parseISO(created_at) ?? Date()
        )
    }
}

private struct SharedPlaceLinkCreateBody: Encodable {
    let payload: SharedPlaceData
    let source_place_id: String?
    let note_consent_version: Int?
}

private struct RelatedPlaceSourcesRequestBody: Encodable {
    let platforms: [String]
    let maxResultsPerPlatform: Int
    let forceRefresh: Bool

    private enum CodingKeys: String, CodingKey {
        case platforms
        case maxResultsPerPlatform = "max_results_per_platform"
        case forceRefresh = "force_refresh"
    }
}

private final class KmlRootElementParserDelegate: NSObject, XMLParserDelegate {
    private(set) var rootElementName: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if rootElementName == nil {
            rootElementName = elementName.lowercased()
        }
    }
}

private struct SharedPlaceLinkRow: Codable {
    let code: String
    let url: String
    let payload: SharedPlaceData
}

private struct CollaborativeListCreateBody: Encodable {
    let id: String
    let title: String
    let note: String?
}

private struct CollaborativeListItemCreateBody: Encodable {
    let payload: SaveListItem
}

private struct ListShareCodeRow: Decodable {
    let code: String
    let role: String?
    let url: String
    let expires_at: String?
}

private struct MyReferralRow: Decodable {
    let code: String
    let url: String
}

/// One member row from `GET /v0/lists/:id/members`. Non-private (and lenient
/// on everything but `user_id`) because the manage UI maps it into
/// `SaveListMemberInfo` outside this file.
struct SaveListMemberRow: Codable, Hashable {
    var user_id: String
    var role: String?
    var display_name: String?
    var created_at: String?
}

/// One share-code row from `GET /v0/lists/:id/share-codes` (owner only).
struct SaveListShareCodeInfoRow: Codable, Hashable {
    var code: String
    var role: String?
    var url: String?
    var expires_at: String?
    var created_at: String?
}

/// View-facing member of a server-backed collaborative list.
struct SaveListMemberInfo: Identifiable, Hashable {
    let userID: String
    let role: SaveListRole
    let displayName: String
    let joinedAt: Date?

    var id: String { userID }

    init(userID: String, role: SaveListRole, displayName: String, joinedAt: Date? = nil) {
        self.userID = userID
        self.role = role
        self.displayName = displayName
        self.joinedAt = joinedAt
    }

    init(row: SaveListMemberRow) {
        let trimmedName = row.display_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            userID: row.user_id,
            role: SaveListRole(rawValue: row.role ?? "") ?? .viewer,
            displayName: trimmedName.isEmpty ? "Traveler" : trimmedName,
            joinedAt: SaveCollaborativeList.serverDate(row.created_at)
        )
    }
}

/// View-facing active share code for a server-backed collaborative list.
struct SaveListShareCodeInfo: Identifiable, Hashable {
    let code: String
    let role: SaveListRole
    let url: URL?
    let expiresAt: Date?
    let createdAt: Date?

    var id: String { code }

    init(code: String, role: SaveListRole, url: URL? = nil, expiresAt: Date? = nil, createdAt: Date? = nil) {
        self.code = code
        self.role = role
        self.url = url
        self.expiresAt = expiresAt
        self.createdAt = createdAt
    }

    init(row: SaveListShareCodeInfoRow) {
        self.init(
            code: row.code,
            // Share codes only ever grant viewer or editor; an unknown or
            // missing role renders as the safer viewer badge.
            role: SaveListRole(rawValue: row.role ?? "") == .editor ? .editor : .viewer,
            url: row.url.flatMap(URL.init(string:)),
            expiresAt: SaveCollaborativeList.serverDate(row.expires_at),
            createdAt: SaveCollaborativeList.serverDate(row.created_at)
        )
    }
}

// MARK: - JSON Coding

/// Thread-safe cached Foundation formatters eliminating per-row CFDateFormatter allocations
/// during bulk Supabase hydration and sync.
enum SupabaseDateCoding {
    nonisolated(unsafe) private static let lock = NSLock()
    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    nonisolated(unsafe) private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    nonisolated static func isoString(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return isoBasic.string(from: date)
    }

    nonisolated static func parseISO(_ value: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return isoFractional.date(from: value) ?? isoBasic.date(from: value)
    }

    nonisolated static func dayString(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        dayFormatter.timeZone = .autoupdatingCurrent
        return dayFormatter.string(from: date)
    }

    nonisolated static func parseDay(_ value: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        dayFormatter.timeZone = .autoupdatingCurrent
        return dayFormatter.date(from: value)
    }
}

/// PostgreSQL API dates include fractional seconds. Preserve them instead of
/// making old memories appear newly collected each time they are fetched.
private func memoryCollectionDate(_ value: String) -> Date {
    SupabaseDateCoding.parseISO(value) ?? .distantPast
}

extension JSONDecoder {
    static let supabase: JSONDecoder = {
        let d = JSONDecoder()
        return d
    }()
}

extension JSONEncoder {
    static let supabase: JSONEncoder = {
        let e = JSONEncoder()
        return e
    }()
}

private extension String {
    var urlPathEncoded: String? {
        addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    }

    var urlQueryEncoded: String? {
        addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
    }
}

struct SaveReviewDuplicateGroup: Decodable, Identifiable {
    let candidateIDs: [UUID]
    let pendingCandidateIDs: [UUID]
    let savedPlaceIDs: [UUID]
    let reason: String
    var id: String { candidateIDs.map(\.uuidString).sorted().joined(separator: ":") }
    enum CodingKeys: String, CodingKey {
        case candidateIDs = "candidate_ids"
        case pendingCandidateIDs = "pending_candidate_ids"
        case savedPlaceIDs = "saved_place_ids"
        case reason
    }
}

struct SaveAssistantPlaceInput: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let address: String?
    let city: String?
    let category: String?
    let status: String
    let note: String?
    let latitude: Double?
    let longitude: Double?
    let openingHours: String?

    init(
        id: String,
        name: String,
        address: String?,
        city: String?,
        category: String?,
        status: String,
        note: String?,
        latitude: Double? = nil,
        longitude: Double? = nil,
        openingHours: String? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.city = city
        self.category = category
        self.status = status
        self.note = note
        self.latitude = latitude
        self.longitude = longitude
        self.openingHours = openingHours
    }
}

struct SaveAssistantHistoryTurn: Codable, Equatable, Sendable {
    let role: String
    let text: String
}

struct SaveAssistantQueryRequest: Codable, Equatable, Sendable {
    struct Nearby: Codable, Equatable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    var nearby: Nearby?
    let query: String
    let locale: String
    let city: String?
    let places: [SaveAssistantPlaceInput]
    let supportsGroundingSources: Bool?
    let history: [SaveAssistantHistoryTurn]?

    init(
        query: String,
        locale: String,
        city: String?,
        places: [SaveAssistantPlaceInput],
        supportsGroundingSources: Bool? = nil,
        history: [SaveAssistantHistoryTurn]? = nil
    ) {
        self.query = query
        self.locale = locale
        self.city = city
        self.places = places
        self.supportsGroundingSources = supportsGroundingSources
        self.history = history
    }
}

struct SaveAssistantTaxiCard: Codable, Equatable, Sendable {
    let placeId: String
    let localName: String
    let localAddress: String
}

struct LiveAssistantGroundingPlace: Codable, Equatable, Identifiable, Sendable {
    let title: String
    let uri: String
    let placeId: String?

    var id: String {
        if let placeId = placeId?.trimmingCharacters(in: .whitespacesAndNewlines), !placeId.isEmpty {
            return placeId
        }
        return uri
    }

    init(title: String, uri: String, placeId: String? = nil) {
        self.title = title
        self.uri = uri
        self.placeId = placeId
    }
}

typealias SaveAssistantGroundingPlace = LiveAssistantGroundingPlace

struct SaveAssistantQueryResponse: Codable, Equatable, Sendable {
    let answer: String
    let matchedPlaceIds: [String]
    let detectedUrl: String?
    let taxiCard: SaveAssistantTaxiCard?
    let mode: String
    let model: String?
    let groundingPlaces: [LiveAssistantGroundingPlace]?

    init(
        answer: String,
        matchedPlaceIds: [String],
        detectedUrl: String?,
        taxiCard: SaveAssistantTaxiCard?,
        mode: String,
        model: String?,
        groundingPlaces: [LiveAssistantGroundingPlace]? = nil
    ) {
        self.answer = answer
        self.matchedPlaceIds = matchedPlaceIds
        self.detectedUrl = detectedUrl
        self.taxiCard = taxiCard
        self.mode = mode
        self.model = model
        self.groundingPlaces = groundingPlaces
    }
}

/// Structured HTTP 429 `daily_ai_limit_reached` error emitted by `/v0/assistant/query` & `/v0/capture/screenshot`.
nonisolated struct SaveAssistantDailyLimitError: LocalizedError, Equatable, Sendable {
    let limit: Int
    let used: Int
    let resetAt: String?
    let serverMessage: String?

    var errorDescription: String? {
        serverMessage ?? "Daily free Savvy AI limit reached (\(limit)/day). Upgrade to Savvy Pro for unlimited AI."
    }

    private struct Envelope: Decodable {
        let code: String?
        let error: String?
        let limit: Int?
        let used: Int?
        let resetAt: String?
    }

    static func from(statusCode: Int, body: String) -> SaveAssistantDailyLimitError? {
        guard statusCode == 429 else { return nil }
        if let data = body.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(Envelope.self, from: data),
           decoded.code == "daily_ai_limit_reached" {
            let limit = max(1, decoded.limit ?? SAVEProAccessPolicy.freeDailyAILimit)
            let used = max(0, decoded.used ?? limit)
            return SaveAssistantDailyLimitError(
                limit: limit,
                used: used,
                resetAt: decoded.resetAt,
                serverMessage: decoded.error
            )
        }
        guard body.contains("daily_ai_limit_reached") else { return nil }
        let limit = SAVEProAccessPolicy.freeDailyAILimit
        return SaveAssistantDailyLimitError(
            limit: limit,
            used: limit,
            resetAt: nil,
            serverMessage: nil
        )
    }

    static func from(_ error: Error) -> SaveAssistantDailyLimitError? {
        if let direct = error as? SaveAssistantDailyLimitError {
            return direct
        }
        if case let SupabaseError.apiError(statusCode, body) = error {
            return from(statusCode: statusCode, body: body)
        }
        return nil
    }
}

/// Railway `POST /v0/import/google-maps-list` response DTOs (works in China without VPN).
nonisolated struct SaveGoogleMapsListImportedPlace: Codable, Equatable, Sendable {
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
    let placeKey: String?
}

nonisolated struct SaveGoogleMapsListImportResponse: Codable, Equatable, Sendable {
    let title: String
    let totalCount: Int
    let places: [SaveGoogleMapsListImportedPlace]

    func toGoogleMapsListAnalysis() -> GoogleMapsListAnalysis {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? "Google Maps saved list" : String(cleanTitle.prefix(200))
        let candidates: [GoogleMapsListPlaceCandidate] = places.compactMap { entry in
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  entry.latitude.isFinite, entry.longitude.isFinite,
                  (-90...90).contains(entry.latitude), (-180...180).contains(entry.longitude) else {
                return nil
            }
            return GoogleMapsListPlaceCandidate(
                name: String(name.prefix(512)),
                address: String(entry.address.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000)),
                latitude: entry.latitude,
                longitude: entry.longitude,
                evidence: ["Place identity, address and coordinates from Google Maps shared list"]
            )
        }
        return GoogleMapsListAnalysis(
            title: resolvedTitle,
            candidates: candidates,
            notice: candidates.isEmpty ? "This Google Maps list has no readable places yet." : nil
        )
    }
}

struct SaveOriginCapture: Identifiable, Hashable {
    let id: UUID
    let sourceURL: String?
    let rawText: String?
    let title: String?
    let createdAt: Date

    var originalURL: URL? {
        guard let sourceURL,
              let url = URL(string: sourceURL),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil
        else { return nil }
        return url
    }

    var hasDisplayableSource: Bool {
        rawText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false || originalURL != nil
    }
}
