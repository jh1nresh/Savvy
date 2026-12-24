#if SAVVY_MAIN_APP
import Foundation
import MapKit

enum LiveMapOrigin: Equatable, Hashable {
    case saved, search, shared, publicPost
}

/// Cross-platform source filter for Tab 3 (Explore / Map).
/// Keeps confirmed `.saved` pins and unconfirmed `.publicPost` pins in separate origin lanes.
enum LiveExploreSourceFilter: String, CaseIterable, Identifiable, Equatable {
    case saved, all, friends, threads, instagram, xiaohongshu, youtube, tiktok, douyin, x
    var id: String { rawValue }
    var isSocialPlatform: Bool { socialPlatformKey != nil }

    var socialPlatformKey: String? {
        switch self {
        case .threads: "threads"
        case .instagram: "instagram"
        case .xiaohongshu: "xiaohongshu"
        case .youtube: "youtube"
        case .tiktok: "tiktok"
        case .douyin: "douyin"
        case .x: "x"
        case .saved, .all, .friends: nil
        }
    }

    var sourcePlatform: SourcePlatform? {
        socialPlatformKey.flatMap(SourcePlatform.init(rawValue:))
    }

    var symbol: String {
        if let key = socialPlatformKey {
            return Self.symbol(for: key)
        }
        switch self {
        case .saved: return "bookmark.fill"
        case .all: return "globe.asia.australia"
        case .friends: return "person.2.fill"
        default: return "link"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .saved:
            return language.localized(
                english: "Saved",
                traditionalChinese: "收藏",
                simplifiedChinese: "收藏",
                japanese: "保存済み",
                korean: "저장됨"
            )
        case .all:
            return language.localized(
                english: "All",
                traditionalChinese: "全部",
                simplifiedChinese: "全部",
                japanese: "すべて",
                korean: "전체"
            )
        case .friends:
            return language.localized(
                english: "Friends",
                traditionalChinese: "朋友",
                simplifiedChinese: "朋友",
                japanese: "友だち",
                korean: "친구"
            )
        case .threads: return "Threads"
        case .instagram: return "Instagram"
        case .xiaohongshu:
            return language.localized(
                english: "Xiaohongshu",
                traditionalChinese: "小紅書",
                simplifiedChinese: "小红书",
                japanese: "小紅書 (RED)",
                korean: "샤오홍슈"
            )
        case .youtube: return "YouTube"
        case .tiktok: return "TikTok"
        case .douyin:
            return language.localized(
                english: "Douyin",
                traditionalChinese: "抖音",
                simplifiedChinese: "抖音",
                japanese: "Douyin",
                korean: "더우인"
            )
        case .x: return "X"
        }
    }

    static func shortBadge(for platformRaw: String, language: AppLanguage) -> String {
        switch platformRaw.lowercased() {
        case "threads": "Threads"
        case "instagram": "IG"
        case "xiaohongshu":
            language.localized(
                english: "XHS",
                traditionalChinese: "小紅書",
                simplifiedChinese: "小红书",
                japanese: "小紅書",
                korean: "샤오홍슈"
            )
        case "youtube": "YouTube"
        case "tiktok": "TikTok"
        case "douyin":
            language.localized(
                english: "Douyin",
                traditionalChinese: "抖音",
                simplifiedChinese: "抖音",
                japanese: "Douyin",
                korean: "더우인"
            )
        case "x", "twitter": "X"
        default: platformRaw
        }
    }

    static func symbol(for platformRaw: String) -> String {
        switch platformRaw.lowercased() {
        case "threads": "at"
        case "instagram": "camera"
        case "xiaohongshu": "book.pages"
        case "youtube": "play.rectangle"
        case "tiktok", "douyin": "music.note"
        case "x", "twitter": "bubble.left"
        default: "link"
        }
    }

    private static func hostMatches(_ host: String, domains: [String]) -> Bool {
        domains.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    private static func fastLowercasedHost(from rawURL: String) -> String? {
        let utf8 = rawURL.utf8
        guard let colonIndex = utf8.firstIndex(of: UInt8(ascii: ":")) else { return nil }
        let afterColon = utf8.index(after: colonIndex)
        guard afterColon < utf8.endIndex, utf8[afterColon] == UInt8(ascii: "/") else { return nil }
        let afterFirstSlash = utf8.index(after: afterColon)
        guard afterFirstSlash < utf8.endIndex, utf8[afterFirstSlash] == UInt8(ascii: "/") else { return nil }
        var hostStart = utf8.index(after: afterFirstSlash)
        var authorityEnd = hostStart
        var needsFallback = false
        while authorityEnd < utf8.endIndex {
            let byte = utf8[authorityEnd]
            if byte == UInt8(ascii: "/") || byte == UInt8(ascii: "?") || byte == UInt8(ascii: "#") {
                break
            }
            if byte == UInt8(ascii: "@") {
                hostStart = utf8.index(after: authorityEnd)
            } else if byte == UInt8(ascii: "%") || byte == UInt8(ascii: "[") || byte >= 0x80 {
                needsFallback = true
            }
            authorityEnd = utf8.index(after: authorityEnd)
        }
        if needsFallback {
            return URLComponents(string: rawURL)?.host?.lowercased()
        }
        var hostEnd = authorityEnd
        var cursor = hostStart
        while cursor < authorityEnd {
            if utf8[cursor] == UInt8(ascii: ":") {
                hostEnd = cursor
                break
            }
            cursor = utf8.index(after: cursor)
        }
        guard hostStart < hostEnd else { return nil }
        return String(rawURL[hostStart..<hostEnd]).lowercased()
    }

    private static func savedSourceURLMatches(_ rawURL: String?, platformKey: String) -> Bool {
        guard let rawURL,
              let host = fastLowercasedHost(from: rawURL),
              !host.isEmpty else { return false }
        switch platformKey {
        case "threads": return hostMatches(host, domains: ["threads.com", "threads.net"])
        case "instagram": return hostMatches(host, domains: ["instagram.com"])
        case "xiaohongshu": return hostMatches(host, domains: ["xiaohongshu.com", "xhslink.com"])
        case "youtube": return hostMatches(host, domains: ["youtube.com", "youtu.be"])
        case "tiktok": return hostMatches(host, domains: ["tiktok.com"])
        case "douyin": return hostMatches(host, domains: ["douyin.com", "iesdouyin.com"])
        case "x": return hostMatches(host, domains: ["x.com", "twitter.com"])
        default: return false
        }
    }

    func matches(pin: LiveMapPlace) -> Bool {
        switch self {
        case .all: return true
        case .saved: return pin.origin == .saved || pin.origin == .search
        case .friends: return pin.origin == .shared || pin.origin == .search
        case .threads, .instagram, .xiaohongshu, .youtube, .tiktok, .douyin, .x:
            guard let key = socialPlatformKey else { return true }
            switch pin.origin {
            case .publicPost:
                if !pin.publicSourcePlatforms.isEmpty {
                    return pin.publicSourcePlatforms.contains(key)
                }
                return sourcePlatform.map { pin.publicSourcePlatform == $0 } ?? false
            case .saved:
                if let platform = sourcePlatform, pin.place.sourcePlatform == platform {
                    return true
                }
                return Self.savedSourceURLMatches(pin.place.sourceUrl, platformKey: key)
            case .shared: return false
            case .search: return true
            }
        }
    }
}

/// Pure Explore source state machine unifying source pills and layer toggles without deadlocks.
struct LiveExploreSourceState: Equatable {
    var sourceFilter: LiveExploreSourceFilter = .saved
    var savedOnly: Bool = true
    var showsFriends: Bool = false
    var broadenActiveList: Bool = false

    func isActiveListIsolated(hasSelectedList: Bool) -> Bool {
        showsFriends && hasSelectedList && !broadenActiveList && !sourceFilter.isSocialPlatform && sourceFilter != .saved
    }

    func wantsDiscovery(hasSelectedList: Bool) -> Bool {
        (!savedOnly || sourceFilter.isSocialPlatform)
            && !isActiveListIsolated(hasSelectedList: hasSelectedList)
            && sourceFilter != .saved
            && sourceFilter != .friends
    }

    mutating func select(_ source: LiveExploreSourceFilter) {
        sourceFilter = source
        switch source {
        case .saved:
            savedOnly = true; showsFriends = false; broadenActiveList = false
        case .all:
            savedOnly = false; showsFriends = false; broadenActiveList = false
        case .friends:
            showsFriends = true; broadenActiveList = false
        case .threads, .instagram, .xiaohongshu, .youtube, .tiktok, .douyin, .x:
            savedOnly = false; showsFriends = false; broadenActiveList = false
        }
    }

    mutating func setSavedOnly(_ enabled: Bool) {
        savedOnly = enabled
        if enabled {
            broadenActiveList = false
            if sourceFilter == .all || sourceFilter.isSocialPlatform { sourceFilter = .saved }
        } else if sourceFilter == .saved {
            sourceFilter = .all
        }
    }

    mutating func setShowsFriends(_ enabled: Bool) {
        showsFriends = enabled
        if !enabled {
            broadenActiveList = false
            if sourceFilter == .friends { sourceFilter = savedOnly ? .saved : .all }
        } else if sourceFilter == .saved || sourceFilter.isSocialPlatform {
            sourceFilter = .friends
        }
    }

    mutating func setBroadenActiveList(_ enabled: Bool) {
        broadenActiveList = enabled
        if enabled {
            showsFriends = true; savedOnly = false; sourceFilter = .all
        } else if showsFriends {
            sourceFilter = .friends
        }
    }

    mutating func openTripList() {
        showsFriends = true; broadenActiveList = false; sourceFilter = .friends
    }

    mutating func reset() {
        self = LiveExploreSourceState()
    }
}

/// O(n) spatial hash grid pin clustering, strictly partitioned by confirmation origin
/// (`.saved`, `.shared`, `.search`, `.publicPost`) so confirmed personal saves and unconfirmed
/// candidates never merge into one ambiguous marker.
struct LiveExplorePinGroup: Identifiable {
    let id: String
    let pins: [LiveMapPlace]
    let center: CLLocationCoordinate2D
    var origin: LiveMapOrigin { pins[0].origin }
    var isPublicOnly: Bool { origin == .publicPost }
    var hasSavedPlace: Bool { origin == .saved }
    var hasVisitedPlace: Bool { origin == .saved && pins.contains { $0.place.status == .visited } }

    init(pins: [LiveMapPlace], center: CLLocationCoordinate2D) {
        self.pins = pins
        self.center = center
        self.id = Self.structuralID(for: pins)
    }

    private static func originKey(_ origin: LiveMapOrigin) -> String {
        switch origin {
        case .saved: "saved"
        case .search: "search"
        case .shared: "shared"
        case .publicPost: "publicPost"
        }
    }

    /// Deterministic structural identity encoding origin, cardinality, and sorted members so
    /// Cluster <-> Single collapses and `N -> 0 -> N` category switches never collide in SwiftUI `Map` `ForEach`.
    static func structuralID(for pins: [LiveMapPlace]) -> String {
        guard let first = pins.first else { return "empty" }
        let key = originKey(first.origin)
        if pins.count == 1 {
            return "single:\(key):\(first.id)"
        }
        let members = pins.map(\.id).sorted().joined(separator: ",")
        return "cluster:\(key):\(pins.count):\(members)"
    }

    func zoomRegion(currentSpan: MKCoordinateSpan) -> MKCoordinateRegion? {
        guard pins.count > 1,
              currentSpan.latitudeDelta.isFinite, currentSpan.longitudeDelta.isFinite,
              currentSpan.latitudeDelta > 0, currentSpan.longitudeDelta > 0,
              max(currentSpan.latitudeDelta, currentSpan.longitudeDelta) > 0.0016 else { return nil }
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLon = Double.greatestFiniteMagnitude
        var maxLon = -Double.greatestFiniteMagnitude
        for pin in pins {
            let lat = Self.clampedLat(pin.coordinate.latitude)
            let lon = Self.clampedLon(pin.coordinate.longitude)
            if lat < minLat { minLat = lat }
            if lat > maxLat { maxLat = lat }
            if lon < minLon { minLon = lon }
            if lon > maxLon { maxLon = lon }
        }
        let spreadLat = maxLat - minLat
        let spreadLon = maxLon - minLon
        guard max(spreadLat, spreadLon) > 0.00025 else { return nil }
        let clampedCurLat = min(currentSpan.latitudeDelta, 180.0)
        let clampedCurLon = min(currentSpan.longitudeDelta, 360.0)
        let nextLat = min(max(spreadLat * 2.2, 0.0012), clampedCurLat * 0.45)
        let nextLon = min(max(spreadLon * 2.2, 0.0012), clampedCurLon * 0.45)
        guard nextLat.isFinite, nextLon.isFinite, nextLat > 0, nextLon > 0 else { return nil }
        return MKCoordinateRegion(center: center,
                                  span: MKCoordinateSpan(latitudeDelta: nextLat, longitudeDelta: nextLon))
    }

    func selectionTitle(for pin: LiveMapPlace) -> String {
        let name = pin.place.name
        let hasSameNameNeighbor = pins.contains {
            $0.id != pin.id && $0.place.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        return hasSameNameNeighbor ? "\(name) · \(pin.place.address)" : name
    }

    private struct CellKey: Hashable {
        let origin: LiveMapOrigin
        let latBucket: Int
        let lonBucket: Int
    }

    private static func clampedLat(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -90.0), 90.0) : 0.0
    }

