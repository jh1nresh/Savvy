#if SAVVY_MAIN_APP
import Combine
import Foundation

struct LiveOutingChoice: Identifiable {
    let id: UUID
    let title: String
    let role: SaveListRole
    let itemCount: Int
}

struct LiveOutingMember: Identifiable {
    let id: String
    let displayName: String
    let role: SaveListRole
}

/// Narrow server boundary, injectable without touching a real account in tests.
@MainActor
protocol LiveOutingBackend {
    var isConfigured: Bool { get }
    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow]
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow]
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow
    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL)
    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws
    func toggleListItemVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse
    func deleteCollaborativeListItem(listID: UUID, itemID: UUID) async throws
    func fetchCanonicalProfileID(for ownerSubject: String) async throws -> String?
}

extension LiveOutingBackend {
    func toggleListItemVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse {
        throw SupabaseError.notConfigured
    }
    func deleteCollaborativeListItem(listID: UUID, itemID: UUID) async throws {
        throw SupabaseError.notConfigured
    }
    func fetchCanonicalProfileID(for ownerSubject: String) async throws -> String? {
        nil
    }
}

extension SupabaseService: LiveOutingBackend {
    func fetchCanonicalProfileID(for ownerSubject: String) async throws -> String? {
        guard isConfigured else { return nil }
        return try await fetchProfile(for: ownerSubject)?.id
    }
}

/// Ephemeral, account-bound server projections. This model never confirms a save,
/// votes for another person, reads a friend's location, or persists shared content.
@MainActor
final class LiveOutingModel: ObservableObject {
    var isConfigured: Bool { service.isConfigured }
    @Published private(set) var sharedReadNeedsConnection = false

    @Published private(set) var lists: [LiveOutingChoice] = []
    @Published private(set) var selectedListID: UUID?
    @Published private(set) var items: [SaveListItem] = []
    @Published private(set) var members: [LiveOutingMember] = []
    @Published private(set) var posts: [SharedPlacePost] = []
    @Published private(set) var unmappedItemCount = 0
    @Published private(set) var feedError: String?
    @Published private(set) var notice: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isWorking = false
    @Published private(set) var error: String?
    @Published private(set) var shareURL: URL?
    /// Advances when a complete ACL-verified list snapshot is published or when list items change locally.
    @Published private(set) var snapshotRevision: UInt64 = 0
    /// In-memory list-selection intent preserved across navigation/background suspension.
    @Published private(set) var requestedListID: UUID?
    /// Canonical backend `profiles.id` for the current account (used to match `list_items.added_by`).
    @Published private(set) var canonicalProfileID: String?
    /// Item IDs with an in-flight heart vote mutation so rapid double-taps cannot race or mis-rollback.
    @Published private(set) var pendingVoteItemIDs: Set<UUID> = []

    /// True while a list is published OR a pre-suspension list-selection intent is waiting to resume.
    var hasSelectedOrPendingListIntent: Bool {
        selectedListID != nil || requestedListID != nil
    }

    private let ownerSubject: String
    private let sessionGeneration: Int
    private let service: any LiveOutingBackend
    private let currentSession: @MainActor () -> Bool
    private var revision: UInt64 = 0
    private var isSuspended = false
    private var activeMutation: UUID?
    private var acknowledgedRevision: UInt64?
    private var pendingReloadListID: UUID?
    private struct PendingCreate {
        let title: String
        let id: UUID
        var acknowledged = false
    }
    private var pendingCreate: PendingCreate?
    private var authObservation: AnyCancellable?

    convenience init(ownerSubject: String, sessionGeneration: Int) {
        self.init(ownerSubject: ownerSubject, sessionGeneration: sessionGeneration,
                  backend: SupabaseService.shared) {
            let auth = PrivyAuthService.shared
            guard case .authenticated(let owner) = auth.authState else { return false }
            return owner == ownerSubject && auth.currentUserId == ownerSubject
                && auth.sessionGeneration == sessionGeneration
        }
        observeAuthentication()
    }

    init(ownerSubject: String, sessionGeneration: Int, backend: any LiveOutingBackend,
         sessionIsCurrent: @escaping @MainActor () -> Bool) {
        self.ownerSubject = ownerSubject
        self.sessionGeneration = sessionGeneration
        self.service = backend
        self.currentSession = sessionIsCurrent
    }

