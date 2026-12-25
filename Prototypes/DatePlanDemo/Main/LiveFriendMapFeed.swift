#if SAVVY_MAIN_APP
import Combine
import Foundation

@MainActor
protocol LiveFriendPostsAPI {
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage
    func fetchSharedPost(id: UUID) async throws -> SharedPlacePost
    func putSharedPost(id: UUID, draft: SharedPostDraft) async throws -> SharedPlacePost
    func withdrawSharedPost(id: UUID) async throws
    func saveSharedPost(id: UUID) async throws -> Place
}

extension SupabaseService: LiveFriendPostsAPI {}

/// The map has its own lifetime. List ACLs and mutations cannot republish this feed.
@MainActor
final class LiveFriendMapFeed: ObservableObject {
    enum Filter: String, CaseIterable { case all, visited, recommended }

    @Published private(set) var entries: [LiveFriendMapPlace] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published var filter = Filter.all
    @Published var authorID: String?
    @Published private(set) var overlayEnabled = false
    private let overlayDefaults: UserDefaults?
    private var overlayKey: String {
        "savvy.friendOverlay." + SaveRecipientPlaceIdentity.id(source: "map", ownerSubject: owner).uuidString
    }
    private var revision = 0
    private var updatingFollowing = false
    private let service: (any LiveFriendPostsAPI)?
    let owner: String
    private let generation: Int
    private let isCurrent: @MainActor () -> Bool

    init(service: (any LiveFriendPostsAPI)?, owner: String, generation: Int, overlayDefaults: UserDefaults? = nil,
         isCurrent: @escaping @MainActor () -> Bool) {
        self.overlayDefaults = overlayDefaults
        self.service = service
        self.owner = owner
        self.generation = generation
        self.isCurrent = isCurrent
        if let overlayDefaults {
            filter = .recommended
            overlayEnabled = overlayDefaults.bool(forKey: overlayKey)
        }
    }

    func setOverlayEnabled(_ enabled: Bool) {
        guard available, let overlayDefaults else { return }
        overlayDefaults.set(enabled, forKey: overlayKey)
        overlayEnabled = enabled
        if !enabled { clear(resetFilters: true) }
    }

    /// Other voices are opt-in on the card. Never expand a person filter or an alert.
    func cardPosts(for pinID: String) -> [LiveFriendMapPlace] {
        let visible = filtered
        guard let lead = visible.first(where: { $0.pin.id == pinID }) else { return [] }
        let candidates = filter == .recommended && authorID == nil && overlayEnabled ? entries : visible
        let venue = lead.venueKey
        return [lead] + candidates.filter { $0.id != lead.id && $0.venueKey == venue }
    }

    func reminderReader() -> LiveFriendMapFeed {
        let reader = LiveFriendMapFeed(service: service, owner: owner, generation: generation, isCurrent: isCurrent)
        reader.filter = .recommended
        return reader
    }

    func matchingReminder(_ token: UUID) -> LiveMapPlace? {
        filtered.first { entry in
            guard entry.isRecommended, let key = SaveFriendReminderPoint.key(entry.pin.place) else { return false }
            return token == SaveFriendReminderPoint.token(owner: owner, key: key, coordinate: entry.pin.wgs84Coordinate)
        }?.pin
    }

    var available: Bool { service != nil && isCurrent() }

    var filtered: [LiveFriendMapPlace] {
        guard isCurrent() else { return [] }
        return entries.filter { entry in
            guard authorID == nil || authorID == entry.authorID else { return false }
            switch filter {
            case .all: return true
            case .visited: return entry.hasVisited
            case .recommended: return entry.isRecommended
            }
        }
    }

    var venues: [[LiveFriendMapPlace]] { LiveFriendMapPlace.groupedByVenue(filtered) }

    var authors: [LiveFriendMapPlace] {
        guard isCurrent() else { return [] }
        var seen = Set<String>()
        return entries.filter { seen.insert($0.authorID).inserted }
    }

    func clear(resetFilters: Bool = false) {
        revision &+= 1
        entries = []
        isLoading = false
        failed = false
        if resetFilters { authorID = nil; filter = overlayDefaults == nil ? .all : .recommended }
    }

    /// Re-check the full audience without telling the server which pin was tapped.
    /// Keep this read alive if the detail closes, but never cross map lifetimes.
    @discardableResult
    func refreshForSelection() -> Task<Void, Never> {
        clear()
        isLoading = true
        let ticket = revision
        return Task { [weak self] in
            guard let self, self.revision == ticket else { return }
            await self.refresh()
        }
    }

    func refresh() async {
        clear()
        guard overlayDefaults == nil || overlayEnabled else { return }
        let ticket = revision
        isLoading = true
        // A resume can race the server's unfollow. Keep the feed empty until
        // the write settles. A later clear() cancels this pending read.
        guard !updatingFollowing else { return }
        defer { if revision == ticket { isLoading = false } }
        do {
            var pins: [LiveFriendMapPlace] = []
            var ids = Set<UUID>()
            var cursors = Set<String>()
            var cursor: String?
            repeat {
                let page = try await request { try await $0.fetchSharedPosts(mine: false, filter: .all, cursor: cursor) }
                guard revision == ticket else { return }
                pins += LiveFriendMapPlace.projections(posts: page.items).filter { ids.insert($0.id).inserted }
                cursor = page.nextCursor
                if let cursor, !cursors.insert(cursor).inserted { throw URLError(.cannotParseResponse) }
            } while cursor != nil
            entries = pins
            // Keep the chosen author even when their last post disappears.
            // Showing someone else in their place would silently broaden the filter.
        } catch {
            if revision == ticket && isCurrent() && !Task.isCancelled { failed = true }
        }
    }

    func updateFollowing(reminders: SaveNearbyWakeupManager? = nil, _ action: @MainActor () async throws -> Void) async throws {
        guard !updatingFollowing else { throw CancellationError() }
        clear()
        updatingFollowing = true
        isLoading = true
        let result: Result<Void, Error>
        do {
            result = .success(try await request { _ in
                if let reminders { try await reminders.updateFriendAudience(owner: owner, action) }
                else { try await action() }
            })
        } catch { result = .failure(error) }
        updatingFollowing = false
        if isLoading && available && !Task.isCancelled { await refresh() }
        else { clear() }
        try result.get()
    }

    func savePost(id: UUID, into mapVM: MapViewModel) async throws -> Place {
        let place = try await request { try await $0.saveSharedPost(id: id) }
        guard mapVM.acceptFriendRestaurantSave(place, startedBy: owner, generation: generation) else {
            throw CancellationError()
        }
        return place
    }

    // Bind every operation before token retrieval and again before accepting a response.
    func request<T>(_ action: @MainActor (any LiveFriendPostsAPI) async throws -> T) async throws -> T {
        guard isCurrent(), !Task.isCancelled, let service else { throw CancellationError() }
        let result = try await SAVEPendingImportSessionScope.$current.withValue((generation: generation, owner: owner)) {
            try await action(service)
        }
        guard isCurrent(), !Task.isCancelled else { throw CancellationError() }
        return result
    }
}
#endif