    private static func clampedLon(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -180.0), 180.0) : 0.0
    }

    static func group(_ pins: [LiveMapPlace], span: MKCoordinateSpan? = nil) -> [Self] {
        guard !pins.isEmpty else { return [] }
        let cellLat: Double
        let cellLon: Double
        if let span, span.latitudeDelta.isFinite, span.longitudeDelta.isFinite,
           span.latitudeDelta > 0, span.longitudeDelta > 0 {
            // Calibrated collision-only clustering (~7.8% viewport ≈ 34pt circular pin diameter) so
            // individual photo coins never half-overlap while nearby venues fold cleanly into photo stacks.
            cellLat = max(0.00014, min(span.latitudeDelta, 180.0) * 0.078)
            cellLon = max(0.00014, min(span.longitudeDelta, 360.0) * 0.078)
        } else {
            cellLat = 0.00005
            cellLon = 0.00005
        }
        var cellGroups: [CellKey: [Int]] = [:]
        cellGroups.reserveCapacity(min(pins.count, 512))
        var buckets: [[LiveMapPlace]] = []
        var latSums: [Double] = []
        var lonSums: [Double] = []
        var groupKeys: [CellKey] = []
        for pin in pins {
            let lat = clampedLat(pin.coordinate.latitude)
            let lon = clampedLon(pin.coordinate.longitude)
            let latBucket = Int(floor(lat / cellLat))
            let lonBucket = Int(floor(lon / cellLon))

            var bestIdx: Int?
            var bestDistSq = Double.greatestFiniteMagnitude
            for dLat in -1...1 {
                for dLon in -1...1 {
                    let neighbor = CellKey(origin: pin.origin,
                                           latBucket: latBucket + dLat,
                                           lonBucket: lonBucket + dLon)
                    guard let candidates = cellGroups[neighbor] else { continue }
                    for idx in candidates {
                        let count = Double(buckets[idx].count)
                        let dLatNorm = abs(lat - latSums[idx] / count) / cellLat
                        let dLonNorm = abs(lon - lonSums[idx] / count) / cellLon
                        guard dLatNorm <= 1.0 && dLonNorm <= 1.0 else { continue }
                        let distSq = dLatNorm * dLatNorm + dLonNorm * dLonNorm
                        if distSq < bestDistSq || (distSq == bestDistSq && idx < (bestIdx ?? Int.max)) {
                            bestDistSq = distSq
                            bestIdx = idx
                        }
                    }
                }
            }

            if let idx = bestIdx {
                buckets[idx].append(pin)
                latSums[idx] += lat
                lonSums[idx] += lon
                let count = Double(buckets[idx].count)
                let newKey = CellKey(origin: pin.origin,
                                     latBucket: Int(floor((latSums[idx] / count) / cellLat)),
                                     lonBucket: Int(floor((lonSums[idx] / count) / cellLon)))
                let oldKey = groupKeys[idx]
                if newKey != oldKey {
                    if var list = cellGroups[oldKey] {
                        list.removeAll { $0 == idx }
                        cellGroups[oldKey] = list.isEmpty ? nil : list
                    }
                    cellGroups[newKey, default: []].append(idx)
                    groupKeys[idx] = newKey
                }
            } else {
                let newIdx = buckets.count
                let key = CellKey(origin: pin.origin, latBucket: latBucket, lonBucket: lonBucket)
                cellGroups[key, default: []].append(newIdx)
                buckets.append([pin])
                latSums.append(lat)
                lonSums.append(lon)
                groupKeys.append(key)
            }
        }
        return (0..<buckets.count).map { idx in
            let list = buckets[idx]
            let count = Double(list.count)
            let center = CLLocationCoordinate2D(latitude: clampedLat(latSums[idx] / count),
                                                longitude: clampedLon(lonSums[idx] / count))
            return Self(pins: list, center: center)
        }
    }
}