    private func observeAuthentication() {
        // Published auth values are inspected directly because Combine delivers
        // them before the corresponding property's stored value changes.
        let auth = PrivyAuthService.shared
        authObservation = Publishers.CombineLatest(auth.$authState, auth.$sessionGeneration)
            .sink { [weak self] state, generation in
                guard case .authenticated(let owner) = state,
                      owner == self?.ownerSubject, generation == self?.sessionGeneration else {
                    self?.deactivate()
                    return
                }
            }
    }

    var selectedTitle: String {
        lists.first(where: { $0.id == selectedListID })?.title ?? AppLanguageSettings().localized(
            english: "Choose a shared list",
            traditionalChinese: "選擇共同清單",
            simplifiedChinese: "选择共享清单",
            japanese: "共有リストを選択",
            korean: "공유 리스트 선택"
        )
    }

    var canEditSelected: Bool {
        sessionIsCurrent && lists.first(where: { $0.id == selectedListID })?.role.canEdit == true
    }

    var canInviteSelected: Bool {
        sessionIsCurrent && lists.first(where: { $0.id == selectedListID })?.role == .owner
    }

    func refresh() async {
        let selected = requestedListID
        await run(working: false) { ticket in
            try await self.snapshot(selected: selected, ticket: ticket)
        }
    }

    func selectList(_ id: UUID?) async {
        guard !isSuspended else { return }
        if id != requestedListID { pendingReloadListID = nil }
        requestedListID = id
        await run(working: false) { ticket in
            try await self.snapshot(selected: id, ticket: ticket)
        }
    }

    /// Explicit UI action only. No list or membership is created during refresh.
    func createList(title: String) async {
        await run(working: true) { ticket in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 120 else {
                throw OutingError.message("請輸入 1–120 字的清單名稱。")
            }
            if self.pendingCreate?.title != title {
                self.pendingCreate = PendingCreate(title: title, id: UUID())
            }
            guard let pending = self.pendingCreate else { throw OutingError.invalidServerData }
            let id = pending.id
            self.requestedListID = id
            try self.check(ticket)
            // The same explicit retry reuses the UUID after an unknown response.
            // Once acknowledged, retries are reads only until confirmation.
            if !pending.acknowledged {
                try await self.service.createCollaborativeListRow(id: id, title: title, note: nil)
                try self.check(ticket)
                self.pendingCreate?.acknowledged = true
            }
            self.acknowledgedRevision = ticket
            self.pendingReloadListID = id
            try self.check(ticket)
            return try await self.snapshot(selected: id, ticket: ticket)
        }
    }

    func join(code: String) async {
        await run(working: true) { ticket in
            let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard code.range(of: "^[A-Za-z0-9_-]{6,32}$", options: .regularExpression) != nil else {
                throw OutingError.message("請輸入有效的清單邀請碼。")
            }
            try self.check(ticket)
            let row = try await self.service.joinCollaborativeList(code: code)
            try self.check(ticket)
            self.acknowledgedRevision = ticket
            guard let id = UUID(uuidString: row.id) else { throw OutingError.invalidServerData }
            self.requestedListID = id
            self.pendingReloadListID = id
            return try await self.snapshot(selected: id, ticket: ticket)
        }
    }

    func makeInvite() async {
        let selected = selectedListID
        await run(working: true) { ticket in
            guard let selected else { throw OutingError.chooseList }
            var result = try await self.snapshot(selected: selected, ticket: ticket)
            guard result.choices.first(where: { $0.id == selected })?.role == .owner else {
                throw OutingError.message("只有清單擁有者可以邀請成員。")
            }
            try self.check(ticket)
            let grant = try await self.service.createListShareCode(listID: selected, role: .editor)
            try self.check(ticket)
            self.acknowledgedRevision = ticket
            self.pendingReloadListID = selected
            // Revalidate access after minting as well. An invalidated operation
            // never exposes its capability URL in a later list or session.
            result = try await self.snapshot(selected: selected, ticket: ticket)
            guard result.choices.first(where: { $0.id == selected })?.role == .owner else {
                throw OutingError.message("清單權限已變更，請重新載入。")
            }
            result.invite = grant.url
            if let title = result.choices.first(where: { $0.id == selected })?.title {
                SharePartnerHandoffCache.save(SharePartnerListSummary(
                    ownerSubject: self.ownerSubject,
                    listTitle: title,
                    shareURL: grant.url.absoluteString
                ))
            }
            return result
        }
    }

