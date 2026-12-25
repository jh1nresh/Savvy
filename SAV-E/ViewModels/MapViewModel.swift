import Foundation
import Combine
import MapKit
import SwiftUI

enum PlaceVisibilityUpdateError: LocalizedError {
    case inProgress

    func message(language: AppLanguage) -> String {
        switch language {
        case .english:
            "This place's privacy setting is still updating. Wait for it to finish, then try again."
        case .traditionalChinese:
            "這個地點的隱私設定仍在更新，請等候完成後再試一次。"
        case .simplifiedChinese:
            "这个地点的隐私设置仍在更新，请等待完成后再试一次。"
        case .japanese:
            "この場所のプライバシー設定を更新中です。完了してからもう一度お試しください。"
        case .korean:
            "이 장소의 공개 설정을 업데이트하는 중이에요. 완료된 후 다시 시도해 주세요."
        }
    }

    var errorDescription: String? { message(language: .english) }
}

enum ReviewCandidateError: LocalizedError {
    case needsReliableCoordinates
    case alreadySavedMapStamp(String)
    case sourceStillUnresolved
    case sourceAlreadyReviewed
    case noActiveCorrectionSession
    case correctionInFlight
    case correctionLockedToPreviousStamp
    case signInRequired
    case sessionChangedAfterCommit
    case exactSearchPartiallyCommitted(String)

    func localizedMessage(language: AppLanguage) -> String {
        switch self {
        case .sourceAlreadyReviewed:
            return language.localized(
                english: "This source was already saved or reviewed. No new review was added.",
                traditionalChinese: "這個來源已收藏或處理過，沒有新增待確認項目。",
                simplifiedChinese: "这个来源已收藏或处理过，未新增待确认项目。",
                japanese: "この出典はすでに保存または確認済みです。新しい確認待ちは追加されませんでした。",
                korean: "이 출처는 이미 저장했거나 확인 완료되었어요. 새로운 확인 대기 항목이 추가되지 않았어요."
            )
        case .sourceStillUnresolved:
            return language.localized(
                english: "This clue still needs a city, address, or map link. Your original clue is kept in To review.",
                traditionalChinese: "這則線索還需要城市、地址或地圖連結，原本的線索已保留在待確認清單。",
                simplifiedChinese: "这条线索还需要城市、地址或地图链接，原始线索已保留在待确认列表中。",
                japanese: "この手がかりには都市・住所・地図リンクが必要です。元の手がかりは確認待ちに残っています。",
                korean: "이 단서에는 도시, 주소 또는 지도 링크가 필요해요. 원래 단서는 확인 대기에 보관되어 있어요."
            )
        case .needsReliableCoordinates:
            return language.localized(
                english: "Choose the exact place on the map or add a map link before saving.",
                traditionalChinese: "請先選擇確切地點或補上地圖連結後再收藏。",
                simplifiedChinese: "请先选择确切地点或补上地图链接后再收藏。",
                japanese: "保存する前に正確な場所を選ぶか、地図リンクを追加してください。",
                korean: "저장하기 전에 정확한 장소를 선택하거나 지도 링크를 추가해 주세요."
            )
        case .alreadySavedMapStamp(let name):
            return language.localized(
                english: "“\(name)” is already in your Saved places.",
                traditionalChinese: "「\(name)」已在你的收藏中。",
                simplifiedChinese: "“\(name)”已在你的收藏中。",
                japanese: "「\(name)」はすでに保存済みです。",
                korean: "‘\(name)’은(는) 이미 저장한 장소에 있어요."
            )
        case .noActiveCorrectionSession:
            return language.localized(
                english: "This item is still waiting in To review. Open it again to finish saving.",
                traditionalChinese: "這個項目仍在待確認清單中，請重新開啟後再試一次。",
                simplifiedChinese: "这个项目仍在待确认列表中，请重新打开后再试一次。",
                japanese: "この項目は確認待ちに残っています。もう一度開いて操作を完了してください。",
                korean: "이 항목은 아직 확인 대기에 있어요. 다시 열어 저장을 완료해 주세요."
            )
        case .correctionInFlight:
            return language.localized(
                english: "Still saving this place. Wait a moment for it to finish.",
                traditionalChinese: "正在保存這個地點，請稍候完成。",
                simplifiedChinese: "正在保存这个地点，请稍候完成。",
                japanese: "この場所を保存中です。完了まで少しお待ちください。",
                korean: "이 장소를 저장하는 중이에요. 완료될 때까지 잠시만 기다려 주세요."
            )
        case .correctionLockedToPreviousStamp:
            return language.localized(
                english: "Couldn’t finish updating the saved place. Select that place again.",
                traditionalChinese: "無法完成更新先前選擇的地點，請再選一次該地點。",
                simplifiedChinese: "无法完成更新先前选择的地点，请再选一次该地点。",
                japanese: "前回選択した場所の更新を完了できませんでした。もう一度その場所を選んでください。",
                korean: "이전에 선택한 장소를 업데이트하지 못했어요. 그 장소를 다시 선택해 주세요."
            )
        case .signInRequired:
            return language.localized(
                english: "Sign in again to finish this action.",
                traditionalChinese: "請重新登入後再試一次。",
                simplifiedChinese: "请重新登录后再试一次。",
                japanese: "この操作を完了するには再度サインインしてください。",
                korean: "이 작업을 완료하려면 다시 로그인해 주세요."
            )
        case .exactSearchPartiallyCommitted(let message):
            return Self.localizedCorrectionMessage(from: message, language: language)
                ?? language.localized(
                    english: "The place was saved, but finishing the update hit a network issue. Try again.",
                    traditionalChinese: "地點已收藏，但完成同步時發生網路問題，請再試一次。",
                    simplifiedChinese: "地点已收藏，但完成同步时发生网络问题，请再试一次。",
                    japanese: "場所は保存されましたが、更新の完了中に通信エラーが発生しました。もう一度お試しください。",
                    korean: "장소는 저장되었지만 동기화를 마무리하는 중 연결 문제가 발생했어요. 다시 시도해 주세요."
                )
        case .sessionChangedAfterCommit:
            return language.localized(
                english: "Your account changed before this finished. The previous account already saved it.",
                traditionalChinese: "帳號在完成前已切換，原本的帳號已完成收藏。",
                simplifiedChinese: "账号在完成前已切换，原账号已完成收藏。",
                japanese: "完了前にアカウントが切り替わりました。前のアカウントに保存済みです。",
                korean: "작업이 끝나기 전에 계정이 변경되었어요. 이전 계정에 이미 저장되었습니다."
            )
        }
    }

    static func localizedMessage(for error: Error, language: AppLanguage) -> String? {
        if let reviewError = error as? ReviewCandidateError {
            return reviewError.localizedMessage(language: language)
        }
        if let draftError = error as? SavePlaceDraftError {
            return draftError.message(language: language)
        }
        if case SavePlaceLimitError.parkedInUnplacedInbox = error {
            return language.localized(
                english: "You’ve reached the free \(SAVEProAccessPolicy.freeSavedPlaceLimit)-place limit. Kept in To review so nothing is lost.",
                traditionalChinese: "已達免費 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點上限，已先保留在待確認清單。",
                simplifiedChinese: "已达免费 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点上限，已先保留在待确认列表。",
                japanese: "無料枠の \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件に達しました。失われないよう確認待ちに残しています。",
                korean: "무료 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 한도에 도달해 확인 대기에 보관해 두었어요."
            )
        }
        return nil
    }

    private static let staticCorrectionCases: [ReviewCandidateError] = [
        .sourceAlreadyReviewed,
        .sourceStillUnresolved,
        .needsReliableCoordinates,
        .noActiveCorrectionSession,
        .correctionInFlight,
        .correctionLockedToPreviousStamp,
        .signInRequired,
        .sessionChangedAfterCommit,
    ]

    static func localizedCorrectionMessage(from rawMessage: String, language: AppLanguage) -> String? {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for candidate in staticCorrectionCases where candidate.errorDescription == trimmed {
            return candidate.localizedMessage(language: language)
        }
        for legacySuffix in [" is already saved as a Map Stamp.", " is already in your Saved places."] {
            if trimmed.hasSuffix(legacySuffix) {
                let rawName = String(trimmed.dropLast(legacySuffix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "“”\" "))
                if !rawName.isEmpty {
                    return ReviewCandidateError.alreadySavedMapStamp(rawName).localizedMessage(language: language)
                }
            }
        }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .sourceAlreadyReviewed:
            return "This source was already saved or reviewed. No new review was added."
        case .sourceStillUnresolved:
            return "The source still needs a city, address, or map link. Your original clue is kept in Review."
        case .needsReliableCoordinates:
            return "This candidate needs Google Places refinement or a map link before it can be saved."
        case .alreadySavedMapStamp(let name):
            return "“\(name)” is already in your Saved places."
        case .noActiveCorrectionSession:
            return "This correction is still waiting. Try again from Review."
        case .correctionInFlight:
            return "This correction is already saving. Wait for it to finish."
        case .correctionLockedToPreviousStamp:
            return "Couldn’t finish recovering the previous stamp. Choose that stamp again."
        case .signInRequired:
            return "Sign in to finish this correction."
        case .exactSearchPartiallyCommitted(let message):
            return message
        case .sessionChangedAfterCommit:
            return "Your account changed before this correction finished. The previous account already saved it."
        }
    }

    static func preservesCommittedDecision(_ error: Error) -> Bool {
        guard let error = error as? ReviewCandidateError else { return false }
        switch error {
        case .sessionChangedAfterCommit, .exactSearchPartiallyCommitted: return true
        default: return false
        }
    }
}

protocol MapCandidateSearchServiceProtocol {
    func searchCandidates(
        near coordinate: CLLocationCoordinate2D,
        span: MKCoordinateSpan,
        excluding savedPlaces: [Place],
        categories: Set<PlaceCategory>
    ) async -> [SaveMapCandidate]

    func searchCandidates(
        matching query: String,
        near coordinate: CLLocationCoordinate2D?,
        span: MKCoordinateSpan?,
        excluding savedPlaces: [Place]
    ) async -> [SaveMapCandidate]
}

struct MapCandidateSearchService: MapCandidateSearchServiceProtocol {
    private struct SearchSeed {
        let query: String
        let category: PlaceCategory
    }

    private let categorySeeds: [PlaceCategory: [SearchSeed]] = [
        .cafe: [
            SearchSeed(query: "coffee", category: .cafe),
            SearchSeed(query: "cafe", category: .cafe),
            SearchSeed(query: "coffee shop", category: .cafe),
            SearchSeed(query: "bakery cafe", category: .cafe),
        ],
        .food: [
            SearchSeed(query: "restaurant", category: .food),
            SearchSeed(query: "food", category: .food),
            SearchSeed(query: "lunch dinner", category: .food),
            SearchSeed(query: "brunch", category: .food),
        ],
        .bar: [
            SearchSeed(query: "bar", category: .bar),
            SearchSeed(query: "cocktail bar", category: .bar),
            SearchSeed(query: "wine bar", category: .bar),
        ],
        .attraction: [
            SearchSeed(query: "museum", category: .attraction),
            SearchSeed(query: "park attraction", category: .attraction),
            SearchSeed(query: "things to do", category: .attraction),
        ],
        .stay: [
            SearchSeed(query: "hotel", category: .stay),
            SearchSeed(query: "lodging", category: .stay),
        ],
        .shopping: [
            SearchSeed(query: "shop", category: .shopping),
            SearchSeed(query: "shopping", category: .shopping),
            SearchSeed(query: "mall", category: .shopping),
        ],
    ]
    private let googlePlacesService: GooglePlacesServiceProtocol
    private let placeResolverService: PlaceResolverServiceProtocol

    init(
        googlePlacesService: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        placeResolverService: PlaceResolverServiceProtocol? = nil
    ) {
        self.googlePlacesService = googlePlacesService
        self.placeResolverService = placeResolverService ?? PlaceResolverService(
            googlePlacesService: googlePlacesService
        )
    }

    func searchCandidates(
        near coordinate: CLLocationCoordinate2D,
        span: MKCoordinateSpan,
        excluding savedPlaces: [Place],
        categories: Set<PlaceCategory> = []
    ) async -> [SaveMapCandidate] {
        let region = MKCoordinateRegion(center: coordinate, span: span)
        let savedIndex = SavedPlaceLookupIndex(places: savedPlaces)
        var candidates: [SaveMapCandidate] = []
        var seenKeys: Set<String> = []

        for seed in seeds(for: categories) {
            let googleResults = await googleSearch(seed: seed, near: coordinate)
            let appleResults = await search(seed: seed, region: region)
            let results = googleResults + appleResults
            for candidate in results where !savedIndex.contains(candidate) && categoryAllowed(candidate, categories: categories) {
                let key = dedupeKey(for: candidate)
                guard !seenKeys.contains(key) else { continue }
                seenKeys.insert(key)
                candidates.append(candidate)
            }
        }

        return Array(candidates.prefix(categories.isEmpty ? 48 : 60))
    }

    func searchCandidates(
        matching query: String,
        near coordinate: CLLocationCoordinate2D? = nil,
        span: MKCoordinateSpan? = nil,
        excluding savedPlaces: [Place]
    ) async -> [SaveMapCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let savedIndex = SavedPlaceLookupIndex(places: savedPlaces)
        let seed = SearchSeed(query: trimmed, category: PlaceCategory.inferred(from: trimmed))
        if Self.containsCJK(trimmed) {
            let providerResults = await chinaProviderSearch(seed: seed, near: coordinate)
            let usableProviderResults = providerResults.filter { !savedIndex.contains($0) }
            if !usableProviderResults.isEmpty {
                return Array(usableProviderResults.prefix(12))
            }
        }
        let googleResults = await googleSearch(seed: seed, near: coordinate)
        let appleResults: [SaveMapCandidate]
        if googleResults.isEmpty {
            let region = coordinate.map {
                MKCoordinateRegion(
                    center: $0,
                    span: span ?? MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
                )
            }
            appleResults = await search(seed: seed, region: region)
        } else {
            appleResults = []
        }

        var candidates: [SaveMapCandidate] = []
        var seenKeys: Set<String> = []
        for candidate in googleResults + appleResults where !savedIndex.contains(candidate) {
            let key = dedupeKey(for: candidate)
            guard !seenKeys.contains(key) else { continue }
            seenKeys.insert(key)
            candidates.append(candidate)
        }
        return Array(candidates.prefix(12))
    }

    private func search(seed: SearchSeed, region: MKCoordinateRegion?) async -> [SaveMapCandidate] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = seed.query
        if let region {
            request.region = region
        }
        request.resultTypes = .pointOfInterest

        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems
                .prefix(20)
                .compactMap { makeCandidate(from: $0, seed: seed, searchCenter: region?.center) }
        } catch {
            print("MapCandidateSearchService: failed to search \(seed.query): \(error)")
            return []
        }
    }

    private func googleSearch(seed: SearchSeed, near coordinate: CLLocationCoordinate2D?) async -> [SaveMapCandidate] {
        do {
            let matches = try await googlePlacesService.searchPlace(query: seed.query, near: coordinate)
            return matches.compactMap { makeCandidate(from: $0, seed: seed, searchCenter: coordinate) }
        } catch {
            return []
        }
    }

    private func chinaProviderSearch(seed: SearchSeed, near coordinate: CLLocationCoordinate2D?) async -> [SaveMapCandidate] {
        do {
            return try await placeResolverService.searchPlace(query: seed.query, near: coordinate)
                .filter { match in
                    switch match.coordinateSystem {
                    case .wgs84:
                        return ChinaCoordinateTransform.isValid(latitude: match.latitude, longitude: match.longitude)
                    case .gcj02:
                        return match.provider == .amap && ChinaCoordinateTransform.isValid(latitude: match.latitude, longitude: match.longitude)
                    case .bd09:
                        return match.provider == .baidu && ChinaCoordinateTransform.isValid(latitude: match.latitude, longitude: match.longitude)
                    }
                }
                .map { makeCandidate(from: $0, seed: seed, searchCenter: coordinate) }
        } catch {
            return []
        }
    }

    private func makeCandidate(
        from match: PlaceProviderMatch,
        seed: SearchSeed,
        searchCenter: CLLocationCoordinate2D?
    ) -> SaveMapCandidate {
        let wgs84 = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: match.latitude,
            longitude: match.longitude,
            coordinateSystem: match.coordinateSystem.rawValue
        )
        let coordinate = CLLocationCoordinate2D(latitude: wgs84.latitude, longitude: wgs84.longitude)
        let distance = searchCenter.map { distanceMeters(from: $0, to: coordinate) }
        var evidence = [
            "\(match.provider.displayName) result",
            "Coordinate system: \(match.coordinateSystem.rawValue)",
            "Search: \(seed.query)"
        ]
        if let distance {
            evidence.append("Distance: \(distanceLabel(distance))")
        }
        let sourcePlatform: SourcePlatform? = switch match.provider {
        case .amap: .amap
        case .appleMaps: .appleMaps
        case .googlePlaces: .googleMaps
        case .baidu: .baidu
        }
        let providerID = PlaceProviderMatch.canonicalProviderPlaceId(for: match.provider, rawID: match.id)
        return SaveMapCandidate(
            id: "\(match.provider.rawValue):\(match.id)",
            title: match.name,
            subtitle: match.address.isEmpty ? "China place" : match.address,
            latitude: wgs84.latitude,
            longitude: wgs84.longitude,
            category: PlaceCategory.from(googleTypes: match.types) ??
                PlaceCategory.inferred(from: "\(match.name) \(match.address)", fallback: seed.category),
            rating: match.rating,
            reviewCount: match.reviewCount,
            sourceURL: match.mapURL,
            sourcePlatform: sourcePlatform,
            locationProvider: match.provider,
            providerPlaceId: providerID,
            googlePlaceId: match.provider == .googlePlaces ? providerID : nil,
            distanceMeters: distance,
            evidence: evidence
        )
    }

    func mapItemCandidate(
        from item: MKMapItem,
        query: String,
        category: PlaceCategory = .food,
        searchCenter: CLLocationCoordinate2D? = nil
    ) -> SaveMapCandidate? {
        makeCandidate(from: item, seed: SearchSeed(query: query, category: category), searchCenter: searchCenter)
    }

    private func makeCandidate(from item: MKMapItem, seed: SearchSeed, searchCenter: CLLocationCoordinate2D?) -> SaveMapCandidate? {
        let rawTitle = (item.name ?? item.placemark.name ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = SavePlaceScriptNormalizer.normalizePlaceName(rawTitle)
        guard !title.isEmpty else { return nil }

        let coordinate = item.placemark.coordinate
        guard ChinaCoordinateTransform.isValid(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return nil
        }
        let wgs84 = ChinaCoordinateTransform.wgs84Coordinate(
            fromMapKitLatitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let wgsCoordinate = CLLocationCoordinate2D(latitude: wgs84.latitude, longitude: wgs84.longitude)
        let subtitle = SavePlaceScriptNormalizer.normalizePlaceAddress(subtitle(for: item.placemark))
        var evidence = [
            "Apple Maps result",
            "Search: \(seed.query)"
        ]
        let distance = searchCenter.map { distanceMeters(from: $0, to: wgsCoordinate) }
        if let distance {
            evidence.append("Distance: \(distanceLabel(distance))")
        }
        if !subtitle.isEmpty {
            evidence.append("Address: \(subtitle)")
        }
        let poiCategory = item.pointOfInterestCategory?.rawValue
        if let pointOfInterestCategory = poiCategory {
            evidence.append("POI: \(pointOfInterestCategory)")
        }

        return SaveMapCandidate(
            title: title,
            subtitle: subtitle.isEmpty ? "Nearby unsaved place" : subtitle,
            latitude: wgs84.latitude,
            longitude: wgs84.longitude,
            category: PlaceCategory.inferredMapCategory(
                title: title,
                subtitle: subtitle,
                pointOfInterestCategory: poiCategory,
                fallback: seed.category
            ),
            sourceURL: appleMapsURL(title: title, coordinate: coordinate),
            sourcePlatform: .other,
            distanceMeters: distance,
            evidence: evidence
        )
    }

    private func makeCandidate(from match: GooglePlaceMatch, seed: SearchSeed, searchCenter: CLLocationCoordinate2D?) -> SaveMapCandidate {
        let coordinate = CLLocationCoordinate2D(latitude: match.latitude, longitude: match.longitude)
        let photoURL = match.photoReference.flatMap { googlePlacesService.photoURL(reference: $0, maxWidth: 900)?.absoluteString }
        var evidence = [
            "Google Places result",
            "Search: \(seed.query)"
        ]
        let distance = searchCenter.map { distanceMeters(from: $0, to: coordinate) }
        if let distance {
            evidence.append("Distance: \(distanceLabel(distance))")
        }
        if let rating = match.rating {
            evidence.append(String(format: "Google rating: %.1f", rating))
        }

        let trimmedMatchID = match.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let googleID = trimmedMatchID.isEmpty ? nil : trimmedMatchID
        return SaveMapCandidate(
            id: match.id,
            title: match.name,
            subtitle: match.address.isEmpty ? "Nearby unsaved place" : match.address,
            latitude: match.latitude,
            longitude: match.longitude,
            category: PlaceCategory.from(googleTypes: match.types) ?? PlaceCategory.inferred(from: "\(match.name) \(match.address)", fallback: seed.category),
            rating: match.rating,
            reviewCount: match.reviewCount,
            sourceURL: googleMapsURL(title: match.name, placeID: match.id, coordinate: coordinate),
            sourcePlatform: .googleMaps,
            locationProvider: .googlePlaces,
            providerPlaceId: googleID,
            googlePlaceId: googleID,
            photoURL: photoURL,
            businessPhotoURLs: photoURL.map { [$0] },
            distanceMeters: distance,
            evidence: evidence
        )
    }

    static func normalizedTaiwanAdministrativeArea(_ area: String?, isoCountryCode: String?, country: String?) -> String? {
        guard let trimmed = area?.trimmedNonEmpty else { return nil }
        let isTaiwan = isoCountryCode?.uppercased() == "TW"
            || country?.localizedCaseInsensitiveContains("taiwan") == true
            || country?.contains("台灣") == true
            || country?.contains("臺灣") == true
            || country?.contains("台湾") == true
        if isTaiwan, let mapped = SaveAddressLocality.taiwanMunicipality(forSubdivisionCode: trimmed) {
            return mapped
        }
        return trimmed
    }

    private func subtitle(for placemark: MKPlacemark) -> String {
        var pieces: [String] = []
        let street = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !street.isEmpty {
            pieces.append(street)
        }
        if let locality = placemark.locality?.trimmedNonEmpty {
            pieces.append(locality)
        }
        if let administrativeArea = Self.normalizedTaiwanAdministrativeArea(
            placemark.administrativeArea,
            isoCountryCode: placemark.isoCountryCode,
            country: placemark.country
        ) {
            pieces.append(administrativeArea)
        }
        return pieces.joined(separator: ", ")
    }

    private func appleMapsURL(title: String, coordinate: CLLocationCoordinate2D) -> String? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: title),
            URLQueryItem(name: "ll", value: "\(coordinate.latitude),\(coordinate.longitude)"),
        ]
        return components?.url?.absoluteString
    }

    private func googleMapsURL(title: String, placeID: String, coordinate: CLLocationCoordinate2D) -> String? {
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "query", value: "\(title) \(coordinate.latitude),\(coordinate.longitude)"),
            URLQueryItem(name: "query_place_id", value: placeID),
        ]
        return components?.url?.absoluteString
    }

    private func dedupeKey(for candidate: SaveMapCandidate) -> String {
        let normalizedTitle = candidate.title
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let lat = Int((candidate.latitude * 10_000).rounded())
        let lon = Int((candidate.longitude * 10_000).rounded())
        return "\(normalizedTitle)-\(lat)-\(lon)"
    }

    static func isAlreadySaved(_ candidate: SaveMapCandidate, in savedPlaces: [Place]) -> Bool {
        candidate.existingSavedPlace(in: savedPlaces) != nil
    }

    private func seeds(for categories: Set<PlaceCategory>) -> [SearchSeed] {
        if categories.isEmpty {
            return PlaceCategory.allCases.compactMap { categorySeeds[$0]?.first }
        }
        return categories.flatMap { categorySeeds[$0] ?? [] }
    }

    private func categoryAllowed(_ candidate: SaveMapCandidate, categories: Set<PlaceCategory>) -> Bool {
        guard !categories.isEmpty else { return true }
        guard let category = candidate.category else { return false }
        return categories.contains(category)
    }

    private func distanceMeters(from lhs: CLLocationCoordinate2D, to rhs: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: lhs.latitude, longitude: lhs.longitude)
            .distance(from: CLLocation(latitude: rhs.latitude, longitude: rhs.longitude))
    }

    private func distanceLabel(_ meters: Double) -> String {
        if meters >= 1_000 {
            return String(format: "%.1f km away", meters / 1_000)
        }
        return "\(Int(meters.rounded())) m away"
    }

    private static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(Int(scalar.value)) ||
                (0x3400...0x4DBF).contains(Int(scalar.value))
        }
    }
}

private extension String {
    var trimmedForDraft: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum SharedPlaceSaveOutcome {
    case saved(Place)
    case alreadySaved(Place)

    var place: Place {
        switch self {
        case .saved(let place), .alreadySaved(let place): return place
        }
    }

    var isDuplicate: Bool {
        if case .alreadySaved = self { return true }
        return false
    }
}

struct ExactSearchResolution {
    var clue: PlaceReviewCandidate
    var candidateIDs: Set<String>
    var decisionPlan: DecisionPlan?
    let ownerID = PrivyAuthService.shared.currentUserId
    let sessionGeneration = PrivyAuthService.shared.sessionGeneration

    struct DecisionPlan {
        let representatives: [PlaceReviewCandidate]
        let siblings: [PlaceReviewCandidate]
        let place: Place
        var hasCommitted = false
    }

    func includes(candidateID: String) -> Bool {
        candidateIDs.contains(candidateID)
    }

    func attaching(candidateIDs: Set<String>) -> ExactSearchResolution {
        var updated = self
        updated.candidateIDs = candidateIDs
        return updated
    }
}

/// Generic map search uses the visible area or a known current location.
/// It never silently substitutes a saved venue or a US default.
enum MapSearchGeography {
    static let defaultSearchSpan = MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06)
    static let localClusterRadiusMeters: CLLocationDistance = 80_000
    static let maxFitLatitudeDelta: CLLocationDegrees = 4
    static let maxFitLongitudeDelta: CLLocationDegrees = 4

    static func isTrustworthyCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        SaveChromeNavigation.isTrustworthyMapCoordinate(coordinate)
    }

    static func isTrustworthyRegion(_ region: MKCoordinateRegion) -> Bool {
        isTrustworthyCoordinate(region.center)
            && region.span.latitudeDelta.isFinite
            && region.span.longitudeDelta.isFinite
            && region.span.latitudeDelta > 0
            && region.span.longitudeDelta > 0
            && region.span.latitudeDelta <= 180
            && region.span.longitudeDelta <= 360
    }

    static func genericSearchAnchor(
        visibleRegion: MKCoordinateRegion?,
        currentLocation: CLLocationCoordinate2D?
    ) -> (center: CLLocationCoordinate2D, span: MKCoordinateSpan)? {
        if let visibleRegion, isTrustworthyRegion(visibleRegion) {
            return (visibleRegion.center, visibleRegion.span)
        }
        if let currentLocation, isTrustworthyCoordinate(currentLocation) {
            return (currentLocation, defaultSearchSpan)
        }
        return nil
    }

    static func cameraRegion(
        for coordinates: [CLLocationCoordinate2D],
        around anchor: CLLocationCoordinate2D?,
        localRadiusMeters: CLLocationDistance = localClusterRadiusMeters
    ) -> MKCoordinateRegion? {
        let valid = coordinates.filter(isTrustworthyCoordinate)
        guard !valid.isEmpty else { return nil }

        if let anchor, isTrustworthyCoordinate(anchor) {
            let local = valid.filter { distanceMeters(from: anchor, to: $0) <= localRadiusMeters }
            guard !local.isEmpty else { return nil }
            return regionFitting(local)
        }

        return regionFitting(localCluster(in: valid, radiusMeters: localRadiusMeters))
    }

    private static func localCluster(
        in coordinates: [CLLocationCoordinate2D],
        radiusMeters: CLLocationDistance
    ) -> [CLLocationCoordinate2D] {
        guard let seed = coordinates.first else { return [] }
        let nearby = coordinates.filter { distanceMeters(from: seed, to: $0) <= radiusMeters }
        return nearby.isEmpty ? [seed] : nearby
    }

    private static func regionFitting(_ coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = coordinates.first else { return nil }
        if coordinates.count == 1 {
            return MKCoordinateRegion(
                center: first,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )
        }

        var minLat = first.latitude
        var maxLat = first.latitude
        var minLngOffset = 0.0
        var maxLngOffset = 0.0
        for coordinate in coordinates.dropFirst() {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            let offset = wrappedLongitudeDelta(from: first.longitude, to: coordinate.longitude)
            minLngOffset = min(minLngOffset, offset)
            maxLngOffset = max(maxLngOffset, offset)
        }

        let latDelta = (maxLat - minLat) * 1.5
        let lngDelta = (maxLngOffset - minLngOffset) * 1.5
        if latDelta > maxFitLatitudeDelta || lngDelta > maxFitLongitudeDelta {
            return MKCoordinateRegion(
                center: first,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: wrappedLongitude(first.longitude + (minLngOffset + maxLngOffset) / 2)
        )
        guard isTrustworthyCoordinate(center) else { return nil }
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: min(maxFitLatitudeDelta, max(0.02, latDelta)),
                longitudeDelta: min(maxFitLongitudeDelta, max(0.02, lngDelta))
            )
        )
    }

    static func distanceMeters(from lhs: CLLocationCoordinate2D, to rhs: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: lhs.latitude, longitude: lhs.longitude)
            .distance(from: CLLocation(latitude: rhs.latitude, longitude: rhs.longitude))
    }

    private static func wrappedLongitudeDelta(from origin: Double, to value: Double) -> Double {
        var delta = value - origin
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    private static func wrappedLongitude(_ value: Double) -> Double {
        var longitude = value
        while longitude > 180 { longitude -= 360 }
        while longitude < -180 { longitude += 360 }
        return longitude
    }
}