/// Deterministic List-First map pin projection shared between LivePlanningMapRoot and unit tests.
@MainActor
enum LiveMapPinScope {
    static func resolve(
        saved: [LiveMapPlace],
        discovery: [LiveMapPlace],
        friendEntries: [LiveFriendMapPlace],
        groupPlaces: [LiveMapPlace],
        savedPlaces: [Place],
        searchPin: LiveMapPlace? = nil,
        savedOnly: Bool = true,
        showsFriends: Bool = false,
        hasActiveCollaborativeList: Bool = false,
        broadenActiveList: Bool = false,
        city: LiveCityFilter = .all,
        category: PlaceCategory? = nil,
        status: PlaceStatus? = nil,
        sourceFilter: LiveExploreSourceFilter = .all
    ) -> [LiveMapPlace] {
        let savedStatusByKey: [LivePublicDiscoveryVenueKey: PlaceStatus] = Dictionary(
            savedPlaces.compactMap { place in
                LivePublicDiscoveryVenueKey(savedPlace: place).map { ($0, place.status) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        func matches(_ pin: LiveMapPlace, friendVisited: Bool? = nil) -> Bool {
            guard sourceFilter.matches(pin: pin) else { return false }
            guard city.matches(address: pin.place.address, coordinate: pin.coordinate) else { return false }
            guard category == nil || pin.place.category == category else { return false }
            if let status {
                switch pin.origin {
                case .saved:
                    return pin.place.status == status
                case .shared:
                    if let friendVisited {
                        return status == .visited ? friendVisited : !friendVisited
                    }
                    if let key = LivePublicDiscoveryVenueKey(savedPlace: pin.place),
                       let ownedStatus = savedStatusByKey[key] {
                        return ownedStatus == status
                    }
                    return status == .wantToGo
                case .publicPost:
                    return false
                case .search:
                    return true
                }
            }
            return true
        }

        var values: [LiveMapPlace] = []
        if showsFriends && hasActiveCollaborativeList && !broadenActiveList && !sourceFilter.isSocialPlatform && sourceFilter != .saved {
            values = groupPlaces.filter { matches($0) }
        } else {
            if sourceFilter != .friends {
                values = saved.filter { matches($0) }
            }
            if !savedOnly || sourceFilter.isSocialPlatform {
                values += discovery.filter { matches($0) }
            }
            if (showsFriends || sourceFilter == .friends) && !sourceFilter.isSocialPlatform && sourceFilter != .saved {
                let groupedFriends = LiveFriendMapPlace.groupedByVenue(friendEntries)
                let friends: [LiveMapPlace] = groupedFriends.compactMap { group in
                    guard let pin = group.first?.pin else { return nil }
                    let anyVisited = group.contains(where: \.hasVisited)
                    return matches(pin, friendVisited: anyVisited) ? pin : nil
                }
                let friendIndex = LivePlaceMatchIndex(friends.map(\.place))
                let listCandidates = groupPlaces.filter { groupPin in
                    matches(groupPin) && !friendIndex.containsMatch(for: groupPin.place)
                }
                values += friends + listCandidates
            }
        }
        if let searchPin, !values.contains(where: { $0.id == searchPin.id }) {
            values.append(searchPin)
        }
        return values
    }
}

/// An ephemeral venue projection. Only `.saved` represents the account's collection.
/// Creating or sharing this value never confirms a place or records a visit.
struct LiveMapPlace: Identifiable {
    let id: String
    let place: Place
    let origin: LiveMapOrigin
    let sourceLabel: String
    var nativeMapItem: MKMapItem? = nil
    var publicSourceURL: String? = nil
    var publicSourcePlatform: SourcePlatform? = nil
    var publicSourcePlatforms: Set<String> = []
    private let payload: SaveListItem

    var mapKitCoordinate: CLLocationCoordinate2D { place.mapKitCoordinate }
    var wgs84Coordinate: CLLocationCoordinate2D { place.wgs84Coordinate }
    var coordinate: CLLocationCoordinate2D { mapKitCoordinate }
    var listPayload: SaveListItem { payload }

    /// Reuse the canonical venue identity rule; preserve the account's real ID,
    /// note and visit state instead of relabeling a native duplicate as unsaved.
    func existingSavedProjection(in places: [Place]) -> LiveMapPlace? {
        guard let owned = places.first(where: { $0.matches(place) }),
              var projection = Self.saved(owned) else { return nil }
        projection.nativeMapItem = nativeMapItem
        return projection
    }

    /// User confirmation input only. A projection does not become a saved place until
    /// the canonical MapViewModel save completes; no sender memory becomes evidence.
    var confirmationCandidate: SaveMapCandidate? {
        guard origin != .saved, place.isMapKitMappable else { return nil }
        let mapKit = place.mapKitCoordinate
        let wgs84 = place.wgs84Coordinate
        var components = URLComponents(string: "https://maps.apple.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: place.name),
                                 URLQueryItem(name: "ll", value: "\(mapKit.latitude),\(mapKit.longitude)")]
        return SaveMapCandidate(
            id: id, title: place.name, subtitle: place.address,
            latitude: wgs84.latitude, longitude: wgs84.longitude,
            category: payload.category,
            sourceURL: origin == .publicPost ? publicSourceURL : (origin == .search ? components.url?.absoluteString : nil),
            sourcePlatform: origin == .publicPost ? (publicSourcePlatform ?? .other) : (origin == .search ? .appleMaps : .other),
            evidence: origin == .search ? ["Apple Maps POI"] : []
        )
    }

    static func saved(_ place: Place) -> LiveMapPlace? {
        guard place.isMapKitMappable else { return nil }
        return makeSavedProjection(place)
    }

    static func reviewPreview(_ candidate: PlaceReviewCandidate) -> LiveMapPlace? {
        guard candidate.status != "source_only",
              candidate.hasReliableCoordinates,
              let latitude = candidate.latitude,
              let longitude = candidate.longitude else { return nil }
        let place = Place.from(candidate)
        guard place.isMapKitMappable else { return nil }
        let id = "review:\(candidate.id.uuidString)"
        let payload = venuePayload(
            id: id,
            source: .savedPlace,
            sourceID: candidate.id.uuidString,
            name: place.name,
            address: place.address,
            latitude: latitude,
            longitude: longitude,
            category: place.category,
            coordinateSystem: place.coordinateSystem,
            provider: place.locationProvider,
            googleID: place.googlePlaceId,
            addedAt: candidate.createdAt
        )
        return LiveMapPlace(
            id: id,
            place: place,
            origin: .search,
            sourceLabel: "待確認",
            payload: payload
        )
    }

    static func activeSearchPin(
        _ searchPin: LiveMapPlace?,
        reviewCandidates: [PlaceReviewCandidate]
    ) -> LiveMapPlace? {
        guard let searchPin else { return nil }
        guard searchPin.id.hasPrefix("review:") else { return searchPin }
        guard let reviewID = UUID(uuidString: String(searchPin.id.dropFirst("review:".count))),
              reviewCandidates.contains(where: { $0.id == reviewID && $0.status != "source_only" }) else {
            return nil
        }
        return searchPin
    }

    /// Detail-sheet projection for any confirmed saved place, including
    /// source-only entries without map coordinates. Map pins continue to use
    /// `saved(_:)` so unmapped entries never appear on the map.
    static func savedDetail(_ place: Place) -> LiveMapPlace {
        makeSavedProjection(place)
    }

    private static func makeSavedProjection(_ place: Place) -> LiveMapPlace {
        let id = "saved:\(place.id.uuidString)"
        let payload = venuePayload(
            id: id, source: .savedPlace, sourceID: place.id.uuidString,
            name: place.name, address: place.address,
            latitude: place.latitude, longitude: place.longitude, category: place.category,
            coordinateSystem: place.coordinateSystem, provider: place.locationProvider,
            googleID: place.googlePlaceId, addedAt: place.createdAt
        )
        // Preserve the actual saved value, including its status; sanitize only the payload.
        return LiveMapPlace(id: id, place: place, origin: .saved,
                            sourceLabel: "已收藏", payload: payload)
    }

    private static let leadingAddressSeparators = CharacterSet(charactersIn: ",，、·•|｜/:：-–—\n\r")
    private static let streetTypeContinuations: Set<String> = [
        "street", "st", "avenue", "ave", "road", "rd", "boulevard", "blvd",
        "lane", "ln", "drive", "dr", "way", "place", "pl", "court", "ct",
        "terrace", "ter", "plaza", "square", "sq", "highway", "hwy",
        "parkway", "pkwy", "alley", "aly", "circle", "cir", "loop",
        "trail", "trl", "sec", "section"
    ]

    /// Strips a duplicated leading venue `name` from Apple Maps `MKPlacemark.title`
    /// while preserving street/district/city lines and avoiding false strips when
    /// the street itself shares a leading word with the venue name.
    static func cleanedSearchAddress(title: String?, name: String) -> String {
        let cleanedTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else { return "" }
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty,
              let match = cleanedTitle.range(
                of: cleanedName,
                options: [.anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive]
              ) else {
            return cleanedTitle
        }
        if match.upperBound == cleanedTitle.endIndex {
            return ""
        }
        let after = cleanedTitle[match.upperBound...]
        let trimmedAfterSpaces = after.drop(while: { $0.isWhitespace && !$0.isNewline })
        if let first = trimmedAfterSpaces.first,
           first.unicodeScalars.allSatisfy({ leadingAddressSeparators.contains($0) }) {
            let stripped = trimmedAfterSpaces
                .drop(while: { $0.isWhitespace || $0.unicodeScalars.allSatisfy({ leadingAddressSeparators.contains($0) }) })
            return String(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let firstChar = after.first, firstChar.isWhitespace else {
            return cleanedTitle
        }
        let remainder = String(trimmedAfterSpaces).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remainder.isEmpty else { return "" }
        let firstToken = remainder
            .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" || $0 == "." })
            .first
            .map { $0.lowercased() } ?? ""
        if streetTypeContinuations.contains(firstToken) {
            return cleanedTitle
        }
        return remainder
    }

    static func search(_ item: MKMapItem) -> LiveMapPlace? {
        let rawName = (item.name ?? item.placemark.name ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty else { return nil }
        let coordinate = item.placemark.coordinate
        guard ChinaCoordinateTransform.isValid(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return nil
        }
        let wgs84 = ChinaCoordinateTransform.wgs84Coordinate(
            fromMapKitLatitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let rawAddress = Self.cleanedSearchAddress(title: item.placemark.title, name: rawName)
        let name = SavePlaceScriptNormalizer.normalizePlaceName(rawName)
        let address = SavePlaceScriptNormalizer.normalizePlaceAddress(rawAddress)
        let providerID: String?
        if #available(iOS 18.0, *) {
            providerID = item.identifier?.rawValue
        } else {
            providerID = nil
        }
        // Bit patterns avoid locale/rounding changes. Length prefixes avoid ambiguous joins.
        let fallback = "\(name.utf8.count):\(name):\(address.utf8.count):\(address):"
            + "\(coordinate.latitude.bitPattern):\(coordinate.longitude.bitPattern)"
        let id = "search:\(stableUUID(providerID ?? fallback).uuidString)"
        let payload = venuePayload(
            id: id, source: .mapCandidate, sourceID: providerID ?? id,
            name: name, address: address,
            latitude: wgs84.latitude, longitude: wgs84.longitude,
            category: PlaceCategory.from(pointOfInterestCategory: item.pointOfInterestCategory),
            coordinateSystem: .wgs84, provider: .appleMaps, googleID: nil,
            addedAt: unknownCreationDate
        )
        var place = candidatePlace(payload, markerID: id)
        place.sourcePlatform = .appleMaps
        place.providerPlaceId = providerID
        var projection = candidate(id: id, place: place, origin: .search,
                                   label: "搜尋結果候選", payload: payload)
        projection?.nativeMapItem = item
        return projection
    }

    static func shared(_ item: SaveListItem, listID: UUID) -> LiveMapPlace? {
        guard item.latitude.isFinite, item.longitude.isFinite else { return nil }
        let id = "list:\(listID.uuidString):\(item.id.uuidString)"
        let payload = venuePayload(
            id: id, source: .mapCandidate, sourceID: item.source == .mapCandidate ? item.sourceID : id,
            name: item.title, address: item.subtitle,
            latitude: item.latitude, longitude: item.longitude, category: item.category,
            coordinateSystem: item.coordinateSystem, provider: item.locationProvider,
            googleID: item.googlePlaceId, addedAt: item.addedAt
        )
        return candidate(id: id, place: candidatePlace(payload, markerID: id),
                         origin: .shared, label: "隊伍候選", payload: payload)
    }

    static func sharedPost(_ post: SharedPlacePost) -> LiveMapPlace? {
        guard let latitude = post.latitude, let longitude = post.longitude,
              latitude.isFinite, longitude.isFinite else { return nil }
        let id = "post:\(post.id.uuidString)"
        let payload = venuePayload(
            id: id, source: .mapCandidate, sourceID: post.provider_place_id ?? id,
            name: post.name, address: post.address, latitude: latitude, longitude: longitude,
            category: PlaceCategory(rawValue: post.category),
            coordinateSystem: post.coordinate_system, provider: post.location_provider,
            googleID: post.google_place_id,
            addedAt: SupabaseDateCoding.parseISO(post.shared_at) ?? unknownCreationDate
        )
        var place = candidatePlace(payload, markerID: id)
        place.providerPlaceId = post.provider_place_id
        // The author's status, caption, stars and identity are not recipient memory.
        return candidate(id: id, place: place, origin: .shared,
                         label: "朋友已分享", payload: payload)
    }

    static func discovery(_ venue: LivePublicDiscoveryVenue) -> LiveMapPlace? {
        let value = venue.place
        guard value.latitude.isFinite, value.longitude.isFinite else { return nil }
        let id = "public:\(venue.id)"
        let payload = venuePayload(id: id, source: .mapCandidate, sourceID: value.providerPlaceID,
            name: value.name, address: value.address, latitude: value.latitude, longitude: value.longitude,
            category: PlaceCategory(rawValue: value.category), coordinateSystem: value.placeCoordinateSystem,
            provider: PlaceMatchProvider(rawValue: value.provider),
            googleID: value.provider == "google_places" ? value.providerPlaceID : nil, addedAt: unknownCreationDate)
        var place = candidatePlace(payload, markerID: id)
        place.providerPlaceId = value.providerPlaceID
        var pin = candidate(id: id, place: place, origin: .publicPost, label: "公開貼文 · 尚未收藏", payload: payload)
        pin?.publicSourceURL = venue.posts.first?.sourceURL
        pin?.publicSourcePlatform = venue.posts.first.flatMap { SourcePlatform(rawValue: $0.platform) }
        pin?.publicSourcePlatforms = Set(venue.posts.map { $0.platform.lowercased() })
        return pin
    }

    /// Projects a 73-city canonical social-consensus place into a map discovery pin (`.publicPost`).
    /// Preserves a deterministic UUID (`stableSavedUUID`) so `CanonicalSocialConsensusStore.resolve(for:)`
    /// resolves 1:1 in O(1) even if the user later saves and renames the place.
    static func canonicalDiscovery(_ resolved: ResolvedPlaceConsensus, chinese: Bool = false) -> LiveMapPlace? {
        canonicalDiscovery(resolved, language: chinese ? .traditionalChinese : .english)
    }

    static func canonicalDiscovery(_ resolved: ResolvedPlaceConsensus, language: AppLanguage) -> LiveMapPlace? {
        let record = resolved.place
        guard record.canonicalWgs84.isValid else { return nil }
        let id = "canonical:\(record.savvyPlaceId)"
        let googleID = record.externalRefs.googlePlaceId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let amapID = record.externalRefs.amapId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appleMuid = record.externalRefs.appleMuid?.trimmingCharacters(in: .whitespacesAndNewlines)

        let provider: PlaceMatchProvider?
        let providerPlaceID: String
        if let googleID, !googleID.isEmpty {
            provider = .googlePlaces
            providerPlaceID = googleID
        } else if let amapID, !amapID.isEmpty {
            provider = .amap
            providerPlaceID = amapID
        } else if let appleMuid, !appleMuid.isEmpty {
            provider = .appleMaps
            providerPlaceID = appleMuid
        } else {
            provider = nil
            providerPlaceID = record.savvyPlaceId
        }

        let displayName = record.displayName(language: language)
        let trimmedAddress = record.address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let address = trimmedAddress.isEmpty ? record.formattedCityName : trimmedAddress
        let payload = venuePayload(
            id: id,
            source: .mapCandidate,
            sourceID: providerPlaceID,
            name: displayName,
            address: address,
            latitude: record.canonicalWgs84.lat,
            longitude: record.canonicalWgs84.lng,
            category: PlaceCategory.fromClipSnapshot(record.category),
            coordinateSystem: .wgs84,
            provider: provider,
            googleID: provider == .googlePlaces ? providerPlaceID : nil,
            addedAt: unknownCreationDate
        )
        var place = payload.asPlace(
            id: CanonicalSocialConsensusStore.stableSavedUUID(for: record.savvyPlaceId),
            createdAt: payload.addedAt,
            includeSenderMemory: false
        )
        place.category = payload.category ?? .food
        place.recommender = nil
        place.providerPlaceId = providerPlaceID
        var pin = candidate(
            id: id,
            place: place,
            origin: .publicPost,
            label: resolved.compactBadgeLabel(language: language),
            payload: payload
        )
        pin?.publicSourceURL = resolved.verifiedSources.first?.externalURL?.absoluteString
        pin?.publicSourcePlatform = resolved.verifiedSources.first.flatMap { SourcePlatform(rawValue: $0.platform.lowercased()) }
        pin?.publicSourcePlatforms = Set(resolved.verifiedSources.map { $0.platform.lowercased() })
        return pin
    }

    private static func candidate(
        id: String, place: Place, origin: LiveMapOrigin, label: String, payload: SaveListItem
    ) -> LiveMapPlace? {
        guard place.isMapKitMappable else { return nil }
        return LiveMapPlace(id: id, place: place, origin: origin, sourceLabel: label, payload: payload)
    }

    private static func candidatePlace(_ payload: SaveListItem, markerID: String) -> Place {
        var place = payload.asPlace(id: stableUUID(markerID), createdAt: payload.addedAt,
                                    includeSenderMemory: false)
        // Place requires a category; keep unknown payload categories nil rather than exporting
        // this generic display fallback as source evidence. `.wantToGo` is its candidate default,
        // never proof of a confirmed save; `origin` remains the collection-membership authority.
        place.category = payload.category ?? .attraction
        place.recommender = nil
        return place
    }

    /// Explicit allowlist: never use `from(place:)`, which includes private memory and photos.
    private static func venuePayload(
        id: String, source: SaveListItemSource, sourceID: String,
        name: String, address: String, latitude: Double, longitude: Double,
        category: PlaceCategory?, coordinateSystem: PlaceCoordinateSystem?,
        provider: PlaceMatchProvider?, googleID: String?, addedAt: Date
    ) -> SaveListItem {
        let safeLatitude = latitude.isFinite ? latitude : 0
        let safeLongitude = longitude.isFinite ? longitude : 0
        return SaveListItem(
            id: stableUUID(id), source: source, sourceID: sourceID,
            title: name, subtitle: address, latitude: safeLatitude, longitude: safeLongitude,
            category: category, rating: nil, reviewCount: nil, sourceURL: nil,
            photoURLs: [], note: nil, addedByDisplayName: "", addedAt: addedAt,
            extraPlaceIds: nil, coordinateSystem: coordinateSystem, locationProvider: provider,
            providerMapUrl: nil, googlePlaceId: googleID
        )
    }

    private static func stableUUID(_ source: String) -> UUID {
        SaveRecipientPlaceIdentity.id(source: "live-map:\(source)", ownerSubject: nil)
    }

    // Required storage field only; a search result provides no venue creation timestamp.
    private static var unknownCreationDate: Date { Date(timeIntervalSince1970: 0) }
}

/// District-level trending / hot-area heat zone rendered on the 2D MapKit overview
/// and used for subtle street-level hot-spot badges.
struct LiveMapHeatZone: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let latitude: Double
    let longitude: Double
    let radiusMeters: CLLocationDistance
    let discussionCount: Int
    let placeCount: Int
    let heatScore: Double
    let isSocialBacked: Bool
    let hotPlaceIDs: Set<String>

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(
        id: String,
        label: String,
        center: CLLocationCoordinate2D,
        radiusMeters: CLLocationDistance,
        discussionCount: Int,
        placeCount: Int,
        heatScore: Double,
        isSocialBacked: Bool,
        hotPlaceIDs: Set<String>
    ) {
        self.id = id
        self.label = label
        self.latitude = center.latitude
        self.longitude = center.longitude
        self.radiusMeters = radiusMeters
        self.discussionCount = discussionCount
        self.placeCount = placeCount
        self.heatScore = heatScore
        self.isSocialBacked = isSocialBacked
        self.hotPlaceIDs = hotPlaceIDs
    }

    func subtitle(language: AppLanguage) -> String {
        if isSocialBacked {
            return language.localized(
                english: "Trending",
                traditionalChinese: "大家在討論",
                simplifiedChinese: "大家在讨论",
                japanese: "話題のエリア",
                korean: "화제의 장소"
            )
        }
        return language.localized(
            english: "Hot area",
            traditionalChinese: "熱門聚集",
            simplifiedChinese: "热门聚集",
            japanese: "人気エリア",
            korean: "인기 지역"
        )
    }
}

/// Pure O(n) spatial-hash district heat-zone engine.
///
/// Primary signal: public social discovery venues weighted by post recency (1.5x within 14d)
/// and cross-platform consensus (1.35x when >= 2 platforms discuss the venue).
/// Fallback signal when discovery venues are empty: saved places carrying a social `sourceUrl`
/// or dense saved neighborhood clusters (>= 2 saved spots in the same ~650m cell), honestly
/// marked `isSocialBacked = false`.
enum LiveMapHeatZoneEngine {
    static let defaultEnabled = false
    static let cellMeters: Double = 650.0
    static let maxZones = 5
    static let minRadiusMeters: CLLocationDistance = 320.0
    static let maxRadiusMeters: CLLocationDistance = 850.0
    static let recencyWindowSeconds: TimeInterval = 14.0 * 86_400.0
    static let recencyMultiplier: Double = 1.5
    static let crossPlatformMultiplier: Double = 1.35

    private static let latStepDegrees: Double = cellMeters / 111_320.0
    private static let nonAdministrativeSuffixes: Set<String> = [
        "小區", "社區", "園區", "景區", "商區", "特區", "街區", "地區",
        "校區", "港區", "廠區", "工區", "展區", "片區", "郊區"
    ]
    private static let cjkCityDistrictRegex = try! NSRegularExpression(
        pattern: #"(?:台北市|新北市|桃園市|台中市|台南市|高雄市|基隆市|新竹市|嘉義市|新竹縣|苗栗縣|彰化縣|南投縣|雲林縣|嘉義縣|屏東縣|宜蘭縣|花蓮縣|台東縣|澎湖縣|金門縣|連江縣|上海市|北京市|深圳市|廣州市|成都市|杭州市|南京市|蘇州市|重慶市|天津市|武漢市|西安市|廈門市)([\p{Han}]{1,4}[區鄉鎮])"#
    )
    private static let cjkStandaloneDistrictRegex = try! NSRegularExpression(
        pattern: #"(?:^|[0-9\s,，台灣省中國]+)([\p{Han}]{2,4}[區鄉鎮])"#
    )
    private static let englishDistrictRegex = try! NSRegularExpression(
        pattern: #"\b([A-Za-z][A-Za-z'\-]{1,20}(?:\s+[A-Za-z][A-Za-z'\-]{1,20})?)\s+District\b"#,
        options: [.caseInsensitive]
    )

    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let calendarDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func parsePostDate(publishedAt: String?, publishedOn: String?) -> Date? {
        if let raw = publishedAt?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if let date = isoFormatterWithFractional.date(from: raw) ?? isoFormatterBasic.date(from: raw) {
                return date
            }
        }
        if let raw = publishedOn?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return calendarDayFormatter.date(from: raw)
        }
        return nil
    }

    private struct CellKey: Hashable {
        let lat: Int
        let lon: Int
    }

    private struct Bucket {
        var weightedLatSum: Double = 0
        var weightedLonSum: Double = 0
        var totalWeight: Double = 0
        var discussionCount: Int = 0
        var placeCount: Int = 0
        var hasSocialSourceURL: Bool = false
        var points: [(lat: Double, lon: Double)] = []
        var addresses: [String] = []
        var hotPlaceIDs: Set<String> = []
    }

    static func compute(
        discoveryVenues: [LivePublicDiscoveryVenue],
        savedPlaces: [Place],
        referenceDate: Date = Date()
    ) -> [LiveMapHeatZone] {
        // Pre-index saved places by venue key and spatial cell in O(n) so social-backed
        // zones also badge matching/co-located saved pins at street zoom.
        var savedIDsByVenueKey: [LivePublicDiscoveryVenueKey: [String]] = [:]
        var savedIDsByCell: [CellKey: [String]] = [:]
        var validSaved: [(place: Place, wgsLat: Double, wgsLon: Double, cell: CellKey)] = []
        validSaved.reserveCapacity(savedPlaces.count)

        for place in savedPlaces {
            guard place.hasValidCoordinate, place.isMapKitMappable else { continue }
            let wgs = place.wgs84Coordinate
            guard isValidNonZeroCoordinate(latitude: wgs.latitude, longitude: wgs.longitude) else { continue }
            let cell = cellKey(latitude: wgs.latitude, longitude: wgs.longitude)
            let savedPinID = "saved:\(place.id.uuidString)"
            savedIDsByCell[cell, default: []].append(savedPinID)
            if let key = LivePublicDiscoveryVenueKey(savedPlace: place) {
                savedIDsByVenueKey[key, default: []].append(savedPinID)
            }
            validSaved.append((place, wgs.latitude, wgs.longitude, cell))
        }

        // Primary signal: public social discovery venues.
        var socialBuckets: [CellKey: Bucket] = [:]
        for venue in discoveryVenues {
            guard !venue.posts.isEmpty else { continue }
            let wgs = venue.place.wgs84Coordinate
            guard isValidNonZeroCoordinate(latitude: wgs.latitude, longitude: wgs.longitude) else { continue }

            var score: Double = 0
            var platforms = Set<String>()
            for post in venue.posts {
                let postDate = parsePostDate(publishedAt: post.publishedAt, publishedOn: post.publishedOn)
                let isRecent: Bool
                if let postDate {
                    let age = referenceDate.timeIntervalSince(postDate)
                    isRecent = age >= 0 && age <= recencyWindowSeconds
                } else {
                    isRecent = false
                }
                score += isRecent ? recencyMultiplier : 1.0
                let normalizedPlatform = post.platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !normalizedPlatform.isEmpty {
                    platforms.insert(normalizedPlatform)
                }
            }
            if platforms.count >= 2 {
                score *= crossPlatformMultiplier
            }
            guard score.isFinite, score > 0 else { continue }

            let cell = cellKey(latitude: wgs.latitude, longitude: wgs.longitude)
            var bucket = socialBuckets[cell] ?? Bucket()
            bucket.weightedLatSum += wgs.latitude * score
            bucket.weightedLonSum += wgs.longitude * score
            bucket.totalWeight += score
            bucket.discussionCount += venue.posts.count
            bucket.placeCount += 1
            bucket.points.append((wgs.latitude, wgs.longitude))
            if !venue.place.address.isEmpty {
                bucket.addresses.append(venue.place.address)
            }
            bucket.hotPlaceIDs.insert("public:\(venue.id)")
            if let venueKey = LivePublicDiscoveryVenueKey(provider: venue.place.provider, id: venue.place.providerPlaceID),
               let matchingSaved = savedIDsByVenueKey[venueKey] {
                bucket.hotPlaceIDs.formUnion(matchingSaved)
            }
            if let colocatedSaved = savedIDsByCell[cell] {
                bucket.hotPlaceIDs.formUnion(colocatedSaved)
            }
            socialBuckets[cell] = bucket
        }

        if !socialBuckets.isEmpty {
            return finalizeZones(from: socialBuckets, isSocialBacked: true)
        }

        // Smart fallback when discoveryVenues is empty: group saved places with a social
        // sourceUrl or dense saved neighborhood clusters (>= 2 spots in the same ~650m cell).
        var savedBuckets: [CellKey: Bucket] = [:]
        var savedPlatformsByCell: [CellKey: Set<SourcePlatform>] = [:]
        for entry in validSaved {
            let trimmedSource = entry.place.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasSocialURL = !trimmedSource.isEmpty
            let weight: Double = hasSocialURL ? 1.5 : 1.0
            var bucket = savedBuckets[entry.cell] ?? Bucket()
            bucket.weightedLatSum += entry.wgsLat * weight
            bucket.weightedLonSum += entry.wgsLon * weight
            bucket.totalWeight += weight
            bucket.discussionCount += 1
            bucket.placeCount += 1
            if hasSocialURL {
                bucket.hasSocialSourceURL = true
            }
            bucket.points.append((entry.wgsLat, entry.wgsLon))
            if !entry.place.address.isEmpty {
                bucket.addresses.append(entry.place.address)
            }
            bucket.hotPlaceIDs.insert("saved:\(entry.place.id.uuidString)")
            savedBuckets[entry.cell] = bucket

            if hasSocialURL, entry.place.sourcePlatform != .other {
                savedPlatformsByCell[entry.cell, default: []].insert(entry.place.sourcePlatform)
            }
        }

        var qualifiedSavedBuckets: [CellKey: Bucket] = [:]
        for (cell, var bucket) in savedBuckets {
            guard bucket.placeCount >= 2 || bucket.hasSocialSourceURL else { continue }
            if (savedPlatformsByCell[cell]?.count ?? 0) >= 2 {
                bucket.totalWeight *= crossPlatformMultiplier
            }
            qualifiedSavedBuckets[cell] = bucket
        }

        return finalizeZones(from: qualifiedSavedBuckets, isSocialBacked: false)
    }

    static func extractDistrictLabel(
        from addresses: [String],
        wgs84Center: CLLocationCoordinate2D
    ) -> String {
        var counts: [String: Int] = [:]
        for raw in addresses {
            if let district = extractSingleDistrict(from: raw) {
                counts[district, default: 0] += 1
            }
        }
        if let best = counts.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key > rhs.key
        }) {
            return best.key
        }

        for raw in addresses {
            if let city = LiveCityFilter.detect(address: raw, coordinate: nil) {
                return city.displayName(language: .traditionalChinese)
            }
        }
        if let city = LiveCityFilter.detect(address: "", coordinate: wgs84Center) {
            return city.displayName(language: .traditionalChinese)
        }
        return "熱門區"
    }

    static func extractSingleDistrict(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hasCJKDistrictHint = trimmed.contains("區") || trimmed.contains("区")
            || trimmed.contains("鄉") || trimmed.contains("乡")
            || trimmed.contains("鎮") || trimmed.contains("镇")
        if hasCJKDistrictHint {
            let traditional = (trimmed.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? trimmed)
                .replacingOccurrences(of: "臺", with: "台")
                .replacingOccurrences(of: "区", with: "區")
                .replacingOccurrences(of: "乡", with: "鄉")
                .replacingOccurrences(of: "镇", with: "鎮")
                .replacingOccurrences(of: "海澱區", with: "海淀區")
            let compact = traditional.components(separatedBy: .whitespacesAndNewlines).joined()
            let nsRange = NSRange(compact.startIndex..<compact.endIndex, in: compact)
            if let match = cjkCityDistrictRegex.firstMatch(in: compact, range: nsRange),
               let range = Range(match.range(at: 1), in: compact) {
                let candidate = String(compact[range])
                if !nonAdministrativeSuffixes.contains(where: { candidate.hasSuffix($0) }) {
                    return candidate
                }
            }
            if let match = cjkStandaloneDistrictRegex.firstMatch(in: compact, range: nsRange),
               let range = Range(match.range(at: 1), in: compact) {
                let candidate = String(compact[range])
                if !nonAdministrativeSuffixes.contains(where: { candidate.hasSuffix($0) }) {
                    return candidate
                }
            }
        }

        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        if let match = englishDistrictRegex.firstMatch(in: trimmed, range: nsRange),
           let range = Range(match.range(at: 1), in: trimmed) {
            let name = trimmed[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                return "\(name) District"
            }
        }
        return nil
    }

    private static func finalizeZones(
        from buckets: [CellKey: Bucket],
        isSocialBacked: Bool
    ) -> [LiveMapHeatZone] {
        var zones: [LiveMapHeatZone] = []
        zones.reserveCapacity(buckets.count)

        for (cell, bucket) in buckets {
            guard bucket.totalWeight.isFinite, bucket.totalWeight > 0, bucket.placeCount > 0 else { continue }
            let wgsLat = bucket.weightedLatSum / bucket.totalWeight
            let wgsLon = bucket.weightedLonSum / bucket.totalWeight
            guard isValidNonZeroCoordinate(latitude: wgsLat, longitude: wgsLon) else { continue }

            let cosLat = max(0.2, cos(wgsLat * .pi / 180.0))
            var maxSpreadMeters: Double = 0
            for pt in bucket.points {
                let dLat = (pt.lat - wgsLat) * 111_320.0
                let dLon = (pt.lon - wgsLon) * 111_320.0 * cosLat
                let dist = hypot(dLat, dLon)
                if dist.isFinite, dist > maxSpreadMeters {
                    maxSpreadMeters = dist
                }
            }
            let baseByCount = minRadiusMeters + Double(min(bucket.placeCount, 12)) * 35.0
            let radius = min(maxRadiusMeters, max(minRadiusMeters, max(maxSpreadMeters + 180.0, baseByCount)))

            let wgsCenter = CLLocationCoordinate2D(latitude: wgsLat, longitude: wgsLon)
            let projected = ChinaCoordinateTransform.mapKitCoordinate(
                latitude: wgsLat,
                longitude: wgsLon,
                coordinateSystem: "WGS84"
            )
            let mapKitCenter = CLLocationCoordinate2D(latitude: projected.latitude, longitude: projected.longitude)
            let label = extractDistrictLabel(from: bucket.addresses, wgs84Center: wgsCenter)
            let id = "heat:\(isSocialBacked ? "social" : "saved"):\(cell.lat):\(cell.lon)"

            zones.append(LiveMapHeatZone(
                id: id,
                label: label,
                center: mapKitCenter,
                radiusMeters: radius,
                discussionCount: bucket.discussionCount,
                placeCount: bucket.placeCount,
                heatScore: bucket.totalWeight,
                isSocialBacked: isSocialBacked,
                hotPlaceIDs: bucket.hotPlaceIDs
            ))
        }

        zones.sort { lhs, rhs in
            if lhs.heatScore != rhs.heatScore { return lhs.heatScore > rhs.heatScore }
            if lhs.discussionCount != rhs.discussionCount { return lhs.discussionCount > rhs.discussionCount }
            if lhs.placeCount != rhs.placeCount { return lhs.placeCount > rhs.placeCount }
            return lhs.id < rhs.id
        }

        // Consolidate adjacent overlapping cells (< 1,200m, or same district < 2,400m)
        // in O(k) (k <= maxZones = 5) so pills never stack on top of each other.
        var consolidated: [LiveMapHeatZone] = []
        consolidated.reserveCapacity(maxZones)
        for candidate in zones {
            let mergeIndex = consolidated.firstIndex { existing in
                let dist = approxMeters(from: existing.center, to: candidate.center)
                if dist < 1_200.0 { return true }
                if existing.label == candidate.label && candidate.label != "熱門區" && dist < 2_400.0 {
                    return true
                }
                return false
            }
            if let idx = mergeIndex {
                let existing = consolidated[idx]
                let combinedScore = existing.heatScore + candidate.heatScore
                let mergedLat = (existing.latitude * existing.heatScore + candidate.latitude * candidate.heatScore) / combinedScore
                let mergedLon = (existing.longitude * existing.heatScore + candidate.longitude * candidate.heatScore) / combinedScore
                let mergedCount = existing.placeCount + candidate.placeCount
                let separation = approxMeters(from: existing.center, to: candidate.center)
                let mergedRadius = min(
                    maxRadiusMeters,
                    max(existing.radiusMeters, max(candidate.radiusMeters, separation * 0.55 + 220.0))
                )
                consolidated[idx] = LiveMapHeatZone(
                    id: existing.id,
                    label: existing.label,
                    center: CLLocationCoordinate2D(latitude: mergedLat, longitude: mergedLon),
                    radiusMeters: mergedRadius,
                    discussionCount: existing.discussionCount + candidate.discussionCount,
                    placeCount: mergedCount,
                    heatScore: combinedScore,
                    isSocialBacked: existing.isSocialBacked || candidate.isSocialBacked,
                    hotPlaceIDs: existing.hotPlaceIDs.union(candidate.hotPlaceIDs)
                )
            } else if consolidated.count < maxZones {
                consolidated.append(candidate)
            }
        }

        consolidated.sort { lhs, rhs in
            if lhs.heatScore != rhs.heatScore { return lhs.heatScore > rhs.heatScore }
            if lhs.discussionCount != rhs.discussionCount { return lhs.discussionCount > rhs.discussionCount }
            if lhs.placeCount != rhs.placeCount { return lhs.placeCount > rhs.placeCount }
            return lhs.id < rhs.id
        }
        return consolidated
    }

    private static func approxMeters(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let midLat = (a.latitude + b.latitude) * 0.5
        let cosLat = max(0.2, cos(midLat * .pi / 180.0))
        let dLat = (a.latitude - b.latitude) * 111_320.0
        let dLon = (a.longitude - b.longitude) * 111_320.0 * cosLat
        return hypot(dLat, dLon)
    }

    /// Suppresses grouped cluster pills (`🔖 N`) that would visually stack on top of an
    /// active district heat-zone pill (`🔥 大安區 · N`) at overview zoom.
    /// Single pins (`group.pins.count == 1`) are never suppressed by this rule.
    static func shouldSuppressClusterPill(
        group: LiveExplorePinGroup,
        heatZones: [LiveMapHeatZone]
    ) -> Bool {
        guard group.pins.count > 1, !heatZones.isEmpty else { return false }
        let groupPinIDs = Set(group.pins.map(\.id))
        for zone in heatZones {
            let threshold = max(zone.radiusMeters * 1.15, 650.0)
            let distance = approxMeters(from: group.center, to: zone.center)
            if distance.isFinite && distance <= threshold {
                return true
            }
            if !zone.hotPlaceIDs.isDisjoint(with: groupPinIDs) {
                return true
            }
        }
        return false
    }

    private static func cellKey(latitude: Double, longitude: Double) -> CellKey {
        let latBucket = Int(floor(latitude / latStepDegrees))
        let cosLat = max(0.2, cos(latitude * .pi / 180.0))
        let lonStep = latStepDegrees / cosLat
        let lonBucket = Int(floor(longitude / lonStep))
        return CellKey(lat: latBucket, lon: lonBucket)
    }

    private static func isValidNonZeroCoordinate(latitude: Double, longitude: Double) -> Bool {
        ChinaCoordinateTransform.isValid(latitude: latitude, longitude: longitude)
            && (latitude != 0 || longitude != 0)
    }
}

/// High-discussion, cross-platform trending venue that the user has NOT saved yet.
/// Rendered on the map as a minimal white Rose-Coral flame dot (expanding in the center loupe
/// into `🔥 Venue · N`) so ownership stays unmistakably distinct from saved photo stickers.
struct LiveMapTrendingSpotlight: Identifiable, Equatable, Sendable {
    let id: String
    let pin: LiveMapPlace
    let label: String
    let discussionCount: Int
    let platformCount: Int
    let buzzScore: Double
    let isRecentBuzz: Bool