    func add(_ payload: SaveListItem) async {
        let selected = selectedListID
        await run(working: true) { ticket in
            guard let selected else { throw OutingError.chooseList }
            let before = try await self.snapshot(selected: selected, ticket: ticket)
            guard before.choices.first(where: { $0.id == selected })?.role.canEdit == true else {
                throw OutingError.message("這份清單只能檢視，無法加入地點。")
            }
            // This ID belongs to a list candidate, never to an owned TripStop.
            let id = UUID()
            let safe = try Self.venueOnly(payload, id: id, addedBy: "成員", addedAt: Date())
            try self.check(ticket)
            try await self.service.addCollaborativeListItem(listID: selected, payload: safe)
            try self.check(ticket)
            self.acknowledgedRevision = ticket
            self.requestedListID = selected
            self.pendingReloadListID = selected
            return try await self.snapshot(selected: selected, ticket: ticket)
        }
    }

    /// Toggles the current viewer's heart vote on an item in the active collaborative list.
    /// Applies optimistic UI update and rolls back on server failure without clearing the list.
    func toggleVote(itemID: UUID) async {
        guard !isSuspended, sessionIsCurrent,
              !pendingVoteItemIDs.contains(itemID),
              let listID = selectedListID,
              let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        pendingVoteItemIDs.insert(itemID)
        defer { pendingVoteItemIDs.remove(itemID) }
        let previous = items[index]
        let optimistic = MapViewModel.optimisticallyToggledVote(previous)
        let ticket = revision
        items[index] = optimistic
        error = nil
        do {
            let response = try await SAVEPendingImportSessionScope.$current.withValue(
                (generation: sessionGeneration, owner: ownerSubject)
            ) {
                try await service.toggleListItemVote(listID: listID, itemID: itemID)
            }
            guard !isSuspended, ticket == revision, sessionIsCurrent,
                  let currentIndex = items.firstIndex(where: { $0.id == itemID }) else { return }
            items[currentIndex].voteCount = max(0, response.voteCount)
            items[currentIndex].viewerVoted = response.viewerVoted
        } catch {
            guard !isSuspended, ticket == revision, sessionIsCurrent,
                  let currentIndex = items.firstIndex(where: { $0.id == itemID }) else { return }
            items[currentIndex].voteCount = previous.voteCount
            items[currentIndex].viewerVoted = previous.viewerVoted
            self.error = Self.userFacingErrorMessage(for: error)
        }
    }

    /// Deletes an item from the active collaborative list (`DELETE /v0/lists/:id/items/:itemId`),
    /// rolling back only the failed item if the server rejects it (e.g. non-owner/non-author 403).
    func deleteItem(itemID: UUID) async {
        guard !isSuspended, sessionIsCurrent,
              let listID = selectedListID,
              let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let removedItem = items[index]
        let ticket = revision
        items.remove(at: index)
        snapshotRevision &+= 1
        error = nil
        do {
            try await SAVEPendingImportSessionScope.$current.withValue(
                (generation: sessionGeneration, owner: ownerSubject)
            ) {
                try await service.deleteCollaborativeListItem(listID: listID, itemID: itemID)
            }
            guard !isSuspended, ticket == revision, sessionIsCurrent else { return }
            if let choiceIdx = lists.firstIndex(where: { $0.id == listID }) {
                let current = lists[choiceIdx]
                lists[choiceIdx] = LiveOutingChoice(
                    id: current.id,
                    title: current.title,
                    role: current.role,
                    itemCount: max(0, current.itemCount - 1)
                )
            }
        } catch {
            guard !isSuspended, ticket == revision, sessionIsCurrent else { return }
            if !items.contains(where: { $0.id == removedItem.id }) {
                let insertionIndex = min(index, items.count)
                items.insert(removedItem, at: insertionIndex)
                snapshotRevision &+= 1
            }
            self.error = Self.userFacingErrorMessage(for: error)
        }
    }