private enum MapSearchDestinationPolicy: Equatable {
    case generic
    case exactPlace
    case namedArea
}

enum MapCandidateSearchResult {
    case current([SaveMapCandidate])
    case superseded

    var candidates: [SaveMapCandidate]? {
        guard case .current(let candidates) = self else { return nil }
        return candidates
    }
}

@MainActor
final class MapViewModel: ObservableObject {
    /// Share "Add all" queues the full list. Imports stay in batches of this
    /// size so one activation cannot stall on a 26–32 place Google list, but
    /// remaining batches must drain in the same activation. Parking the tail
    /// until the next `handleSceneDidBecomeActive` would tell the user N were
    /// added while only this many enter Review.
    static let pendingReviewImportBatchLimit = 4

    @Published var places: [Place] = [] {
        didSet {
            cachedSavedPlaceLookupIndex = nil
        }
    }
    private var cachedSavedPlaceLookupIndex: SavedPlaceLookupIndex?

    /// Cached O(1)-amortized lookup index over `places`, invalidated on any
    /// mutation to `places` so hot UI surfaces (search list keystrokes, inline
    /// candidate rows) never rebuild or linearly scan saved places.
    var savedPlaceLookupIndex: SavedPlaceLookupIndex {
        if let cachedSavedPlaceLookupIndex {
            return cachedSavedPlaceLookupIndex
        }
        let built = SavedPlaceLookupIndex(places: places)
        cachedSavedPlaceLookupIndex = built
        return built
    }
    @Published var selectedPlace: Place?
    @Published var cameraPosition: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    ))
    /// Last camera region reported by the live Map surface after pan or focus.
    @Published private(set) var visibleMapRegion: MKCoordinateRegion?
    /// Generic search had no trustworthy viewport or current location.
    @Published private(set) var mapSearchNeedsLocationHint = false
    @Published var selectedCategories: Set<PlaceCategory> = []
    @Published var selectedIntentFilters: Set<SaveMapDrawerIntent> = []
    @Published private(set) var nearbyFilterAnchor: CLLocationCoordinate2D?
    @Published private(set) var isRefreshingNearbyFilter = false
    @Published var activeFilter: Set<UUID>?       // nil = show all
    @Published var routeCoordinates: [CLLocationCoordinate2D] = []
    @Published var isLoading = false
    @Published var isLocatingUser = false
    @Published var calculatedRoute: MKPolyline?
    @Published var reviewCandidates: [PlaceReviewCandidate] = []
    @Published var selectedReviewCandidate: PlaceReviewCandidate?
    @Published private var focusedReviewCandidateID: UUID?
    @Published private(set) var focusedReviewCandidateNonce = UUID()
    private var suppressNextReviewDetailPresentation = false
    @Published var mapCandidates: [SaveMapCandidate] = []
    @Published var selectedMapCandidate: SaveMapCandidate?
    @Published var selectedMapFeature: MapFeature?
    @Published var isLoadingMapCandidates = false
    /// Set when a place saved locally but failed to sync to the account —
    /// surfaced as an alert so the failure isn't console-only.
    @Published var syncFailedPlaceName: String?
    /// Set when a saved-stamp correction fails so the Map drawer can show
    /// the error without opening the stamp as if it succeeded.
    @Published var correctionDrawerError: String?
    @Published var collaborativeLists: [SaveCollaborativeList] = []
    @Published var socialLens: SaveSocialLens = .forYou
    @Published var socialPlaces: [Place] = []
    @Published private(set) var followedFriends: [SaveFollowedFriend] = []
    @Published private(set) var isLoadingFollowedFriends = false
    @Published private(set) var followedFriendsLoadFailed = false
    @Published private(set) var hasMoreFollowedFriends = false
    @Published private(set) var isLoadingMoreFollowedFriends = false
    @Published private(set) var followedFriendsLoadMoreFailed = false
    @Published var selectedSocialPlace: Place?
    @Published private(set) var showsSocialMapLayer = false
    /// Set when a place is saved so the map can celebrate the clue -> Map Stamp moment.
    @Published var stampMoment: SaveStampMoment?
    /// Set when a save/import focuses the map on the new place. The root view
    /// consumes it to skip opening the detail surface — saving ends the flow,
    /// the stamp toast is the confirmation.
    private var selectionIsCameraOnly = false
    /// The Review clue an exact-place map search is resolving. Saving a
    /// returned map candidate or choosing a saved Map Stamp retires that
    /// clue. A later unrelated map tap must never retire it.
    private var exactSearchResolution: ExactSearchResolution?
    /// A retained partial-commit recovery plan is not permission to resolve
    /// the next ordinary Map tap. Only explicitly entering correction arms it.
    private var exactSearchIntentActive = false
    private var liveExactSearchResolution: ExactSearchResolution? {
        exactSearchIntentActive ? exactSearchResolution : nil
    }
    /// After a failed rollback the correction stays claimed on this stamp so
    /// the same clue cannot attach to a second place.
    private(set) var exactSearchRollbackLockPlaceID: UUID?
    // A previous account's suspended operation neither blocks a new session
    // nor releases its in-flight claim when the old continuation finishes.
    private var exactSearchOperation: (id: UUID, resolution: ExactSearchResolution)?
    private var isResolvingExactSearchClue: Bool {
        guard let operation = exactSearchOperation else { return false }
        return isExactSearchSessionCurrent(operation.resolution)
    }

    private func claimExactSearchOperation(_ resolution: ExactSearchResolution) -> UUID {
        let id = UUID()
        exactSearchOperation = (id, resolution)
        return id
    }

    private func releaseExactSearchOperation(_ id: UUID?) {
        guard let id, exactSearchOperation?.id == id else { return }
        exactSearchOperation = nil
    }
    private var importFailureReasons: [UUID: SourceSearchFailureReason] = [:]
    /// Invalidates any in-flight map search before it can publish stale pins.
    private var mapCandidateSearchGeneration = UUID()
    /// Last trustworthy generic-search or locate center used to reject outliers.
    private var lastSearchAnchor: CLLocationCoordinate2D?
    /// Spec P4: shown when a locate tap fails because location permission is
    /// denied or restricted; offers the Open Settings recovery path.
    @Published var showsLocationDeniedNotice = false
    /// The 51st free save was parked in Review. ContentView presents Pro.
    @Published var shouldPresentSavedPlaceLimitPaywall = false
    /// Highest confirmed saved-place count observed for this account session
    /// (loaded from server/vault or previously saved) so the first-save
    /// onboarding Pro offer only fires on a genuine `0 -> >= 1` transition.
    private var highestKnownSavedPlaceCount = 0

    private let supabaseService: SupabaseServiceProtocol
    private let mapCandidatePlaceSaver: (Place, String) async throws -> Void
    private let mapCandidateUserIDProvider: () -> String?
    private let relatedPlaceSourcesService: RelatedPlaceSourcesProviding
    private let authService: PrivyAuthService
    var sessionGeneration: Int { authService.sessionGeneration }
    private let pendingImportService: PendingPlaceImportService
    private let locationService: LocationService
    private let mapCandidateDistanceLocationProvider: () async -> CLLocation?
    private let googlePlacesService: GooglePlacesServiceProtocol
    private let socialLinkReviewCandidateService: SocialLinkReviewCandidateService
    private let saveLocalVaultService: SaveLocalVaultService
    private let correctionLearningEnabled: Bool
    private var correctionOriginalCandidates: [UUID: PlaceReviewCandidate] = [:]
    private var correctionAuthObserver: AnyCancellable?
    private var entitlementRefreshObserver: AnyCancellable?
    private let correctionEventStore: SavePlaceCorrectionEventStore
    private let mapCandidateSearchService: MapCandidateSearchServiceProtocol
    private let saveSearchController: SaveSearchController
    private let saveSearchIntentParser: SaveSearchIntentParser
    private let collaborativeListStore: SaveCollaborativeListStore
    private let referralHandoffStore: SaveReferralHandoffStore
    private let entitlementTierProvider: () -> SaveProTier
    private let entitlementResolvedProvider: () -> Bool
    private let aiConsentCheck: () -> Bool
    private let usesRemotePersistence: Bool
    private var importedPendingKeys: Set<String> = []
    private var didRequestInitialLocation = false
    private var isLoadingPlaces = false
    @Published private(set) var hasLoadedPlaces = false
    @Published private var savedCollectionLoaded = false

    /// True while the active session's places are still bootstrapping on cold launch,
    /// preventing 0-place starter empty states from flashing before `loadPlaces()` runs.
    static func isBootstrappingPlaces(
        isLoading: Bool,
        hasLoadedPlaces: Bool,
        placesIsEmpty: Bool
    ) -> Bool {
        isLoading || (!hasLoadedPlaces && placesIsEmpty)
    }

    var isBootstrappingPlaces: Bool {
        Self.isBootstrappingPlaces(
            isLoading: isLoading,
            hasLoadedPlaces: hasLoadedPlaces,
            placesIsEmpty: places.isEmpty
        )
    }
    private var savedCollectionOwner: String?
    private var savedCollectionGeneration = 0
    /// A finished fetch attempt is not evidence that the collection is empty.
    var isSavedCollectionReady: Bool {
        savedCollectionLoaded && (!usesRemotePersistence || (
            savedCollectionOwner != nil && savedCollectionOwner == authService.currentUserId
                && savedCollectionGeneration == authService.sessionGeneration
        ))
    }
    /// Last successful `/places` count for the active account. `mergeRemotePlaces`
    /// can keep a confirmed vault row another device already deleted, so the
    /// local cap must not use that inflated `places.count`.
    private var authoritativeSavedPlaceOwner: String?
    private var authoritativeSavedPlaceCount: Int?
    private var hasLoadedFollowedFriends = false
    /// Home may revisit the same missing-photo places while switching tabs.
    /// Keep provider lookups to one attempt per place for this app session.
    private var homePhotoEnrichmentAttemptedPlaceIDs: Set<UUID> = []
    private var homePhotoEnrichmentTask: Task<Void, Never>?
    private var followedFriendsCursor: String?
    private var followedFriendsQuery = ""
    private var followedFriendsRequestGeneration = UUID()
    private let followedFriendsPageSize = 20
    private var routeCalculationID = UUID()
    private struct VisibilityMutation {
        let owner: String
        let generation: Int
        let id: UUID
    }
    private var visibilityMutations: [UUID: VisibilityMutation] = [:]

    init(
        supabaseService: SupabaseServiceProtocol = SupabaseService.shared,
        mapCandidatePlaceSaver: ((Place, String) async throws -> Void)? = nil,
        mapCandidateUserIDProvider: (() -> String?)? = nil,
        pendingImportService: PendingPlaceImportService = .shared,
        locationService: LocationService? = nil,
        mapCandidateDistanceLocationProvider: (() async -> CLLocation?)? = nil,
        googlePlacesService: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        socialLinkReviewCandidateService: SocialLinkReviewCandidateService = .shared,
        saveLocalVaultService: SaveLocalVaultService = .shared,
        correctionEventStore: SavePlaceCorrectionEventStore = .shared,
        correctionLearningEnabled: Bool = true,
        mapCandidateSearchService: MapCandidateSearchServiceProtocol = MapCandidateSearchService(),
        saveSearchController: SaveSearchController = SaveSearchController(),
        saveSearchIntentParser: SaveSearchIntentParser = SaveSearchIntentParser(),
        collaborativeListStore: SaveCollaborativeListStore = .shared,
        referralHandoffStore: SaveReferralHandoffStore = .shared,
        relatedPlaceSourcesService: RelatedPlaceSourcesProviding = SupabaseService.shared,
        entitlementTierProvider: @escaping () -> SaveProTier = { SaveEntitlementStore.shared.tier },
        entitlementResolvedProvider: @escaping () -> Bool = {
            SaveEntitlementStore.shared.hasAuthoritativeSavedPlaceTier
        },
        aiConsentCheck: @escaping () -> Bool = { SaveAIConsentStore.shared.hasConsented },
        usesRemotePersistence: Bool = true
    ) {
        self.supabaseService = supabaseService
        self.mapCandidatePlaceSaver = mapCandidatePlaceSaver ?? { place, userID in
            guard usesRemotePersistence else { return }
            try await supabaseService.savePlace(place, userId: userID)
            // Record from the store directly: this closure runs before `self` is usable.
            SavePassportFieldStreakStore.shared.recordFieldAction()
        }
        self.mapCandidateUserIDProvider = mapCandidateUserIDProvider ?? {
            PrivyAuthService.shared.currentUserId
        }
        self.relatedPlaceSourcesService = relatedPlaceSourcesService
        self.authService = PrivyAuthService.shared
        self.pendingImportService = pendingImportService
        let locationService = locationService ?? .shared
        self.locationService = locationService
        self.mapCandidateDistanceLocationProvider = mapCandidateDistanceLocationProvider ?? {
            await locationService.requestCurrentLocation()
        }
        self.googlePlacesService = googlePlacesService
        self.socialLinkReviewCandidateService = socialLinkReviewCandidateService
        self.saveLocalVaultService = saveLocalVaultService
        self.correctionEventStore = correctionEventStore
        self.correctionLearningEnabled = correctionLearningEnabled
        self.mapCandidateSearchService = mapCandidateSearchService
        self.saveSearchController = saveSearchController
        self.saveSearchIntentParser = saveSearchIntentParser
        self.collaborativeListStore = collaborativeListStore
        self.referralHandoffStore = referralHandoffStore
        self.entitlementTierProvider = entitlementTierProvider
        self.entitlementResolvedProvider = entitlementResolvedProvider
        self.aiConsentCheck = aiConsentCheck
        self.usesRemotePersistence = usesRemotePersistence
        correctionAuthObserver = authService.$authState.dropFirst().sink { [weak self] _ in
            // Published emits before the new state is assigned. Remove projected
            // private memory immediately; do not wait for a network refresh.
            self?.invalidateCorrectionSuggestions(discard: true)
        }
        entitlementRefreshObserver = NotificationCenter.default
            .publisher(for: .saveEntitlementDidRefresh)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncSavedPlaceLimitCache()
            }
        reloadCollaborativeLists()
    }

    // MARK: - Computed

    var filteredPlaces: [Place] {
        SaveMapIntentFilter.places(
            places,
            categories: selectedCategories,
            intents: selectedIntentFilters,
            nearbyAnchor: nearbyFilterAnchor
        )
    }

    func placesForRoute(placeIDs: [UUID]) -> [Place] {
        let placeByID = places.indexedBySavedID
        return placeIDs.compactMap { placeByID[$0] }.filter(\.isMapKitMappable)
    }

    var routePolyline: MKPolyline? {
        guard let polyline = calculatedRoute else {
            // Fallback to straight lines if no calculated route
            guard routeCoordinates.count >= 2 else { return nil }
            return MKPolyline(coordinates: routeCoordinates, count: routeCoordinates.count)
        }
        return polyline
    }

    var reviewCandidatesOnMap: [PlaceReviewCandidate] {
        // Only an explicit map-focus action exposes a Review pin. Keep it
        // available after detail dismissal so the user can reopen the clue.
        guard let candidate = reviewCandidates.first(where: { $0.id == focusedReviewCandidateID }),
              candidate.status != "source_only",
              candidate.hasReliableCoordinates,
              let latitude = candidate.latitude,
              let longitude = candidate.longitude,
              MapSearchGeography.isTrustworthyCoordinate(
                CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
              ) else { return [] }
        return [candidate]
    }

    var visibleMapCandidates: [SaveMapCandidate] {
        let trustworthy = mapCandidates.filter(\.hasTrustworthyCoordinate)
        guard !selectedCategories.isEmpty else { return trustworthy }
        return trustworthy.filter { candidate in
            guard let category = candidate.category else { return false }
            return selectedCategories.contains(category)
        }
    }

    var visibleSocialPlaces: [Place] {
        guard showsSocialMapLayer else { return [] }
        var result = socialPlaces.filter { place in
            guard let signal = place.socialSignal else { return false }
            return socialLens == .forYou || signal.lens == socialLens
        }
        if !selectedCategories.isEmpty {
            result = result.filter { selectedCategories.contains($0.category) }
        }
        return result
    }

    /// HoP 298-10 screenshot fixture: one unsaved Taipei candidate next to
    /// the shared H1/M1 saved+visited set. Production never sets this flag.
    func seedUITestUnsavedCandidateIfNeeded() {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--uitest-map-unsaved-candidate") else { return }
        guard !mapCandidates.contains(where: { $0.id == "uitest-unsaved-taipei" }) else { return }
        mapCandidates.append(
            SaveMapCandidate(
                id: "uitest-unsaved-taipei",
                title: "Unsaved Night Market",
                subtitle: "Taipei",
                latitude: 25.0378,
                longitude: 121.5672,
                category: .attraction,
                sourcePlatform: .other,
                evidence: ["UITest unsaved"]
            )
        )
#endif
    }

    // MARK: - Free saved-place cap

    private var currentSavedPlaceTier: SaveProTier { entitlementTierProvider() }

    private var savedPlaceCountForLimit: Int {
        if let count = authoritativeSavedPlaceCount,
           authoritativeSavedPlaceOwner == authService.currentUserId {
            return count
        }
        return places.count
    }

    private var isOverFreeSavedPlaceLimit: Bool {
        // Unresolved / fail-open must not refuse. Default `.free` would park a
        // Pro account that has not refreshed this session.
        guard entitlementResolvedProvider() else { return false }
        // Only the server can decide a remote save against current canonical
        // venue identity. Even a previously authoritative count can become stale
        // while this app stays active (deletion/save from another device).
        guard !usesRemotePersistence else { return false }
        return SavePlaceLimitGate.decide(
            tier: currentSavedPlaceTier,
            savedPlaceCount: savedPlaceCountForLimit,
            limit: SavePlaceLimitHandoff.effectiveFreePlaceLimit()
        ) == .overFreeLimit
    }

    private func localFallbackExceedsSavedPlaceLimit(_ incoming: Place) -> Bool {
        guard entitlementResolvedProvider() else { return false }
        let currentCount = Place.consolidated(places).count
        let projectedCount = Place.consolidated(places + [incoming]).count
        guard projectedCount > currentCount else { return false }
        return SavePlaceLimitGate.decide(
            tier: currentSavedPlaceTier,
            savedPlaceCount: projectedCount - 1,
            limit: SavePlaceLimitHandoff.effectiveFreePlaceLimit()
        ) == .overFreeLimit
    }

    private func parkLocalFallbackIfNeeded(
        _ place: Place, startedBy owner: String?, generation: Int
    ) throws -> Bool {
        try Task.checkCancellation()
        guard authService.currentUserId == owner, authService.sessionGeneration == generation else {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
        guard localFallbackExceedsSavedPlaceLimit(place) else { return false }
        try parkPlaceInUnplacedInbox(place)
        return true
    }

    private func rememberAuthoritativeSavedPlaceCount(_ count: Int, owner: String) {
        authoritativeSavedPlaceOwner = owner
        authoritativeSavedPlaceCount = count
        highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, count)
    }

    private func clearAuthoritativeSavedPlaceCount() {
        authoritativeSavedPlaceOwner = nil
        authoritativeSavedPlaceCount = nil
    }

    private func incrementAuthoritativeSavedPlaceCountIfNeeded() {
        guard let count = authoritativeSavedPlaceCount,
              authoritativeSavedPlaceOwner == authService.currentUserId else { return }
        authoritativeSavedPlaceCount = count + 1
    }

    func requestSavedPlaceLimitPaywall() {
        SavePlaceLimitHandoff.markPaywallPending()
        shouldPresentSavedPlaceLimitPaywall = true
    }

    func acknowledgeSavedPlaceLimitPaywall() {
        shouldPresentSavedPlaceLimitPaywall = false
        SavePlaceLimitHandoff.consumePaywallPending()
    }

    func consumePendingSavedPlaceLimitPaywall() -> Bool {
        let local = shouldPresentSavedPlaceLimitPaywall
        shouldPresentSavedPlaceLimitPaywall = false
        return SavePlaceLimitHandoff.consumePaywallPending() || local
    }

    func syncSavedPlaceLimitCache() {
        guard entitlementResolvedProvider() else { return }
        SavePlaceLimitHandoff.syncCache(
            tier: currentSavedPlaceTier,
            savedPlaceCount: savedPlaceCountForLimit
        )
    }

    @discardableResult
    func parkPlaceInUnplacedInbox(_ place: Place, requestPaywall: Bool = true) throws -> PlaceReviewCandidate {
        var candidate = PlaceReviewCandidate.unplacedInboxItem(
            from: place,
            ownerSubject: authService.currentUserId
        )
        // A pending merge can reuse a confirmed stamp ID or one of its
        // aliases. Parking under either makes upsertReviewRecord return the
        // stamp and drop the capture, or show the same venue twice.
        if let confirmed = places.first(where: { $0.savedIDs.contains(candidate.id) }) {
            let confirmedID = confirmed.id
            candidate.id = UUID()
            candidate.correctionLearningPlaceID = confirmedID
        }
        try persistParkedReviewCandidate(candidate)
        reviewCandidates = [candidate] + reviewCandidates.filter { $0.id != candidate.id }
        if requestPaywall {
            requestSavedPlaceLimitPaywall()
        }
        syncSavedPlaceLimitCache()
        return candidate
    }

    @discardableResult
    private func parkIfServerSavedPlaceLimit(
        _ error: Error,
        place: Place,
        startedBy userId: String?,
        generation: Int
    ) throws -> Bool {
        guard error is SavePlaceLimitError else { return false }
        guard !Task.isCancelled else { throw CancellationError() }
        if let userId {
            try ensureConfirmationSession(userId, generation)
        } else if authService.currentUserId != nil || authService.sessionGeneration != generation {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
        try parkPlaceInUnplacedInbox(place)
        return true
    }

    private func persistParkedReviewCandidate(_ candidate: PlaceReviewCandidate) throws {
        var stamped = candidate
        if stamped.ownerSubject == nil {
            stamped.ownerSubject = authService.currentUserId
        }
        _ = try saveLocalVaultService.saveReviewCandidate(
            stamped,
            preservingParkedContext: stamped.isUnplacedInbox
        )
    }

    /// Park the original review item, retaining its workflow and source context.
    private func parkExistingReviewCandidate(
        _ candidate: PlaceReviewCandidate, startedBy owner: String?, generation: Int
    ) throws {
        guard !Task.isCancelled,
              authService.currentUserId == owner, authService.sessionGeneration == generation else {
            throw CancellationError()
        }
        guard candidate.ownerSubject == nil || candidate.ownerSubject == owner else {
            throw SupabaseError.notAuthenticated
        }
        var parked = candidate
        parked.ownerSubject = candidate.ownerSubject ?? owner
        if !parked.isUnplacedInbox { parked.missingInfo.append(PlaceReviewCandidate.unplacedInboxMarker) }
        parked.ensureConfirmableAmapMapURL()
        _ = try saveLocalVaultService.saveReviewCandidate(parked, preservingParkedContext: true)
        reviewCandidates = [parked] + reviewCandidates.filter { $0.id != parked.id }
        if selectedReviewCandidate?.id == parked.id { selectedReviewCandidate = parked }
        requestSavedPlaceLimitPaywall()
    }

    // MARK: - Actions

    /// A manual pull only reads confirmed places. The full launch path also
    /// drains pending imports and runs referral and social work.
    func refreshSavedPlaces() async {
        guard !isLoadingPlaces, !Task.isCancelled else { return }
        isLoadingPlaces = true
        defer { isLoadingPlaces = false }
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        let snapshot = places
        do {
            let remote: [Place]
            if usesRemotePersistence {
                guard let owner, supabaseService.isConfigured else { return }
                remote = try await supabaseService.fetchPlaces(for: owner)
                try ensureConfirmationSession(owner, generation)
            } else {
                remote = []
            }
            // A save, edit or deletion that completed during the fetch wins.
            guard !Task.isCancelled, places == snapshot else { return }
            let local = try saveLocalVaultService.confirmedPlaces(belongingTo: owner)
            if usesRemotePersistence, let owner {
                rememberAuthoritativeSavedPlaceCount(Place.consolidated(remote).count, owner: owner)
                savedCollectionOwner = owner
                savedCollectionGeneration = generation
            }
            savedCollectionLoaded = true
            places = usesRemotePersistence ? mergeRemotePlaces(remote, withLocalPlaces: local) : local
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            syncSavedPlaceLimitCache()
        } catch {
            // A failed read must never clear the visible collection.
            return
        }
    }

    func loadPlaces(force: Bool = false) async {
        guard !isLoadingPlaces else { return }
        guard force || !hasLoadedPlaces else { return }

        isLoadingPlaces = true
        isLoading = true
        defer {
            isLoadingPlaces = false
            isLoading = false
            hasLoadedPlaces = true
            syncSavedPlaceLimitCache()
        }

        if !usesRemotePersistence {
            clearAuthoritativeSavedPlaceCount()
            places = localConfirmedPlaces(markCollectionReady: true)
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            reviewCandidates = localReviewCandidates()
            socialPlaces = []
            return
        }

        guard let userId = authService.currentUserId else {
            clearAuthoritativeSavedPlaceCount()
            places = mergeRemotePlaces([], withLocalPlaces: localConfirmedPlaces())
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            importPendingPlacesForLocalUse()
            reviewCandidates = []
            socialPlaces = []
            return
        }

        let loadGeneration = authService.sessionGeneration
        do {
            let remotePlaces = try await supabaseService.fetchPlaces(for: userId)
            rememberAuthoritativeSavedPlaceCount(
                Place.consolidated(remotePlaces).count,
                owner: userId
            )
            places = mergeRemotePlaces(remotePlaces, withLocalPlaces: localConfirmedPlaces())
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            if authService.currentUserId == userId, authService.sessionGeneration == loadGeneration {
                savedCollectionOwner = userId
                savedCollectionGeneration = loadGeneration
                savedCollectionLoaded = true
            }
            await completeReferralHandoffIfNeeded()
            // Each sync step is isolated: a failed pending import must not
            // blank the review queue, and a failed place import must not
            // skip the social refresh. Home reads `reviewCandidates`
            // directly, so one thrown step used to hide every waiting clue.
            await importPendingReviewCandidatesLoggingFailures(for: userId)
            await refreshReviewCandidatesLoggingFailures()
            do {
                try await importPendingPlaces(for: userId)
            } catch {
                print("MapViewModel: failed to import pending places: \(error)")
            }
            await refreshSocialSignals()
        } catch {
            print("MapViewModel: failed to load places: \(error)")
            if places.isEmpty {
                places = localConfirmedPlaces()
            }
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            importPendingPlacesForLocalUse()
            // The place fetch failing says nothing about the candidate
            // endpoint; still try so Home can show waiting clues.
            await refreshReviewCandidatesLoggingFailures()
            await refreshSocialSignals()
        }
    }

    private func importPendingReviewCandidatesLoggingFailures(for userId: String) async {
        do {
            try await importPendingReviewCandidates(for: userId, runSourceRecovery: false)
        } catch {
            print("MapViewModel: failed to import pending review candidates: \(error)")
        }
    }

    private func refreshReviewCandidatesLoggingFailures() async {
        do {
            try await refreshReviewCandidates()
        } catch {
            print("MapViewModel: failed to fetch review candidates: \(error)")
        }
    }

    func handleSceneDidBecomeActive() async {
        guard hasLoadedPlaces else {
            await loadPlaces()
            return
        }
        guard !isLoadingPlaces else { return }

        if !usesRemotePersistence {
            places = localConfirmedPlaces(markCollectionReady: true)
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            reviewCandidates = localReviewCandidates()
            return
        }

        guard let userId = authService.currentUserId else {
            importPendingPlacesForLocalUse()
            socialPlaces = []
            return
        }

        isLoadingPlaces = true
        defer { isLoadingPlaces = false }

        // Another device may have freed a slot while this app was inactive.
        // Refresh before queued imports can make a local cap decision.
        let generation = authService.sessionGeneration
        do {
            let remotePlaces = try await supabaseService.fetchPlaces(for: userId)
            try ensureConfirmationSession(userId, generation)
            rememberAuthoritativeSavedPlaceCount(Place.consolidated(remotePlaces).count, owner: userId)
            places = mergeRemotePlaces(remotePlaces, withLocalPlaces: localConfirmedPlaces())
            highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
            if authService.currentUserId == userId, authService.sessionGeneration == generation {
                savedCollectionOwner = userId
                savedCollectionGeneration = generation
                savedCollectionLoaded = true
            }
            syncSavedPlaceLimitCache()
        } catch {
            guard authService.currentUserId == userId,
                  authService.sessionGeneration == generation else { return }
            clearAuthoritativeSavedPlaceCount()
        }
        await completeReferralHandoffIfNeeded()
        await importPendingReviewCandidatesLoggingFailures(for: userId)
        do {
            try await importPendingPlaces(for: userId)
        } catch {
            print("MapViewModel: failed to process scene activation imports: \(error)")
        }
        // Runs even when an import above failed, so returning to the app
        // never leaves Home without its waiting clues.
        await refreshReviewCandidatesLoggingFailures()
        await refreshSocialSignals()
    }

    func importPendingPlacesForLocalUse() {
        let restorationToken = pendingImportService.restorationToken(consumingOwner: authService.currentUserId)
        let pending = pendingImportService.consumePendingPlaces(ownerSubject: authService.currentUserId)
        guard !pending.isEmpty else { return }

        let previousIDs = Set(places.map(\.id))
        var keepQueued: [PendingSharedPlace] = []
        var importedPlaces: [Place] = []
        for pendingPlace in pending {
            let place = Place.from(pendingPlace)
            let isNewKey = !importedPendingKeys.contains(pendingPlace.deduplicationKey)
            if existingSavedPlace(matching: place) != nil
                || importedPlaces.contains(where: { $0.matches(place) }) {
                keepQueued.append(pendingPlace)
                continue
            }
            if !isNewKey {
                keepQueued.append(pendingPlace)
                continue
            }
            // Local-only confirmations do not consume authoritative server quota.
            let projectedCount = Place.consolidated(places + importedPlaces).count
            // Unresolved / loading entitlement must fail open. Default `.free`
            // would park a Pro account that has not refreshed this session.
            if entitlementResolvedProvider(),
               SavePlaceLimitGate.decide(
                    tier: currentSavedPlaceTier,
                    savedPlaceCount: projectedCount
               ) == .overFreeLimit {
                do {
                    try parkPlaceInUnplacedInbox(place)
                    importedPendingKeys.insert(pendingPlace.deduplicationKey)
                } catch {
                    keepQueued.append(pendingPlace)
                }
                continue
            }
            importedPendingKeys.insert(pendingPlace.deduplicationKey)
            importedPlaces.append(place)
            keepQueued.append(pendingPlace)
        }
        places = Place.consolidated(places + importedPlaces)
        let newPlaces = places.filter { !previousIDs.contains($0.id) }
        if !newPlaces.isEmpty {
            // Startup / foreground share-queue drain must never open an automatic cold-launch paywall.
            revealImportedPlaces(
                newPlaces,
                source: "share_extension",
                notifyInteractiveFirstSave: false
            )
        }

        pendingImportService.restorePendingPlaces(keepQueued, restorationToken: restorationToken)
    }

    private func localConfirmedPlaces(markCollectionReady: Bool = false) -> [Place] {
        do {
            let confirmed = try saveLocalVaultService.confirmedPlaces(
                belongingTo: authService.currentUserId
            )
            if markCollectionReady { savedCollectionLoaded = true }
            return confirmed
        } catch {
            print("MapViewModel: failed to load local confirmed places: \(error)")
            return []
        }
    }

    private func localReviewCandidates() -> [PlaceReviewCandidate] {
        do {
            return try saveLocalVaultService.reviewCandidates(
                belongingTo: authService.currentUserId
            )
        } catch {
            print("MapViewModel: failed to load local review candidates: \(error)")
            return []
        }
    }

    /// Signed-in accounts see only their own vault rows. Ownerless legacy rows
    /// stay hidden while signed in; a nil owner is not evidence that the
    /// current account created them. Remote fetch remains the upgrade path.
    nonisolated static func localVaultRecordBelongsToActiveAccount(
        _ ownerSubject: String?,
        currentUserId: String?
    ) -> Bool {
        SaveVaultOwnerScope.belongsToActiveAccount(
            ownerSubject,
            currentUserId: currentUserId
        )
    }

    private func mergeRemotePlaces(_ remotePlaces: [Place], withLocalPlaces localPlaces: [Place]) -> [Place] {
        Place.consolidated(remotePlaces + localPlaces)
    }

    private func mergeSavedSources(
        _ incoming: Place, into existing: Place, exactResolution: ExactSearchResolution? = nil
    ) async throws -> Place {
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        let merged = existing.mergingSources(from: incoming)
        if usesRemotePersistence { try await supabaseService.updatePlace(merged, previous: existing) }
        if let exactResolution { try requireExactSearchSession(exactResolution) }
        try mirrorToLocalVault(merged, startedBy: owner, generation: generation)
        places = Place.consolidated(places.filter { $0.id != existing.id } + [merged])
        return merged
    }

    /// PATCH can refuse a merge that would grow the canonical set past the
    /// free cap. Park the originating item first, then rethrow so confirmation
    /// never looks saved. Other errors, including committed-session changes
    /// after a successful write, pass through unchanged.
    private func mergeSavedSources(
        _ incoming: Place,
        into existing: Place,
        exactResolution: ExactSearchResolution? = nil,
        parkIfLimited: () throws -> Void
    ) async throws -> Place {
        do {
            return try await mergeSavedSources(incoming, into: existing, exactResolution: exactResolution)
        } catch {
            if error is SavePlaceLimitError {
                try parkIfLimited()
            }
            throw error
        }
    }

    /// Confirmation can reconcile an older source on the server. Read back its
    /// date without replacing current user edits or retrying a committed save.
    func refreshedConfirmedPlace(_ place: Place) async -> Place {
        guard usesRemotePersistence, let userID = mapCandidateUserIDProvider() else { return place }
        do {
            let remote = try await supabaseService.fetchPlaces(for: userID)
            guard let saved = remote.first(where: { $0.id == place.id }) else { return place }
            var refreshed = place
            refreshed.createdAt = min(place.createdAt, saved.createdAt)
            return refreshed
        } catch {
            print("MapViewModel: confirmed place date refresh deferred: \(error)")
            return place
        }
    }

    private func importPendingPlaces(for userId: String) async throws {
        guard authService.currentUserId == userId else { throw CancellationError() }
        try await SAVEPendingImportSessionScope.$current.withValue((authService.sessionGeneration, userId)) {
            try await importPendingPlacesForSession(for: userId)
        }
    }

    private func importPendingPlacesForSession(for userId: String) async throws {
        let importGeneration = authService.sessionGeneration
        let restorationToken = pendingImportService.restorationToken(consumingOwner: userId)
        let pending = pendingImportService.consumePendingPlaces(ownerSubject: userId)
        guard !pending.isEmpty else { return }

        // Consuming removes the entire batch from disk. Keep every unfinished
        // input until its save or durable park completes, including when parking
        // itself throws from the catch below or the importing session changes.
        var completedIndices: Set<Int> = []
        defer {
            pendingImportService.restorePendingPlaces(
                pending.enumerated().compactMap { completedIndices.contains($0.offset) ? nil : $0.element },
                restorationToken: restorationToken
            )
        }
        var importedPlaces: [Place] = []
        var persistedPlaces = Place.consolidated(try await supabaseService.fetchPlaces(for: userId))
        rememberAuthoritativeSavedPlaceCount(persistedPlaces.count, owner: userId)

        for (index, pendingPlace) in pending.enumerated() {
            let place = Place.from(pendingPlace)
            let remote = persistedPlaces.first { $0.matches(place) }
            let existing = remote ?? existingSavedPlace(matching: place)
            let merged = existing?.mergingSources(from: place) ?? place
            do {
                guard authService.sessionGeneration == importGeneration, authService.currentUserId == userId else { throw CancellationError() }
                if remote != nil {
                    try await supabaseService.updatePlace(merged, previous: existing)
                } else if isOverFreeSavedPlaceLimit {
                    try parkPlaceInUnplacedInbox(merged)
                    completedIndices.insert(index)
                    continue
                } else {
                    try await supabaseService.savePlace(merged, userId: userId)
                }
                guard authService.sessionGeneration == importGeneration, authService.currentUserId == userId else { throw CancellationError() }
                if remote == nil { recordPassportFieldActionAfterSavingPlace() }
                persistedPlaces.removeAll { $0.id == merged.id }
                persistedPlaces.append(merged)
                try mirrorToLocalVault(merged, startedBy: userId, generation: importGeneration)
                places = Place.consolidated(places.filter { $0.id != merged.id } + [merged])
                if existing == nil {
                    importedPlaces.append(merged)
                    incrementAuthoritativeSavedPlaceCountIfNeeded()
                }
                completedIndices.insert(index)
            } catch {
                if try parkIfServerSavedPlaceLimit(
                    error,
                    place: merged,
                    startedBy: userId,
                    generation: importGeneration
                ) {
                    completedIndices.insert(index)
                    continue
                }
                if authService.sessionGeneration == importGeneration, authService.currentUserId == userId {
                    syncFailedPlaceName = pendingPlace.name
                }
            }
        }
        if authService.sessionGeneration == importGeneration, authService.currentUserId == userId,
           !importedPlaces.isEmpty {
            // Startup / foreground share-queue drain must never open an automatic cold-launch paywall.
            revealImportedPlaces(
                importedPlaces,
                source: "share_extension",
                notifyInteractiveFirstSave: false
            )
        }
    }

    /// One-activation drain plan for a queued Add-all list. The first slice is
    /// the current batch; anything after `pendingReviewImportBatchLimit` stays
    /// in `remainder` and must be pulled again before this activation ends.
    static func pendingReviewImportBatch<T>(_ pending: [T]) -> (current: [T], remainder: [T]) {
        (
            Array(pending.prefix(pendingReviewImportBatchLimit)),
            Array(pending.dropFirst(pendingReviewImportBatchLimit))
        )
    }

    private func importPendingReviewCandidates(for userId: String, runSourceRecovery: Bool) async throws {
        guard authService.currentUserId == userId else { throw CancellationError() }
        try await SAVEPendingImportSessionScope.$current.withValue((authService.sessionGeneration, userId)) {
            try await importPendingReviewCandidatesForSession(for: userId, runSourceRecovery: runSourceRecovery)
        }
    }

    private func importPendingReviewCandidatesForSession(for userId: String, runSourceRecovery: Bool) async throws {
        let importGeneration = authService.sessionGeneration
        let restorationToken = pendingImportService.restorationToken(consumingOwner: userId)
        var failedCandidates: [PendingReviewCandidate] = []

        while authService.sessionGeneration == importGeneration, authService.currentUserId == userId {
            let pending = pendingImportService.consumePendingReviewCandidates(ownerSubject: userId)
            guard !pending.isEmpty else { break }

            let (currentBatch, remainder) = Self.pendingReviewImportBatch(pending)
            // Persist the tail before this batch runs so a crash mid-batch
            // cannot drop places 5...N. Then keep draining that tail here —
            // do not wait for the next scene-active callback.
            pendingImportService.restorePendingReviewCandidates(remainder, restorationToken: restorationToken)

            for var candidate in currentBatch {
                do {
                    guard authService.sessionGeneration == importGeneration, authService.currentUserId == userId else { throw CancellationError() }
                    if candidate.ownerSubject == nil {
                        candidate.ownerSubject = userId
                    }
                    let localRecord = try saveLocalVaultService.saveReviewCandidate(
                        candidate, recordID: candidate.localVaultRecordID, preservingExisting: true
                    )
                    let localRecordID = localRecord.id
                    candidate.localVaultRecordID = localRecordID
                    candidate.savedAt = min(candidate.savedAt, localRecord.createdAt)
                    try await withImportAnalysis { checkSession in
                        var refinedCandidate = aiConsentCheck()
                            ? await socialLinkReviewCandidateService.refineCandidate(candidate)
                            : candidate
                        try checkSession()
                        refinedCandidate.ownerSubject = candidate.ownerSubject
                        refinedCandidate.savedAt = candidate.savedAt
                        _ = try saveLocalVaultService.saveReviewCandidate(refinedCandidate, recordID: localRecordID)
                        // A remote failure must retry the refined payload, not the original thin clue.
                        candidate = refinedCandidate
                        candidate.localVaultRecordID = localRecordID
                        var run: PlaceRecoveryWorkflowRun?
                        var failedStep = "validate_input"
                        do {
                            let captureId = try await supabaseService.createMemoryCapture(from: refinedCandidate, userId: userId)
                            await SAVEAnalysisScope.current?.addCapture(captureId)
                            if try await reuseImportedCandidate(refinedCandidate, captureId: captureId, userId: userId, queuedForAnalysis: true) != nil {
                                try removeLocalReviewMirror(localRecordID, ownerSubject: candidate.ownerSubject)
                                return
                            }
                            let workOrder = try await supabaseService.createPlaceRecoveryWorkOrder(
                                sourceURL: refinedCandidate.sourceURL,
                                sourceType: nil
                            )
                            let createdRun = try await supabaseService.createPlaceRecoveryRun(
                                workOrderId: workOrder.id,
                                sourceURL: refinedCandidate.sourceURL,
                                sourceType: nil
                            )
                            run = createdRun
                            failedStep = "persist_candidate"
                            let candidateId = try await supabaseService.createPlaceCandidate(
                                refinedCandidate,
                                captureId: captureId,
                                userId: userId,
                                workflowRunId: createdRun.id
                            )
                            // Remote persist succeeded. Local cleanup must not
                            // be recorded as a persist_candidate failure.
                            failedStep = "write_receipt"
                            try removeLocalReviewMirror(localRecordID, ownerSubject: candidate.ownerSubject)
                            if !refinedCandidate.isSourceOnly { await SAVEAnalysisScope.current?.foundReviewCandidate() }
                            _ = try await supabaseService.recordPlaceRecoveryResult(
                                placeRecoveryResult(for: refinedCandidate, candidateId: candidateId),
                                for: createdRun.id
                            )
                            if aiConsentCheck(), refinedCandidate.isSourceOnly && (runSourceRecovery || refinedCandidate.reviewState == "analysis_pending") {
                                await recoverImportSource(captureId: captureId, candidateId: candidateId, workflowRunId: createdRun.id)
                            }
                        } catch {
                            if failedStep != "write_receipt" {
                                await recordPlaceRecoveryFailureIfNeeded(
                                    run: run,
                                    candidate: refinedCandidate,
                                    error: error,
                                    failedStep: failedStep
                                )
                            }
                            throw error
                        }
                    }
                } catch {
                    failedCandidates.append(candidate)
                }
            }

            if remainder.isEmpty { break }
            await Task.yield()
        }

        pendingImportService.restorePendingReviewCandidates(failedCandidates, restorationToken: restorationToken)
    }

    private func invalidateCorrectionSuggestions(placeIDs: Set<UUID>? = nil, scopeKey: String? = nil, discard: Bool = false) {
        let affected = Set(reviewCandidates.filter { candidate in
            guard let placeID = candidate.correctionLearningPlaceID else { return false }
            return (placeIDs == nil || placeIDs!.contains(placeID)) && (scopeKey == nil || candidate.correctionScopeKey == scopeKey)
        }.map(\.id))
        reviewCandidates = reviewCandidates.compactMap { candidate in
            guard affected.contains(candidate.id) else { return candidate }
            return discard ? nil : correctionOriginalCandidates[candidate.id]
        }
        if let selected = selectedReviewCandidate,
           affected.contains(selected.id) || (discard && selected.correctionLearningPlaceID != nil) {
            selectedReviewCandidate = discard ? nil : reviewCandidates.first { $0.id == selected.id }
        }
        if let id = focusedReviewCandidateID, affected.contains(id) { focusedReviewCandidateID = nil }
        if let resolution = exactSearchResolution,
           affected.contains(resolution.clue.id) || (discard && resolution.clue.correctionLearningPlaceID != nil) {
            dropExactSearchResolutionUnlessLocked()
        }
        for id in affected { correctionOriginalCandidates.removeValue(forKey: id) }
    }

    func refreshReviewCandidates() async throws {
        let userId = authService.currentUserId
        let generation = authService.sessionGeneration
        var candidates = try await supabaseService.fetchReviewCandidates()
        guard authService.currentUserId == userId, authService.sessionGeneration == generation else { throw CancellationError() }
        // No persistent in-memory learning cache: fresh ownership/deletion evidence
        // is required on each refresh, and never sourced from the merged local vault.
        let originals = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if correctionLearningEnabled, let userId, let events = try? correctionEventStore.recentEvents(userId: userId),
           candidates.contains(where: { candidate in
               SaveCorrectionLearning.validScope(candidate.correctionScopeKey) &&
               events.contains(where: { $0.correctionScopeKey == candidate.correctionScopeKey })
           }) {
            if let ownedPlaces = try? await supabaseService.fetchPlaces(for: userId) {
                guard authService.currentUserId == userId, authService.sessionGeneration == generation else { throw CancellationError() }
                candidates = candidates.map { SaveCorrectionLearning.suggestion(for: $0, userId: userId, events: events, ownedPlaces: ownedPlaces) }
            }
        }
        guard authService.currentUserId == userId, authService.sessionGeneration == generation else { throw CancellationError() }
        correctionOriginalCandidates = originals
        let remote = candidates.map { candidate in
            var candidate = candidate
            candidate.sourceFailureReason = importFailureReasons[candidate.id]
            return candidate
        }.filter { candidate in
            candidate.replacementCandidateIDs.isEmpty && (
                candidate.status == "review" || candidate.status == "confirmed" ||
                candidate.status == "needs_more_evidence" || candidate.status == "source_only"
            )
        }
        let local = localReviewCandidates()
        let parkedByID = Dictionary(local.filter(\.isUnplacedInbox).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let remoteWithParking = remote.map { remoteCandidate in
            guard let parked = parkedByID[remoteCandidate.id], parked.ownerSubject == userId,
                  remoteCandidate.ownerSubject == nil || remoteCandidate.ownerSubject == parked.ownerSubject else {
                return remoteCandidate
            }
            var candidate = remoteCandidate
            candidate.ownerSubject = parked.ownerSubject
            // Keep Source Only and confirmed are not place-candidate inbox
            // states. Restoring Unplaced onto those rows would hide a Source
            // Clue (or stamp) after every refresh.
            if Self.restoresUnplacedParkingOverlay(forRemoteStatus: candidate.status),
               !candidate.isUnplacedInbox {
                candidate.missingInfo.append(PlaceReviewCandidate.unplacedInboxMarker)
            }
            candidate.captureId = candidate.captureId ?? parked.captureId
            candidate.workflowRunId = candidate.workflowRunId ?? parked.workflowRunId
            candidate.correctionScopeKey = candidate.correctionScopeKey ?? parked.correctionScopeKey
            // Fresh server venue fields remain authoritative. Retain original
            // source context without reactivating obsolete provider coordinates.
            let providerPrefixes = PlaceReviewCandidate.providerVenueEvidencePrefixes
            for evidence in parked.evidence where !candidate.evidence.contains(evidence) {
                if candidate.hasSavableLocation && providerPrefixes.contains(where: {
                    evidence.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix($0.lowercased())
                }) { continue }
                candidate.evidence.append(evidence)
            }
            return candidate
        }
        let remoteIDs = Set(remote.map(\.id))
        let terminalIDs = Set(candidates.filter {
            !$0.replacementCandidateIDs.isEmpty || !["review", "confirmed", "needs_more_evidence", "source_only"].contains($0.status)
        }.map(\.id))
        let confirmedIDs = Set(places.flatMap(\.savedIDs))
        // Hide Unplaced only when its ID is a confirmed alias, or the remote
        // row is terminal. Do not hide by venue identity: a pending-share
        // merge that rolls back at the 50-group boundary remints a new
        // Unplaced ID for the same stamp, and that row must survive refresh.
        // Successful shared-post retries delete the parked row via
        // `removeParkedUnplacedInboxItem` instead of inferring success from
        // matching name/coordinates. `correctionLearningPlaceID` is transient
        // and stripped on vault reload, so it cannot be the keep-signal.
        let localOnly = local.filter { local in
            !remoteIDs.contains(local.id) && !confirmedIDs.contains(local.id)
                && !(local.isUnplacedInbox && terminalIDs.contains(local.id))
        }
        reviewCandidates = (localOnly + remoteWithParking).sorted(by: PlaceReviewCandidate.newestFirst)
        if let id = selectedReviewCandidate?.id {
            selectedReviewCandidate = reviewCandidates.first { $0.id == id }
        }
        if let resolution = exactSearchResolution {
            // A partially committed plan owns immutable decision snapshots even
            // when refresh no longer returns an already settled representative.
            if resolution.decisionPlan != nil { return }
            if let refreshedClue = reviewCandidates.first(where: { $0.id == resolution.clue.id }) {
                var refreshed = resolution
                refreshed.clue = refreshedClue
                exactSearchResolution = refreshed
            } else {
                exactSearchResolution = nil
                exactSearchRollbackLockPlaceID = nil
            }
        }
    }

    func importSharedTextAsReviewCandidates(_ sharedText: String) async throws -> [UUID] {
        let normalizedShare = SocialShareTextNormalizer.normalize(sharedText)
        let sourceURL = normalizedShare.primaryURL
        let analysisInput: String
        if let privacyScopedInput = normalizedShare.privacyScopedAnalysisInput {
            analysisInput = privacyScopedInput
        } else if sourceURL == nil {
            let textEvidence = normalizedShare.captionEvidence.trimmingCharacters(in: .whitespacesAndNewlines)
            analysisInput = textEvidence.isEmpty
                ? sharedText.trimmingCharacters(in: .whitespacesAndNewlines)
                : textEvidence
        } else {
            throw URLError(.badURL)
        }
        guard !analysisInput.isEmpty else { throw URLError(.badURL) }
        var sourceBreadcrumbRecordIDs: [UUID] = []
        if usesRemotePersistence, let sourceURL {
            sourceBreadcrumbRecordIDs.append(
                try saveLocalVaultService.saveSourceOnly(
                    url: sourceURL,
                    note: normalizedShare.captionEvidence,
                    ownerSubject: authService.currentUserId
                ).id
            )
        }

        let candidates: [PendingReviewCandidate]
        if !usesRemotePersistence {
            let extracted = socialLinkReviewCandidateService
                .reviewCandidatesOrSourceOnly(
                    fromEvidenceText: normalizedShare.captionEvidence.isEmpty
                        ? analysisInput
                        : normalizedShare.captionEvidence,
                    sourceURL: sourceURL?.absoluteString ?? ""
                )
                .map { candidate in
                    var candidate = candidate
                    if sourceURL == nil { candidate.sourceURL = nil }
                    return candidate
                }
            // Local vaults still surface handle clues from this capture. Park a
            // pending source only when the caption has no concrete place.
            if normalizedShare.platform.includesCaptionInAnalysis,
               extracted.allSatisfy(\.isSourceOnly) {
                candidates = [socialLinkReviewCandidateService.pendingSemanticSource(
                    caption: normalizedShare.captionEvidence, sourceURL: sourceURL?.absoluteString ?? "")]
            } else {
                candidates = extracted
            }
            let importedCandidates = try candidates.map { pendingCandidate in
                var stamped = pendingCandidate
                if stamped.ownerSubject == nil {
                    stamped.ownerSubject = authService.currentUserId
                }
                let record = try saveLocalVaultService.saveReviewCandidate(stamped)
                return PlaceReviewCandidate(
                    id: record.id,
                    captureId: nil,
                    name: stamped.candidateName,
                    address: stamped.address,
                    city: nil,
                    latitude: stamped.latitude,
                    longitude: stamped.longitude,
                    evidence: stamped.evidence,
                    confidence: stamped.confidence,
                    missingInfo: stamped.missingInfo,
                    status: stamped.isSourceOnly ? "source_only" : "review",
                    createdAt: record.createdAt,
                    placeHighlights: stamped.placeHighlights,
                    recommendedItems: stamped.recommendedItems,
                    vibeTags: stamped.vibeTags,
                    accessNotes: stamped.accessNotes,
                    sourceHandle: stamped.sourceHandle,
                    ownerSubject: stamped.ownerSubject,
                    openingHours: stamped.openingHours,
                    weekdayHours: stamped.weekdayHours,
                    openingPeriods: stamped.openingPeriods,
                    reservable: stamped.reservable,
                    bookingUrl: stamped.bookingUrl,
                    bookingProvider: stamped.bookingProvider,
                    hoursRefreshedAt: stamped.hoursRefreshedAt
                )
            }
            reviewCandidates = localReviewCandidates()
            return importedCandidates.map(\.id)
        }

        guard let userId = authService.currentUserId else {
            throw SupabaseError.notAuthenticated
        }
        if sourceURL == nil {
            sourceBreadcrumbRecordIDs.append(
                try saveLocalVaultService.saveReviewCandidate(PendingReviewCandidate(
                    ownerSubject: userId,
                    candidateName: "Source clue", address: "", category: "other", sourceURL: nil,
                    sourceText: analysisInput, evidence: [], confidence: 0, missingInfo: ["Exact place"],
                    savedAt: Date(), isSourceOnly: true
                )).id
            )
        }
        let breadcrumbIDs = sourceBreadcrumbRecordIDs
        return try await withImportAnalysis { checkSession in
            let candidates = await socialLinkReviewCandidateService
                .reviewCandidates(fromSharedText: analysisInput)
                .map { candidate in
                    var candidate = candidate
                    if sourceURL == nil { candidate.sourceURL = nil }
                    return candidate
                }
            try checkSession()
            var importedCandidateIDs: [UUID] = []
            for candidate in candidates {
                try checkSession()
                let localMirrorID = mirrorToLocalVault(candidate)
                var run: PlaceRecoveryWorkflowRun?
                var failedStep = "validate_input"
                do {
                    let captureId = try await supabaseService.createMemoryCapture(from: candidate, userId: userId)
                    await SAVEAnalysisScope.current?.addCapture(captureId)
                    if let existingIDs = try await reuseImportedCandidate(candidate, captureId: captureId, userId: userId) {
                        importedCandidateIDs.append(contentsOf: existingIDs)
                        if let localMirrorID {
                            try removeLocalReviewMirror(localMirrorID, ownerSubject: candidate.ownerSubject ?? userId)
                        }
                        continue
                    }
                    let workOrder = try await supabaseService.createPlaceRecoveryWorkOrder(sourceURL: candidate.sourceURL, sourceType: nil)
                    let createdRun = try await supabaseService.createPlaceRecoveryRun(workOrderId: workOrder.id, sourceURL: candidate.sourceURL, sourceType: nil)
                    run = createdRun
                    failedStep = "persist_candidate"
                    let candidateId = try await supabaseService.createPlaceCandidate(
                        candidate,
                        captureId: captureId,
                        userId: userId,
                        workflowRunId: createdRun.id
                    )
                    importedCandidateIDs.append(candidateId)
                    // Remote persist succeeded. Local cleanup must not be
                    // recorded as a persist_candidate failure.
                    failedStep = "write_receipt"
                    if let localMirrorID {
                        try removeLocalReviewMirror(localMirrorID, ownerSubject: candidate.ownerSubject ?? userId)
                    }
                    if !candidate.isSourceOnly { await SAVEAnalysisScope.current?.foundReviewCandidate() }
                    _ = try await supabaseService.recordPlaceRecoveryResult(
                        placeRecoveryResult(for: candidate, candidateId: candidateId),
                        for: createdRun.id
                    )
                    if candidate.shouldRecoverSourceOnServer {
                        let recovered = await recoverImportSource(captureId: captureId, candidateId: candidateId, workflowRunId: createdRun.id)
                        importedCandidateIDs.append(contentsOf: recovered)
                    }
                } catch {
                    if failedStep != "write_receipt" {
                        await recordPlaceRecoveryFailureIfNeeded(
                            run: run,
                            candidate: candidate,
                            error: error,
                            failedStep: failedStep
                        )
                    }
                    throw error
                }
            }
            if !importedCandidateIDs.isEmpty {
                for breadcrumbID in breadcrumbIDs {
                    try removeLocalReviewMirror(breadcrumbID, ownerSubject: userId)
                }
            }
            try await refreshReviewCandidates()
            return try Self.reviewImportResultIDs(importedCandidateIDs, visibleCandidates: reviewCandidates)
        }
    }

    static func reviewImportResultIDs(_ importedIDs: [UUID], visibleCandidates: [PlaceReviewCandidate]) throws -> [UUID] {
        let visibleIDs = Set(visibleCandidates.map(\.id))
        var seen = Set<UUID>()
        let results = importedIDs.filter { visibleIDs.contains($0) && seen.insert($0).inserted }
        if !importedIDs.isEmpty && results.isEmpty { throw ReviewCandidateError.sourceAlreadyReviewed }
        return results
    }

    /// Repeated imports reuse the original workflow. A candidate cannot be
    /// reassigned to a fresh run without invalidating its confirmation receipt.
    func reuseImportedCandidate(_ pending: PendingReviewCandidate, captureId: UUID, userId: String, queuedForAnalysis: Bool = false) async throws -> [UUID]? {
        let candidates = try await supabaseService.fetchReviewCandidates(captureId: captureId)
        let existing = candidates.sorted { $0.createdAt < $1.createdAt }.first { $0.matchesImport(pending) }
        guard let existing else { return nil }
        let availableIDs = Set(candidates.map(\.id))
        let replacements = existing.replacementCandidateIDs.filter { availableIDs.contains($0) }
        if !replacements.isEmpty {
            await refreshSavedCollectionDates(userId: userId)
            return replacements
        }
        var preserved = pending
        preserved.savedAt = min(existing.createdAt, pending.savedAt)
        let reusedID = try await supabaseService.createPlaceCandidate(
            preserved, captureId: captureId, userId: userId, workflowRunId: existing.workflowRunId
        )
        await refreshSavedCollectionDates(userId: userId)
        if pending.reviewState == "analysis_pending", (queuedForAnalysis || pending.shouldRecoverSourceOnServer),
           existing.isAnalysisPending, let workflowRunId = existing.workflowRunId {
            let recovered = await recoverImportSource(captureId: captureId, candidateId: reusedID, workflowRunId: workflowRunId)
            return [reusedID] + recovered
        }
        return [reusedID]
    }

    private func refreshSavedCollectionDates(userId: String) async {
        guard !places.isEmpty else { return }
        let generation = authService.sessionGeneration
        do {
            for remote in try await supabaseService.fetchPlaces(for: userId) {
                guard remote.createdAt > .distantPast,
                      let index = places.firstIndex(where: { $0.id == remote.id }),
                      remote.createdAt < places[index].createdAt else { continue }
                places[index].createdAt = remote.createdAt
                try mirrorToLocalVault(places[index], startedBy: userId, generation: generation)
            }
        } catch {
            print("MapViewModel: imported collection date refresh deferred: \(error)")
        }
    }

    func reviewDuplicateAudit() async throws -> [SaveReviewDuplicateGroup] {
        guard usesRemotePersistence else { return [] }
        return try await supabaseService.fetchReviewDuplicateAudit()
    }

    /// Explicit, metered retry of the existing source. It never creates a Map
    /// Stamp and leaves the original clue available when no match is found.
    @discardableResult
    func reanalyzeReviewSource(_ candidate: PlaceReviewCandidate) async throws -> [UUID] {
        guard aiConsentCheck() else {
            throw SaveAIConsentError.consentRequired
        }
        guard usesRemotePersistence, let captureId = candidate.captureId else {
            throw SupabaseError.invalidResponse("This clue has no synced source. Add a city, address, or map link to find the place.")
        }
        return try await withImportAnalysis { checkSession in
            await SAVEAnalysisScope.current?.addCapture(captureId)
            let result = try await supabaseService.recoverSourceOnlyReviewCandidates(
                captureId: captureId, workflowRunId: candidate.workflowRunId, explicitRetry: true
            )
            try checkSession()
            if let reason = result.failureReason {
                importFailureReasons[candidate.id] = reason
                if reason.kind == .providerFailure { await SAVEAnalysisScope.current?.markProviderFailure() }
            } else {
                importFailureReasons.removeValue(forKey: candidate.id)
            }
            if !result.createdCandidates.isEmpty { await SAVEAnalysisScope.current?.foundReviewCandidate() }
            try await refreshReviewCandidates()
            if result.createdCandidates.isEmpty {
                let captured = try await supabaseService.fetchReviewCandidates(captureId: captureId)
                let replacementIDs = captured.first { $0.id == candidate.id }?.replacementCandidateIDs ?? []
                let replacements = captured.filter { replacementIDs.contains($0.id) }
                let pending = replacements.filter { ["review", "needs_more_evidence", "source_only"].contains($0.status) }
                if !pending.isEmpty { return pending.map(\.id) }
                if !replacementIDs.isEmpty, replacements.count == replacementIDs.count,
                   replacements.allSatisfy({ ["saved", "confirmed", "rejected"].contains($0.status) }) {
                    throw ReviewCandidateError.sourceAlreadyReviewed
                }
            }
            return result.createdCandidates.map(\.id)
        }
    }

    private func withImportAnalysis<T>(_ work: (_ checkSession: () throws -> Void) async throws -> T) async throws -> T {
        let generation = authService.sessionGeneration
        let userID = authService.currentUserId
        let checkSession = { [self] in
            try Task.checkCancellation()
            guard authService.sessionGeneration == generation, authService.currentUserId == userID else { throw CancellationError() }
        }
        try checkSession()
        let context = SAVEAnalysisContext(id: UUID())
        do {
            // Protocol fakes can opt out without starting real network sessions.
            guard try await supabaseService.startAnalysis(id: context.id) != nil else {
                try checkSession()
                return try await work(checkSession)
            }
            try checkSession()
        } catch {
            // Start may have reached the server even if its response was lost.
            await supabaseService.finishAnalysis(context, outcome: Task.isCancelled ? "cancelled" : "failed")
            throw error
        }
        return try await SAVEAnalysisScope.$current.withValue(context) {
            do {
                try checkSession()
                let result = try await work(checkSession)
                try checkSession()
                await supabaseService.finishAnalysis(context, outcome: nil)
                return result
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                await supabaseService.finishAnalysis(context, outcome: cancelled ? "cancelled" : "failed")
                throw error
            }
        }
    }

    @discardableResult
    private func recoverImportSource(captureId: UUID, candidateId: UUID, workflowRunId: UUID) async -> [UUID] {
        guard aiConsentCheck() else {
            return []
        }
        do {
            let recovered = try await supabaseService.recoverSourceOnlyReviewCandidates(captureId: captureId, workflowRunId: workflowRunId)
            if let reason = recovered.failureReason {
                importFailureReasons[candidateId] = reason
                if reason.kind == .providerFailure { await SAVEAnalysisScope.current?.markProviderFailure() }
            }
            if !recovered.createdCandidates.isEmpty { await SAVEAnalysisScope.current?.foundReviewCandidate() }
            return recovered.createdCandidates.map(\.id)
        } catch {
            importFailureReasons[candidateId] = SourceSearchFailureReason(kind: .providerFailure, reason: nil, stage: "source")
            await SAVEAnalysisScope.current?.markProviderFailure()
            return []
        }
    }

    func rejectReviewCandidate(_ candidate: PlaceReviewCandidate) async throws {
        var updatedCandidate = candidate
        updatedCandidate.status = "rejected"
        try removeLocalOnlyUnplacedBeforeDecision(candidate)
        try await recordCorrectionEvent(
            for: candidate,
            eventType: .rejectCandidate,
            afterCandidate: updatedCandidate,
            reason: "User rejected review candidate."
        )
        try removeReviewCandidateFromVaultAfterDecision(candidate)
        reviewCandidates.removeAll { $0.id == candidate.id }
        if selectedReviewCandidate?.id == candidate.id {
            selectedReviewCandidate = nil
        }
        clearExactSearchResolution(matching: candidate.id)
    }

    func archiveReviewCandidate(_ candidate: PlaceReviewCandidate) async throws {
        var updatedCandidate = candidate
        updatedCandidate.status = "rejected"
        try removeLocalOnlyUnplacedBeforeDecision(candidate)
        try await recordCorrectionEvent(
            for: candidate,
            eventType: .rejectCandidate,
            afterCandidate: updatedCandidate,
            reason: "User archived review candidate."
        )
        try removeReviewCandidateFromVaultAfterDecision(candidate)
        reviewCandidates.removeAll { $0.id == candidate.id }
        if selectedReviewCandidate?.id == candidate.id {
            selectedReviewCandidate = nil
        }
        clearExactSearchResolution(matching: candidate.id)
    }

    func saveReviewCandidateAsSourceOnly(_ candidate: PlaceReviewCandidate) async throws {
        var updatedCandidate = candidate
        updatedCandidate.status = "source_only"
        updatedCandidate.stripUnplacedInboxMarker()
        try await recordCorrectionEvent(
            for: candidate,
            eventType: .saveSourceOnly,
            afterCandidate: updatedCandidate,
            reason: "User kept the source without confirming a place."
        )
        try clearRemoteBackedUnplacedOverlayAfterDecision(candidate)
        updateLocalCandidate(
            candidate.id,
            status: "source_only",
            stripUnplacedInbox: candidate.isUnplacedInbox
        )
        clearExactSearchResolution(matching: candidate.id)
    }

    func investigateReviewCandidateMore(_ candidate: PlaceReviewCandidate) async throws {
        if candidate.captureId != nil {
            try await markReviewCandidateNeedsMoreEvidence(candidate, eventType: .investigateMore,
                reason: "User asked Savvy to investigate this clue further.")
            guard try await !reanalyzeReviewSource(candidate).isEmpty else {
                throw ReviewCandidateError.sourceStillUnresolved
            }
            return
        }
        try await markReviewCandidateNeedsMoreEvidence(
            candidate,
            eventType: .investigateMore,
            reason: "User asked Savvy to investigate this clue further."
        )
        clearExactSearchResolution(matching: candidate.id)
    }

    @discardableResult
    func saveReviewCandidateAsPlace(_ candidate: PlaceReviewCandidate, nameOverride: String? = nil) async throws -> Place {
        guard candidate.status != "source_only" else {
            throw ReviewCandidateError.needsReliableCoordinates
        }

        if !usesRemotePersistence {
            let place = Place.from(candidate, refinedMatch: nil, nameOverride: nameOverride)
            guard place.hasValidCoordinate else {
                throw ReviewCandidateError.needsReliableCoordinates
            }
            if let match = existingSavedPlace(matching: place) {
                let existing = try await mergeSavedSources(place, into: match)
                try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
                reviewCandidates.removeAll { $0.id == candidate.id }
                if selectedReviewCandidate?.id == candidate.id {
                    selectedReviewCandidate = nil
                }
                focusSavedPlace(existing, showStampMoment: false)
                clearExactSearchResolution(matching: candidate.id)
                return existing
            }
            if isOverFreeSavedPlaceLimit {
                try parkExistingReviewCandidate(candidate, startedBy: authService.currentUserId,
                    generation: authService.sessionGeneration)
                throw SavePlaceLimitError.parkedInUnplacedInbox
            }
            _ = try saveLocalVaultService.saveConfirmedPlace(place, ownerSubject: authService.currentUserId)
            try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
            places = [place] + places
            incrementAuthoritativeSavedPlaceCountIfNeeded()
            reviewCandidates.removeAll { $0.id == candidate.id }
            if selectedReviewCandidate?.id == candidate.id {
                selectedReviewCandidate = nil
            }
            revealImportedPlaces([place], source: "review_confirm")
            clearExactSearchResolution(matching: candidate.id)
            return place
        }

        guard let userId = authService.currentUserId else {
            throw SupabaseError.notAuthenticated
        }

        let confirmationGeneration = authService.sessionGeneration
        // Confirmation fetch is the live owned target. Keep it for merge —
        // in-memory `places` can still be empty after a failed initial load.
        var learnedOwnedPlace: Place?
        if let learnedID = candidate.correctionLearningPlaceID {
            guard candidate.correctionLearningUserID == userId else { throw SupabaseError.notAuthenticated }
            let owned = try await supabaseService.fetchPlaces(for: userId)
            guard authService.currentUserId == userId, authService.sessionGeneration == confirmationGeneration else { throw CancellationError() }
            guard let fetched = owned.first(where: { $0.id == learnedID }),
                  SaveCorrectionLearning.matches(SavePlaceCorrectionSnapshot(candidate: candidate), place: fetched) else {
                throw SupabaseError.invalidResponse("This previous correction is no longer available. Refresh the clue and review the place again.")
            }
            learnedOwnedPlace = fetched
        }

        let refinedMatch = try await refinedMatchIfNeeded(for: candidate)
        guard authService.currentUserId == userId, authService.sessionGeneration == confirmationGeneration else { throw CancellationError() }
        let place = Place.from(candidate, refinedMatch: refinedMatch, nameOverride: nameOverride)

        guard place.hasValidCoordinate else {
            throw ReviewCandidateError.needsReliableCoordinates
        }

        if let match = learnedOwnedPlace ?? existingSavedPlace(matching: place) {
            var existing = try await mergeSavedSources(place, into: match) {
                try parkExistingReviewCandidate(
                    candidate, startedBy: userId, generation: confirmationGeneration
                )
            }
            var updatedCandidate = candidate
            updatedCandidate.name = existing.name
            updatedCandidate.address = existing.address
            updatedCandidate.latitude = existing.latitude
            updatedCandidate.longitude = existing.longitude
            updatedCandidate.status = "saved"
            try await recordCorrectionEvent(
                for: candidate,
                eventType: .mergeExisting,
                afterCandidate: updatedCandidate,
                userFinalPlaceId: existing.id,
                reason: "User confirmed review candidate, but matching Map Stamp already exists."
            )
            try ensureConfirmationSession(userId, confirmationGeneration)
            existing = await refreshedConfirmedPlace(existing)
            try ensureConfirmationSession(userId, confirmationGeneration)
            try removeReviewCandidateAfterRemoteConfirm(candidate)
            try mirrorToLocalVault(existing, startedBy: userId, generation: confirmationGeneration)
            places = Place.consolidated(places.filter { $0.id != existing.id } + [existing])
            reviewCandidates.removeAll { $0.id == candidate.id }
            if selectedReviewCandidate?.id == candidate.id {
                selectedReviewCandidate = nil
            }
            await refreshReviewCandidatesLoggingFailures()
            try ensureConfirmationSession(userId, confirmationGeneration)
            focusSavedPlace(existing, showStampMoment: false)
            clearExactSearchResolution(matching: candidate.id)
            return existing
        }

        if isOverFreeSavedPlaceLimit {
            try parkExistingReviewCandidate(candidate, startedBy: userId, generation: confirmationGeneration)
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }

        var updatedCandidate = candidate
        updatedCandidate.name = place.name
        updatedCandidate.address = place.address
        updatedCandidate.latitude = place.latitude
        updatedCandidate.longitude = place.longitude
        updatedCandidate.status = "saved"
        do {
            if candidate.workflowRunId != nil {
                try await recordCorrectionEvent(
                    for: candidate,
                    eventType: nameOverride == nil ? .confirmCandidate : .editPlaceIdentity,
                    afterCandidate: updatedCandidate,
                    userFinalPlaceId: place.id,
                    finalPlace: place,
                    reason: "User saved review candidate as confirmed Map Stamp."
                )
            } else {
                try await supabaseService.savePlace(place, userId: userId)
                try ensureConfirmationSession(userId, confirmationGeneration)
                recordPassportFieldActionAfterSavingPlace()
                do {
                    try await recordCorrectionEvent(
                        for: candidate,
                        eventType: nameOverride == nil ? .confirmCandidate : .editPlaceIdentity,
                        afterCandidate: updatedCandidate,
                        userFinalPlaceId: place.id,
                        reason: "User saved legacy review candidate as confirmed Map Stamp."
                    )
                } catch {
                    if ReviewCandidateError.preservesCommittedDecision(error) {
                        throw error
                    }
                    // Local-only Unplaced items have no place_candidates row.
                    // A 404 must not delete the Map Stamp that just landed.
                    if candidate.captureId != nil || candidate.workflowRunId != nil {
                        try ensureConfirmationSession(userId, confirmationGeneration)
                        try? await SAVEPendingImportSessionScope.$current.withValue((confirmationGeneration, userId)) {
                            try await supabaseService.deletePlace(place.id)
                        }
                        throw error
                    }
                }
            }
        } catch {
            if error is SavePlaceLimitError {
                try parkExistingReviewCandidate(candidate, startedBy: userId, generation: confirmationGeneration)
            }
            throw error
        }
        try ensureConfirmationSession(userId, confirmationGeneration)
        let confirmedPlace = await refreshedConfirmedPlace(place)
        try ensureConfirmationSession(userId, confirmationGeneration)
        try removeReviewCandidateAfterRemoteConfirm(candidate)
        try mirrorToLocalVault(confirmedPlace, startedBy: userId, generation: confirmationGeneration)
        places = [confirmedPlace] + places
        incrementAuthoritativeSavedPlaceCountIfNeeded()
        reviewCandidates.removeAll { $0.id == candidate.id }
        if selectedReviewCandidate?.id == candidate.id {
            selectedReviewCandidate = nil
        }
        await refreshReviewCandidatesLoggingFailures()
        try ensureConfirmationSession(userId, confirmationGeneration)
        revealImportedPlaces([confirmedPlace], source: "review_confirm")
        clearExactSearchResolution(matching: candidate.id)
        return confirmedPlace
    }

    @discardableResult
    func saveMapCandidateAsPlace(_ candidate: SaveMapCandidate) async throws -> Place {
        var resolution = liveExactSearchResolution.flatMap { $0.includes(candidateID: candidate.id) ? $0 : nil }
        if resolution == nil, exactSearchIntentActive, exactSearchRollbackLockPlaceID != nil { resolution = exactSearchResolution }
        return try await withExactSearchTransportSession(resolution) {
            try await saveMapCandidateAsPlace(candidate, exactResolution: resolution)
        }
    }

    private func saveMapCandidateAsPlace(
        _ candidate: SaveMapCandidate, exactResolution: ExactSearchResolution?
    ) async throws -> Place {
        let saveUserId = authService.currentUserId
        let saveGeneration = authService.sessionGeneration
        if isResolvingExactSearchClue {
            correctionDrawerError = ReviewCandidateError.correctionInFlight.errorDescription
            throw ReviewCandidateError.correctionInFlight
        }
        if let exactResolution { try requireExactSearchSession(exactResolution) }
        if exactResolution != nil, let locked = exactSearchRollbackLockPlaceID {
            let lockedStamp = places.first(where: { $0.id == locked })
            let matchesLocked = lockedStamp.map { mapCandidateMatchesStamp(candidate, $0) } ?? false
            if !matchesLocked {
                correctionDrawerError = ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
                throw ReviewCandidateError.correctionLockedToPreviousStamp
            }
        }
        let exactOperationID = exactResolution.map { claimExactSearchOperation($0) }
        let claimedExactSearch = exactOperationID != nil
        if claimedExactSearch {
            exactSearchResolution = nil
            correctionDrawerError = nil
        }
        defer { releaseExactSearchOperation(exactOperationID) }

        do {
            let draft = SavePlaceDraft(
                title: candidate.title,
                address: candidate.subtitle.trimmedForDraft,
                latitude: candidate.latitude,
                longitude: candidate.longitude,
                category: candidate.category,
                sourceURL: candidate.sourceURL,
                sourcePlatform: candidate.sourcePlatform,
                evidence: (candidate.evidence + (exactResolution?.clue.evidence ?? [])).reduce(into: [String]()) {
                    if !$0.contains($1) { $0.append($1) }
                },
                externalRating: candidate.rating,
                externalReviewCount: candidate.reviewCount
            )
            var place = try await saveSearchController.saveMapCandidate(draft)
            if let exactResolution {
                try requireExactSearchSession(exactResolution)
                place.createdAt = min(place.createdAt, exactResolution.clue.createdAt)
                place = place.attachingReviewClue(exactResolution.clue)
            }
            place.sourceImageUrl = candidate.photoURL
            place.businessPhotoUrls = candidate.businessPhotoURLStrings
            if let googlePlaceId = candidate.resolvedGooglePlaceId {
                place.googlePlaceId = googlePlaceId
            }
            if let locationProvider = candidate.locationProvider {
                place.locationProvider = locationProvider
            } else if place.googlePlaceId != nil {
                place.locationProvider = .googlePlaces
            }
            if let providerPlaceId = candidate.resolvedProviderPlaceId {
                place.providerPlaceId = providerPlaceId
            }
            if place.priceRange == nil {
                place.priceRange = Self.evidenceValue(prefix: "Price:", in: candidate.evidence)
            }
            if place.openingHours == nil {
                place.openingHours = Self.evidenceValue(prefix: "Hours:", in: candidate.evidence)
            }

            if let match = existingSavedPlace(matching: place) {
                if let exactResolution {
                    return try await completeExactSearchMergeOntoExistingStamp(
                        incoming: place,
                        match: match,
                        resolution: exactResolution,
                        candidateID: candidate.id,
                        sessionAlreadyClaimed: claimedExactSearch
                    )
                }
                let existing = try await mergeSavedSources(place, into: match) {
                    if try parkIfServerSavedPlaceLimit(
                        SavePlaceLimitError.parkedInUnplacedInbox,
                        place: place,
                        startedBy: saveUserId,
                        generation: saveGeneration
                    ) {
                        mapCandidates.removeAll { $0.id == candidate.id }
                        selectedMapCandidate = nil
                    }
                }
                mapCandidates.removeAll { $0.id == candidate.id }
                selectedMapCandidate = nil
                focusSavedPlace(existing, showStampMoment: false)
                throw ReviewCandidateError.alreadySavedMapStamp(existing.name)
            }

            if isOverFreeSavedPlaceLimit {
                if exactResolution == nil {
                    try parkPlaceInUnplacedInbox(place)
                } else if let exactResolution {
                    try parkExistingReviewCandidate(exactResolution.clue, startedBy: saveUserId, generation: saveGeneration)
                }
                mapCandidates.removeAll { $0.id == candidate.id }
                selectedMapCandidate = nil
                throw SavePlaceLimitError.parkedInUnplacedInbox
            }

            if exactResolution != nil, exactSearchRollbackLockPlaceID != nil {
                correctionDrawerError = ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
                throw ReviewCandidateError.correctionLockedToPreviousStamp
            }

            var insertedRemotely = false
            if let userId = mapCandidateUserIDProvider() {
                do {
                    try await mapCandidatePlaceSaver(place, userId)
                    insertedRemotely = usesRemotePersistence
                    if let exactResolution { try requireExactSearchSession(exactResolution) }
                } catch {
                    if let exactResolution { try requireExactSearchSession(exactResolution) }
                    if error is SavePlaceLimitError, exactResolution != nil {
                        guard saveUserId == authService.currentUserId, saveGeneration == authService.sessionGeneration else {
                            throw CancellationError()
                        }
                        if let exactResolution {
                            try parkExistingReviewCandidate(exactResolution.clue, startedBy: saveUserId, generation: saveGeneration)
                        }
                        throw error
                    }
                    if try parkIfServerSavedPlaceLimit(
                        error,
                        place: place,
                        startedBy: saveUserId,
                        generation: saveGeneration
                    ) {
                        mapCandidates.removeAll { $0.id == candidate.id }
                        selectedMapCandidate = nil
                        throw error
                    }
                    print("MapViewModel: failed to sync saved map candidate \(place.name): \(error)")
                    if exactResolution != nil {
                        // Resolving a Review clue is a two-record operation. Do
                        // not mark the clue saved against a place row that never
                        // reached the backend; keep both items available to retry.
                        throw error
                    }
                    guard !Task.isCancelled, saveUserId == authService.currentUserId,
                          saveGeneration == authService.sessionGeneration else { throw CancellationError() }
                    if !localFallbackExceedsSavedPlaceLimit(place) { syncFailedPlaceName = place.name }
                }
            }

            if !insertedRemotely, localFallbackExceedsSavedPlaceLimit(place) {
                guard !Task.isCancelled, saveUserId == authService.currentUserId,
                      saveGeneration == authService.sessionGeneration else { throw CancellationError() }
                if exactResolution == nil { try parkPlaceInUnplacedInbox(place) }
                else if let exactResolution {
                    try parkExistingReviewCandidate(exactResolution.clue, startedBy: saveUserId, generation: saveGeneration)
                }
                mapCandidates.removeAll { $0.id == candidate.id }
                selectedMapCandidate = nil
                throw SavePlaceLimitError.parkedInUnplacedInbox
            }

            let resolvedExactSearch: Bool
            do {
                resolvedExactSearch = try await resolveExactSearchClueIfNeeded(
                    resolution: exactResolution, candidateID: candidate.id, to: place
                ).resolved
            } catch {
                if ReviewCandidateError.preservesCommittedDecision(error) {
                    throw error
                }
                if let exactResolution { try requireExactSearchSession(exactResolution) }
                // The place insert already succeeded. Retain its ID so retrying
                // the pending decision reuses this stamp instead of inserting
                // another, and keep the correction claimed on this new row.
                try mirrorToLocalVault(place, startedBy: saveUserId, generation: saveGeneration)
                if !places.contains(where: { $0.matches(place) }) {
                    places = [place] + places
                    if insertedRemotely { incrementAuthoritativeSavedPlaceCountIfNeeded() }
                }
                if let exactResolution {
                    exactSearchResolution = exactResolution
                    exactSearchRollbackLockPlaceID = place.id
                    correctionDrawerError = error.localizedDescription
                }
                throw error
            }
            if resolvedExactSearch { place = await refreshedConfirmedPlace(place) }
            if let exactResolution { try requireExactSearchSession(exactResolution) }
            try mirrorToLocalVault(place, startedBy: saveUserId, generation: saveGeneration)
            if !places.contains(where: { $0.matches(place) }) {
                places = [place] + places
                if insertedRemotely { incrementAuthoritativeSavedPlaceCountIfNeeded() }
            }
            mapCandidates.removeAll { $0.id == candidate.id }
            selectedMapCandidate = nil
            revealImportedPlaces([place], source: "map_candidate")
            return place
        } catch {
            if let exactResolution { try requireExactSearchSession(exactResolution) }
            if claimedExactSearch,
               exactSearchResolution == nil,
               !ReviewCandidateError.preservesCommittedDecision(error) {
                exactSearchResolution = exactResolution
            }
            throw error
        }
    }

    func mapCandidate(_ candidate: SaveMapCandidate, resolvesReviewCandidateID reviewCandidateID: UUID) -> Bool {
        guard let resolution = liveExactSearchResolution else { return false }
        return resolution.clue.id == reviewCandidateID && resolution.includes(candidateID: candidate.id)
    }

    /// Map-search saved-row tap during Review correction. On failure the
    /// drawer stays open and `correctionDrawerError` is ready for the alert.
    func chooseSavedStampFromExactSearch(_ place: Place) async -> Place? {
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        let clueID = liveExactSearchResolution?.clue.id
        do {
            return try await resolveExactSearchClue(toSavedPlace: place)
        } catch {
            guard !usesRemotePersistence || (authService.currentUserId == owner && authService.sessionGeneration == generation) else { return nil }
            guard exactSearchIntentActive else { return nil }
            if let clueID, let activeID = liveExactSearchResolution?.clue.id, activeID != clueID { return nil }
            if correctionDrawerError == nil, let message = (error as? LocalizedError)?.errorDescription,
               !message.isEmpty {
                correctionDrawerError = message
            }
            return nil
        }
    }

    /// Review → Choose another place can surface an already-saved Map Stamp.
    /// Selecting it must retire the active clue and attach that evidence to
    /// the stamp, the same way saving a returned map candidate does.
    ///
    /// Claim the active correction session before the first `await` so a
    /// second saved-result tap cannot PATCH the same clue onto another stamp.
    /// On a pre-commit failure, restore the session and roll the local and
    /// remote stamp back. After the decision commits, local cleanup is
    /// best-effort and never rolls the stamp back. A failed rollback keeps
    /// the correction claimed on the first stamp.
    @discardableResult
    func resolveExactSearchClue(toSavedPlace place: Place) async throws -> Place {
        try await withExactSearchTransportSession(liveExactSearchResolution) {
            try await resolveExactSearchClueWithinSession(toSavedPlace: place)
        }
    }

    private func resolveExactSearchClueWithinSession(toSavedPlace place: Place) async throws -> Place {
        if isResolvingExactSearchClue {
            correctionDrawerError = ReviewCandidateError.correctionInFlight.errorDescription
            throw ReviewCandidateError.correctionInFlight
        }
        guard let resolution = liveExactSearchResolution else {
            let error: ReviewCandidateError = (usesRemotePersistence && authService.currentUserId == nil)
                ? .signInRequired
                : .noActiveCorrectionSession
            correctionDrawerError = error.errorDescription
            throw error
        }
        try requireExactSearchSession(resolution)
        if let locked = exactSearchRollbackLockPlaceID, locked != place.id {
            correctionDrawerError = ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
            throw ReviewCandidateError.correctionLockedToPreviousStamp
        }
        let operationID = claimExactSearchOperation(resolution)
        defer { releaseExactSearchOperation(operationID) }
        exactSearchResolution = nil
        correctionDrawerError = nil
        let resolveUserId = authService.currentUserId
        let resolveGeneration = authService.sessionGeneration
        var persistedMerge = false
        var decisionCommitted = false
        var associated = place
        do {
            associated = place.attachingReviewClue(resolution.clue)
            if associated != place {
                if usesRemotePersistence { try await supabaseService.updatePlace(associated, previous: place) }
                try requireExactSearchSession(resolution)
                persistedMerge = true
                try mirrorToLocalVault(associated, startedBy: resolveUserId, generation: resolveGeneration)
                places = Place.consolidated(places.filter { $0.id != associated.id } + [associated])
            }

            let resolvedExactSearch = try await resolveExactSearchClueIfNeeded(
                resolution: resolution,
                candidateID: nil,
                to: associated
            )
            decisionCommitted = resolvedExactSearch.committed
            try requireExactSearchSession(resolution)
            exactSearchRollbackLockPlaceID = nil
            correctionDrawerError = nil
            guard resolvedExactSearch.resolved else { return associated }
            associated = await refreshedConfirmedPlace(associated)
            try requireExactSearchSession(resolution)
            try mirrorToLocalVault(associated, startedBy: resolveUserId, generation: resolveGeneration)
            places = Place.consolidated(places.filter { $0.id != associated.id } + [associated])
            return associated
        } catch {
            var thrown = error
            if error is SavePlaceLimitError {
                do {
                    try parkExistingReviewCandidate(
                        resolution.clue, startedBy: resolveUserId, generation: resolveGeneration
                    )
                } catch {
                    thrown = error
                }
            }
            try await restoreExactSearchAfterFailedMerge(
                original: place,
                merged: associated,
                resolution: resolution,
                persistedMerge: persistedMerge,
                decisionCommitted: decisionCommitted,
                error: thrown
            )
        }
    }

    /// Saving a returned map candidate that already matches a stamp must use
    /// the same rollback/lock as choosing that stamp directly.
    private func completeExactSearchMergeOntoExistingStamp(
        incoming: Place,
        match: Place,
        resolution: ExactSearchResolution,
        candidateID: String,
        sessionAlreadyClaimed: Bool
    ) async throws -> Place {
        try requireExactSearchSession(resolution)
        var operationID: UUID?
        if !sessionAlreadyClaimed {
            if isResolvingExactSearchClue {
                correctionDrawerError = ReviewCandidateError.correctionInFlight.errorDescription
                throw ReviewCandidateError.correctionInFlight
            }
            operationID = claimExactSearchOperation(resolution)
            exactSearchResolution = nil
            correctionDrawerError = nil
        }
        defer { releaseExactSearchOperation(operationID) }
        let mergeUserId = authService.currentUserId
        let mergeGeneration = authService.sessionGeneration
        if let locked = exactSearchRollbackLockPlaceID, locked != match.id {
            correctionDrawerError = ReviewCandidateError.correctionLockedToPreviousStamp.errorDescription
            throw ReviewCandidateError.correctionLockedToPreviousStamp
        }
        var persistedMerge = false
        var decisionCommitted = false
        var associated = match
        do {
            associated = try await mergeSavedSources(incoming, into: match, exactResolution: resolution) {
                try parkExistingReviewCandidate(
                    resolution.clue, startedBy: mergeUserId, generation: mergeGeneration
                )
            }
            persistedMerge = true
            let resolvedExactSearch = try await resolveExactSearchClueIfNeeded(
                resolution: resolution,
                candidateID: candidateID,
                to: associated
            )
            decisionCommitted = resolvedExactSearch.committed
            try requireExactSearchSession(resolution)
            exactSearchRollbackLockPlaceID = nil
            correctionDrawerError = nil
            mapCandidates.removeAll { $0.id == candidateID }
            selectedMapCandidate = nil
            if resolvedExactSearch.resolved {
                associated = await refreshedConfirmedPlace(associated)
            }
            try requireExactSearchSession(resolution)
            try mirrorToLocalVault(associated, startedBy: mergeUserId, generation: mergeGeneration)
            places = Place.consolidated(places.filter { $0.id != associated.id } + [associated])
            focusSavedPlace(associated, showStampMoment: false)
            return associated
        } catch {
            try await restoreExactSearchAfterFailedMerge(
                original: match,
                merged: associated,
                resolution: resolution,
                persistedMerge: persistedMerge,
                decisionCommitted: decisionCommitted,
                error: error
            )
        }
    }

    private func restoreExactSearchAfterFailedMerge(
        original: Place,
        merged: Place,
        resolution: ExactSearchResolution,
        persistedMerge: Bool,
        decisionCommitted: Bool,
        error: Error
    ) async throws -> Never {
        try requireExactSearchSession(resolution)
        let rollbackUserId = authService.currentUserId
        let rollbackGeneration = authService.sessionGeneration
        if let reviewError = error as? ReviewCandidateError {
            switch reviewError {
            case .exactSearchPartiallyCommitted, .sessionChangedAfterCommit:
                // Preserve a retry plan, or leave a new account's state untouched.
                throw error
            default: break
            }
        }
        if decisionCommitted || ReviewCandidateError.preservesCommittedDecision(error) {
            exactSearchRollbackLockPlaceID = nil
            correctionDrawerError = error.localizedDescription
            throw error
        }
        if persistedMerge {
            var rollbackError: Error?
            if usesRemotePersistence {
                do {
                    try await rollBackRemoteStampMerge(original: original, merged: merged, resolution: resolution)
                } catch {
                    rollbackError = error
                }
            }
            try requireExactSearchSession(resolution)
            try? saveLocalVaultService.removeConfirmedPlace(original, belongingTo: rollbackUserId)
            try mirrorToLocalVault(original, startedBy: rollbackUserId, generation: rollbackGeneration)
            places = Place.consolidated(places.filter { $0.id != original.id } + [original])
            if let rollbackError {
                exactSearchResolution = resolution
                exactSearchRollbackLockPlaceID = original.id
                correctionDrawerError = rollbackError.localizedDescription
                throw rollbackError
            }
            if mayRestoreExactSearch(resolution) {
                exactSearchResolution = resolution
                exactSearchRollbackLockPlaceID = nil
            }
        } else if mayRestoreExactSearch(resolution) {
            exactSearchResolution = resolution
        }
        if mayRestoreExactSearch(resolution) { correctionDrawerError = error.localizedDescription }
        throw error
    }

    /// Compensation still runs for an old write. Only its normal retry UI is
    /// suppressed after close/replacement; failed compensation above retains
    /// the original recovery plan and lock unconditionally.
    private func mayRestoreExactSearch(_ resolution: ExactSearchResolution) -> Bool {
        exactSearchIntentActive && (liveExactSearchResolution == nil
            || liveExactSearchResolution?.clue.id == resolution.clue.id)
    }

    private func rollBackRemoteStampMerge(original: Place, merged: Place, resolution: ExactSearchResolution) async throws {
        var lastError: Error?
        for _ in 1...2 {
            try requireExactSearchSession(resolution)
            do {
                try await supabaseService.updatePlace(original, previous: merged)
                try requireExactSearchSession(resolution)
                return
            } catch {
                try requireExactSearchSession(resolution)
                lastError = error
            }
        }
        throw lastError ?? ReviewCandidateError.sourceStillUnresolved
    }

    /// Reuse the transport's pre-send token guard for every nested exact-search
    /// request (insert, merge, decision, readback and compensating rollback).
    /// Local continuations still validate the initiating resolution separately.
    private func withExactSearchTransportSession(
        _ resolution: ExactSearchResolution?, operation: () async throws -> Place
    ) async throws -> Place {
        guard usesRemotePersistence, let resolution, let owner = resolution.ownerID else {
            return try await operation()
        }
        try requireExactSearchSession(resolution)
        return try await SAVEPendingImportSessionScope.$current.withValue((resolution.sessionGeneration, owner)) {
            try await operation()
        }
    }

    private func isExactSearchSessionCurrent(_ resolution: ExactSearchResolution) -> Bool {
        !usesRemotePersistence || (
            authService.currentUserId == resolution.ownerID &&
            authService.sessionGeneration == resolution.sessionGeneration
        )
    }

    private func requireExactSearchSession(_ resolution: ExactSearchResolution) throws {
        guard isExactSearchSessionCurrent(resolution) else { throw ReviewCandidateError.sessionChangedAfterCommit }
    }

    /// After an exact-place search confirms a place, the originating Review
    /// clue is resolved: drop it from the queue everywhere and record the
    /// correction so the backend row leaves "review" too.
    ///
    /// Pass `candidateID` when the user saved a returned map candidate so an
    /// unrelated POI cannot retire the clue. Omit it when they chose an
    /// already-saved Map Stamp during the same correction session.
    private func resolveExactSearchClueIfNeeded(
        resolution: ExactSearchResolution?,
        candidateID: String?,
        to place: Place
    ) async throws -> (resolved: Bool, committed: Bool) {
        guard let resolution else { return (false, false) }
        if let candidateID, !resolution.includes(candidateID: candidateID) { return (false, false) }

        let clue = resolution.clue
        var retryResolution = resolution
        var committed = resolution.decisionPlan?.hasCommitted ?? false
        func requireInitiatingSession() throws {
            try requireExactSearchSession(resolution)
        }
        try requireInitiatingSession()
        if usesRemotePersistence {
            if retryResolution.decisionPlan == nil {
                let leftovers = reviewCandidates.filter {
                    $0.id != clue.id && isDuplicateReviewClue($0, of: clue)
                }.sorted { $0.id.uuidString < $1.id.uuidString }
                var seenRuns = Set<UUID>()
                if let run = clue.workflowRunId { seenRuns.insert(run) }
                var representatives: [PlaceReviewCandidate] = []
                var siblings: [PlaceReviewCandidate] = []
                for leftover in leftovers {
                    if let run = leftover.workflowRunId, !seenRuns.insert(run).inserted {
                        siblings.append(leftover)
                    } else {
                        representatives.append(leftover)
                    }
                }
                retryResolution.decisionPlan = .init(representatives: representatives + [clue], siblings: siblings, place: place)
            }
            guard let plan = retryResolution.decisionPlan else { return (false, false) }
            do {
                // Freeze representative IDs and payloads across refresh, not
                // just ordering: a settled run rejects a sibling's fingerprint.
                for representative in plan.representatives {
                    try requireInitiatingSession()
                    try await persistExactSearchResolution(for: representative, to: plan.place)
                    try requireInitiatingSession()
                    committed = true
                    retryResolution.decisionPlan?.hasCommitted = true
                }
                // A terminal decision settles one workflow, but venue
                // reconciliation can leave source-duplicate siblings pending.
                for leftover in plan.siblings {
                    try requireInitiatingSession()
                    try await supabaseService.updatePlaceCandidateStatus(
                        leftover.id, status: "saved", placeId: place.id
                    )
                    try requireInitiatingSession()
                }
            } catch {
                // Even an error response can arrive after an account switch.
                // Never mirror or restore the old account's correction then.
                try requireInitiatingSession()
                if committed && !ReviewCandidateError.preservesCommittedDecision(error) {
                    try mirrorToLocalVault(
                        place,
                        startedBy: resolution.ownerID ?? authService.currentUserId,
                        generation: resolution.sessionGeneration
                    )
                    places = Place.consolidated(places.filter { $0.id != place.id } + [place])
                    exactSearchResolution = retryResolution
                    exactSearchRollbackLockPlaceID = place.id
                    correctionDrawerError = error.localizedDescription
                    throw ReviewCandidateError.exactSearchPartiallyCommitted(error.localizedDescription)
                }
                throw error
            }
        }
        try requireInitiatingSession()

        // Remote persistence must succeed before the local clue disappears.
        // After the decision commits, ordinary review rows stay best-effort
        // so a vault write cannot roll back a stamp the server already
        // accepted. Unplaced cleanup must succeed or the parked row can
        // reappear and be confirmed again.
        try retireResolvedReviewClue(clue, committed: committed)
        if usesRemotePersistence { await refreshReviewCandidatesLoggingFailures() }
        try requireInitiatingSession()
        return (true, committed)
    }

    /// The place row is already saved or PATCHed above. Send only the id so
    /// the backend never inserts `final_place` a second time (409).
    private func persistExactSearchResolution(
        for candidate: PlaceReviewCandidate,
        to place: Place
    ) async throws {
        var updated = candidate
        updated.name = place.name
        updated.address = place.address
        updated.latitude = place.latitude
        updated.longitude = place.longitude
        updated.status = "saved"
        try await recordCorrectionEvent(
            for: candidate,
            eventType: .confirmCandidate,
            afterCandidate: updated,
            userFinalPlaceId: place.id,
            eventID: candidate.workflowRunId ?? candidate.id,
            reason: "User resolved review candidate to an exact map place."
        )
    }

    /// Retire the originating clue and proven same-place leftovers (seed +
    /// recapture). Same-name clues in the same city without coordinates are
    /// distinct branches until a shared source identity or a <250 m pair
    /// proves otherwise. Unplaced rows must actually leave the vault.
    private func retireResolvedReviewClue(
        _ clue: PlaceReviewCandidate,
        committed: Bool = true
    ) throws {
        let retiring = reviewCandidates.filter { isDuplicateReviewClue($0, of: clue) }
        let ids = Set(retiring.map(\.id) + [clue.id])
        if committed {
            var seen = Set<UUID>()
            for item in retiring + [clue] where seen.insert(item.id).inserted {
                try removeReviewCandidateAfterRemoteConfirm(item)
            }
        } else {
            try saveLocalVaultService.removeReviewCandidate(clue.id, ownerSubject: clue.ownerSubject)
            for item in retiring where item.id != clue.id {
                try? saveLocalVaultService.removeReviewCandidate(item.id, ownerSubject: item.ownerSubject)
            }
        }
        reviewCandidates.removeAll { ids.contains($0.id) }
        if selectedReviewCandidate.map({ ids.contains($0.id) }) == true {
            selectedReviewCandidate = nil
        }
        if exactSearchResolution.map({ ids.contains($0.clue.id) }) == true {
            exactSearchResolution = nil
        }
    }

    private func isDuplicateReviewClue(
        _ leftover: PlaceReviewCandidate,
        of resolved: PlaceReviewCandidate
    ) -> Bool {
        if leftover.id == resolved.id { return true }
        guard leftover.name.localizedCaseInsensitiveCompare(resolved.name) == .orderedSame else {
            return false
        }
        if let meters = reviewClueDistanceMeters(leftover, resolved) {
            return meters < 250
        }
        return sharesReviewSourceIdentity(leftover, resolved)
    }

    /// Capture / workflow / semantic source — not name and city alone.
    private func sharesReviewSourceIdentity(
        _ leftover: PlaceReviewCandidate,
        _ resolved: PlaceReviewCandidate
    ) -> Bool {
        if let capture = leftover.captureId, capture == resolved.captureId {
            return true
        }
        if let workflow = leftover.workflowRunId, workflow == resolved.workflowRunId {
            return true
        }
        if leftover.semanticSource != nil,
           leftover.semanticSource == resolved.semanticSource {
            return true
        }
        return false
    }

    private func reviewClueDistanceMeters(
        _ leftover: PlaceReviewCandidate,
        _ resolved: PlaceReviewCandidate
    ) -> CLLocationDistance? {
        guard leftover.hasReliableCoordinates, resolved.hasReliableCoordinates,
              let lat1 = leftover.latitude, let lon1 = leftover.longitude,
              let lat2 = resolved.latitude, let lon2 = resolved.longitude
        else { return nil }
        return CLLocation(latitude: lat1, longitude: lon1)
            .distance(from: CLLocation(latitude: lat2, longitude: lon2))
    }

    /// Terminal actions for this clue (reject / archive / source-only / confirm)
    /// drop the rollback lock so a retired clue cannot block later corrections.
    private func clearExactSearchResolution(matching candidateID: UUID) {
        guard exactSearchResolution?.clue.id == candidateID else { return }
        exactSearchResolution = nil
        exactSearchRollbackLockPlaceID = nil
    }

    @discardableResult
    func saveSharedPlaceReceipt(
        _ receipt: SharedPlaceReceipt, requiringAuthenticatedSession: Bool = false,
        confirmedJournal: PendingSharePayload? = nil
    ) async throws -> SharedPlaceSaveOutcome {
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        let journal = requiringAuthenticatedSession ? confirmedJournal : (confirmedJournal ?? PendingShareStore.load())
        guard !requiringAuthenticatedSession || owner != nil else { throw SupabaseError.notAuthenticated }
        guard !requiringAuthenticatedSession || (usesRemotePersistence && supabaseService.isConfigured) else {
            throw SupabaseError.notConfigured
        }
        if let owner {
            return try await SAVEPendingImportSessionScope.$current.withValue((generation, owner)) {
                try await saveSharedPlaceReceiptForSession(receipt, owner: owner, generation: generation,
                    requiringAuthenticatedSession: requiringAuthenticatedSession, journal: journal)
            }
        }
        return try await saveSharedPlaceReceiptForSession(receipt, owner: nil, generation: generation,
            requiringAuthenticatedSession: requiringAuthenticatedSession, journal: journal)
    }

    private func saveSharedPlaceReceiptForSession(
        _ receipt: SharedPlaceReceipt, owner: String?, generation: Int,
        requiringAuthenticatedSession: Bool, journal: PendingSharePayload?
    ) async throws -> SharedPlaceSaveOutcome {
        func requireSession() throws {
            try Task.checkCancellation()
            guard authService.currentUserId == owner, authService.sessionGeneration == generation else {
                throw CancellationError()
            }
        }
        try requireSession()
        if let code = receipt.code {
            Task {
                try? await supabaseService.recordFriendShareEvent(
                    code: code,
                    event: .saveTapped,
                    failureReason: nil
                )
            }
        }

        if !hasLoadedPlaces {
            if requiringAuthenticatedSession, let owner {
                let remote = try await supabaseService.fetchPlaces(for: owner)
                try requireSession()
                rememberAuthoritativeSavedPlaceCount(Place.consolidated(remote).count, owner: owner)
                places = mergeRemotePlaces(remote, withLocalPlaces: localConfirmedPlaces())
                highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, places.count)
                hasLoadedPlaces = true
                savedCollectionOwner = owner
                savedCollectionGeneration = generation
                savedCollectionLoaded = true
                syncSavedPlaceLimitCache()
            } else {
                await loadPlaces()
            }
        }
        try requireSession()

        var place = receipt.recipientOwnedPlace(ownerSubject: authService.currentUserId)
        place = ClipPlaceHandoff.applyingJournalCoordinates(place, pending: journal)

        // A verified short-code receipt is server-owned. The server must accept
        // the save before we mirror it locally, otherwise an expired, forged,
        // or self-authored receipt could bypass validation on this device.
        if let code = receipt.code {
            guard let userId = authService.currentUserId else {
                throw SupabaseError.notAuthenticated
            }
            let receiptGeneration = authService.sessionGeneration
            let result: FriendSharedPlaceSaveResult
            do {
                result = try await supabaseService.saveFriendSharedPlace(
                    place,
                    code: code,
                    userId: userId
                )
            } catch {
                if try parkIfServerSavedPlaceLimit(
                    error,
                    place: place,
                    startedBy: userId,
                    generation: receiptGeneration
                ) { throw error }
                throw error
            }
            try requireSession()
            let savedPlace = result.place
            try mirrorToLocalVault(savedPlace, startedBy: userId, generation: receiptGeneration)
            places.removeAll { $0.matches(savedPlace) }
            places = [savedPlace] + places
            if !result.isDuplicate {
                incrementAuthoritativeSavedPlaceCountIfNeeded()
                revealImportedPlaces([savedPlace], source: "shared_place")
            } else {
                focusSavedPlace(savedPlace, extraCount: 0)
                syncSavedPlaceLimitCache()
            }

            return result.isDuplicate ? .alreadySaved(savedPlace) : .saved(savedPlace)
        }

        if let match = existingSavedPlace(matching: place) {
            let owner = authService.currentUserId
            let generation = authService.sessionGeneration
            let existing = try await mergeSavedSources(place, into: match) {
                _ = try parkIfServerSavedPlaceLimit(
                    SavePlaceLimitError.parkedInUnplacedInbox,
                    place: place,
                    startedBy: owner,
                    generation: generation
                )
            }
            try requireSession()
            focusSavedPlace(existing, showStampMoment: false)
            return .alreadySaved(existing)
        }

        if isOverFreeSavedPlaceLimit {
            try parkPlaceInUnplacedInbox(place)
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }

        let savedPlace = place
        let receiptUserId = authService.currentUserId
        let receiptGeneration = authService.sessionGeneration
        var insertedRemotely = false
        if let receiptUserId {
            do {
                try await supabaseService.savePlace(place, userId: receiptUserId)
                try requireSession()
                insertedRemotely = usesRemotePersistence
                recordPassportFieldActionAfterSavingPlace()
            } catch {
                if try parkIfServerSavedPlaceLimit(
                    error,
                    place: place,
                    startedBy: receiptUserId,
                    generation: receiptGeneration
                ) { throw error }
                try requireSession()
                if requiringAuthenticatedSession { throw error }
                print("MapViewModel: failed to sync friend share receipt \(place.name): \(error)")
                try Task.checkCancellation()
                try ensureConfirmationSession(receiptUserId, receiptGeneration)
                if !localFallbackExceedsSavedPlaceLimit(place) { syncFailedPlaceName = place.name }
            }
        }

        if !insertedRemotely,
           try parkLocalFallbackIfNeeded(place, startedBy: receiptUserId, generation: receiptGeneration) {
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }
        try mirrorToLocalVault(savedPlace, startedBy: receiptUserId, generation: receiptGeneration)
        places.removeAll { $0.matches(savedPlace) }
        places = [savedPlace] + places
        if insertedRemotely { incrementAuthoritativeSavedPlaceCountIfNeeded() }
        revealImportedPlaces([savedPlace], source: "shared_place")
        return .saved(savedPlace)
    }

    /// Accept the authenticated server save result without importing any friend
    /// memory. The server owns dedupe and preserves an existing recipient row.
    @discardableResult
    func acceptFriendRestaurantSave(
        _ place: Place,
        startedBy owner: String? = nil,
        generation: Int? = nil
    ) -> Bool {
        if let owner, authService.currentUserId != owner {
            return false
        }
        if let generation, authService.sessionGeneration != generation {
            return false
        }
        let currentOwner = owner ?? authService.currentUserId
        let currentGeneration = generation ?? authService.sessionGeneration
        if let index = places.firstIndex(where: { $0.savedIDs.contains(place.id) }) {
            places[index] = place
        } else {
            if isOverFreeSavedPlaceLimit, (try? parkPlaceInUnplacedInbox(place)) != nil {
                return true
            }
            places.append(place)
            incrementAuthoritativeSavedPlaceCountIfNeeded()
            recordPassportFieldActionAfterSavingPlace()
            recordFirstPlaceSavedFunnelEventIfNeeded(source: "friend_save")
            syncSavedPlaceLimitCache()
        }
        try? mirrorToLocalVault(place, startedBy: currentOwner, generation: currentGeneration)
        return true
    }

    @discardableResult
    func saveSocialPlaceToMySave(_ socialPlace: Place) async throws -> Place {
        let userId = authService.currentUserId
        let saveGeneration = authService.sessionGeneration
        if let match = existingSavedPlace(matching: socialPlace) {
            let existing = try await mergeSavedSources(socialPlace, into: match) {
                if try parkIfServerSavedPlaceLimit(
                    SavePlaceLimitError.parkedInUnplacedInbox,
                    place: socialPlace,
                    startedBy: userId,
                    generation: saveGeneration
                ) {
                    socialPlaces.removeAll { $0.id == socialPlace.id }
                    selectedSocialPlace = nil
                }
            }
            focusSavedPlace(existing, showStampMoment: false)
            await recordOriginSaveOutcomeBestEffort(for: socialPlace)
            return existing
        }

        let place = Place(
            id: UUID(),
            name: socialPlace.name,
            address: socialPlace.address,
            latitude: socialPlace.latitude,
            longitude: socialPlace.longitude,
            googlePlaceId: socialPlace.googlePlaceId,
            category: socialPlace.category,
            status: .wantToGo,
            rating: socialPlace.rating,
            note: socialPlace.note,
            sourceUrl: socialPlace.sourceUrl,
            sourcePlatform: socialPlace.sourcePlatform,
            sourceImageUrl: socialPlace.sourceImageUrl,
            businessPhotoUrls: socialPlace.businessPhotoUrls,
            extractedDishes: socialPlace.extractedDishes,
            priceRange: socialPlace.priceRange,
            recommender: socialPlace.socialSignal?.sourceLabel ?? socialPlace.recommender,
            googleRating: socialPlace.googleRating,
            googlePriceLevel: socialPlace.googlePriceLevel,
            openingHours: socialPlace.openingHours,
            createdAt: Date(),
            visibility: .privateMemory,
            socialSignal: nil
        )

        if isOverFreeSavedPlaceLimit {
            try parkPlaceInUnplacedInbox(place)
            socialPlaces.removeAll { $0.id == socialPlace.id }
            selectedSocialPlace = nil
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }

        var insertedRemotely = false
        if let userId {
            do {
                try await SAVEPendingImportSessionScope.$current.withValue((saveGeneration, userId)) {
                    try await supabaseService.savePlace(place, userId: userId)
                }
                try ensureConfirmationSession(userId, saveGeneration)
                insertedRemotely = usesRemotePersistence
                recordPassportFieldActionAfterSavingPlace()
            } catch {
                if try parkIfServerSavedPlaceLimit(
                    error,
                    place: place,
                    startedBy: userId,
                    generation: saveGeneration
                ) {
                    socialPlaces.removeAll { $0.id == socialPlace.id }
                    selectedSocialPlace = nil
                    throw error
                }
                print("MapViewModel: failed to sync social place \(place.name): \(error)")
            }
        }

        if !insertedRemotely,
           try parkLocalFallbackIfNeeded(place, startedBy: userId, generation: saveGeneration) {
            socialPlaces.removeAll { $0.id == socialPlace.id }
            selectedSocialPlace = nil
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }
        try mirrorToLocalVault(place, startedBy: userId, generation: saveGeneration)
        places = [place] + places
        if insertedRemotely { incrementAuthoritativeSavedPlaceCountIfNeeded() }
        socialPlaces.removeAll { $0.id == socialPlace.id }
        selectedSocialPlace = nil
        revealImportedPlaces([place])
        await recordOriginSaveOutcomeBestEffort(for: socialPlace)
        return place
    }

    func skipOriginPlace(_ socialPlace: Place) async throws {
        try await recordOriginOutcome(.irrelevant, for: socialPlace)
        dismissSocialPlace(socialPlace)
    }

    func dismissSocialPlace(_ socialPlace: Place) {
        socialPlaces.removeAll { $0.id == socialPlace.id }
        if selectedSocialPlace?.id == socialPlace.id {
            selectedSocialPlace = nil
        }
    }

    @discardableResult
    func createCollaborativeList(title: String, note: String?) -> SaveCollaborativeList {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = SaveCollaborativeList(
            title: trimmedTitle.isEmpty ? "Untitled Savvy list" : trimmedTitle,
            note: note?.trimmingCharacters(in: .whitespacesAndNewlines).trimmedForDraft
        )
        collaborativeLists.insert(list, at: 0)
        persistCollaborativeLists()
        // Fire-and-forget server create with the same uuid (idempotent server
        // side); a failure leaves the list local-only and the next share/load
        // retries.
        if usesRemotePersistence {
            Task { [weak self] in
                await self?.syncCollaborativeListCreate(list)
            }
        }
        return list
    }

    func addPlace(_ place: Place, toListID listID: UUID) throws {
        let item = SaveListItem.from(place: place)
        var added = false
        try updateCollaborativeList(listID) { list in
            let countBefore = list.items.count
            list.add(item)
            added = list.items.count > countBefore
        }
        guard added,
              usesRemotePersistence,
              collaborativeLists.first(where: { $0.id == listID })?.serverBacked == true else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await supabaseService.addCollaborativeListItem(listID: listID, payload: item)
            } catch {
                print("MapViewModel: failed to sync list item \(item.title) to list \(listID): \(error)")
            }
        }
    }

    func shareURL(for list: SaveCollaborativeList, role: SaveListRole) -> URL? {
        collaborativeLists.first(where: { $0.id == list.id })?.shareURL(role: role) ?? list.shareURL(role: role)
    }

    /// Server short-code share link. Ensures the list exists server-side
    /// first (idempotent create with the local uuid); on any failure — offline,
    /// unconfigured, non-owner — falls back to the legacy base64 link.
    func shareLink(for list: SaveCollaborativeList, role: SaveListRole) async -> URL {
        let current = collaborativeLists.first(where: { $0.id == list.id }) ?? list
        let legacy = shareURL(for: current, role: role) ?? Self.listShareFallbackURL
        guard usesRemotePersistence, current.viewerRole == .owner else { return legacy }
        do {
            if !current.serverBacked {
                try await supabaseService.createCollaborativeListRow(
                    id: current.id,
                    title: current.title,
                    note: current.note
                )
                markCollaborativeListServerBacked(current.id)
            }
            let grant = try await supabaseService.createListShareCode(listID: current.id, role: role)
            if let ownerSubject = authService.currentUserId {
                SharePartnerHandoffCache.save(SharePartnerListSummary(
                    ownerSubject: ownerSubject,
                    listTitle: current.title,
                    shareURL: grant.url.absoluteString
                ))
            }
            return grant.url
        } catch {
            print("MapViewModel: falling back to legacy share link for \(current.title): \(error)")
            return legacy
        }
    }

    @discardableResult
    func joinCollaborativeList(from url: URL) throws -> SaveCollaborativeList {
        let list = try collaborativeListStore.join(from: url)
        reloadCollaborativeLists()
        return list
    }

    /// Server-side join via a `?c=` short code. Inserts/replaces the joined
    /// list locally and posts the same didJoin notification legacy joins use.
    @discardableResult
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeList {
        let row = try await supabaseService.joinCollaborativeList(code: code)
        guard let joined = SaveCollaborativeList(serverRow: row) else {
            throw SaveCollaborativeListError.invalidLink
        }
        if let index = collaborativeLists.firstIndex(where: { $0.id == joined.id }) {
            collaborativeLists[index] = joined
        } else {
            collaborativeLists.insert(joined, at: 0)
        }
        persistCollaborativeLists()
        NotificationCenter.default.post(name: SaveCollaborativeListNotification.didJoin, object: joined)
        return joined
    }

    /// Member roster for the list's manage view. Degrades to empty — the UI
    /// treats "no members" and "fetch failed" the same (nothing to manage).
    func listMembers(for list: SaveCollaborativeList) async -> [SaveListMemberInfo] {
        guard usesRemotePersistence, list.serverBacked else { return [] }
        do {
            let rows = try await supabaseService.fetchListMembers(listID: list.id)
            return rows.map(SaveListMemberInfo.init(row:))
        } catch {
            print("MapViewModel: failed to load members for list \(list.title): \(error)")
            return []
        }
    }

    /// Removes a member server-side. When the removed member is the current
    /// user (= leaving the list) the list is dropped from the local cache too;
    /// removing someone else changes nothing locally.
    func removeListMember(_ member: SaveListMemberInfo, from list: SaveCollaborativeList) async throws {
        guard usesRemotePersistence else { return }
        try await supabaseService.removeListMember(listID: list.id, userID: member.userID)
        guard member.userID == authService.currentUserId else { return }
        collaborativeLists.removeAll { $0.id == list.id }
        persistCollaborativeLists()
    }

    /// Active share codes for the list (owner only server-side). Degrades to
    /// empty on failure for the same reason as `listMembers(for:)`.
    func listShareCodes(for list: SaveCollaborativeList) async -> [SaveListShareCodeInfo] {
        guard usesRemotePersistence, list.serverBacked else { return [] }
        do {
            let rows = try await supabaseService.fetchListShareCodes(listID: list.id)
            return rows.map(SaveListShareCodeInfo.init(row:))
        } catch {
            print("MapViewModel: failed to load share codes for list \(list.title): \(error)")
            return []
        }
    }

    /// Revokes one share code. Existing members keep access, so no local
    /// list state changes.
    func revokeListShareCode(_ code: String, for list: SaveCollaborativeList) async throws {
        guard usesRemotePersistence else { return }
        try await supabaseService.revokeListShareCode(listID: list.id, code: code)
    }

    /// Pure optimistic heart-vote transition for deterministic UI & tests.
    nonisolated static func optimisticallyToggledVote(_ item: SaveListItem) -> SaveListItem {
        var next = item
        next.viewerVoted.toggle()
        next.voteCount = max(0, next.voteCount + (next.viewerVoted ? 1 : -1))
        return next
    }

    /// Toggles the caller's heart vote on a collaborative list item with optimistic
    /// UI update and strict rollback on server error.
    @discardableResult
    func toggleVote(listID: UUID, itemID: UUID) async throws -> SaveListItemVoteResponse {
        guard let listIndex = collaborativeLists.firstIndex(where: { $0.id == listID }),
              let itemIndex = collaborativeLists[listIndex].items.firstIndex(where: { $0.id == itemID }) else {
            throw SaveCollaborativeListError.listNotFound
        }
        let previousItem = collaborativeLists[listIndex].items[itemIndex]
        let optimistic = Self.optimisticallyToggledVote(previousItem)
        let isServerBacked = collaborativeLists[listIndex].serverBacked
        collaborativeLists[listIndex].items[itemIndex] = optimistic
        persistCollaborativeLists()

        guard usesRemotePersistence, isServerBacked, supabaseService.isConfigured else {
            return SaveListItemVoteResponse(
                listId: listID.uuidString.lowercased(),
                itemId: itemID.uuidString.lowercased(),
                voteCount: optimistic.voteCount,
                viewerVoted: optimistic.viewerVoted
            )
        }

        do {
            let response = try await supabaseService.toggleListItemVote(listID: listID, itemID: itemID)
            if let currentListIdx = collaborativeLists.firstIndex(where: { $0.id == listID }),
               let currentItemIdx = collaborativeLists[currentListIdx].items.firstIndex(where: { $0.id == itemID }) {
                collaborativeLists[currentListIdx].items[currentItemIdx].voteCount = max(0, response.voteCount)
                collaborativeLists[currentListIdx].items[currentItemIdx].viewerVoted = response.viewerVoted
                persistCollaborativeLists()
            }
            return response
        } catch {
            if let currentListIdx = collaborativeLists.firstIndex(where: { $0.id == listID }),
               let currentItemIdx = collaborativeLists[currentListIdx].items.firstIndex(where: { $0.id == itemID }) {
                collaborativeLists[currentListIdx].items[currentItemIdx].voteCount = previousItem.voteCount
                collaborativeLists[currentListIdx].items[currentItemIdx].viewerVoted = previousItem.viewerVoted
                persistCollaborativeLists()
            }
            throw error
        }
    }

    /// Deletes an item from a collaborative list (`DELETE /v0/lists/:id/items/:itemId`),
    /// rolling back optimistically if the server rejects the request (e.g. 403 non-author).
    func deleteListItem(listID: UUID, itemID: UUID) async throws {
        guard let listIndex = collaborativeLists.firstIndex(where: { $0.id == listID }),
              let itemIndex = collaborativeLists[listIndex].items.firstIndex(where: { $0.id == itemID }) else {
            throw SaveCollaborativeListError.listNotFound
        }
        let previousItems = collaborativeLists[listIndex].items
        let previousUpdatedAt = collaborativeLists[listIndex].updatedAt
        let isServerBacked = collaborativeLists[listIndex].serverBacked
        collaborativeLists[listIndex].items.remove(at: itemIndex)
        collaborativeLists[listIndex].updatedAt = Date()
        persistCollaborativeLists()

        guard usesRemotePersistence, isServerBacked, supabaseService.isConfigured else { return }

        do {
            try await supabaseService.deleteCollaborativeListItem(listID: listID, itemID: itemID)
        } catch {
            if let currentListIdx = collaborativeLists.firstIndex(where: { $0.id == listID }) {
                collaborativeLists[currentListIdx].items = previousItems
                collaborativeLists[currentListIdx].updatedAt = previousUpdatedAt
                persistCollaborativeLists()
            }
            throw error
        }
    }

    /// Pure local cap-accounting planner matching `POST /v0/lists/:id/clone-to-my-map`
    /// semantics (15-place free cap, Pro unlimited, deduplication against existing places).
    static func planLocalCloneToMyMap(
        listID: UUID,
        items: [SaveListItem],
        existingPlaces: [Place],
        isPro: Bool,
        freeLimit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    ) -> (toSave: [Place], response: SaveListCloneToMyMapResponse) {
        var workingPlaces = existingPlaces
        var toSave: [Place] = []
        var alreadySaved = 0
        var overCap = 0

        for item in items {
            if item.alreadySaved(in: workingPlaces) {
                alreadySaved += 1
                continue
            }
            if !isPro && workingPlaces.count >= freeLimit {
                overCap += 1
                continue
            }
            let place = item.asPlace(includeSenderMemory: false)
            workingPlaces.append(place)
            toSave.append(place)
        }

        let remaining: Int? = isPro ? nil : max(0, freeLimit - workingPlaces.count)
        let response = SaveListCloneToMyMapResponse(
            listId: listID.uuidString.lowercased(),
            newlySaved: toSave.count,
            alreadySaved: alreadySaved,
            overCap: overCap,
            remaining: remaining,
            limit: isPro ? nil : freeLimit
        )
        return (toSave, response)
    }

    /// Clones a collaborative list (or selected subset of item IDs) into the caller's
    /// personal map (`POST /v0/lists/:id/clone-to-my-map`), respecting the 15-place free cap.
    @discardableResult
    func cloneCollaborativeListToMyMap(
        listID: UUID,
        itemIDs: [UUID]? = nil
    ) async throws -> SaveListCloneToMyMapResponse {
        if usesRemotePersistence && supabaseService.isConfigured {
            let response = try await supabaseService.cloneCollaborativeListToMyMap(listID: listID, itemIDs: itemIDs)
            if response.newlySaved > 0 {
                await loadPlaces(force: true)
                syncSavedPlaceLimitCache()
            } else if response.overCap > 0 {
                await refreshReviewCandidatesLoggingFailures()
            }
            return response
        }

        guard let list = collaborativeLists.first(where: { $0.id == listID }) else {
            throw SaveCollaborativeListError.listNotFound
        }
        let targetItems: [SaveListItem]
        if let itemIDs, !itemIDs.isEmpty {
            let idSet = Set(itemIDs)
            targetItems = list.items.filter { idSet.contains($0.id) }
        } else {
            targetItems = list.items
        }
        let isPro = currentSavedPlaceTier == .pro
        let plan = Self.planLocalCloneToMyMap(
            listID: listID,
            items: targetItems,
            existingPlaces: places,
            isPro: isPro
        )
        for place in plan.toSave {
            places.append(place)
        }
        if !plan.toSave.isEmpty {
            syncSavedPlaceLimitCache()
        }
        return plan.response
    }

    /// The caller's own invite link (`GET /v0/me/referral`, mints on first
    /// call). Nil when the API is unconfigured or the fetch fails.
    func myReferralURL() async -> URL? {
        guard usesRemotePersistence else { return nil }
        return (try? await supabaseService.fetchMyReferral())?.url
    }

    /// Sync signature by design: local cache renders immediately, the server
    /// refresh lands on a later main-actor hop (fire-and-forget with
    /// retry-on-next-load).
    func reloadCollaborativeLists() {
        collaborativeLists = collaborativeListStore.load()
        guard usesRemotePersistence else { return }
        Task { [weak self] in
            await self?.refreshCollaborativeListsFromServer()
        }
    }

    /// Server rows win per id; lists the server doesn't know about (offline
    /// creates, legacy `d=` imports) are kept. Pure so tests can pin the rule.
    nonisolated static func mergeCollaborativeLists(
        server: [SaveCollaborativeList],
        local: [SaveCollaborativeList]
    ) -> [SaveCollaborativeList] {
        let serverIDs = Set(server.map(\.id))
        let localOnly = local.filter { !serverIDs.contains($0.id) }
        return (server + localOnly).sorted { $0.updatedAt > $1.updatedAt }
    }

    private func refreshCollaborativeListsFromServer() async {
        let rows: [SaveCollaborativeListServerRow]
        do {
            rows = try await supabaseService.fetchCollaborativeListRows()
        } catch {
            print("MapViewModel: failed to refresh collaborative lists: \(error)")
            return
        }
        guard !rows.isEmpty else { return }
        let serverLists = rows.compactMap { SaveCollaborativeList(serverRow: $0) }
        collaborativeLists = Self.mergeCollaborativeLists(server: serverLists, local: collaborativeLists)
        persistCollaborativeLists()
    }

    private func syncCollaborativeListCreate(_ list: SaveCollaborativeList) async {
        do {
            try await supabaseService.createCollaborativeListRow(id: list.id, title: list.title, note: list.note)
            markCollaborativeListServerBacked(list.id)
        } catch SupabaseError.notConfigured {
            // Unconfigured builds keep lists local-only; nothing to report.
        } catch {
            print("MapViewModel: failed to sync new list \(list.title): \(error)")
        }
    }

    private func markCollaborativeListServerBacked(_ listID: UUID) {
        guard let index = collaborativeLists.firstIndex(where: { $0.id == listID }),
              !collaborativeLists[index].serverBacked else { return }
        collaborativeLists[index].serverBacked = true
        persistCollaborativeLists()
    }

    private static let listShareFallbackURL = URL(string: "https://savvy.jeezlabs.io/list")!

    func selectSocialLens(_ lens: SaveSocialLens) {
        socialLens = lens
        showsSocialMapLayer = true
        if selectedSocialPlace?.socialSignal?.lens != lens {
            selectedSocialPlace = nil
        }
        Task { await refreshSocialSignals() }
    }

    func saveClipListHandoff(_ list: SaveCollaborativeList, requiringAuthenticatedSession: Bool = false) async throws -> (toStamp: [SaveListItem], counts: ClipListHandoffCounts) {
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        guard !requiringAuthenticatedSession || owner != nil else { throw SupabaseError.notAuthenticated }
        guard !requiringAuthenticatedSession || (usesRemotePersistence && supabaseService.isConfigured) else {
            throw SupabaseError.notConfigured
        }
        if let owner {
            return try await SAVEPendingImportSessionScope.$current.withValue((generation, owner)) {
                try await saveClipListHandoff(list, owner: owner, generation: generation, requiringAuthenticatedSession: requiringAuthenticatedSession)
            }
        }
        return try await saveClipListHandoff(list, owner: nil, generation: generation, requiringAuthenticatedSession: requiringAuthenticatedSession)
    }

    private func saveClipListHandoff(
        _ list: SaveCollaborativeList, owner: String?, generation: Int, requiringAuthenticatedSession: Bool
    ) async throws -> (toStamp: [SaveListItem], counts: ClipListHandoffCounts) {
        func requireSession() throws {
            try Task.checkCancellation()
            guard authService.currentUserId == owner, authService.sessionGeneration == generation else {
                throw CancellationError()
            }
        }
        try requireSession()
        let confirmed = list.items
        if let owner {
            do {
                let payload = confirmed.map(ClipListHandoff.placeBody)
                let (status, data) = try await supabaseService.saveClipListPlaces(payload)
                try requireSession()
                if SavePlaceLimitError.matchesServerResponse(
                    status: status,
                    body: String(data: data, encoding: .utf8) ?? ""
                ) {
                    try parkNovelHandoffItems(confirmed)
                    throw SavePlaceLimitError.parkedInUnplacedInbox
                }
                guard let remote = ClipListHandoff.parseRemote(status: status, data: data),
                      let insertedPlaces = ClipListHandoff.placesFromRemoteRows(
                        confirmed: confirmed,
                        rows: remote.saved
                      )
                else {
                    throw ClipListHandoffError.unconfirmed
                }
                applyHandoffPlaces(insertedPlaces)
                if ClipListHandoff.needsPlaceRefresh(
                    confirmed: confirmed,
                    places: places,
                    newlySaved: remote.counts.newlySaved,
                    alreadySaved: remote.counts.alreadySaved
                ) {
                    // Refresh only the canonical rows needed by this handoff. The
                    // broad loader also imports clues and must not run in this scope.
                    let remotePlaces = try await supabaseService.fetchPlaces(for: owner)
                    try requireSession()
                    places = mergeRemotePlaces(remotePlaces, withLocalPlaces: localConfirmedPlaces())
                    let priorSavedCount = max(remote.counts.alreadySaved, places.count - remote.counts.newlySaved)
                    highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, priorSavedCount)
                }
                if ClipListHandoff.needsPlaceRefresh(
                    confirmed: confirmed,
                    places: places,
                    newlySaved: remote.counts.newlySaved,
                    alreadySaved: remote.counts.alreadySaved
                ) {
                    throw ClipListHandoffError.unconfirmed
                }
                try parkHandoffOverflowIfNeeded(confirmed: confirmed, overCap: remote.counts.overCap)
                return (Self.stampedHandoffItems(confirmed: confirmed, imported: insertedPlaces), remote.counts)
            } catch SupabaseError.notConfigured {
                try requireSession()
                if requiringAuthenticatedSession { throw SupabaseError.notConfigured }
                // Unconfigured builds keep the local quota plan.
            }
        }
        try requireSession()
        let planned = ClipListHandoff.planStamps(
            confirmed: confirmed,
            alreadySaved: { $0.alreadySaved(in: places) },
            savedPlaceCount: places.count
        )
        applyHandoffPlaces(planned.toStamp.map { $0.asPlace(includeSenderMemory: false) })
        try parkHandoffOverflowIfNeeded(confirmed: confirmed, overCap: planned.counts.overCap)
        return planned
    }

    private func parkHandoffOverflowIfNeeded(confirmed: [SaveListItem], overCap: Int) throws {
        guard overCap > 0 else { return }
        try parkNovelHandoffItems(confirmed)
        throw SavePlaceLimitError.parkedInUnplacedInbox
    }

    private func parkNovelHandoffItems(_ confirmed: [SaveListItem]) throws {
        for item in confirmed {
            let place = item.asPlace(includeSenderMemory: false)
            if existingSavedPlace(matching: place) != nil { continue }
            try parkPlaceInUnplacedInbox(place)
        }
    }

    private static func stampedHandoffItems(confirmed: [SaveListItem], imported: [Place]) -> [SaveListItem] {
        var stamped: [SaveListItem] = []
        for item in confirmed {
            if imported.contains(where: { place in
                Self.importedPlace(place, matches: item)
            }) {
                stamped.append(item)
            }
        }
        return stamped
    }

    private static func importedPlace(_ place: Place, matches item: SaveListItem) -> Bool {
        let ids = ([item.sourceID] + (item.extraPlaceIds ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let provider = place.providerPlaceId, !provider.isEmpty,
           ids.contains(where: { $0.caseInsensitiveCompare(provider) == .orderedSame }) {
            return true
        }
        if let google = place.googlePlaceId, !google.isEmpty,
           ids.contains(where: { $0.caseInsensitiveCompare(google) == .orderedSame }) {
            return true
        }
        return place.matchesMapFeature(title: item.title, coordinate: item.coordinate)
    }

    private func applyHandoffPlaces(_ imported: [Place]) {
        var added: [Place] = []
        var replaced: [Place] = []
        for place in imported {
            if let existing = existingSavedPlace(matching: place) {
                if existing.id != place.id {
                    var reconciled = existing.rekeyed(to: place.id)
                    if reconciled.providerPlaceId == nil {
                        reconciled.providerPlaceId = place.providerPlaceId
                    }
                    try? mirrorToLocalVault(
                        reconciled,
                        startedBy: authService.currentUserId,
                        generation: authService.sessionGeneration
                    )
                    places = places.map { $0.id == existing.id ? reconciled : $0 }
                    replaced.append(reconciled)
                }
                continue
            }
            try? mirrorToLocalVault(
                place,
                startedBy: authService.currentUserId,
                generation: authService.sessionGeneration
            )
            added.append(place)
        }
        if !added.isEmpty {
            places = added + places
        }
        let revealed = added + replaced
        if !revealed.isEmpty {
            revealImportedPlaces(revealed, source: "clip_handoff")
        }
    }

    @discardableResult
    func saveListItemAsPlace(_ item: SaveListItem, includeSenderMemory: Bool = true) async throws -> Place {
        let place = item.asPlace(includeSenderMemory: includeSenderMemory)
        let userId = authService.currentUserId
        let saveGeneration = authService.sessionGeneration
        if let match = existingSavedPlace(matching: place) {
            let existing = try await mergeSavedSources(place, into: match) {
                _ = try parkIfServerSavedPlaceLimit(
                    SavePlaceLimitError.parkedInUnplacedInbox,
                    place: place,
                    startedBy: userId,
                    generation: saveGeneration
                )
            }
            focusSavedPlace(existing, showStampMoment: false)
            return existing
        }

        if isOverFreeSavedPlaceLimit {
            try parkPlaceInUnplacedInbox(place)
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }

        var insertedRemotely = false
        if let userId {
            do {
                try await SAVEPendingImportSessionScope.$current.withValue((saveGeneration, userId)) {
                    try await supabaseService.savePlace(place, userId: userId)
                }
                try ensureConfirmationSession(userId, saveGeneration)
                insertedRemotely = usesRemotePersistence
                recordPassportFieldActionAfterSavingPlace()
            } catch {
                if try parkIfServerSavedPlaceLimit(
                    error,
                    place: place,
                    startedBy: userId,
                    generation: saveGeneration
                ) { throw error }
                print("MapViewModel: failed to sync list item \(place.name): \(error)")
            }
        }

        if !insertedRemotely,
           try parkLocalFallbackIfNeeded(place, startedBy: userId, generation: saveGeneration) {
            throw SavePlaceLimitError.parkedInUnplacedInbox
        }
        try mirrorToLocalVault(place, startedBy: userId, generation: saveGeneration)
        places = [place] + places
        if insertedRemotely { incrementAuthoritativeSavedPlaceCountIfNeeded() }
        revealImportedPlaces([place], source: "list_item")
        return place
    }

    func planCollaborativeList(_ list: SaveCollaborativeList) async {
        let routePlaces = list.items
            .filter(\.isMappable)
            .map { $0.asPlace(createdAt: $0.addedAt) }
        guard !routePlaces.isEmpty else { return }

        let calculationID = invalidateRouteCalculation()
        routeCoordinates = routePlaces.map(\.coordinate)
        calculatedRoute = nil

        let savedIDs = list.items.compactMap { item -> UUID? in
            guard item.source == .savedPlace else { return nil }
            return UUID(uuidString: item.sourceID)
        }
        activeFilter = savedIDs.isEmpty ? nil : Set(savedIDs)

        if let region = regionContaining(routePlaces) {
            cameraPosition = .region(region)
        }
        await calculateRoute(for: routePlaces, calculationID: calculationID)
    }

    private func refinedMatchIfNeeded(for candidate: PlaceReviewCandidate) async throws -> GooglePlaceMatch? {
        guard !candidate.hasReliableCoordinates, candidate.providerLocation == nil else { return nil }

        let query = candidate.refinementQuery
        guard !query.isEmpty else {
            throw ReviewCandidateError.needsReliableCoordinates
        }

        guard let match = try await googlePlacesService.searchPlace(query: query, near: nil).first else {
            throw ReviewCandidateError.needsReliableCoordinates
        }
        return match
    }

    private func updateLocalCandidate(
        _ candidateId: UUID,
        status: String,
        stripUnplacedInbox: Bool = false
    ) {
        guard let index = reviewCandidates.firstIndex(where: { $0.id == candidateId }) else { return }
        reviewCandidates[index].status = status
        if stripUnplacedInbox {
            reviewCandidates[index].missingInfo.removeAll {
                $0.caseInsensitiveCompare(PlaceReviewCandidate.unplacedInboxMarker) == .orderedSame
            }
        }
        if selectedReviewCandidate?.id == candidateId {
            selectedReviewCandidate = reviewCandidates[index]
        }
    }

    private func placeRecoveryResult(for candidate: PendingReviewCandidate, candidateId: UUID) -> PlaceRecoveryResultDraft {
        PlaceRecoveryResultDraft(
            resultType: candidate.isSourceOnly ? "source_only_clue" : "review_candidate",
            evidenceTier: candidate.isSourceOnly ? "weak" : (candidate.latitude != nil || !candidate.address.isEmpty ? "likely" : "weak"),
            confidence: candidate.confidence,
            evidenceRefs: placeRecoveryEvidenceRefs(for: candidate),
            candidateRefs: [candidateId.uuidString],
            technicalFailure: false
        )
    }

    private func placeRecoveryEvidenceRefs(for candidate: PendingReviewCandidate) -> [String] {
        var refs = candidate.evidence.prefix(4).map { "evidence:\($0)" }
        if let sourceURL = candidate.sourceURL, !sourceURL.isEmpty {
            refs.insert("source_url:\(sourceURL)", at: 0)
        }
        return Array(refs.prefix(5))
    }

    private func markReviewCandidateNeedsMoreEvidence(
        _ candidate: PlaceReviewCandidate,
        eventType: SavePlaceCorrectionEventType,
        reason: String
    ) async throws {
        var updatedCandidate = candidate
        updatedCandidate.status = "needs_more_evidence"
        try await recordCorrectionEvent(
            for: candidate,
            eventType: eventType,
            afterCandidate: updatedCandidate,
            reason: reason
        )
        updateLocalCandidate(candidate.id, status: "needs_more_evidence")
    }

    private func ensureConfirmationSession(_ userId: String, _ generation: Int) throws {
        guard authService.currentUserId == userId, authService.sessionGeneration == generation else {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
    }

    private func recordCorrectionEvent(
        for candidate: PlaceReviewCandidate,
        eventType: SavePlaceCorrectionEventType,
        afterCandidate: PlaceReviewCandidate? = nil,
        userFinalPlaceId: UUID? = nil,
        finalPlace: Place? = nil,
        eventID: UUID = UUID(),
        reason: String
    ) async throws {
        let userId = authService.currentUserId
        let generation = authService.sessionGeneration
        let localDecision = candidate.captureId == nil && candidate.workflowRunId == nil
            && afterCandidate.map { ["source_only", "needs_more_evidence"].contains($0.status) } == true
        if localDecision {
            guard Self.localVaultRecordBelongsToActiveAccount(candidate.ownerSubject, currentUserId: userId) else {
                throw ReviewCandidateError.sessionChangedAfterCommit
            }
        }
        var event = SavePlaceCorrectionEvent(
            id: eventID,
            userId: userId,
            candidate: candidate,
            eventType: eventType,
            afterSnapshot: afterCandidate.map { SavePlaceCorrectionSnapshot(candidate: $0) },
            userFinalPlaceId: userFinalPlaceId,
            userReasonText: reason
        )
        try correctionEventStore.append(event)
        if localDecision, let afterCandidate {
            // A pending receipt is not a successful decision. Persist first so a
            // failed vault write retains the original UI and cannot commit learning.
            try saveLocalVaultService.saveLocalReviewDecision(afterCandidate)
        }
        if ![.confirmCandidate, .editPlaceIdentity, .mergeExisting].contains(eventType),
           let scopeKey = candidate.correctionScopeKey {
            invalidateCorrectionSuggestions(scopeKey: scopeKey)
        }
        guard usesRemotePersistence else { return }
        if let runId = candidate.workflowRunId {
            _ = try await supabaseService.recordPlaceRecoveryDecision(
                PlaceRecoveryDecisionDraft(
                    action: eventType.workflowAction,
                    candidateId: candidate.id,
                    finalPlaceId: userFinalPlaceId,
                    finalPlace: finalPlace,
                    reasonCode: eventType.rawValue,
                    editedPayload: event.workflowPayload,
                    reason: reason
                ),
                for: runId
            )
        } else if Self.hasRemoteDecisionLink(candidate)
            || (eventType == .confirmCandidate && !candidate.isUnplacedInbox) {
            // Remote-backed rows (captureId / workflow) always PATCH.
            // Exact-search retire is confirmCandidate and still has a
            // place_candidates row even when captureId is nil.
            // Local-only Unplaced and local mergeExisting have no row.
            try await supabaseService.updatePlaceCandidateStatus(
                candidate.id,
                status: Self.legacyCandidateStatus(for: eventType, finalPlaceId: userFinalPlaceId),
                placeId: userFinalPlaceId
            )
        }
        // Parked Unplaced items live only in the local vault. They have no
        // place_candidates row, so a PATCH would 404 and roll back B4/B5.
        // The remote decision already committed. Throw a dedicated error so
        // callers skip post-commit local vault/places writes without treating
        // this as a pre-commit failure and rolling the stamp back.
        guard authService.currentUserId == userId, authService.sessionGeneration == generation else {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
        event.learningCommitted = true
        // A failed receipt update must not roll back an already committed user save.
        // The original pending event remains ineligible for learning.
        try? correctionEventStore.append(event)
    }

    static func legacyCandidateStatus(
        for eventType: SavePlaceCorrectionEventType,
        finalPlaceId: UUID?
    ) -> String {
        switch eventType.workflowAction {
        case "reject": return "rejected"
        case "source_only": return "source_only"
        case "needs_more_evidence", "investigate_more": return "needs_more_evidence"
        default: return finalPlaceId == nil ? "confirmed" : "saved"
        }
    }

    private func recordPlaceRecoveryFailureIfNeeded(
        run: PlaceRecoveryWorkflowRun?,
        candidate: PendingReviewCandidate,
        error: Error,
        failedStep: String
    ) async {
        guard let run, Self.shouldRecordPlaceRecoveryTechnicalFailure(for: error) else { return }
        do {
            _ = try await supabaseService.recordPlaceRecoveryResult(
                PlaceRecoveryResultDraft(
                    resultType: "technical_failure",
                    evidenceTier: "none",
                    confidence: 0,
                    evidenceRefs: placeRecoveryEvidenceRefs(for: candidate),
                    candidateRefs: [],
                    technicalFailure: true,
                    failureCode: failedStep == "persist_candidate"
                        ? "candidate_persistence_failed"
                        : "internal_error",
                    failedStep: failedStep,
                    retryable: true
                ),
                for: run.id
            )
        } catch {
            print("MapViewModel: failed to record place recovery technical failure for \(candidate.candidateName): \(error)")
        }
    }

    nonisolated static func shouldRecordPlaceRecoveryTechnicalFailure(for error: Error) -> Bool {
        !(error is DecodingError)
    }

    private func removeLocalReviewMirror(_ recordID: UUID, ownerSubject: String?) throws {
        try saveLocalVaultService.removeReviewCandidate(recordID, ownerSubject: ownerSubject)
    }

    nonisolated static func hasRemoteDecisionLink(_ candidate: PlaceReviewCandidate) -> Bool {
        candidate.captureId != nil || candidate.workflowRunId != nil
    }

    /// `review` and `needs_more_evidence` are still place-candidate inbox
    /// states. `source_only` is a Source Clue; `confirmed` is a stamp.
    nonisolated static func restoresUnplacedParkingOverlay(forRemoteStatus status: String) -> Bool {
        status == "review" || status == "needs_more_evidence"
    }

    /// Local-only Unplaced has no remote row. Vault delete is the durable
    /// mutation and must succeed before the UI reports the reject/archive.
    /// Remote-backed Unplaced still has an active server row: keep the
    /// overlay until that reject/archive commits.
    private func removeLocalOnlyUnplacedBeforeDecision(_ candidate: PlaceReviewCandidate) throws {
        guard candidate.isUnplacedInbox else { return }
        guard !Self.hasRemoteDecisionLink(candidate) else { return }
        try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
    }

    /// After Keep Source Only commits on a remote-backed park, drop the
    /// overlay so refresh cannot restore Unplaced onto the source_only row.
    /// Local-only parked source-only keeps its overlay via the vault
    /// decision writer.
    private func clearRemoteBackedUnplacedOverlayAfterDecision(_ candidate: PlaceReviewCandidate) throws {
        guard candidate.isUnplacedInbox, Self.hasRemoteDecisionLink(candidate) else { return }
        try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
    }

    /// After a remote confirm succeeds, Unplaced vault delete is durable
    /// cleanup. Swallowing it leaves a parked row that can reappear in
    /// Review and be confirmed twice. Ordinary review rows stay
    /// best-effort so a vault write cannot roll back an accepted stamp.
    private func removeReviewCandidateAfterRemoteConfirm(_ candidate: PlaceReviewCandidate) throws {
        if candidate.isUnplacedInbox {
            try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
        } else {
            try? saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
        }
    }

    /// After a server-accepted reject/archive, keep ordinary review cleanup
    /// best-effort so a vault write cannot roll that decision back.
    /// Local-only Unplaced was already deleted. Remote-backed Unplaced
    /// waits until this point so a failed remote request keeps the overlay.
    private func removeReviewCandidateFromVaultAfterDecision(_ candidate: PlaceReviewCandidate) throws {
        if candidate.isUnplacedInbox {
            guard Self.hasRemoteDecisionLink(candidate) else { return }
            try saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
            return
        }
        try? saveLocalVaultService.removeReviewCandidate(candidate.id, ownerSubject: candidate.ownerSubject)
    }

    func removeParkedUnplacedInboxItem(_ place: Place) throws {
        try saveLocalVaultService.removeReviewCandidate(
            place.id,
            ownerSubject: authService.currentUserId
        )
        reviewCandidates.removeAll { $0.id == place.id }
        if selectedReviewCandidate?.id == place.id {
            selectedReviewCandidate = nil
        }
    }

    @discardableResult
    private func mirrorToLocalVault(_ candidate: PendingReviewCandidate) -> UUID? {
        do {
            var stamped = candidate
            if stamped.ownerSubject == nil {
                stamped.ownerSubject = authService.currentUserId
            }
            return try saveLocalVaultService.saveReviewCandidate(
                stamped,
                recordID: stamped.localVaultRecordID
            ).id
        } catch {
            print("MapViewModel: failed to mirror pending candidate to local vault: \(error)")
            return nil
        }
    }

    private func mirrorToLocalVault(_ candidate: PlaceReviewCandidate) {
        do {
            var stamped = candidate
            if stamped.ownerSubject == nil {
                stamped.ownerSubject = authService.currentUserId
            }
            _ = try saveLocalVaultService.saveReviewCandidate(stamped)
        } catch {
            print("MapViewModel: failed to mirror review candidate to local vault: \(error)")
        }
    }

    private func mirrorToLocalVault(
        _ place: Place,
        startedBy userId: String?,
        generation: Int
    ) throws {
        guard authService.currentUserId == userId, authService.sessionGeneration == generation else {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
        do {
            _ = try saveLocalVaultService.saveConfirmedPlace(place, ownerSubject: userId)
        } catch {
            print("MapViewModel: failed to mirror confirmed place to local vault: \(error)")
        }
    }

    private func updateCollaborativeList(
        _ listID: UUID,
        update: (inout SaveCollaborativeList) -> Void
    ) throws {
        guard let index = collaborativeLists.firstIndex(where: { $0.id == listID }) else {
            throw SaveCollaborativeListError.listNotFound
        }
        guard collaborativeLists[index].canEdit else {
            throw SaveCollaborativeListError.viewerCannotEdit
        }
        update(&collaborativeLists[index])
        collaborativeLists.sort { $0.updatedAt > $1.updatedAt }
        persistCollaborativeLists()
    }

    private func persistCollaborativeLists() {
        collaborativeListStore.save(collaborativeLists)
    }

    private func revealImportedPlaces(
        _ importedPlaces: [Place],
        source: String = "map_stamp",
        notifyInteractiveFirstSave: Bool = true
    ) {
        guard let first = importedPlaces.first else { return }
        focusSavedPlace(first, extraCount: importedPlaces.count - 1)
        syncSavedPlaceLimitCache()
        recordFirstPlaceSavedFunnelEventIfNeeded(
            source: source,
            notifyInteractiveFirstSave: notifyInteractiveFirstSave
        )
        SaveAppStoreReviewPrompt.shared.requestIfEligible(
            for: .confirmedMapStamp(totalConfirmedPlaces: places.count),
            isReviewerDemo: authService.isReviewerDemo
        )
    }

    private func recordFirstPlaceSavedFunnelEventIfNeeded(
        source: String,
        notifyInteractiveFirstSave: Bool = true
    ) {
        guard !authService.isReviewerDemo else { return }
        let previousCount = highestKnownSavedPlaceCount
        let currentCount = places.count
        highestKnownSavedPlaceCount = max(highestKnownSavedPlaceCount, currentCount)
        SaveFunnelAnalytics.shared.track(
            .firstPlaceSaved(source: source),
            accountID: authService.currentUserId
        )
        // Never emit the onboarding first-save paywall signal until the active session's
        // existing saved collection is authoritatively loaded (prevents pre-load/failed-load
        // saves such as Clip handoffs from misclassifying returning accounts as 0 -> 1).
        guard notifyInteractiveFirstSave, isSavedCollectionReady else { return }
        NotificationCenter.default.post(
            name: SaveFirstPlaceSavedNotification.didConfirmPlace,
            object: SaveFirstPlaceSavedNotification.Payload(
                savedPlaceCount: currentCount,
                previousSavedPlaceCount: previousCount,
                ownerSubject: authService.currentUserId,
                sessionGeneration: authService.sessionGeneration
            )
        )
    }

    private func focusSavedPlace(_ place: Place, extraCount: Int = 0, showStampMoment: Bool = true) {
        activeFilter = nil
        selectedCategories.removeAll()
        selectedIntentFilters.removeAll()
        nearbyFilterAnchor = nil
        selectionIsCameraOnly = true
        selectedPlace = place
        selectedSocialPlace = nil
        selectedMapCandidate = nil
        selectedReviewCandidate = nil
        if place.isMapKitMappable {
            cameraPosition = .region(MKCoordinateRegion(
                center: place.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
            ))
        }
        if showStampMoment {
            stampMoment = SaveStampMoment(
                title: place.name,
                category: place.category,
                extraCount: extraCount
            )
        }
    }

    private func existingSavedPlace(matching place: Place) -> Place? {
        savedPlaceLookupIndex.firstMatch(for: place)
    }

    func existingSavedPlace(matching match: PlaceProviderMatch) -> Place? {
        savedPlaceLookupIndex.firstMatch(for: match.asMatchingPlace())
    }

    func existingSavedPlace(matching candidate: SaveMapCandidate) -> Place? {
        savedPlaceLookupIndex.firstMatch(for: candidate.asMatchingPlace())
    }

    /// Resolves an inline Review candidate match that already exists in `places`:
    /// merges the clue evidence onto the existing place, retires the Review clue,
    /// focuses the existing place, and returns it without throwing a duplicate error.
    /// Returns `nil` (preserving restored correction state and `correctionDrawerError`)
    /// when retiring the active Review clue fails or is blocked by an active operation.
    @discardableResult
    func openExistingPlace(
        _ existing: Place,
        retiringReviewCandidate reviewCandidate: PlaceReviewCandidate?
    ) async -> Place? {
        guard let reviewCandidate,
              reviewCandidates.contains(where: { $0.id == reviewCandidate.id }) else {
            focusSavedPlace(existing, showStampMoment: false)
            return places.first(where: { $0.id == existing.id }) ?? existing
        }
        guard !isResolvingExactSearchClue,
              exactSearchRollbackLockPlaceID == nil || exactSearchResolution?.clue.id == reviewCandidate.id else {
            return nil
        }
        beginExactSearchResolution(for: reviewCandidate)
        if let resolved = await chooseSavedStampFromExactSearch(existing) {
            return resolved
        }
        // Preserve restored correction state and `correctionDrawerError` so callers
        // do not navigate as if clue retirement succeeded.
        return nil
    }

    private func mapCandidateMatchesStamp(_ candidate: SaveMapCandidate, _ stamp: Place) -> Bool {
        stamp.matches(candidate.asMatchingPlace())
    }

    private func completeReferralHandoffIfNeeded() async {
        guard let handoff = referralHandoffStore.load(),
              authService.currentUserId != nil
        else { return }

        do {
            try await supabaseService.followProfile(
                referralCode: handoff.referralCode,
                lens: handoff.lens,
                source: .appClipHandoff
            )
            referralHandoffStore.clear()
            socialLens = handoff.lens
        } catch {
            print("MapViewModel: failed to complete referral follow: \(error)")
        }
    }

    func followReferral(_ rawValue: String) async throws {
        guard authService.currentUserId != nil else {
            throw SupabaseError.notAuthenticated
        }
        guard let target = SaveReferralLink.target(from: rawValue), target.isValid else {
            throw SupabaseError.recordNotFound
        }

        try await supabaseService.followProfile(target: target, source: .manual)
        socialLens = target.lens
        await refreshFollowedFriends(query: followedFriendsQuery, force: true)
        await refreshSocialSignals()
    }

    func refreshFollowedFriends(query: String? = nil, force: Bool = false) async {
        let normalizedQuery = Self.normalizedFollowedFriendsQuery(query ?? followedFriendsQuery)
        guard force || !hasLoadedFollowedFriends || normalizedQuery != followedFriendsQuery else { return }
        guard let requestedUserId = authService.currentUserId else {
            resetFollowedFriendsState(query: normalizedQuery)
            return
        }

        let requestGeneration = UUID()
        followedFriendsRequestGeneration = requestGeneration
        if normalizedQuery != followedFriendsQuery {
            followedFriends = []
            followedFriendsCursor = nil
            hasMoreFollowedFriends = false
        }
        followedFriendsQuery = normalizedQuery
        isLoadingFollowedFriends = true
        isLoadingMoreFollowedFriends = false
        followedFriendsLoadFailed = false
        followedFriendsLoadMoreFailed = false

        do {
            let page = try await supabaseService.fetchFollowedFriends(
                query: normalizedQuery,
                cursor: nil,
                limit: followedFriendsPageSize
            )
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            guard authService.currentUserId == requestedUserId else {
                resetFollowedFriendsState(query: normalizedQuery)
                await refreshFollowedFriends(query: normalizedQuery, force: true)
                return
            }
            followedFriends = Self.uniqueFollowedFriends(page.items)
            followedFriendsCursor = page.nextCursor
            hasMoreFollowedFriends = page.nextCursor != nil
            hasLoadedFollowedFriends = true
            isLoadingFollowedFriends = false
        } catch is CancellationError {
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            isLoadingFollowedFriends = false
        } catch {
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            guard authService.currentUserId == requestedUserId else {
                resetFollowedFriendsState(query: normalizedQuery)
                await refreshFollowedFriends(query: normalizedQuery, force: true)
                return
            }
            followedFriendsLoadFailed = true
            hasLoadedFollowedFriends = true
            isLoadingFollowedFriends = false
            print("MapViewModel: failed to refresh followed friends: \(error)")
        }
    }

    func loadMoreFollowedFriends() async {
        guard hasMoreFollowedFriends,
              let cursor = followedFriendsCursor,
              !isLoadingFollowedFriends,
              !isLoadingMoreFollowedFriends,
              let requestedUserId = authService.currentUserId else { return }

        let requestGeneration = followedFriendsRequestGeneration
        let requestedQuery = followedFriendsQuery
        isLoadingMoreFollowedFriends = true
        followedFriendsLoadMoreFailed = false

        do {
            let page = try await supabaseService.fetchFollowedFriends(
                query: requestedQuery,
                cursor: cursor,
                limit: followedFriendsPageSize
            )
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            guard authService.currentUserId == requestedUserId,
                  followedFriendsQuery == requestedQuery else {
                resetFollowedFriendsState(query: requestedQuery)
                await refreshFollowedFriends(query: requestedQuery, force: true)
                return
            }
            followedFriends = Self.uniqueFollowedFriends(followedFriends + page.items)
            followedFriendsCursor = page.nextCursor
            hasMoreFollowedFriends = page.nextCursor != nil
            isLoadingMoreFollowedFriends = false
        } catch is CancellationError {
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            isLoadingMoreFollowedFriends = false
        } catch {
            guard followedFriendsRequestGeneration == requestGeneration else { return }
            guard authService.currentUserId == requestedUserId else {
                resetFollowedFriendsState(query: requestedQuery)
                await refreshFollowedFriends(query: requestedQuery, force: true)
                return
            }
            followedFriendsLoadMoreFailed = true
            isLoadingMoreFollowedFriends = false
            print("MapViewModel: failed to load more followed friends: \(error)")
        }
    }

    func unfollowFriend(_ friend: SaveFollowedFriend) async throws {
        guard let requestedUserId = authService.currentUserId else {
            throw SupabaseError.notAuthenticated
        }
        try await supabaseService.unfollowProfile(followId: friend.id)
        guard authService.currentUserId == requestedUserId else {
            resetFollowedFriendsState(query: followedFriendsQuery)
            throw SupabaseError.notAuthenticated
        }

        followedFriends.removeAll { $0.id == friend.id }
        socialPlaces = []
        await refreshFollowedFriends(query: followedFriendsQuery, force: true)
        await refreshSocialSignals()
    }

    private func resetFollowedFriendsState(query: String) {
        followedFriendsRequestGeneration = UUID()
        followedFriendsQuery = query
        followedFriends = []
        followedFriendsCursor = nil
        hasMoreFollowedFriends = false
        isLoadingFollowedFriends = false
        isLoadingMoreFollowedFriends = false
        followedFriendsLoadFailed = false
        followedFriendsLoadMoreFailed = false
        hasLoadedFollowedFriends = false
    }

    private static func normalizedFollowedFriendsQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func uniqueFollowedFriends(_ friends: [SaveFollowedFriend]) -> [SaveFollowedFriend] {
        var seen = Set<String>()
        return friends.filter { seen.insert($0.id).inserted }
    }

    private func refreshSocialSignals(
        expectedSession: (owner: String, generation: Int)? = nil,
        isCurrentRequest: (() -> Bool)? = nil
    ) async {
        func sessionIsCurrent() -> Bool {
            guard let expectedSession else { return true }
            return !Task.isCancelled && authService.currentUserId == expectedSession.owner
                && authService.sessionGeneration == expectedSession.generation
                && (isCurrentRequest?() ?? true)
        }
        guard sessionIsCurrent() else { return }
        guard authService.currentUserId != nil else {
            socialPlaces = []
            return
        }

        do {
            let signals = try await supabaseService.fetchSocialSignals(lens: socialLens)
            guard sessionIsCurrent() else { return }
            async let preferences = fetchOriginPreferences()
            async let outcomes = fetchOriginOutcomes()
            let savedPlacesForRanking = places
            let unsavedSignals = signals.filter { seed in
                !savedPlacesForRanking.contains { saved in
                    saved.matchesMapFeature(title: seed.name, coordinate: seed.coordinate) ||
                        saved.name.localizedCaseInsensitiveCompare(seed.name) == .orderedSame
                }
            }
            let loadedPreferences = await preferences
            let loadedOutcomes = await outcomes
            guard sessionIsCurrent() else { return }
            socialPlaces = SaveOriginPersonalization.rank(
                candidates: unsavedSignals,
                savedPlaces: savedPlacesForRanking,
                preferences: loadedPreferences,
                outcomes: loadedOutcomes
            )
        } catch {
            guard sessionIsCurrent() else { return }
            print("MapViewModel: failed to refresh social signals: \(error)")
            socialPlaces = socialPlaces.filter { seed in
                !places.contains { saved in
                    saved.matchesMapFeature(title: seed.name, coordinate: seed.coordinate) ||
                        saved.name.localizedCaseInsensitiveCompare(seed.name) == .orderedSame
                }
            }
        }
    }

    private func fetchOriginPreferences() async -> [SaveMemoryPreference] {
        do {
            return try await supabaseService.fetchMemoryPreferences()
        } catch {
            print("MapViewModel: failed to fetch Origin preferences: \(error)")
            return []
        }
    }

    private func fetchOriginOutcomes() async -> [SaveRecommendationOutcome] {
        do {
            return try await supabaseService.fetchRecommendationOutcomes()
        } catch {
            print("MapViewModel: failed to fetch Origin outcomes: \(error)")
            return []
        }
    }

    private func recordOriginSaveOutcomeBestEffort(for place: Place) async {
        do {
            try await recordOriginOutcome(.useful, for: place)
        } catch {
            // Saving the Map Stamp is the primary user action and already
            // contributes category/area taste even if this auxiliary receipt fails.
            print("MapViewModel: failed to record Origin save outcome: \(error)")
        }
    }

    private func recordOriginOutcome(
        _ label: SaveOriginOutcomeLabel,
        for place: Place
    ) async throws {
        guard usesRemotePersistence else { return }
        try await supabaseService.recordRecommendationOutcome(SaveRecommendationOutcomeDraft(
            recommendationId: SaveOriginPersonalization.recommendationID(for: place.id),
            labels: [label.rawValue],
            labelSource: "explicit_user"
        ))
    }

    func refreshMapCandidates(
        near coordinate: CLLocationCoordinate2D? = nil,
        span: MKCoordinateSpan? = nil,
        categories: Set<PlaceCategory> = []
    ) async {
        guard !isLoadingMapCandidates else { return }
        let searchGeneration = beginMapCandidateSearch()
        dropExactSearchResolutionUnlessLocked()
        let requestedCenter = coordinate.flatMap { MapSearchGeography.isTrustworthyCoordinate($0) ? $0 : nil }
        guard let searchCenter = requestedCenter ?? genericSearchAnchor()?.center else {
            mapSearchNeedsLocationHint = true
            mapCandidates = []
            return
        }
        let searchSpan = span ?? genericSearchAnchor()?.span ?? MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.035)
        lastSearchAnchor = searchCenter
        mapSearchNeedsLocationHint = false
        isLoadingMapCandidates = true
        defer { isLoadingMapCandidates = false }

        let candidates = await mapCandidateSearchService.searchCandidates(
            near: searchCenter,
            span: searchSpan,
            excluding: places,
            categories: categories
        )
        guard mapCandidateSearchGeneration == searchGeneration else { return }
        publishMapCandidates(candidates, focusingCamera: false)
        if let selectedMapCandidate, !mapCandidates.contains(where: { $0.id == selectedMapCandidate.id }) {
            self.selectedMapCandidate = nil
        }
    }

    /// Plain map search bypasses assistant intent routing.
    /// Only the Review exact-refine flow may retain its clue-resolution link.
    func searchMapPlaces(
        _ query: String,
        preservesExactSearchClue: Bool = false
    ) async {
        let generation = beginMapCandidateSearch()
        let preservedResolution = preservesExactSearchClue ? liveExactSearchResolution : nil
        if !preservesExactSearchClue {
            dropExactSearchResolutionUnlessLocked()
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            mapCandidates = []
            mapSearchNeedsLocationHint = false
            isLoadingMapCandidates = false
            return
        }
        isLoadingMapCandidates = true
        defer {
            if mapCandidateSearchGeneration == generation { isLoadingMapCandidates = false }
        }

        let destination = explicitDestinationPolicy(for: trimmed)
        let anchor = genericSearchAnchor()
        let searchCenter: CLLocationCoordinate2D?
        let searchSpan: MKCoordinateSpan?
        switch destination {
        case .namedArea, .exactPlace:
            searchCenter = destination == .namedArea ? nil : anchor?.center
            searchSpan = destination == .namedArea ? nil : (anchor?.span ?? MapSearchGeography.defaultSearchSpan)
            lastSearchAnchor = searchCenter
            mapSearchNeedsLocationHint = false
        case .generic:
            guard let anchor else {
                mapCandidates = []
                selectedMapCandidate = nil
                mapSearchNeedsLocationHint = true
                return
            }
            searchCenter = anchor.center
            searchSpan = anchor.span
            lastSearchAnchor = anchor.center
            mapSearchNeedsLocationHint = false
        }

        let candidates = await mapCandidateSearchService.searchCandidates(
            matching: trimmed,
            near: searchCenter,
            span: searchSpan,
            excluding: places
        )
        guard !Task.isCancelled, mapCandidateSearchGeneration == generation else { return }
        let published = destination == .generic
            ? locallyRelevantCandidates(candidates, around: searchCenter)
            : sanitizedMapCandidates(candidates)
        publishMapCandidates(published, focusingCamera: true, alreadySanitized: true)
        if let preservedResolution {
            exactSearchResolution = preservedResolution.attaching(candidateIDs: Set(mapCandidates.map(\.id)))
        }
    }

    func prepareMapCandidatesForDrawerQuery(
        _ query: String,
        preservesExactSearchClue: Bool = false
    ) async -> MapCandidateSearchResult {
        let searchGeneration = beginMapCandidateSearch()
        let preservedResolution = preservesExactSearchClue ? liveExactSearchResolution : nil
        if !preservesExactSearchClue {
            dropExactSearchResolutionUnlessLocked()
        }
        guard saveSearchController.shouldPrepareMapCandidates(for: query) else {
            mapCandidates = []
            selectedMapCandidate = nil
            mapSearchNeedsLocationHint = false
            return .current([])
        }

        let destination = explicitDestinationPolicy(for: query)
        let anchor = genericSearchAnchor()
        let searchCenter: CLLocationCoordinate2D?
        if destination == .namedArea {
            searchCenter = nil
            lastSearchAnchor = nil
            mapSearchNeedsLocationHint = false
        } else if let anchor {
            searchCenter = anchor.center
            lastSearchAnchor = anchor.center
            mapSearchNeedsLocationHint = false
        } else if destination == .exactPlace {
            searchCenter = nil
            lastSearchAnchor = nil
            mapSearchNeedsLocationHint = false
        } else {
            mapCandidates = []
            selectedMapCandidate = nil
            mapSearchNeedsLocationHint = true
            return .current([])
        }

        if let exactQuery = saveSearchController.exactMapCandidateQuery(for: query) {
            let candidates = await mapCandidateSearchService.searchCandidates(
                matching: exactQuery,
                near: searchCenter,
                span: searchCenter == nil ? nil : anchor?.span,
                excluding: places
            )
            guard mapCandidateSearchGeneration == searchGeneration else { return .superseded }
            return finishPreparedSearch(
                candidates,
                generation: searchGeneration,
                preservedResolution: preservedResolution,
                focusingCamera: true
            )
        }

        if let specialtyQuery = saveSearchController.specialtyMapCandidateQuery(for: query) {
            let candidates = await mapCandidateSearchService.searchCandidates(
                matching: specialtyQuery,
                near: searchCenter,
                span: anchor?.span ?? MapSearchGeography.defaultSearchSpan,
                excluding: places
            )
            guard mapCandidateSearchGeneration == searchGeneration else { return .superseded }
            return finishPreparedSearch(
                locallyRelevantCandidates(candidates, around: searchCenter),
                generation: searchGeneration,
                preservedResolution: preservedResolution,
                focusingCamera: true,
                alreadySanitized: true
            )
        }
        let categories = saveSearchController.mapCandidateCategories(for: query)
        if !categories.isEmpty {
            selectedCategories = categories
            activeFilter = nil
        }
        if destination == .namedArea {
            let candidates = await mapCandidateSearchService.searchCandidates(
                matching: query,
                near: nil,
                span: nil,
                excluding: places
            )
            guard mapCandidateSearchGeneration == searchGeneration else { return .superseded }
            let filtered = sanitizedMapCandidates(candidates).filter { candidate in
                guard !categories.isEmpty else { return true }
                guard let category = candidate.category else { return false }
                return categories.contains(category)
            }
            return finishPreparedSearch(
                filtered,
                generation: searchGeneration,
                preservedResolution: preservedResolution,
                focusingCamera: true,
                alreadySanitized: true
            )
        }
        guard let categoryCenter = searchCenter else {
            mapCandidates = []
            selectedMapCandidate = nil
            mapSearchNeedsLocationHint = true
            return .current([])
        }
        let candidates = await mapCandidateSearchService.searchCandidates(
            near: categoryCenter,
            span: anchor?.span ?? MapSearchGeography.defaultSearchSpan,
            excluding: places,
            categories: categories
        )
        guard mapCandidateSearchGeneration == searchGeneration else { return .superseded }
        var filtered = sanitizedMapCandidates(candidates)
        if !categories.isEmpty {
            filtered = filtered.filter { candidate in
                guard let category = candidate.category else { return false }
                return categories.contains(category)
            }
        }
        return finishPreparedSearch(
            locallyRelevantCandidates(filtered, around: categoryCenter),
            generation: searchGeneration,
            preservedResolution: preservedResolution,
            focusingCamera: true,
            alreadySanitized: true
        )
    }

    func consumeReviewFocusOnlySelection() -> Bool {
        guard suppressNextReviewDetailPresentation else { return false }
        suppressNextReviewDetailPresentation = false
        return true
    }

    /// Focus a Review candidate that already has trustworthy coordinates.
    /// Does not start a provider search or save.
    @discardableResult
    func focusReviewCandidateOnMap(_ candidate: PlaceReviewCandidate) -> Bool {
        guard candidate.status != "source_only",
              candidate.hasReliableCoordinates,
              let latitude = candidate.latitude,
              let longitude = candidate.longitude
        else { return false }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard MapSearchGeography.isTrustworthyCoordinate(coordinate) else { return false }
        let willChangeSelection = selectedReviewCandidate != candidate
        selectReviewCandidate(candidate)
        suppressNextReviewDetailPresentation = willChangeSelection
        focusedReviewCandidateID = candidate.id
        focusedReviewCandidateNonce = UUID()
        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        )
        cameraPosition = .region(region)
        visibleMapRegion = region
        lastSearchAnchor = coordinate
        return true
    }

    func updateVisibleMapRegion(_ region: MKCoordinateRegion) {
        guard MapSearchGeography.isTrustworthyRegion(region) else { return }
        visibleMapRegion = region
    }

    func attachExactSearchResults(_ candidates: [SaveMapCandidate]) {
        guard let resolution = liveExactSearchResolution else { return }
        exactSearchResolution = resolution.attaching(
            candidateIDs: Set(sanitizedMapCandidates(candidates).map(\.id))
        )
    }

    /// Drawer searches (including "Find exact place" on a Review clue) drop
    /// their result pins on the map; without moving the camera the user never
    /// sees them. Fit a local cluster so outliers and dateline pairs cannot
    /// drag the camera across a continent.
    private func focusCameraOnMapCandidates(_ candidates: [SaveMapCandidate]) {
        let coordinates = sanitizedMapCandidates(candidates).map(\.coordinate)
        guard let region = MapSearchGeography.cameraRegion(
            for: coordinates,
            around: lastSearchAnchor
        ) else { return }
        cameraPosition = .region(region)
        visibleMapRegion = region
    }

    private func genericSearchAnchor() -> (center: CLLocationCoordinate2D, span: MKCoordinateSpan)? {
        MapSearchGeography.genericSearchAnchor(
            visibleRegion: visibleMapRegion,
            currentLocation: knownCurrentLocationCoordinate()
        )
    }

    private func knownCurrentLocationCoordinate() -> CLLocationCoordinate2D? {
        guard let coordinate = locationService.currentLocation?.coordinate,
              MapSearchGeography.isTrustworthyCoordinate(coordinate)
        else { return nil }
        return coordinate
    }

    private func explicitDestinationPolicy(for query: String) -> MapSearchDestinationPolicy {
        let intent = saveSearchIntentParser.parse(query)
        if case .namedArea = intent?.locationMode {
            return .namedArea
        }
        // Venue/address refinements may have no category intent at all.
        // Preserve explicit current-location intent when the parser found one.
        if intent == nil,
           SaveSearchIntentParser.namedArea(in: " " + SaveSearchIntentParser.normalize(query)) != nil {
            return .namedArea
        }
        if saveSearchController.exactMapCandidateQuery(for: query) != nil {
            return .exactPlace
        }
        return .generic
    }

    private func sanitizedMapCandidates(_ candidates: [SaveMapCandidate]) -> [SaveMapCandidate] {
        candidates.filter(\.hasTrustworthyCoordinate)
    }

    private func locallyRelevantCandidates(
        _ candidates: [SaveMapCandidate],
        around anchor: CLLocationCoordinate2D?
    ) -> [SaveMapCandidate] {
        let valid = sanitizedMapCandidates(candidates)
        guard let anchor, MapSearchGeography.isTrustworthyCoordinate(anchor) else { return valid }
        let local = valid.filter {
            MapSearchGeography.distanceMeters(from: anchor, to: $0.coordinate)
                <= MapSearchGeography.localClusterRadiusMeters
        }
        return local
    }

    private func publishMapCandidates(
        _ candidates: [SaveMapCandidate],
        focusingCamera: Bool,
        alreadySanitized: Bool = false
    ) {
        mapCandidates = alreadySanitized ? candidates : sanitizedMapCandidates(candidates)
        selectedMapCandidate = nil
        if focusingCamera {
            if mapCandidates.isEmpty {
                return
            }
            focusCameraOnMapCandidates(mapCandidates)
        }
    }

    private func finishPreparedSearch(
        _ candidates: [SaveMapCandidate],
        generation: UUID,
        preservedResolution: ExactSearchResolution?,
        focusingCamera: Bool,
        alreadySanitized: Bool = false
    ) -> MapCandidateSearchResult {
        guard mapCandidateSearchGeneration == generation else { return .superseded }
        let published = alreadySanitized ? candidates.filter(\.hasTrustworthyCoordinate) : sanitizedMapCandidates(candidates)
        mapCandidates = published
        selectedMapCandidate = nil
        if focusingCamera, !published.isEmpty {
            focusCameraOnMapCandidates(published)
        }
        if let preservedResolution {
            exactSearchResolution = preservedResolution.attaching(candidateIDs: Set(published.map(\.id)))
        }
        return .current(published)
    }

    /// True exactly once after a save/import focused the map; resets on read.
    func consumeCameraOnlySelection() -> Bool {
        defer { selectionIsCameraOnly = false }
        return selectionIsCameraOnly
    }

    /// Explicit saved-place handoff leaves a previous itinerary and focuses
    /// the requested stamp, including when that stamp was already selected.
    func showSavedPlaceOnMap(_ place: Place) {
        clearRoute()
        activeFilter = nil
        selectPlace(place)
        guard place.isMapKitMappable else { return }
        cameraPosition = .region(MKCoordinateRegion(
            center: place.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
        ))
    }

    func selectPlace(_ place: Place) {
        selectionIsCameraOnly = false
        selectedPlace = place
        selectedReviewCandidate = nil
        selectedMapCandidate = nil
        selectedSocialPlace = nil
        selectedMapFeature = nil
        guard PlaceBusinessEnricher.needsEnrichment(place) else { return }
        Task {
            await enrichSelectedPlacePhoto(place)
        }
    }

    /// Visible Home cards request missing or exhausted galleries. Queue one
    /// provider refresh per place per session, including rows beyond the first six.
    func refreshHomePlacePhoto(id: UUID) async {
        guard homePhotoEnrichmentAttemptedPlaceIDs.insert(id).inserted else { return }
        let userID = authService.currentUserId
        let generation = authService.sessionGeneration
        let previous = homePhotoEnrichmentTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.authService.currentUserId == userID,
                  let place = self.places.first(where: { $0.id == id }),
                  let enriched = await PlaceBusinessEnricher.enrich(place, service: self.googlePlacesService, refreshPhotos: true),
                  self.authService.currentUserId == userID,
                  let index = self.places.firstIndex(where: { $0.id == id }) else { return }
            // Preserve edits made while provider details were in flight.
            guard self.places[index].name == place.name,
                  self.places[index].address == place.address,
                  self.places[index].latitude == place.latitude,
                  self.places[index].longitude == place.longitude else { return }
            self.places[index].businessPhotoUrls = enriched.businessPhotoUrls
            if self.places[index].googlePlaceId == place.googlePlaceId {
                self.places[index].googlePlaceId = enriched.googlePlaceId
            }
            self.places[index].googleRating = self.places[index].googleRating ?? enriched.googleRating
            self.places[index].priceRange = self.places[index].priceRange ?? enriched.priceRange
            self.places[index].openingHours = enriched.openingHours ?? self.places[index].openingHours
            self.places[index].weekdayHours = enriched.weekdayHours ?? self.places[index].weekdayHours
            self.places[index].openingPeriods = enriched.openingPeriods ?? self.places[index].openingPeriods
            self.places[index].reservable = self.places[index].reservable ?? enriched.reservable
            self.places[index].bookingUrl = self.places[index].bookingUrl ?? enriched.bookingUrl
            self.places[index].bookingProvider = self.places[index].bookingProvider ?? enriched.bookingProvider
            self.places[index].hoursRefreshedAt = enriched.hoursRefreshedAt ?? self.places[index].hoursRefreshedAt
            self.places[index].enrichedAt = enriched.enrichedAt ?? self.places[index].enrichedAt
            let updated = self.places[index]
            if self.selectedPlace?.id == id { self.selectedPlace = updated }
            guard self.usesRemotePersistence else {
                try? self.mirrorToLocalVault(updated, startedBy: userID, generation: generation)
                return
            }
            do {
                try await self.supabaseService.updatePlace(updated, previous: place)
                try? self.mirrorToLocalVault(updated, startedBy: userID, generation: generation)
            } catch {
                if let current = self.places.firstIndex(where: { $0.id == id }) {
                    self.places[current] = place
                    if self.selectedPlace?.id == id { self.selectedPlace = place }
                }
                print("MapViewModel: failed to sync Home photo: \(error)")
            }
        }
        homePhotoEnrichmentTask = task
        await task.value
    }

    private func enrichSelectedPlacePhoto(_ place: Place) async {
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        guard let updatedPlace = await PlaceBusinessEnricher.enrich(
            place,
            service: googlePlacesService
        ) else { return }
        guard selectedPlace?.id == place.id,
              authService.currentUserId == owner,
              authService.sessionGeneration == generation else { return }
        let latest = places.first(where: { $0.id == place.id }) ?? selectedPlace ?? place
        // Preserve check-in and other edits made while provider details were in flight.
        guard latest.name == place.name,
              latest.address == place.address,
              latest.latitude == place.latitude,
              latest.longitude == place.longitude else { return }
        var merged = latest
        merged.businessPhotoUrls = updatedPlace.businessPhotoUrls
        if merged.googlePlaceId == place.googlePlaceId {
            merged.googlePlaceId = updatedPlace.googlePlaceId
        }
        merged.googleRating = merged.googleRating ?? updatedPlace.googleRating
        merged.priceRange = merged.priceRange ?? updatedPlace.priceRange
        merged.openingHours = updatedPlace.openingHours ?? merged.openingHours
        merged.weekdayHours = updatedPlace.weekdayHours ?? merged.weekdayHours
        merged.openingPeriods = updatedPlace.openingPeriods ?? merged.openingPeriods
        merged.reservable = merged.reservable ?? updatedPlace.reservable
        merged.bookingUrl = merged.bookingUrl ?? updatedPlace.bookingUrl
        merged.bookingProvider = merged.bookingProvider ?? updatedPlace.bookingProvider
        merged.hoursRefreshedAt = updatedPlace.hoursRefreshedAt ?? merged.hoursRefreshedAt
        merged.enrichedAt = updatedPlace.enrichedAt ?? merged.enrichedAt

        selectedPlace = merged
        if let index = places.firstIndex(where: { $0.id == place.id }) {
            places[index] = merged
        }
        try? mirrorToLocalVault(merged, startedBy: owner, generation: generation)

        guard usesRemotePersistence else { return }
        do {
            // updatePlace PATCHes the existing row; the create endpoint is a
            // plain insert and 500s on the duplicate id, which silently kept
            // enriched photos from ever persisting.
            try await supabaseService.updatePlace(merged, previous: latest)
            try? mirrorToLocalVault(merged, startedBy: owner, generation: generation)
        } catch {
            selectedPlace = place
            if let index = places.firstIndex(where: { $0.id == place.id }) {
                places[index] = place
            }
            print("MapViewModel: failed to sync business photo for \(place.name): \(error)")
        }
    }

    func selectReviewCandidate(_ candidate: PlaceReviewCandidate) {
        suppressNextReviewDetailPresentation = false
        selectedReviewCandidate = candidate
        selectedPlace = nil
        selectedMapCandidate = nil
        selectedSocialPlace = nil
        selectedMapFeature = nil
    }

    func selectMapCandidate(_ candidate: SaveMapCandidate) {
        selectedMapCandidate = candidate
        selectedPlace = nil
        selectedReviewCandidate = nil
        selectedSocialPlace = nil
        selectedMapFeature = nil
        let coordinate = CLLocationCoordinate2D(
            latitude: candidate.latitude,
            longitude: candidate.longitude
        )
        if SaveChromeNavigation.isTrustworthyMapCoordinate(coordinate) {
            cameraPosition = .region(MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        }
        enrichSelectedMapCandidateAfterSelection(candidate)
    }

    func selectSocialPlace(_ place: Place) {
        selectedSocialPlace = place
        selectedPlace = nil
        selectedReviewCandidate = nil
        selectedMapCandidate = nil
        selectedMapFeature = nil
        if place.isMapKitMappable {
            cameraPosition = .region(MKCoordinateRegion(
                center: place.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        }
    }

    func clearSelectedMapObject() {
        selectedPlace = nil
        selectedReviewCandidate = nil
        selectedMapCandidate = nil
        selectedSocialPlace = nil
        selectedMapFeature = nil
    }

    func clearMapSearchResults(preservesExactSearchClue: Bool = false) {
        _ = beginMapCandidateSearch()
        mapCandidates = []
        selectedMapCandidate = nil
        selectedMapFeature = nil
        selectedCategories = []
        selectedIntentFilters = []
        nearbyFilterAnchor = nil
        activeFilter = nil
        if !preservesExactSearchClue {
            dropExactSearchResolutionUnlessLocked()
        }
        mapSearchNeedsLocationHint = false
        lastSearchAnchor = nil
        clearRoute()
    }

    /// Links the current map-candidate results to the Review clue they came
    /// from, so saving a candidate also retires that clue. Empty IDs are
    /// allowed so a later refine in the same session can attach results.
    func beginExactSearchResolution(for candidate: PlaceReviewCandidate) {
        if let lockPlaceID = exactSearchRollbackLockPlaceID {
            guard exactSearchResolution?.clue.id == candidate.id else { return }
            guard var resolution = exactSearchResolution else { return }
            if resolution.decisionPlan == nil,
               let currentClue = reviewCandidates.first(where: { $0.id == candidate.id }) {
                resolution.clue = currentClue
            }
            exactSearchResolution = resolution.attaching(candidateIDs: Set(mapCandidates.map(\.id)))
            exactSearchRollbackLockPlaceID = lockPlaceID
            exactSearchIntentActive = true
            return
        }
        let currentClue = reviewCandidates.first(where: { $0.id == candidate.id }) ?? candidate
        exactSearchResolution = ExactSearchResolution(
            clue: currentClue,
            candidateIDs: Set(mapCandidates.map(\.id))
        )
        exactSearchIntentActive = true
    }

    var hasActiveExactSearchResolution: Bool { liveExactSearchResolution != nil }
    var activeExactSearchClueID: UUID? { liveExactSearchResolution?.clue.id }

    func dropExactSearchResolutionUnlessLocked() {
        exactSearchIntentActive = false
        guard exactSearchRollbackLockPlaceID == nil else { return }
        exactSearchResolution = nil
    }

    @discardableResult
    private func beginMapCandidateSearch() -> UUID {
        let generation = UUID()
        mapCandidateSearchGeneration = generation
        focusedReviewCandidateID = nil
        return generation
    }

    func selectMapFeature(_ feature: MapFeature?) {
        guard let feature else { return }
        guard feature.kind == .pointOfInterest else {
            selectedMapFeature = nil
            return
        }
        selectMapPOI(
            title: feature.title,
            coordinate: feature.coordinate,
            pointOfInterestCategory: feature.pointOfInterestCategory?.rawValue
        )
    }

    func selectMapPOI(
        title rawTitle: String?,
        coordinate: CLLocationCoordinate2D,
        pointOfInterestCategory: String?
    ) {
        let title = (rawTitle ?? "Map place").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, SaveChromeNavigation.isTrustworthyMapCoordinate(coordinate) else {
            selectedMapFeature = nil
            return
        }

        if let savedPlace = places.first(where: { $0.matchesMapFeature(title: title, coordinate: coordinate) }) {
            selectSavedPlaceFromMapFeature(savedPlace)
            return
        }

        var evidence = ["Apple Maps POI"]
        if let pointOfInterestCategory {
            evidence.append("POI: \(pointOfInterestCategory)")
        }

        let normalized = ChinaCoordinateTransform.wgs84Coordinate(
            fromMapKitLatitude: coordinate.latitude,
            longitude: coordinate.longitude
        )

        let candidate = SaveMapCandidate(
            title: title,
            subtitle: "Selected on map",
            latitude: normalized.latitude,
            longitude: normalized.longitude,
            category: PlaceCategory.inferredMapCategory(
                title: title,
                subtitle: "Selected on map",
                pointOfInterestCategory: pointOfInterestCategory,
                fallback: .attraction
            ),
            sourceURL: appleMapsURL(title: title, coordinate: coordinate),
            sourcePlatform: .other,
            evidence: evidence
        )

        selectedMapCandidate = candidate
        selectedPlace = nil
        selectedReviewCandidate = nil
        selectedSocialPlace = nil
        enrichSelectedMapCandidateAfterSelection(candidate)
    }

    private func selectSavedPlaceFromMapFeature(_ place: Place) {
        selectionIsCameraOnly = false
        selectedPlace = place
        selectedReviewCandidate = nil
        selectedMapCandidate = nil
        selectedSocialPlace = nil
        guard PlaceBusinessEnricher.needsEnrichment(place) else { return }
        Task {
            await enrichSelectedPlacePhoto(place)
        }
    }

    func deletePlace(_ place: Place) async throws {
        let startedBy = authService.currentUserId
        let generation = authService.sessionGeneration
        let previousPlaces = places
        let previousAuthoritativeCount = authoritativeSavedPlaceCount
        let previousAuthoritativeOwner = authoritativeSavedPlaceOwner
        invalidateCorrectionSuggestions(placeIDs: place.savedIDs)
        places.removeAll { $0.id == place.id }
        if selectedPlace?.id == place.id {
            selectedPlace = nil
        }
        activeFilter?.remove(place.id)
        clearRoute()
        syncSavedPlaceLimitCache()

        do {
            var remainingAuthoritativeCount: Int?
            if usesRemotePersistence {
                guard let userID = startedBy else { throw SupabaseError.notAuthenticated }
                try ensureConfirmationSession(userID, generation)
                // The user's Delete action applies to the current displayed
                // venue. Historical aliases in place.savedIDs may now be
                // independent groups after another device edited them apart.
                let remote = try await supabaseService.fetchPlaces(for: userID)
                try ensureConfirmationSession(userID, generation)
                let selectedID = place.id
                let groups = Place.consolidated(remote)
                let selectedGroup = groups.first { $0.savedIDs.contains(selectedID) }
                    ?? groups.first { $0.matches(place) }
                try await SAVEPendingImportSessionScope.$current.withValue((generation, userID)) {
                    try await supabaseService.deletePlaceGroup(selectedGroup?.id ?? selectedID)
                }
                try ensureConfirmationSession(userID, generation)
                // Another device may have added or deleted venues between the
                // pre-delete fetch and this group delete. Re-read the server
                // collection instead of projecting the stale snapshot.
                do {
                    let fresh = try await supabaseService.fetchPlaces(for: userID)
                    try ensureConfirmationSession(userID, generation)
                    remainingAuthoritativeCount = Place.consolidated(fresh).count
                } catch {
                    remainingAuthoritativeCount = nil
                    clearAuthoritativeSavedPlaceCount()
                    SavePlaceLimitHandoff.clearSavedPlaceCount()
                }
            }
            if let userID = startedBy {
                try ensureConfirmationSession(userID, generation)
            }
            try saveLocalVaultService.removeConfirmedPlace(place, belongingTo: startedBy)
            if let remainingAuthoritativeCount, let userID = startedBy {
                rememberAuthoritativeSavedPlaceCount(remainingAuthoritativeCount, owner: userID)
            }
            if remainingAuthoritativeCount != nil || !usesRemotePersistence {
                syncSavedPlaceLimitCache()
            }
        } catch {
            _ = try? saveLocalVaultService.saveConfirmedPlace(place, ownerSubject: startedBy)
            if authService.currentUserId == startedBy,
               authService.sessionGeneration == generation {
                places = previousPlaces
                selectedPlace = place
                authoritativeSavedPlaceCount = previousAuthoritativeCount
                authoritativeSavedPlaceOwner = previousAuthoritativeOwner
                syncSavedPlaceLimitCache()
            }
            throw error
        }
    }

    func updatePlaceVisibility(_ place: Place, visibility: PlaceVisibility) async throws {
        try Task.checkCancellation()
        guard let index = places.firstIndex(where: { $0.id == place.id }) else { return }
        guard let owner = authService.currentUserId else { throw SupabaseError.notAuthenticated }
        let generation = authService.sessionGeneration
        let placeID = place.id
        if let pending = visibilityMutations[placeID], pending.owner == owner, pending.generation == generation {
            // A second optimistic snapshot could contain this request's uncommitted
            // visibility. Reject it before mutation or I/O rather than treating that
            // intermediate value as a rollback baseline if both writes fail.
            throw PlaceVisibilityUpdateError.inProgress
        }
        let previousVisibility = places[index].visibility
        let previousSelectedVisibility = selectedPlace?.id == placeID ? selectedPlace?.visibility : previousVisibility
        let mutationID = UUID()
        visibilityMutations[placeID] = VisibilityMutation(owner: owner, generation: generation, id: mutationID)
        defer {
            if visibilityMutations[placeID]?.id == mutationID {
                visibilityMutations.removeValue(forKey: placeID)
            }
        }
        func requestIsCurrent() -> Bool {
            authService.currentUserId == owner && authService.sessionGeneration == generation
                && visibilityMutations[placeID]?.id == mutationID
        }

        places[index].visibility = visibility
        if selectedPlace?.id == placeID {
            selectedPlace?.visibility = visibility
        }

        var committed = false
        do {
            try await SAVEPendingImportSessionScope.$current.withValue((generation: generation, owner: owner)) {
                try Task.checkCancellation()
                guard requestIsCurrent() else { throw CancellationError() }
                try await supabaseService.updatePlaceVisibility(visibility, for: placeID)
                committed = true
                try Task.checkCancellation()
                guard requestIsCurrent(), places.contains(where: { $0.id == placeID }) else {
                    throw CancellationError()
                }
                await refreshSocialSignals(expectedSession: (owner: owner, generation: generation),
                                           isCurrentRequest: requestIsCurrent)
                try Task.checkCancellation()
                guard requestIsCurrent() else { throw CancellationError() }
            }
        } catch {
            guard requestIsCurrent(), !committed else { throw error }
            // The collection may have been removed, reordered, or edited during
            // suspension. Restore only this request's still-optimistic field.
            if let currentIndex = places.firstIndex(where: { $0.id == placeID }),
               places[currentIndex].visibility == visibility {
                places[currentIndex].visibility = previousVisibility
            }
            if selectedPlace?.id == placeID, selectedPlace?.visibility == visibility {
                selectedPlace?.visibility = previousSelectedVisibility
            }
            throw error
        }
    }


    private func recordPassportFieldActionAfterSavingPlace() {
        SavePassportFieldStreakStore.shared.recordFieldAction()
    }

    func updatePlace(_ place: Place) async throws {
        try Task.checkCancellation()
        guard let index = places.firstIndex(where: { $0.id == place.id }) else { throw CancellationError() }
        let previousPlace = places[index]
        let owner = authService.currentUserId
        let generation = authService.sessionGeneration
        var place = place
        if place.status == .visited, previousPlace.status != .visited, place.visitedAt == nil {
            place.visitedAt = Date()
        }

        places[index] = place
        if selectedPlace?.id == place.id {
            selectedPlace = place
        }

        do {
            if usesRemotePersistence {
                try await supabaseService.updatePlace(place, previous: previousPlace)
                try mirrorToLocalVault(place, startedBy: owner, generation: generation)
            } else {
                _ = try saveLocalVaultService.saveConfirmedPlace(place, ownerSubject: owner)
            }
            guard authService.currentUserId == owner, authService.sessionGeneration == generation else {
                throw ReviewCandidateError.sessionChangedAfterCommit
            }
            if SavePassportFieldStreakStore.countsVisit(previous: previousPlace.status, updated: place.status) {
                SavePassportFieldStreakStore.shared.recordFieldAction()
            }
        } catch {
            guard authService.currentUserId == owner, authService.sessionGeneration == generation else {
                throw error
            }
            if let currentIndex = places.firstIndex(where: { $0.id == place.id }) {
                places[currentIndex] = previousPlace
                if selectedPlace?.id == place.id {
                    selectedPlace = previousPlace
                }
            }
            // 2026-10-23 P2 ruling (B): a PATCH growth refusal keeps the
            // confirmed stamp as the server left it and parks the attempted
            // identity in Unplaced before the saved-50 paywall.
            if error is SavePlaceLimitError {
                try parkPlaceAfterPatchCap(place, startedBy: owner, generation: generation)
            }
            throw error
        }
    }

    /// Park the attempted PATCH identity without colliding with a stamp that
    /// is still confirmed. Failed parking stays retryable and must not open
    /// the paywall.
    private func parkPlaceAfterPatchCap(
        _ place: Place, startedBy owner: String?, generation: Int
    ) throws {
        guard !Task.isCancelled else { throw CancellationError() }
        if let owner {
            try ensureConfirmationSession(owner, generation)
        } else if authService.currentUserId != nil || authService.sessionGeneration != generation {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
        try parkPlaceInUnplacedInbox(place)
    }

    func discoverRelatedSources(
        for place: Place,
        forceRefresh: Bool = false
    ) async throws -> RelatedPlaceSourcePack {
        try await relatedPlaceSourcesService.discoverRelatedSources(
            for: place.id,
            platforms: RelatedSourcePlatform.allCases,
            maxResultsPerPlatform: 3,
            forceRefresh: forceRefresh
        )
    }

    func hydrateSelectedMapCandidateDistance(_ candidate: SaveMapCandidate) async {
        guard candidate.distanceMeters == nil,
              selectedMapCandidate?.id == candidate.id,
              selectedMapCandidate?.distanceMeters == nil else { return }
        guard let location = await mapCandidateDistanceLocationProvider(),
              !Task.isCancelled,
              var updatedCandidate = selectedMapCandidate,
              updatedCandidate.id == candidate.id,
              updatedCandidate.distanceMeters == nil,
              MapSearchGeography.isTrustworthyCoordinate(location.coordinate),
              updatedCandidate.hasTrustworthyCoordinate else { return }
        let center = location.coordinate
        let coordinate = CLLocationCoordinate2D(latitude: updatedCandidate.latitude, longitude: updatedCandidate.longitude)
        let distance = CLLocation(latitude: center.latitude, longitude: center.longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        updatedCandidate.distanceMeters = distance
        if !updatedCandidate.evidence.contains(where: { $0.localizedCaseInsensitiveContains("Distance:") }) {
            updatedCandidate.evidence.append("Distance: \(mapCandidateDistanceLabel(distance))")
        }

        selectedMapCandidate = updatedCandidate
        if let index = mapCandidates.firstIndex(where: { $0.id == updatedCandidate.id }) {
            mapCandidates[index] = updatedCandidate
        }
    }

    private func mapCandidateDistanceLabel(_ meters: Double) -> String {
        if meters >= 1_000 {
            return String(format: "%.1f km away", meters / 1_000)
        }
        return "\(Int(meters.rounded())) m away"
    }

    private static func evidenceValue(prefix: String, in evidence: [String]) -> String? {
        for raw in evidence {
            let line = SavvyGeneratedLine.unmarked(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = line.range(of: prefix, options: [.anchored, .caseInsensitive]) else { continue }
            let value = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return nil
    }

    private func enrichSelectedMapCandidateAfterSelection(_ candidate: SaveMapCandidate) {
        Task {
            await hydrateSelectedMapCandidateDistance(candidate)
            await enrichSelectedMapCandidate(candidate)
        }
    }

    private func enrichSelectedMapCandidate(_ candidate: SaveMapCandidate) async {
        // Start from the latest snapshot so the distance hydration that ran
        // just before this is preserved in the merged result.
        let latestCandidate = selectedMapCandidate?.id == candidate.id
            ? (selectedMapCandidate ?? candidate)
            : candidate
        guard let updatedCandidate = await PlaceBusinessEnricher.enrichedCandidate(
            latestCandidate,
            service: googlePlacesService
        ) else { return }
        if let index = mapCandidates.firstIndex(where: { $0.id == candidate.id }) {
            mapCandidates[index] = updatedCandidate
        }
        guard selectedMapCandidate?.id == candidate.id else { return }
        selectedMapCandidate = updatedCandidate
    }

    private func appleMapsURL(title: String, coordinate: CLLocationCoordinate2D) -> String? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: title),
            URLQueryItem(name: "ll", value: "\(coordinate.latitude),\(coordinate.longitude)"),
        ]
        return components?.url?.absoluteString
    }

    func focusOnUserLocationOnLaunch() async {
        guard !didRequestInitialLocation else { return }
        didRequestInitialLocation = true
        await focusOnUserLocation()
    }

    func focusRegion(latitude: Double, longitude: Double) {
        guard latitude.isFinite,
              longitude.isFinite,
              (-90...90).contains(latitude),
              (-180...180).contains(longitude)
        else {
            return
        }

        didRequestInitialLocation = true
        cameraPosition = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        ))
    }

    func focusOnUserLocation() async {
        guard !isLocatingUser else { return }
        isLocatingUser = true
        defer { isLocatingUser = false }

        guard let location = await locationService.requestCurrentLocation() else {
            // Spec P4: a denied/restricted permission used to fail silently
            // here — surface the recovery notice instead.
            if locationService.isAuthorizationDenied {
                showsLocationDeniedNotice = true
            }
            return
        }

        cameraPosition = .region(MKCoordinateRegion(
            center: location.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
        ))
    }

    func toggleCategory(_ category: PlaceCategory) {
        if selectedCategories.contains(category) {
            selectedCategories.remove(category)
        } else {
            selectedCategories.insert(category)
        }
    }

    func toggleIntentFilter(_ intent: SaveMapDrawerIntent) {
        if selectedIntentFilters.contains(intent) {
            selectedIntentFilters.remove(intent)
            if intent == .nearby {
                nearbyFilterAnchor = nil
                isRefreshingNearbyFilter = false
            }
            return
        }

        selectedIntentFilters.insert(intent)
        guard intent == .nearby else { return }
        Task { await refreshNearbyFilterAnchor() }
    }

    private func refreshNearbyFilterAnchor() async {
        guard selectedIntentFilters.contains(.nearby) else { return }
        isRefreshingNearbyFilter = true
        let location = await locationService.requestCurrentLocation()
        isRefreshingNearbyFilter = false
        guard selectedIntentFilters.contains(.nearby) else { return }
        nearbyFilterAnchor = location?.coordinate
        if location == nil, locationService.isAuthorizationDenied {
            showsLocationDeniedNotice = true
        }
    }

    func saveImportedPlaces(_ drafts: [ImportedPlaceDraft]) async throws -> GoogleTakeoutSaveSummary {
        let remoteUserId: String?
        let importGeneration = authService.sessionGeneration
        if usesRemotePersistence {
            guard let userId = authService.currentUserId else {
                throw SupabaseError.notAuthenticated
            }
            remoteUserId = userId
        } else {
            remoteUserId = nil
        }

        let existingKeys = Set(places.map(\.importDeduplicationKey))
        let isCapped = SavePlaceLimitGate.remainingNewSaves(
            tier: currentSavedPlaceTier,
            savedPlaceCount: savedPlaceCountForLimit
        ) != nil
        var parked = 0
        let summary = try await GoogleTakeoutBatchSaver.save(
            drafts,
            existingKeys: existingKeys,
            persist: { place in
                if let userId = remoteUserId { try ensureConfirmationSession(userId, importGeneration) }
                if isCapped, isOverFreeSavedPlaceLimit {
                    try parkPlaceInUnplacedInbox(place)
                    parked += 1
                    return
                }
                if let userId = remoteUserId {
                    try ensureConfirmationSession(userId, importGeneration)
                    do {
                        try await SAVEPendingImportSessionScope.$current.withValue((importGeneration, userId)) {
                            try await supabaseService.savePlace(place, userId: userId)
                        }
                        try ensureConfirmationSession(userId, importGeneration)
                        recordPassportFieldActionAfterSavingPlace()
                    } catch {
                        if try parkIfServerSavedPlaceLimit(
                            error,
                            place: place,
                            startedBy: userId,
                            generation: importGeneration
                        ) {
                            parked += 1
                            return
                        }
                        throw error
                    }
                } else {
                    try mirrorToLocalVault(place, startedBy: remoteUserId, generation: importGeneration)
                }
            },
            didPersist: { place in
                guard authService.currentUserId == remoteUserId,
                      authService.sessionGeneration == importGeneration else { return }
                if places.contains(where: { $0.savedIDs.contains(place.id) }) { return }
                if reviewCandidates.contains(where: { $0.id == place.id }) { return }
                places.insert(place, at: 0)
                incrementAuthoritativeSavedPlaceCountIfNeeded()
                recordFirstPlaceSavedFunnelEventIfNeeded(source: "google_takeout")
            }
        )
        return GoogleTakeoutSaveSummary(
            saved: max(0, summary.saved - parked),
            skippedDuplicates: summary.skippedDuplicates,
            reviewDrafts: summary.reviewDrafts + parked
        )
    }

    // MARK: - Apply AI map action

    func apply(_ action: MapActionData) {
        switch action.type {
        case .filterPins:
            clearRoute()
            let ids = Set((action.placeIds ?? []).compactMap { UUID(uuidString: $0) })
            activeFilter = ids.isEmpty ? nil : ids

        case .focusRegion:
            clearRoute()
            guard let lat = action.lat, let lng = action.lng else { return }
            let span = action.span ?? 0.03
            let center = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            if let candidate = mapCandidate(nearLatitude: lat, longitude: lng) {
                selectMapCandidate(candidate)
            }
            guard SaveChromeNavigation.isTrustworthyMapCoordinate(center),
                  span.isFinite,
                  span > 0
            else { return }
            cameraPosition = .region(MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
            ))

        case .showRoute:
            let orderedIds = (action.placeIds ?? []).compactMap(UUID.init(uuidString:))
            let routePlaces = placesForRoute(placeIDs: orderedIds)
            let calculationID = invalidateRouteCalculation()
            routeCoordinates = routePlaces.map { $0.coordinate }
            activeFilter = Set(routePlaces.map { $0.id })
            if let region = regionContaining(routePlaces) {
                cameraPosition = .region(region)
            }
            let transportType = action.transportMode?.mapKitDirectionsTransportType ?? .walking
            Task {
                await calculateRoute(
                    for: routePlaces,
                    calculationID: calculationID,
                    transportType: transportType
                )
            }

        case .resetPins:
            activeFilter = nil
            clearRoute()
        }
    }

    // MARK: - Route Calculation

    @discardableResult
    private func invalidateRouteCalculation() -> UUID {
        routeCalculationID = UUID()
        return routeCalculationID
    }

    private func clearRoute() {
        invalidateRouteCalculation()
        routeCoordinates = []
        calculatedRoute = nil
    }

    private func calculateRoute(
        for places: [Place],
        calculationID: UUID,
        transportType: MKDirectionsTransportType = .walking
    ) async {
        guard calculationID == routeCalculationID else { return }
        calculatedRoute = nil
        let mappablePlaces = places.filter(\.isMapKitMappable)
        guard mappablePlaces.count >= 2 else { return }

        var allCoordinates: [CLLocationCoordinate2D] = []

        // Calculate route segments between consecutive places
        for i in 0..<(mappablePlaces.count - 1) {
            let source = MKMapItem(placemark: MKPlacemark(coordinate: mappablePlaces[i].coordinate))
            let destination = MKMapItem(placemark: MKPlacemark(coordinate: mappablePlaces[i + 1].coordinate))

            let request = MKDirections.Request()
            request.source = source
            request.destination = destination
            request.transportType = transportType

            do {
                let directions = MKDirections(request: request)
                let response = try await directions.calculate()
                guard calculationID == routeCalculationID else { return }
                if let route = response.routes.first {
                    let points = route.polyline.points()
                    let count = route.polyline.pointCount
                    for j in 0..<count {
                        allCoordinates.append(points[j].coordinate)
                    }
                }
            } catch {
                guard calculationID == routeCalculationID else { return }
                print("Route calculation failed for segment \(i): \(error)")
                // Fallback: add straight line for this segment
                allCoordinates.append(mappablePlaces[i].coordinate)
                allCoordinates.append(mappablePlaces[i + 1].coordinate)
            }
        }

        guard calculationID == routeCalculationID else { return }
        guard allCoordinates.count >= 2 else { return }
        calculatedRoute = MKPolyline(coordinates: allCoordinates, count: allCoordinates.count)
    }

    // MARK: - Helpers

    private func regionContaining(_ places: [Place]) -> MKCoordinateRegion? {
        let mapped = places.filter(\.isMapKitMappable)
        guard !mapped.isEmpty else { return nil }
        let projected = mapped.map(\.mapKitCoordinate)
        let lats = projected.map(\.latitude)
        let lngs = projected.map(\.longitude)
        guard let minLat = lats.min(),
              let maxLat = lats.max(),
              let minLng = lngs.min(),
              let maxLng = lngs.max()
        else { return nil }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
        guard SaveChromeNavigation.isTrustworthyMapCoordinate(center) else { return nil }
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.4, 0.01),
            longitudeDelta: max((maxLng - minLng) * 1.4, 0.01)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    private func mapCandidate(nearLatitude latitude: Double, longitude: Double) -> SaveMapCandidate? {
        let target = CLLocation(latitude: latitude, longitude: longitude)
        guard let nearest = mapCandidates.min(by: { lhs, rhs in
            let lhsDistance = target.distance(from: CLLocation(latitude: lhs.latitude, longitude: lhs.longitude))
            let rhsDistance = target.distance(from: CLLocation(latitude: rhs.latitude, longitude: rhs.longitude))
            return lhsDistance < rhsDistance
        }) else { return nil }

        let distance = target.distance(from: CLLocation(latitude: nearest.latitude, longitude: nearest.longitude))
        return distance < 80 ? nearest : nil
    }

}