    var coordinate: CLLocationCoordinate2D { pin.coordinate }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.label == rhs.label
            && lhs.discussionCount == rhs.discussionCount
            && lhs.platformCount == rhs.platformCount
            && lhs.isRecentBuzz == rhs.isRecentBuzz
            && lhs.pin.coordinate.latitude == rhs.pin.coordinate.latitude
            && lhs.pin.coordinate.longitude == rhs.pin.coordinate.longitude
    }
}

/// Pure O(n log n) selector for unsaved cross-platform high-traffic / high-discussion hotspots
/// with 14-day exponential time decay and greedy spatial de-crowding against saved photo pins.
enum LiveMapTrendingSpotlightEngine {
    static let maxVisibleSpotlights = 7
    static let minSourceCount = 3
    static let recencyHalfLifeDays: Double = 14.0
    static let freshWindowDays: Double = 30.0

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let ymdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parseDate(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return isoFractional.date(from: trimmed)
            ?? isoBasic.date(from: trimmed)
            ?? ymdFormatter.date(from: String(trimmed.prefix(10)))
    }

    /// Exponential 14-day half-life time-decay multiplier so weekly/biweekly viral venues
    /// outrank stale evergreen listings while smoothly falling back when a city awaits its next crawl.
    static func recencyMultiplier(latestActivityDate: Date?, referenceDate: Date) -> (multiplier: Double, isRecent: Bool) {
        guard let latestActivityDate else { return (0.45, false) }
        let ageDays = max(0.0, referenceDate.timeIntervalSince(latestActivityDate) / 86_400.0)
        if ageDays <= recencyHalfLifeDays {
            let boost = 1.0 + 1.5 * exp(-0.69314718056 * ageDays / recencyHalfLifeDays)
            return (boost, true)
        }
        if ageDays <= freshWindowDays {
            let t = (freshWindowDays - ageDays) / (freshWindowDays - recencyHalfLifeDays)
            return (0.65 + 0.35 * t, false)
        }
        let decayed = max(0.25, 0.65 * exp(-0.02 * (ageDays - freshWindowDays)))
        return (decayed, false)
    }