    func canDelete(_ item: SaveListItem) -> Bool {
        guard sessionIsCurrent, let selectedListID else { return false }
        if lists.first(where: { $0.id == selectedListID })?.role == .owner {
            return true
        }
        guard let addedBy = item.addedByUserId, !addedBy.isEmpty else { return false }
        if let canonicalProfileID, !canonicalProfileID.isEmpty {
            return addedBy == canonicalProfileID
        }
        return addedBy == ownerSubject
    }

    /// Call when leaving this surface. In-flight requests lose publication
    /// authority immediately; existing server mutations are not silently undone.
    func deactivate() {
        revision &+= 1
        isSuspended = true
        requestedListID = nil
        pendingCreate = nil
        pendingReloadListID = nil
        acknowledgedRevision = nil
        clearSharedData()
        isLoading = false
        isWorking = false
        error = nil
        notice = nil
    }

    /// Discard all shared payloads while preserving only an in-memory list-selection intent.
    /// Repeated inactive/disappear events preserve that same intent; no mutation is replayed.
    func suspendForNavigation() {
        let resumeListID = sessionIsCurrent ? (requestedListID ?? selectedListID) : nil
        deactivate()
        requestedListID = resumeListID
    }

    /// Called by the owning view's structured refresh task. This restores no payload or ACL.
    func resumeAfterNavigation() {
        guard sessionIsCurrent else { deactivate(); return }
        isSuspended = false
    }

    private struct Snapshot {
        let choices: [LiveOutingChoice]
        let selected: UUID?
        let items: [SaveListItem]
        let members: [LiveOutingMember]
        let unmappedItemCount: Int
        var canonicalProfileID: String?
        var invite: URL?
    }

    private var sessionIsCurrent: Bool {
        currentSession()
    }

    private func check(_ ticket: UInt64) throws {
        try Task.checkCancellation()
        guard !isSuspended, ticket == revision, sessionIsCurrent else { throw CancellationError() }
        guard service.isConfigured else {
            throw OutingError.message("共同清單服務尚未設定，目前無法連線。")
        }
    }

    private func run(working: Bool, operation: (UInt64) async throws -> Snapshot) async {
        guard !isSuspended else { return }
        // Reads may supersede a pending write's UI, but cannot cause a second
        // mutation to overlap a request that has already reached the server.
        let mutation = working ? UUID() : nil
        if let mutation {
            guard activeMutation == nil else { return }
            activeMutation = mutation
        }
        defer { if let mutation, activeMutation == mutation { activeMutation = nil } }
        revision &+= 1
        let ticket = revision
        clearSharedData()
        error = nil
        notice = nil
        acknowledgedRevision = nil
        isLoading = !working
        isWorking = working
        do {
            try check(ticket)
            // The service also checks this scope after token-provider suspension,
            // immediately before network I/O, and after the response. Lists are
            // otherwise outside its built-in social-request session fence.
            let result = try await SAVEPendingImportSessionScope.$current.withValue(
                (generation: sessionGeneration, owner: ownerSubject)
            ) {
                try await operation(ticket)
            }
            try check(ticket)
            requestedListID = result.selected
            lists = result.choices
            selectedListID = result.selected
            items = result.items
            members = result.members
            unmappedItemCount = result.unmappedItemCount
            canonicalProfileID = result.canonicalProfileID
            shareURL = result.invite
            if let pending = pendingCreate, result.choices.contains(where: { $0.id == pending.id }) {
                pendingCreate = nil
            }
            if result.selected == pendingReloadListID { pendingReloadListID = nil }
            isLoading = false
            isWorking = false
            if let mutation, activeMutation == mutation { activeMutation = nil }
            snapshotRevision &+= 1
            // Feed availability is independent of list/membership availability.
            // Publish the verified team before waiting for this optional read.
            await refreshFeed(ticket: ticket)
        } catch {
            guard ticket == revision else { return }
            clearSharedData()
            isLoading = false
            isWorking = false
            guard sessionIsCurrent, !Task.isCancelled, !(error is CancellationError) else {
                requestedListID = nil
                self.error = nil
                return
            }
            if acknowledgedRevision == ticket || pendingReloadListID != nil {
                self.notice = "已提交，重新載入失敗；請重新整理確認，不用再次提交。"
            } else if let pending = pendingCreate, requestedListID == pending.id {
                self.notice = pending.acknowledged
                    ? "已提交，重新載入失敗；請重新整理確認，不用再次提交。"
                    : "尚未確認是否建立成功，請先重新載入清單。"
                self.error = Self.userFacingErrorMessage(for: error)
            } else {
                // Only a failed read can retry automatically through the normal refresh path.
                // An ambiguous write must retain its existing acknowledgement/reload handling.
                if !working && Self.isConnectionFailure(error) {
                    sharedReadNeedsConnection = true
                } else {
                    requestedListID = nil
                }
                self.error = Self.userFacingErrorMessage(for: error)
            }
        }
    }