    static func buzzScore(
        sourceCount: Int,
        creatorCount: Int,
        platformCount: Int,
        engagementSum: Double,
        latestActivityDate: Date?,
        referenceDate: Date
    ) -> (score: Double, isRecent: Bool) {
        let volume = Double(max(0, sourceCount)) + Double(max(0, creatorCount)) * 0.75
        guard volume > 0 else { return (0, false) }
        let crossPlatformMultiplier: Double = platformCount >= 3 ? 1.55 : (platformCount == 2 ? 1.30 : 1.0)
        let safeEngagement = (engagementSum.isFinite && engagementSum > 0) ? engagementSum : 0
        let trafficBoost = 1.0 + min(1.5, log1p(safeEngagement) * 0.25)
        let recency = recencyMultiplier(latestActivityDate: latestActivityDate, referenceDate: referenceDate)
        return (volume * crossPlatformMultiplier * trafficBoost * recency.multiplier, recency.isRecent)
    }

    static func compute(
        consensusHits: [ResolvedPlaceConsensus],
        publicVenues: [LivePublicDiscoveryVenue] = [],
        savedPlaces: [Place],
        visibleRegion: MKCoordinateRegion,
        categoryFilter: PlaceCategory? = nil,
        sourceFilter: LiveExploreSourceFilter = .all,
        language: AppLanguage = .traditionalChinese,
        referenceDate: Date = Date(),
        limit: Int = maxVisibleSpotlights
    ) -> [LiveMapTrendingSpotlight] {
        guard limit > 0,
              sourceFilter != .friends,
              visibleRegion.center.latitude.isFinite, visibleRegion.center.longitude.isFinite,
              visibleRegion.span.latitudeDelta.isFinite, visibleRegion.span.latitudeDelta > 0,
              visibleRegion.span.longitudeDelta.isFinite, visibleRegion.span.longitudeDelta > 0 else {
            return []
        }

        let requiredPlatformKey = sourceFilter.isSocialPlatform ? sourceFilter.socialPlatformKey : nil
        let savedIndex = LivePlaceMatchIndex(savedPlaces)
        let savedVenueKeys = Set(savedPlaces.compactMap { LivePublicDiscoveryVenueKey(savedPlace: $0) })
        let halfLat = (visibleRegion.span.latitudeDelta * 0.5) * 1.25
        let halfLon = (visibleRegion.span.longitudeDelta * 0.5) * 1.25
        func wrappedLonDelta(_ a: Double, _ b: Double) -> Double {
            let diff = abs(a - b)
            return min(diff, 360.0 - diff)
        }
        // Pre-filter saved coordinates to the padded viewport in O(S) so spatial de-crowding stays O(C * S_visible).
        let savedCoords: [CLLocationCoordinate2D] = savedPlaces.compactMap { place in
            guard place.hasValidCoordinate, place.isMapKitMappable else { return nil }
            let coord = place.mapKitCoordinate
            guard abs(coord.latitude - visibleRegion.center.latitude) <= halfLat,
                  wrappedLonDelta(coord.longitude, visibleRegion.center.longitude) <= halfLon else {
                return nil
            }
            return coord
        }

        var candidates: [LiveMapTrendingSpotlight] = []
        candidates.reserveCapacity(min(consensusHits.count + publicVenues.count, 96))

        // 1. Live public discovery venues.
        for venue in publicVenues {
            guard !venue.posts.isEmpty else { continue }
            if let venueKey = LivePublicDiscoveryVenueKey(provider: venue.place.provider, id: venue.place.providerPlaceID),
               savedVenueKeys.contains(venueKey) {
                continue
            }
            guard let pin = LiveMapPlace.discovery(venue) else { continue }
            if let categoryFilter, pin.place.category != categoryFilter { continue }
            if savedIndex.containsMatch(for: pin.place) { continue }

            let platforms = Set(venue.posts.map { $0.platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
            if let requiredPlatformKey, !platforms.contains(requiredPlatformKey) { continue }
            let handles = Set(venue.posts.compactMap { post -> String? in
                let raw = post.authorHandle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                return raw.isEmpty ? nil : raw
            })
            let sourceCount = venue.posts.count
            let creatorCount = max(handles.count, min(sourceCount, 1))
            guard sourceCount >= minSourceCount || (creatorCount >= 2 && platforms.count >= 2) else { continue }

            let latestDate = venue.posts.compactMap { parseDate($0.publishedAt ?? $0.publishedOn) }.max()
            let scored = buzzScore(
                sourceCount: sourceCount,
                creatorCount: creatorCount,
                platformCount: platforms.count,
                engagementSum: 0,
                latestActivityDate: latestDate,
                referenceDate: referenceDate
            )
            guard scored.score > 0 else { continue }

            candidates.append(LiveMapTrendingSpotlight(
                id: "trending:\(pin.id)",
                pin: pin,
                label: pin.place.name,
                discussionCount: sourceCount,
                platformCount: max(1, platforms.count),
                buzzScore: scored.score,
                isRecentBuzz: scored.isRecent
            ))
        }

        // 2. Canonical cross-platform social consensus (7,167+ places offline + backend-synced).
        for resolved in consensusHits {
            let sourceCount = resolved.effectiveSourceCount
            let creatorCount = resolved.effectiveCreatorCount
            var platforms = Set<String>()
            if let breakdown = resolved.consensus.platformBreakdown {
                for (platform, count) in breakdown where count > 0 {
                    let norm = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !norm.isEmpty { platforms.insert(norm) }
                }
            }
            for src in resolved.verifiedSources {
                let norm = src.platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !norm.isEmpty { platforms.insert(norm) }
            }
            if let requiredPlatformKey, !platforms.contains(requiredPlatformKey) { continue }
            guard sourceCount >= minSourceCount || (creatorCount >= 2 && platforms.count >= 2) else { continue }

            guard let pin = LiveMapPlace.canonicalDiscovery(resolved, language: language) else { continue }
            if let categoryFilter, pin.place.category != categoryFilter { continue }
            if savedIndex.containsMatch(for: pin.place) { continue }
            if let savedKey = LivePublicDiscoveryVenueKey(savedPlace: pin.place), savedVenueKeys.contains(savedKey) {
                continue
            }

            let engagementSum = resolved.verifiedSources.reduce(0.0) { acc, src in
                var contribution = 0.0
                if let score = src.viralitySignals?.engagementScore, score.isFinite, score > 0 {
                    contribution += score
                }
                if src.viralitySignals?.isViralThresholdMet == true {
                    contribution += 50.0
                }
                return acc + contribution
            }
            let latestSourceDate = resolved.verifiedSources.compactMap { parseDate($0.publishedAt) }.max()
            let latestDate = latestSourceDate
                ?? parseDate(resolved.consensus.freshnessUpdatedAt)
                ?? parseDate(resolved.place.updatedAt)
            let scored = buzzScore(
                sourceCount: sourceCount,
                creatorCount: creatorCount,
                platformCount: max(1, platforms.count),
                engagementSum: engagementSum,
                latestActivityDate: latestDate,
                referenceDate: referenceDate
            )
            guard scored.score > 0 else { continue }

            candidates.append(LiveMapTrendingSpotlight(
                id: "trending:\(pin.id)",
                pin: pin,
                label: pin.place.name,
                discussionCount: sourceCount,
                platformCount: max(1, platforms.count),
                buzzScore: scored.score,
                isRecentBuzz: scored.isRecent
            ))
        }

        // Sort by buzz score BEFORE deduplication so the strongest representation of the same venue always wins,
        // and distinct branches sharing a name (>120m apart with distinct provider IDs) never suppress each other.
        candidates.sort { lhs, rhs in
            if lhs.buzzScore != rhs.buzzScore { return lhs.buzzScore > rhs.buzzScore }
            if lhs.discussionCount != rhs.discussionCount { return lhs.discussionCount > rhs.discussionCount }
            return lhs.id < rhs.id
        }

        // Greedy identity deduplication (provider ID or matching name within 120m) + spatial de-crowding.
        let minSpotlightLat = max(0.0028, min(visibleRegion.span.latitudeDelta, 180.0) * 0.10)
        let minSpotlightLon = max(0.0028, min(visibleRegion.span.longitudeDelta, 360.0) * 0.10)
        let minSavedLat = max(0.0018, min(visibleRegion.span.latitudeDelta, 180.0) * 0.055)
        let minSavedLon = max(0.0018, min(visibleRegion.span.longitudeDelta, 360.0) * 0.055)

        var seenPinIDs = Set<String>()
        var seenVenueKeys = Set<LivePublicDiscoveryVenueKey>()
        var seenCoordsByNameKey: [String: [CLLocationCoordinate2D]] = [:]
        var selected: [LiveMapTrendingSpotlight] = []
        selected.reserveCapacity(limit)

        for candidate in candidates {
            guard seenPinIDs.insert(candidate.pin.id).inserted else { continue }
            let venueKey = LivePublicDiscoveryVenueKey(savedPlace: candidate.pin.place)
            if let venueKey, seenVenueKeys.contains(venueKey) { continue }
            let nameKey = CanonicalSocialConsensusStore.normalizedMatchKey(candidate.pin.place.name)
            let c = candidate.coordinate
            if !nameKey.isEmpty, let existingCoords = seenCoordsByNameKey[nameKey] {
                let candidateLoc = CLLocation(latitude: c.latitude, longitude: c.longitude)
                let duplicateBranch = existingCoords.contains { existing in
                    candidateLoc.distance(from: CLLocation(latitude: existing.latitude, longitude: existing.longitude)) <= 120.0
                }
                if duplicateBranch { continue }
            }

            let overlapsSaved = savedCoords.contains { saved in
                abs(c.latitude - saved.latitude) < minSavedLat
                    && wrappedLonDelta(c.longitude, saved.longitude) < minSavedLon
            }
            if overlapsSaved { continue }

            let overlapsPicked = selected.contains { picked in
                abs(c.latitude - picked.coordinate.latitude) < minSpotlightLat
                    && wrappedLonDelta(c.longitude, picked.coordinate.longitude) < minSpotlightLon
            }
            if overlapsPicked { continue }

            if let venueKey { seenVenueKeys.insert(venueKey) }
            if !nameKey.isEmpty { seenCoordsByNameKey[nameKey, default: []].append(c) }
            selected.append(candidate)
            if selected.count >= limit { break }
        }
        return selected
    }
}

/// Pure, deterministic radial spiderfy fan-out layout for tapping close-together clusters (`2...6` pins)
/// directly on the map instead of interrupting flow with a modal action sheet.
enum LiveMapSpiderfyLayout {
    static let maxSpiderfyPins = 6
    static let maxSpiderfyLatitudeDelta: CLLocationDegrees = 0.022

    struct SpiderfiedPin: Equatable {
        let pin: LiveMapPlace
        let anchorCoordinate: CLLocationCoordinate2D
        let displayCoordinate: CLLocationCoordinate2D

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pin.id == rhs.pin.id
                && abs(lhs.displayCoordinate.latitude - rhs.displayCoordinate.latitude) < 1e-7
                && abs(lhs.displayCoordinate.longitude - rhs.displayCoordinate.longitude) < 1e-7
        }
    }

    static func canSpiderfy(
        group: LiveExplorePinGroup,
        visibleSpan: MKCoordinateSpan,
        canZoomCloser: Bool
    ) -> Bool {
        guard group.pins.count >= 2, group.pins.count <= maxSpiderfyPins else { return false }
        guard visibleSpan.latitudeDelta.isFinite, visibleSpan.latitudeDelta > 0,
              visibleSpan.longitudeDelta.isFinite, visibleSpan.longitudeDelta > 0 else { return false }
        return !canZoomCloser || visibleSpan.latitudeDelta <= maxSpiderfyLatitudeDelta
    }

    /// Computes evenly-spaced radial coordinates around `group.center` calibrated to `visibleSpan`
    /// so every fanned-out pin sits ~56pt clear of its neighbors on a portrait iPhone screen.
    static func fanOut(
        group: LiveExplorePinGroup,
        visibleSpan: MKCoordinateSpan
    ) -> [SpiderfiedPin] {
        guard group.pins.count >= 2, group.pins.count <= maxSpiderfyPins,
              group.center.latitude.isFinite, group.center.longitude.isFinite,
              visibleSpan.latitudeDelta.isFinite, visibleSpan.latitudeDelta > 0,
              visibleSpan.longitudeDelta.isFinite, visibleSpan.longitudeDelta > 0 else {
            return []
        }
        let ordered = group.pins.sorted { lhs, rhs in
            if lhs.place.name != rhs.place.name { return lhs.place.name < rhs.place.name }
            return lhs.id < rhs.id
        }
        let anchor = group.center
        // Portrait iPhone viewport is ~1:2.05 (width:height), so scale vertical radius proportionally
        // to latitudeDelta while keeping horizontal spread proportional to longitudeDelta.
        let countScale = ordered.count >= 5 ? 1.18 : (ordered.count >= 3 ? 1.05 : 0.92)
        let lonRadius = max(0.00018, min(visibleSpan.longitudeDelta, 360.0) * 0.145 * countScale)
        let latRadius = max(0.00018, min(visibleSpan.latitudeDelta, 180.0) * 0.072 * countScale)
        let startAngle: Double = ordered.count == 2 ? 0 : (-.pi / 2.0)

        return ordered.enumerated().map { index, pin in
            let angle = startAngle + (2.0 * .pi * Double(index)) / Double(ordered.count)
            let lat = min(89.9999, max(-89.9999, anchor.latitude + sin(angle) * latRadius))
            var lon = anchor.longitude + cos(angle) * lonRadius
            if lon > 180 { lon -= 360 }
            if lon < -180 { lon += 360 }
            return SpiderfiedPin(
                pin: pin,
                anchorCoordinate: anchor,
                displayCoordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)
            )
        }
    }
}

/// Compact quick-scope filter integrated inside `LiveInteractiveMapSurface` (`全部 / 想去 / 🔥 熱議`).
enum LiveMapQuickScope: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all
    case wantToGo
    case hot

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .all:
            return language.localized(
                english: "All",
                traditionalChinese: "全部",
                simplifiedChinese: "全部",
                japanese: "すべて",
                korean: "전체"
            )
        case .wantToGo:
            return language.localized(
                english: "Want to go",
                traditionalChinese: "想去",
                simplifiedChinese: "想去",
                japanese: "行きたい",
                korean: "가고 싶은 곳"
            )
        case .hot:
            return language.localized(
                english: "Trending",
                traditionalChinese: "🔥 熱議",
                simplifiedChinese: "🔥 热议",
                japanese: "🔥 話題",
                korean: "🔥 인기"
            )
        }
    }

    func filter(
        pins: [LiveMapPlace],
        heatZones: [LiveMapHeatZone],
        topicPinIDs: Set<String> = []
    ) -> [LiveMapPlace] {
        switch self {
        case .all:
            return pins
        case .wantToGo:
            return pins.filter { pin in
                switch pin.origin {
                case .saved:
                    return pin.place.status == .wantToGo
                case .search:
                    return true
                case .shared, .publicPost:
                    return false
                }
            }
        case .hot:
            let hotIDs: Set<String> = heatZones.reduce(into: topicPinIDs) { $0.formUnion($1.hotPlaceIDs) }
            return pins.filter { pin in
                pin.origin == .publicPost || hotIDs.contains(pin.id)
            }
        }
    }

    func filterHeatZones(
        _ heatZones: [LiveMapHeatZone],
        visiblePinIDs: Set<String>
    ) -> [LiveMapHeatZone] {
        switch self {
        case .all, .hot:
            return heatZones
        case .wantToGo:
            return heatZones.filter { !$0.hotPlaceIDs.isDisjoint(with: visiblePinIDs) }
        }
    }
}
/// O(1)-amortized lookup index formally equivalent to `places.contains { $0.matches(query) }`.
///
/// Proof of equivalence: every `true` path in `Place.matches(_:)` requires at least one of
/// identical `id`, identical `(locationProvider, providerPlaceId)`, identical `googlePlaceId`,
/// or identical non-empty `name.normalizedVenueIdentity`. Collecting bucket candidates across
/// those four keys and verifying exact `candidate.matches(query)` preserves all precedence and
/// negative-match rules while reducing O(G * F) scans to O(G + F).
struct LivePlaceMatchIndex {
    private struct ProviderKey: Hashable {
        let provider: PlaceMatchProvider
        let id: String
    }

    private var byID: [UUID: [Place]] = [:]
    private var byProvider: [ProviderKey: [Place]] = [:]
    private var byGoogleID: [String: [Place]] = [:]
    private var byNormalizedName: [String: [Place]] = [:]

    init(_ places: [Place]) {
        byID.reserveCapacity(places.count)
        byNormalizedName.reserveCapacity(places.count)
        for place in places {
            byID[place.id, default: []].append(place)
            if let provider = place.locationProvider,
               let providerID = Self.nonEmpty(place.providerPlaceId) {
                byProvider[ProviderKey(provider: provider, id: providerID), default: []].append(place)
            }
            if let googleID = Self.nonEmpty(place.googlePlaceId) {
                byGoogleID[googleID, default: []].append(place)
            }
            let normalizedName = place.name.normalizedVenueIdentity
            if !normalizedName.isEmpty {
                byNormalizedName[normalizedName, default: []].append(place)
            }
        }
    }

    func containsMatch(for query: Place) -> Bool {
        if let candidates = byID[query.id], candidates.contains(where: { $0.matches(query) }) {
            return true
        }
        if let provider = query.locationProvider,
           let providerID = Self.nonEmpty(query.providerPlaceId),
           let candidates = byProvider[ProviderKey(provider: provider, id: providerID)],
           candidates.contains(where: { $0.matches(query) }) {
            return true
        }
        if let googleID = Self.nonEmpty(query.googlePlaceId),
           let candidates = byGoogleID[googleID],
           candidates.contains(where: { $0.matches(query) }) {
            return true
        }
        let normalizedName = query.name.normalizedVenueIdentity
        if !normalizedName.isEmpty,
           let candidates = byNormalizedName[normalizedName],
           candidates.contains(where: { $0.matches(query) }) {
            return true
        }
        return false
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

// MARK: - Verified Booking Metadata Helpers

extension Place {
    /// Strict HTTPS/HTTP booking URL (rejects credentials, non-web schemes, and empty hosts).
    var verifiedBookingURL: URL? {
        guard let raw = bookingUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            return nil
        }
        return url
    }

    /// Clean human-facing booking provider label (e.g. `inline`, `TableCheck`, `EZTABLE`).
    var bookingProviderDisplayName: String? {
        guard let url = verifiedBookingURL else { return nil }
        let slug = bookingProvider?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let host = (url.host ?? "").lowercased()
        let cleanedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host

        if slug == "inline" || cleanedHost == "inline.app" || cleanedHost.hasSuffix(".inline.app") {
            return "inline"
        }
        if slug == "tablecheck" || cleanedHost == "tablecheck.com" || cleanedHost.hasSuffix(".tablecheck.com") {
            return "TableCheck"
        }
        if slug == "eztable" || cleanedHost == "eztable.com" || cleanedHost.hasSuffix(".eztable.com") {
            return "EZTABLE"
        }
        if slug == "opentable" || cleanedHost == "opentable.com" || cleanedHost.hasSuffix(".opentable.com") {
            return "OpenTable"
        }
        if slug == "resy" || cleanedHost == "resy.com" || cleanedHost.hasSuffix(".resy.com") {
            return "Resy"
        }
        if slug == "tabelog" || cleanedHost == "tabelog.com" || cleanedHost.hasSuffix(".tabelog.com") {
            return "Tabelog"
        }
        if slug == "hotpepper" || cleanedHost == "hotpepper.jp" || cleanedHost.hasSuffix(".hotpepper.jp") {
            return "Hot Pepper"
        }
        if slug == "catchtable" || cleanedHost == "catchtable.net" || cleanedHost.hasSuffix(".catchtable.net") {
            return "CatchTable"
        }
        if !slug.isEmpty {
            return bookingProvider?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleanedHost.isEmpty ? nil : cleanedHost
    }
}

// MARK: - Top Map Field Decision Filters

/// Composable 1-tap monochrome field-decision filters for the Map canvas.
enum LiveMapFieldFilter: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case openNow
    case walk10m
    case multiSource

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .openNow: return "clock.fill"
        case .walk10m: return "figure.walk"
        case .multiSource: return "square.stack.fill"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .openNow:
            return language.localized(
                english: "Open now",
                traditionalChinese: "營業中",
                simplifiedChinese: "营业中",
                japanese: "営業中",
                korean: "영업 중"
            )
        case .walk10m:
            return language.localized(
                english: "Walk 10m",
                traditionalChinese: "步行 10 分",
                simplifiedChinese: "步行 10 分",
                japanese: "徒歩 10 分",
                korean: "도보 10분"
            )
        case .multiSource:
            return language.localized(
                english: "Multi-source",
                traditionalChinese: "多來源",
                simplifiedChinese: "多来源",
                japanese: "複数ソース",
                korean: "다중 출처"
            )
        }
    }
}

/// Zero-network, single-pass O(N) field filter evaluator for Map pins.
/// Precomputes calendar weekday/minutes and reference cosine once per batch so N=200
/// pin refreshes stay well under 1 ms on the main thread.
enum LiveMapFieldFilterEngine {
    static let walk10mRadiusMeters: Double = 800.0
    static let walkingMetersPerMinute: Double = 80.0

    static func approxMeters(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        guard a.latitude.isFinite, a.longitude.isFinite,
              b.latitude.isFinite, b.longitude.isFinite else {
            return .infinity
        }
        let midLat = (a.latitude + b.latitude) * 0.5
        let cosLat = max(0.2, cos(midLat * .pi / 180.0))
        let dLat = (a.latitude - b.latitude) * 111_320.0
        let dLon = (a.longitude - b.longitude) * 111_320.0 * cosLat
        return hypot(dLat, dLon)
    }

    static func walkingMinutes(forMeters meters: Double) -> Int {
        guard meters.isFinite, meters > 0 else { return 1 }
        return max(1, Int(ceil(meters / walkingMetersPerMinute)))
    }

    static func filter(
        _ pins: [LiveMapPlace],
        activeFilters: Set<LiveMapFieldFilter>,
        referenceCoordinate: CLLocationCoordinate2D?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [LiveMapPlace] {
        guard !activeFilters.isEmpty, !pins.isEmpty else { return pins }

        let wantsOpenNow = activeFilters.contains(.openNow)
        let wantsWalk10m = activeFilters.contains(.walk10m)
        let wantsMultiSource = activeFilters.contains(.multiSource)

        let openTimeSlot: (day: Int, minutes: Int)?
        if wantsOpenNow {
            let comps = calendar.dateComponents([.weekday, .hour, .minute], from: now)
            if let weekday = comps.weekday, let hour = comps.hour, let minute = comps.minute {
                openTimeSlot = (day: (weekday - 1 + 7) % 7, minutes: hour * 60 + minute)
            } else {
                return []
            }
        } else {
            openTimeSlot = nil
        }

        let walkRef: (lat: Double, lon: Double, cosLat: Double)?
        if wantsWalk10m {
            guard let ref = referenceCoordinate,
                  ref.latitude.isFinite, ref.longitude.isFinite else {
                return []
            }
            walkRef = (ref.latitude, ref.longitude, max(0.2, cos(ref.latitude * .pi / 180.0)))
        } else {
            walkRef = nil
        }

        let maxWalkSq = walk10mRadiusMeters * walk10mRadiusMeters
        var result: [LiveMapPlace] = []
        result.reserveCapacity(pins.count)

        for pin in pins {
            if wantsMultiSource, pin.place.sourceCount < 2 {
                continue
            }
            if let ref = walkRef {
                let coord = pin.coordinate
                guard coord.latitude.isFinite, coord.longitude.isFinite else { continue }
                let dLat = (coord.latitude - ref.lat) * 111_320.0
                let dLon = (coord.longitude - ref.lon) * 111_320.0 * ref.cosLat
                if dLat * dLat + dLon * dLon > maxWalkSq {
                    continue
                }
            }
            if let slot = openTimeSlot {
                guard let periods = pin.place.openingPeriods,
                      !periods.isEmpty,
                      SavePlaceOpeningHours(periods: periods).isOpen(day: slot.day, atMinutes: slot.minutes) else {
                    continue
                }
            }
            result.append(pin)
        }
        return result
    }

    /// Ensures active feature pins (such as generated micro-route stops or the current
    /// open-nearby pick) remain visible on the map even when orthogonal map filters are set.
    static func mergingRequiredPins(
        _ filteredPins: [LiveMapPlace],
        requiredPins: [LiveMapPlace]
    ) -> [LiveMapPlace] {
        guard !requiredPins.isEmpty else { return filteredPins }
        var seen = Set(filteredPins.map(\.id))
        var merged = filteredPins
        merged.reserveCapacity(filteredPins.count + requiredPins.count)
        for pin in requiredPins where seen.insert(pin.id).inserted {
            merged.append(pin)
        }
        return merged
    }
}

// MARK: - Open Nearby Pocket Picker (Dock Quick Chip 1)

struct LiveOpenNearbyCandidate: Identifiable, Equatable {
    var id: UUID { pin.place.id }
    let pin: LiveMapPlace
    let distanceMeters: Double
    let walkingMinutes: Int
    let closingLabel: String?
    let topDishes: [String]
    let highlight: String?
    let sourceCount: Int

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.distanceMeters == rhs.distanceMeters
            && lhs.walkingMinutes == rhs.walkingMinutes
            && lhs.closingLabel == rhs.closingLabel
            && lhs.topDishes == rhs.topDishes
            && lhs.highlight == rhs.highlight
            && lhs.sourceCount == rhs.sourceCount
    }
}