    private func refreshFeed(ticket: UInt64) async {
        do {
            try check(ticket)
            let page = try await SAVEPendingImportSessionScope.$current.withValue(
                (generation: sessionGeneration, owner: ownerSubject)
            ) {
                try await service.fetchSharedPosts(mine: false, filter: .all, cursor: nil)
            }
            try check(ticket)
            posts = page.items
            feedError = nil
        } catch {
            guard ticket == revision else { return }
            posts = []
            if !sessionIsCurrent || Task.isCancelled || error is CancellationError {
                requestedListID = nil
                clearSharedData()
                return
            }
            print("LiveOutingModel feed refresh failed: \(error.localizedDescription)")
            feedError = "暫時無法載入朋友分享的地點，請稍後再試。"
        }
    }

    private func snapshot(selected: UUID?, ticket: UInt64) async throws -> Snapshot {
        try check(ticket)
        let rows = try await service.fetchCollaborativeListRows()
        try check(ticket)
        var choices: [LiveOutingChoice] = []
        for row in rows {
            guard let id = UUID(uuidString: row.id),
                  let role = row.viewer_role.flatMap(SaveListRole.init(rawValue:)),
                  let entries = row.items, !row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !choices.contains(where: { $0.id == id }) else { throw OutingError.invalidServerData }
            choices.append(LiveOutingChoice(id: id, title: row.title, role: role, itemCount: entries.count))
        }

        var roster: [LiveOutingMember] = []
        var venues: [SaveListItem] = []
        var unmapped = 0
        var resolvedProfileID = canonicalProfileID
        if let selected {
            guard let row = rows.first(where: { UUID(uuidString: $0.id) == selected }),
                  let owner = row.owner_id, !owner.isEmpty else { throw OutingError.chooseList }
            if resolvedProfileID == nil {
                try check(ticket)
                if let fetched = try? await service.fetchCanonicalProfileID(for: ownerSubject),
                   !fetched.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    resolvedProfileID = fetched
                }
            }
            try check(ticket)
            let memberRows = try await service.fetchListMembers(listID: selected)
            try check(ticket)
            for member in memberRows {
                guard !member.user_id.isEmpty,
                      let role = member.role.flatMap(SaveListRole.init(rawValue:)),
                      !roster.contains(where: { $0.id == member.user_id }) else { throw OutingError.invalidServerData }
                let name = member.display_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                roster.append(LiveOutingMember(id: member.user_id, displayName: name.isEmpty ? "成員" : name, role: role))
            }
            guard roster.filter({ $0.role == .owner }).count == 1,
                  roster.contains(where: { $0.id == owner && $0.role == .owner }) else { throw OutingError.invalidServerData }
            for entry in row.items ?? [] {
                guard let id = entry.id.flatMap(UUID.init(uuidString:)), let payload = entry.payload,
                      let addedAt = SaveCollaborativeList.serverDate(entry.created_at),
                      !venues.contains(where: { $0.id == id }) else {
                    unmapped += 1
                    continue
                }
                // Server membership supplies attribution, not client-authored names.
                let name = roster.first(where: { $0.id == entry.added_by })?.displayName ?? "成員"
                guard let venue = try? Self.venueOnly(
                    payload,
                    id: id,
                    addedBy: name,
                    addedAt: addedAt,
                    serverRow: entry
                ) else {
                    unmapped += 1
                    continue
                }
                venues.append(venue)
            }
        }
        try check(ticket)
        return Snapshot(
            choices: choices,
            selected: selected,
            items: venues,
            members: roster,
            unmappedItemCount: unmapped,
            canonicalProfileID: resolvedProfileID
        )
    }

    private static func venueOnly(
        _ payload: SaveListItem,
        id: UUID,
        addedBy: String,
        addedAt: Date,
        serverRow: SaveCollaborativeListServerItemRow? = nil
    ) throws -> SaveListItem {
        let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, payload.latitude.isFinite, payload.longitude.isFinite,
              (-90...90).contains(payload.latitude), (-180...180).contains(payload.longitude),
              payload.latitude != 0 || payload.longitude != 0 else {
            throw OutingError.message("這個地點還缺少位置資訊，暫時無法加入地圖清單。")
        }
        guard payload.coordinateSystem != nil ||
                (payload.locationProvider != .amap && payload.locationProvider != .baidu) else {
            throw OutingError.message("這個地點的位置資訊尚未確認，暫時無法加入地圖清單。")
        }
        let system = payload.coordinateSystem ?? .wgs84
        let validProvenance: Bool
        switch system {
        case .wgs84:
            validProvenance = true
        case .gcj02:
            validProvenance = payload.locationProvider == .amap
        case .bd09:
            validProvenance = payload.locationProvider == .baidu
        }
        guard validProvenance else {
            throw OutingError.message("這個地點的位置資訊尚未確認，暫時無法加入地圖清單。")
        }
        let overlapCount = max(1, serverRow?.overlapCount ?? payload.overlapCount)
        let isOverlapping = (serverRow?.isOverlapping ?? payload.isOverlapping) || overlapCount >= 2
        let voteCount = max(0, serverRow?.voteCount ?? payload.voteCount)
        let viewerVoted = serverRow?.viewerVoted ?? payload.viewerVoted
        return SaveListItem(
            id: id, source: .mapCandidate, sourceID: "outing:\(id.uuidString)",
            title: title, subtitle: payload.subtitle,
            latitude: payload.latitude, longitude: payload.longitude, category: payload.category,
            rating: nil, reviewCount: nil, sourceURL: nil, photoURLs: [], note: nil,
            addedByDisplayName: addedBy, addedAt: addedAt,
            coordinateSystem: system,
            locationProvider: payload.locationProvider,
            addedByUserId: serverRow?.added_by ?? payload.addedByUserId,
            normalizedPlaceKey: serverRow?.normalizedPlaceKey ?? payload.normalizedPlaceKey,
            overlapCount: overlapCount,
            coSaverUserIds: serverRow?.coSaverUserIds ?? payload.coSaverUserIds,
            isOverlapping: isOverlapping,
            voteCount: voteCount,
            viewerVoted: viewerVoted
        )
    }

    private func clearSharedData() {
        sharedReadNeedsConnection = false
        lists = []
        selectedListID = nil
        items = []
        members = []
        posts = []
        unmappedItemCount = 0
        canonicalProfileID = nil
        pendingVoteItemIDs = []
        feedError = nil
        shareURL = nil
    }

    private static func isConnectionFailure(_ error: Error) -> Bool {
        let underlying: Error
        if case SupabaseError.networkError(let cause) = error {
            underlying = cause
        } else {
            underlying = error
        }
        guard let urlError = underlying as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    private static func userFacingErrorMessage(for error: Error) -> String {
        if let outingError = error as? OutingError, let description = outingError.errorDescription {
            return description
        }
        print("LiveOutingModel operation failed: \(error.localizedDescription)")
        return "暫時無法完成這項操作，請檢查網路後再試一次。"
    }

    private enum OutingError: LocalizedError {
        case message(String)
        case chooseList
        case invalidServerData

        var errorDescription: String? {
            switch self {
            case .message(let message): return message
            case .chooseList: return "清單不存在或存取權已變更，請重新選擇。"
            case .invalidServerData: return "這份共同清單暫時無法讀取，請重新載入。"
            }
        }
    }
}
#endif