/// Prefers open saved spots. Callers can explicitly allow a separate, unconfirmed-hours fallback.
/// Guarantees zero repeats on "Next pick" until every eligible candidate has been seen.
struct LiveOpenNearbyPickerState: Equatable {
    let hoursUnconfirmed: Bool
    let candidates: [LiveOpenNearbyCandidate]
    private(set) var currentIndex: Int
    private(set) var seenIDs: Set<UUID>

    var current: LiveOpenNearbyCandidate? {
        guard candidates.indices.contains(currentIndex) else { return nil }
        return candidates[currentIndex]
    }

    var isEmpty: Bool { candidates.isEmpty }
    var canShuffle: Bool { candidates.count > 1 }
    var displayPosition: Int { candidates.isEmpty ? 0 : currentIndex + 1 }

    init(candidates: [LiveOpenNearbyCandidate], hoursUnconfirmed: Bool = false) {
        self.hoursUnconfirmed = hoursUnconfirmed
        self.candidates = candidates
        self.currentIndex = 0
        if let first = candidates.first {
            self.seenIDs = [first.id]
        } else {
            self.seenIDs = []
        }
    }

    @discardableResult
    mutating func nextPick() -> LiveOpenNearbyCandidate? {
        guard !candidates.isEmpty else { return nil }
        guard candidates.count > 1 else { return candidates[0] }

        // Find the next unseen candidate in circular order so nothing repeats until exhausted.
        for offset in 1..<candidates.count {
            let idx = (currentIndex + offset) % candidates.count
            let candidate = candidates[idx]
            if !seenIDs.contains(candidate.id) {
                currentIndex = idx
                seenIDs.insert(candidate.id)
                return candidate
            }
        }

        // All candidates seen — start a fresh cycle cleanly from index 0 (or 1 if currently on 0).
        let restartIndex = currentIndex == 0 ? 1 : 0
        currentIndex = restartIndex
        seenIDs = [candidates[restartIndex].id]
        return candidates[restartIndex]
    }

    /// Reconciles captured candidates against the latest saved places and current time: removes deleted,
    /// visited, closed, or unmappable places and refreshes surviving snapshots. Returns `nil` when none remain.
    func reconciled(
        with places: [Place],
        now: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese
    ) -> Self? {
        guard let openSlot = Self.timeSlot(at: now, calendar: calendar) else { return nil }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let previousCurrentID = current?.id
        let remaining: [LiveOpenNearbyCandidate] = candidates.compactMap { candidate in
            guard let freshPlace = byID[candidate.id] else { return nil }
            return Self.makeCandidate(
                from: freshPlace,
                hoursUnconfirmed: hoursUnconfirmed,
                distanceMeters: candidate.distanceMeters,
                walkingMinutes: candidate.walkingMinutes,
                openSlot: openSlot,
                now: now,
                calendar: calendar,
                language: language
            )
        }
        guard !remaining.isEmpty else { return nil }
        let remainingIDs = Set(remaining.map(\.id))
        var updated = Self(candidates: remaining, hoursUnconfirmed: hoursUnconfirmed)
        if let prevID = previousCurrentID,
           let preservedIdx = remaining.firstIndex(where: { $0.id == prevID }) {
            updated.currentIndex = preservedIdx
        } else {
            updated.currentIndex = min(currentIndex, remaining.count - 1)
        }
        updated.seenIDs = seenIDs.intersection(remainingIDs).union([remaining[updated.currentIndex].id])
        return updated
    }

    /// Revalidates surviving candidates against `places` and `now` before advancing to the next pick.
    /// Returns `nil` when no eligible open unvisited candidates remain.
    func advancingPickAfterReconciling(
        with places: [Place],
        now: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese
    ) -> (state: Self, picked: LiveOpenNearbyCandidate)? {
        let previousCurrentID = current?.id
        let previousSeenIDs = seenIDs
        guard var reconciled = reconciled(
            with: places,
            now: now,
            calendar: calendar,
            language: language
        ) else {
            return nil
        }

        let picked: LiveOpenNearbyCandidate?
        if reconciled.current?.id == previousCurrentID {
            picked = reconciled.nextPick()
        } else if let current = reconciled.current,
                  !previousSeenIDs.contains(current.id) || !reconciled.canShuffle {
            picked = current
        } else {
            picked = reconciled.nextPick()
        }
        guard let picked else { return nil }
        return (reconciled, picked)
    }

    static func build(
        from places: [Place],
        referenceCoordinate: CLLocationCoordinate2D,
        now: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese,
        maxWalkMeters: Double = 1_500.0,
        allowUnknownHoursFallback: Bool = false
    ) -> Self {
        guard referenceCoordinate.latitude.isFinite,
              referenceCoordinate.longitude.isFinite,
              let openSlot = timeSlot(at: now, calendar: calendar) else {
            return Self(candidates: [])
        }
        let cosLat = max(0.2, cos(referenceCoordinate.latitude * .pi / 180.0))

        func candidates(unknown: Bool) -> [LiveOpenNearbyCandidate] {
            places.compactMap { place in
                makeCandidate(
                    from: place,
                    hoursUnconfirmed: unknown,
                    referenceCoordinate: (referenceCoordinate, cosLat, maxWalkMeters),
                    openSlot: openSlot,
                    now: now,
                    calendar: calendar,
                    language: language
                )
            }
        }
        var eligible = candidates(unknown: false)
        let useFallback = eligible.isEmpty && allowUnknownHoursFallback
        if useFallback {
            eligible = candidates(unknown: true)
        }

        eligible.sort { lhs, rhs in
            if abs(lhs.distanceMeters - rhs.distanceMeters) > 25 {
                return lhs.distanceMeters < rhs.distanceMeters
            }
            if lhs.sourceCount != rhs.sourceCount {
                return lhs.sourceCount > rhs.sourceCount
            }
            if lhs.pin.place.createdAt != rhs.pin.place.createdAt {
                return lhs.pin.place.createdAt > rhs.pin.place.createdAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        return Self(candidates: eligible, hoursUnconfirmed: useFallback && !eligible.isEmpty)
    }

    private static func timeSlot(at now: Date, calendar: Calendar) -> (day: Int, minutes: Int)? {
        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard let weekday = comps.weekday,
              let hour = comps.hour,
              let minute = comps.minute else {
            return nil
        }
        return (day: (weekday - 1 + 7) % 7, minutes: hour * 60 + minute)
    }

    private static func makeCandidate(
        from place: Place,
        hoursUnconfirmed: Bool,
        distanceMeters: Double? = nil,
        walkingMinutes: Int? = nil,
        referenceCoordinate: (coord: CLLocationCoordinate2D, cosLat: Double, maxWalkMeters: Double)? = nil,
        openSlot: (day: Int, minutes: Int),
        now: Date,
        calendar: Calendar,
        language: AppLanguage
    ) -> LiveOpenNearbyCandidate? {
        guard place.status == .wantToGo else { return nil }
        let periods = place.openingPeriods ?? []
        guard periods.isEmpty == hoursUnconfirmed else { return nil }
        let hours = periods.isEmpty ? nil : SavePlaceOpeningHours(periods: periods)
        if let hours, !hours.isOpen(day: openSlot.day, atMinutes: openSlot.minutes) { return nil }
        guard let pin = LiveMapPlace.saved(place) else { return nil }

        let resolvedDistance: Double
        let resolvedWalkMinutes: Int
        if let distanceMeters, let walkingMinutes {
            resolvedDistance = distanceMeters
            resolvedWalkMinutes = walkingMinutes
        } else if let ref = referenceCoordinate {
            let coord = pin.coordinate
            let dLat = (coord.latitude - ref.coord.latitude) * 111_320.0
            let dLon = (coord.longitude - ref.coord.longitude) * 111_320.0 * ref.cosLat
            let dist = hypot(dLat, dLon)
            guard dist.isFinite, dist <= ref.maxWalkMeters else { return nil }
            resolvedDistance = dist
            resolvedWalkMinutes = LiveMapFieldFilterEngine.walkingMinutes(forMeters: dist)
        } else {
            return nil
        }

        let closingLabel = hours?.nextClosingLabel(at: now, calendar: calendar, language: language)
        let dishes = Array(
            place.savedRecommendedItems
                .map(\.displayText)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3)
        )
        let highlight: String? = {
            if let firstHighlight = place.savedPlaceHighlights
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty }) {
                return firstHighlight
            }
            return nil
        }()

        return LiveOpenNearbyCandidate(
            pin: pin,
            distanceMeters: resolvedDistance,
            walkingMinutes: resolvedWalkMinutes,
            closingLabel: closingLabel,
            topDishes: dishes,
            highlight: highlight,
            sourceCount: place.sourceCount
        )
    }
}

// MARK: - Half-Day Micro-Route Planner (Dock Quick Chip 2)

struct LiveMicroRouteStop: Identifiable {
    enum SlotRole: String, Equatable, Sendable {
        case lunch
        case cafe
        case walk
        case dinner
        case spot

        func label(language: AppLanguage) -> String {
            switch self {
            case .lunch:
                return language.localized(
                    english: "Lunch",
                    traditionalChinese: "午餐",
                    simplifiedChinese: "午餐",
                    japanese: "ランチ",
                    korean: "점심"
                )
            case .cafe:
                return language.localized(
                    english: "Cafe",
                    traditionalChinese: "咖啡",
                    simplifiedChinese: "咖啡",
                    japanese: "カフェ",
                    korean: "카페"
                )
            case .walk:
                return language.localized(
                    english: "Walk",
                    traditionalChinese: "散步",
                    simplifiedChinese: "散步",
                    japanese: "散策",
                    korean: "산책"
                )
            case .dinner:
                return language.localized(
                    english: "Dinner",
                    traditionalChinese: "晚餐",
                    simplifiedChinese: "晚餐",
                    japanese: "ディナー",
                    korean: "저녁"
                )
            case .spot:
                return language.localized(
                    english: "Stop",
                    traditionalChinese: "順路",
                    simplifiedChinese: "顺路",
                    japanese: "立ち寄り",
                    korean: "경유"
                )
            }
        }
    }

    var id: String { pin.id }
    let pin: LiveMapPlace
    let role: SlotRole
    let scheduledTimeLabel: String
    let durationMinutes: Int
    let hasOpeningHoursConflict: Bool

    init(
        pin: LiveMapPlace,
        role: SlotRole,
        scheduledTimeLabel: String,
        durationMinutes: Int,
        hasOpeningHoursConflict: Bool = false
    ) {
        self.pin = pin
        self.role = role
        self.scheduledTimeLabel = scheduledTimeLabel
        self.durationMinutes = durationMinutes
        self.hasOpeningHoursConflict = hasOpeningHoursConflict
    }
}

struct LiveMicroRouteDraft {
    let stops: [LiveMicroRouteStop]
    let estimatedWalkMinutesBetweenStops: [Int]

    var pins: [LiveMapPlace] { stops.map(\.pin) }
    var isEmpty: Bool { stops.count < 2 }
    var hasOpeningHoursConflict: Bool { stops.contains(where: \.hasOpeningHoursConflict) }

    var boundingRegion: MKCoordinateRegion? {
        guard !stops.isEmpty else { return nil }
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLon = Double.greatestFiniteMagnitude
        var maxLon = -Double.greatestFiniteMagnitude
        for stop in stops {
            let coord = stop.pin.coordinate
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLon = min(minLon, coord.longitude)
            maxLon = max(maxLon, coord.longitude)
        }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) * 0.5,
            longitude: (minLon + maxLon) * 0.5
        )
        let latDelta = max((maxLat - minLat) * 1.9, 0.008)
        let lonDelta = max((maxLon - minLon) * 1.9, 0.008)
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: min(latDelta, 1.2), longitudeDelta: min(lonDelta, 1.2))
        )
    }

    /// Reconciles captured route stops against the current saved places and re-validates
    /// opening-hours conflicts for the current day. Returns `nil` when any stop was deleted or unmappable.
    func reconciled(
        with places: [Place],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Self? {
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var refreshed: [(pin: LiveMapPlace, role: LiveMicroRouteStop.SlotRole, nominalStartMinutes: Int, duration: Int)] = []
        refreshed.reserveCapacity(stops.count)
        for stop in stops {
            guard let freshPlace = byID[stop.pin.place.id],
                  let freshPin = LiveMapPlace.saved(freshPlace) else {
                return nil
            }
            let nominal = TripClock.minutes(fromDisplay: stop.scheduledTimeLabel) ?? (12 * 60 + 30)
            refreshed.append((freshPin, stop.role, nominal, stop.durationMinutes))
        }
        guard refreshed.count >= 2 else { return nil }
        return LiveMicroRoutePlanner.buildTimedDraft(
            from: refreshed,
            day: LiveMicroRoutePlanner.weekdayIndex(from: now, calendar: calendar)
        )
    }
}

/// Bridges `SaveDayRhythmScheduler` and `LiveRoutePlan` into a walkable half-day
/// Lunch -> Cafe -> Walk -> Dinner sequence strictly from confirmed saved Map Stamps.
enum LiveMicroRoutePlanner {
    static let halfDayWindows = TripPlanWindows(
        arrivalMinutes: nil,
        departureMinutes: nil,
        airportBufferMinutes: 0,
        airportTransferMinutes: 0,
        hotelCheckInMinutes: 15 * 60,
        hotelCheckOutMinutes: 11 * 60,
        dayStartMinutes: 11 * 60 + 30,
        dayEndMinutes: 22 * 60 + 30
    )

    static func weekdayIndex(from date: Date, calendar: Calendar = .current) -> Int? {
        guard let weekday = calendar.dateComponents([.weekday], from: date).weekday else { return nil }
        return (weekday - 1 + 7) % 7
    }

    /// Returns `true` when the place either has no structured opening periods (unknown hours)
    /// or is explicitly open on `day` at `startMinutes`.
    static func isPlaceOpenOrUnknown(_ place: Place, day: Int?, atMinutes startMinutes: Int) -> Bool {
        guard let day,
              let periods = place.openingPeriods,
              !periods.isEmpty else {
            return true
        }
        return SavePlaceOpeningHours(periods: periods).isOpen(day: day, atMinutes: startMinutes)
    }

    static func plan(
        from places: [Place],
        referenceCoordinate: CLLocationCoordinate2D?,
        outputLanguage: AppLanguage = .traditionalChinese,
        maxStops: Int = 4,
        clusterRadiusMeters: Double = 3_500.0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LiveMicroRouteDraft {
        let clampedMax = max(2, min(6, maxStops))
        let day = weekdayIndex(from: now, calendar: calendar)
        let mappable = places.filter { $0.isMapKitMappable && $0.category != .stay }
        guard mappable.count >= 2 else {
            return LiveMicroRouteDraft(stops: [], estimatedWalkMinutesBetweenStops: [])
        }

        // Prefer a walkable cluster of unvisited saves when one exists; otherwise fall back
        // to the full mappable pool (including visited saves) while still enforcing radiusMeters.
        let unvisited = mappable.filter { $0.status == .wantToGo }
        var neighborhood: [Place] = []
        if unvisited.count >= 2 {
            neighborhood = selectNeighborhood(
                from: unvisited,
                referenceCoordinate: referenceCoordinate,
                radiusMeters: clusterRadiusMeters
            )
        }
        if neighborhood.count < 2, unvisited.count != mappable.count {
            neighborhood = selectNeighborhood(
                from: mappable,
                referenceCoordinate: referenceCoordinate,
                radiusMeters: clusterRadiusMeters
            )
        }
        guard neighborhood.count >= 2 else {
            return LiveMicroRouteDraft(stops: [], estimatedWalkMinutesBetweenStops: [])
        }

        // Geographically order via greedy nearest-neighbor before rhythm scheduling.
        let geoOrdered = nearestNeighborOrder(neighborhood, startingNear: referenceCoordinate)

        // Run SaveDayRhythmScheduler with zero unsaved candidates (never fabricate stops).
        let rhythm = SaveDayRhythmScheduler().schedule(
            orderedPlaces: geoOrdered,
            unsavedCandidates: [],
            lodging: nil,
            dayNumber: 1,
            dayCount: 1,
            windows: halfDayWindows,
            outputLanguage: outputLanguage
        )

        let byID = Dictionary(uniqueKeysWithValues: geoOrdered.map { ($0.id.uuidString, $0) })
        var scheduledPlaces: [(place: Place, timeMinutes: Int, duration: Int)] = []
        var seenIDs = Set<UUID>()
        for stop in rhythm.stops {
            guard let placeID = stop.placeId,
                  let place = byID[placeID],
                  seenIDs.insert(place.id).inserted else { continue }
            let startMin = TripClock.minutes(fromDisplay: stop.time ?? "") ?? (12 * 60 + 30)
            scheduledPlaces.append((place, startMin, stop.duration ?? 75))
        }
        // Fallback if SaveDayRhythmScheduler compacted below 2 stops: append remaining geo-ordered stamps.
        if scheduledPlaces.count < 2 {
            var cursor = 12 * 60 + 30
            for place in geoOrdered where seenIDs.insert(place.id).inserted && scheduledPlaces.count < clampedMax {
                scheduledPlaces.append((place, cursor, 75))
                cursor += 95
            }
        }

        // Build canonical Lunch -> Cafe -> Walk -> Dinner rhythm sequence (up to maxStops),
        // respecting known opening hours so dinner-only spots are routed to dinner rather than lunch.
        let lunchStart = 12 * 60 + 30
        let cafeStart = 14 * 60
        let walkStart = 15 * 60 + 15
        let dinnerStart = 18 * 60 + 30

        var lunchItem: Place?
        var cafeItem: Place?
        var walkItem: Place?
        var dinnerItem: Place?
        var extras: [Place] = []

        for entry in scheduledPlaces {
            let place = entry.place
            switch place.category {
            case .food:
                if lunchItem == nil && isPlaceOpenOrUnknown(place, day: day, atMinutes: lunchStart) {
                    lunchItem = place
                } else if dinnerItem == nil && isPlaceOpenOrUnknown(place, day: day, atMinutes: dinnerStart) {
                    dinnerItem = place
                } else {
                    extras.append(place)
                }
            case .cafe:
                if cafeItem == nil && isPlaceOpenOrUnknown(place, day: day, atMinutes: cafeStart) {
                    cafeItem = place
                } else {
                    extras.append(place)
                }
            case .attraction, .shopping:
                if walkItem == nil && isPlaceOpenOrUnknown(place, day: day, atMinutes: walkStart) {
                    walkItem = place
                } else {
                    extras.append(place)
                }
            case .bar:
                if dinnerItem == nil && isPlaceOpenOrUnknown(place, day: day, atMinutes: dinnerStart) {
                    dinnerItem = place
                } else {
                    extras.append(place)
                }
            case .stay:
                extras.append(place)
            }
        }

        if cafeItem == nil,
           let afternoonCafe = geoOrdered.first(where: { place in
               place.category == .cafe
                   && place.id != lunchItem?.id
                   && place.id != walkItem?.id
                   && place.id != dinnerItem?.id
                   && isPlaceOpenOrUnknown(place, day: day, atMinutes: cafeStart)
           }) {
            cafeItem = afternoonCafe
            extras.removeAll { $0.id == afternoonCafe.id }
        }

        var sequenced: [(place: Place, role: LiveMicroRouteStop.SlotRole, nominalStartMinutes: Int, duration: Int)] = []
        if let lunch = lunchItem {
            sequenced.append((lunch, .lunch, lunchStart, 75))
        }
        if let cafe = cafeItem {
            sequenced.append((cafe, .cafe, cafeStart, 60))
        }
        if let walk = walkItem {
            sequenced.append((walk, .walk, walkStart, 90))
        }
        if let dinner = dinnerItem {
            sequenced.append((dinner, .dinner, dinnerStart, 90))
        }

        let extraBaseStart = (sequenced.last.map { $0.nominalStartMinutes + $0.duration + 15 }) ?? (13 * 60)
        // Prefer extras that are open at the candidate slot before falling back to hours-conflicting extras.
        let orderedExtras = extras.sorted { lhs, rhs in
            let lhsOpen = isPlaceOpenOrUnknown(lhs, day: day, atMinutes: extraBaseStart)
            let rhsOpen = isPlaceOpenOrUnknown(rhs, day: day, atMinutes: extraBaseStart)
            return lhsOpen && !rhsOpen
        }
        for (offset, extra) in orderedExtras.enumerated() where sequenced.count < clampedMax {
            sequenced.append((extra, .spot, extraBaseStart + offset * 75, 60))
        }

        let capped = Array(sequenced.prefix(clampedMax))
        var resolvedPins: [(pin: LiveMapPlace, role: LiveMicroRouteStop.SlotRole, nominalStartMinutes: Int, duration: Int)] = []
        resolvedPins.reserveCapacity(capped.count)
        for item in capped {
            guard let pin = LiveMapPlace.saved(item.place) else { continue }
            resolvedPins.append((pin, item.role, item.nominalStartMinutes, item.duration))
        }

        guard resolvedPins.count >= 2 else {
            return LiveMicroRouteDraft(stops: [], estimatedWalkMinutesBetweenStops: [])
        }
        return buildTimedDraft(from: resolvedPins, day: day)
    }

    /// Assigns feasible start times by advancing each stop past `previousEnd + walkMinutes`
    /// (rounded up to a 5-minute mark) whenever the walking leg exceeds the nominal slot gap,
    /// and flags any stop whose known opening periods are closed at its scheduled arrival time.
    static func buildTimedDraft(
        from resolvedPins: [(pin: LiveMapPlace, role: LiveMicroRouteStop.SlotRole, nominalStartMinutes: Int, duration: Int)],
        day: Int? = nil
    ) -> LiveMicroRouteDraft {
        guard resolvedPins.count >= 2 else {
            return LiveMicroRouteDraft(stops: [], estimatedWalkMinutesBetweenStops: [])
        }

        var stops: [LiveMicroRouteStop] = []
        var walkMinutes: [Int] = []
        stops.reserveCapacity(resolvedPins.count)
        walkMinutes.reserveCapacity(resolvedPins.count - 1)

        var previousEndMinutes = 0
        for (idx, item) in resolvedPins.enumerated() {
            let startMinutes: Int
            if idx == 0 {
                startMinutes = item.nominalStartMinutes
            } else {
                let meters = LiveMapFieldFilterEngine.approxMeters(
                    from: resolvedPins[idx - 1].pin.coordinate,
                    to: item.pin.coordinate
                )
                let walkMin = LiveMapFieldFilterEngine.walkingMinutes(forMeters: meters)
                walkMinutes.append(walkMin)
                let earliestArrival = previousEndMinutes + walkMin
                startMinutes = earliestArrival > item.nominalStartMinutes
                    ? ((earliestArrival + 4) / 5) * 5
                    : item.nominalStartMinutes
            }
            previousEndMinutes = startMinutes + item.duration
            let hasConflict = !isPlaceOpenOrUnknown(item.pin.place, day: day, atMinutes: startMinutes)
            stops.append(LiveMicroRouteStop(
                pin: item.pin,
                role: item.role,
                scheduledTimeLabel: TripClock.display(from: startMinutes),
                durationMinutes: item.duration,
                hasOpeningHoursConflict: hasConflict
            ))
        }

        return LiveMicroRouteDraft(stops: stops, estimatedWalkMinutesBetweenStops: walkMinutes)
    }

    private static func selectNeighborhood(
        from pool: [Place],
        referenceCoordinate: CLLocationCoordinate2D?,
        radiusMeters: Double
    ) -> [Place] {
        if let ref = referenceCoordinate, ref.latitude.isFinite, ref.longitude.isFinite {
            let nearRef = pool.filter {
                LiveMapFieldFilterEngine.approxMeters(from: ref, to: $0.mapKitCoordinate) <= radiusMeters
            }
            if nearRef.count >= 2 {
                return nearRef
            }
        }

        // Fall back to the densest neighborhood cluster in the user's saved pool.
        var bestCluster: [Place] = []
        var bestAnchorDist = Double.greatestFiniteMagnitude
        for candidate in pool {
            let center = candidate.mapKitCoordinate
            let neighbors = pool.filter {
                LiveMapFieldFilterEngine.approxMeters(from: center, to: $0.mapKitCoordinate) <= radiusMeters
            }
            let distToRef = referenceCoordinate.map {
                LiveMapFieldFilterEngine.approxMeters(from: $0, to: center)
            } ?? 0
            if neighbors.count > bestCluster.count
                || (neighbors.count == bestCluster.count && distToRef < bestAnchorDist) {
                bestCluster = neighbors
                bestAnchorDist = distToRef
            }
        }

        if bestCluster.count >= 2 {
            return bestCluster
        }
        return []
    }

    private static func nearestNeighborOrder(
        _ places: [Place],
        startingNear referenceCoordinate: CLLocationCoordinate2D?
    ) -> [Place] {
        guard places.count > 1 else { return places }
        var remaining = places
        var ordered: [Place] = []
        ordered.reserveCapacity(places.count)

        let startIndex: Int
        if let ref = referenceCoordinate, ref.latitude.isFinite, ref.longitude.isFinite {
            startIndex = remaining.indices.min { lhs, rhs in
                LiveMapFieldFilterEngine.approxMeters(from: ref, to: remaining[lhs].mapKitCoordinate)
                    < LiveMapFieldFilterEngine.approxMeters(from: ref, to: remaining[rhs].mapKitCoordinate)
            } ?? 0
        } else {
            startIndex = 0
        }

        ordered.append(remaining.remove(at: startIndex))
        while !remaining.isEmpty {
            let lastCoord = ordered[ordered.count - 1].mapKitCoordinate
            let nextIndex = remaining.indices.min { lhs, rhs in
                let dL = LiveMapFieldFilterEngine.approxMeters(from: lastCoord, to: remaining[lhs].mapKitCoordinate)
                let dR = LiveMapFieldFilterEngine.approxMeters(from: lastCoord, to: remaining[rhs].mapKitCoordinate)
                if abs(dL - dR) > 1 { return dL < dR }
                return remaining[lhs].id.uuidString < remaining[rhs].id.uuidString
            } ?? 0
            ordered.append(remaining.remove(at: nextIndex))
        }
        return ordered
    }
}

#endif
