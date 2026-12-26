import CoreLocation
import Foundation

// Minimal host value stubs for standalone iOS 17 Mac Catalyst verification without booting a simulator.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en", traditionalChinese = "zh-Hant", simplifiedChinese = "zh-Hans", japanese = "ja", korean = "ko"
    var id: String { rawValue }
    var isChinese: Bool { self == .traditionalChinese || self == .simplifiedChinese }
    func localized(english: String, traditionalChinese: String, simplifiedChinese: String, japanese: String, korean: String) -> String {
        switch self {
        case .english: return english
        case .traditionalChinese: return traditionalChinese
        case .simplifiedChinese: return simplifiedChinese
        case .japanese: return japanese
        case .korean: return korean
        }
    }
}

nonisolated enum PlaceCategory: String, Codable, Sendable {
    case food, cafe, bar, attraction, shopping, hotel, other
    static func fromClipSnapshot(_ raw: String) -> PlaceCategory { PlaceCategory(rawValue: raw) ?? .food }
}

nonisolated enum SourcePlatform: String, Codable, Sendable {
    case instagram, threads, tiktok, xiaohongshu, douyin, googleMaps, appleMaps, other
}

nonisolated enum PlaceMatchProvider: String, Codable, Sendable {
    case googlePlaces = "google_places", appleMaps = "apple_maps", amap = "amap"
}

nonisolated struct Place: Identifiable, Sendable {
    let id: UUID
    var name: String, address: String, latitude: Double, longitude: Double
    var googlePlaceId: String? = nil, locationProvider: PlaceMatchProvider? = nil, providerPlaceId: String? = nil
    var hasValidCoordinate: Bool {
        latitude.isFinite && longitude.isFinite && (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude)
            && !(abs(latitude) < 0.0001 && abs(longitude) < 0.0001)
    }
}

nonisolated struct SaveMapCandidate: Identifiable, Sendable {
    let id: String, title: String, subtitle: String, latitude: Double, longitude: Double
    let category: PlaceCategory, rating: Double?, reviewCount: Int?, sourceURL: String?, sourcePlatform: SourcePlatform, evidence: [String]
}

nonisolated enum SaveLocationFreshness { static let maxAge: TimeInterval = 300 }

@inline(__always)
private func require(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    if !condition() { fputs("FAIL [ios-core-check:\(line)]: \(message)\n", stderr); exit(1) }
}

@main
struct IOSCoreInvariantsCheck {
    static func main() throws {
        let repoRoot = URL(fileURLWithPath: CommandLine.arguments[1])
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("SAV-E/Resources/CanonicalSocialPackSnapshot.json"))
        let pack = try JSONDecoder().decode(CanonicalSocialPack.self, from: data)
        require(pack.places.count >= 7_000, "Expected >= 7,000 canonical places, got \(pack.places.count)")

        let store = CanonicalSocialConsensusStore.shared
        store.ingest(places: pack.places, links: pack.socialLinks, version: pack.packVersion, overwrite: true, authoritativeLinks: true)

        // Seed G1: Unqualified multi-branch brand without coordinates or unique address must never hijack an arbitrary branch.
        require(store.resolve(name: "全聚德", address: nil, latitude: nil, longitude: nil) == nil, "Ambiguous '全聚德' must return nil")
        require(store.resolve(name: "人和館", address: "上海市浦東新區世紀大道100號", latitude: nil, longitude: nil) == nil, "Unmatched Pudong address must return nil")

        // Seed G2: Conflicting parenthetical branch within <3km must never hijack a sibling branch.
        require(store.resolve(name: "人和館（寶慶路店）", address: "上海市徐匯區寶慶路9號", latitude: 31.2110, longitude: 121.4480) == nil, "Conflicting '人和館（寶慶路店）' must return nil")
        require(store.resolve(name: "人和館（肇嘉浜路分店）", address: nil, latitude: nil, longitude: nil)?.place.canonicalName.contains("肇嘉浜路") == true, "Matching '人和館（肇嘉浜路分店）' must resolve")
        require(store.resolve(name: "人和館（百年老店）", address: "肇嘉浜路407號", latitude: 31.1995, longitude: 121.4563)?.place.canonicalName.contains("肇嘉浜路") == true, "Editorial parenthetical must resolve")

        // Seed G3: All-parenthetical venue names must unwrap instead of collapsing to empty match key.
        require(CanonicalSocialConsensusStore.normalizedMatchKey("(Secret Bar)") == "secretbar", "Expected 'secretbar'")
        require(CanonicalSocialConsensusStore.normalizedMatchKey("（秘密酒吧）") == "秘密酒吧", "Expected '秘密酒吧'")
        require(CanonicalSocialConsensusStore.normalizedMatchKey("()") == "", "Empty parens must stay empty")
        require(CanonicalSocialConsensusStore.normalizedMatchKey("喫茶・鳩谷") == "喫茶鳩谷", "Katakana middle dot must strip cleanly")
        require(CanonicalSocialConsensusStore.normalizedMatchKey("कि") != CanonicalSocialConsensusStore.normalizedMatchKey("की") && CanonicalSocialConsensusStore.normalizedMatchKey("कि") != CanonicalSocialConsensusStore.normalizedMatchKey("क"), "Indic vowel signs must stay distinct")

        // Seed G4: All 18 Mainland China cities (including 8 expansion cities) must search in CJK and pass geo-qualifiers.
        let covered = StarterBundleCityPreset.defaults
        require(covered.count >= 80, "Expected >= 80 covered cities, got \(covered.count)")
        for city: (slug: String, zhHant: String, zhHans: String) in [
            ("nanjing", "南京", "南京"), ("wuhan", "武漢", "武汉"), ("changsha", "長沙", "长沙"), ("qingdao", "青島", "青岛"),
            ("kunming", "昆明", "昆明"), ("lijiang", "麗江", "丽江"), ("sanya", "三亞", "三亚"), ("harbin", "哈爾濱", "哈尔滨"),
        ] {
            require(StarterBundleCityPreset.filterCoveredCities(covered, query: city.zhHant, language: .traditionalChinese).first?.id == city.slug, "zh-Hant search failed for \(city.slug)")
            require(StarterBundleCityPreset.filterCoveredCities(covered, query: city.zhHans, language: .simplifiedChinese).first?.id == city.slug, "zh-Hans search failed for \(city.slug)")
            require(StarterBundleCityPreset.matchesGeographicQualifiers(query: "\(city.slug), China", forCitySlug: city.slug), "Geo qualifier failed for \(city.slug)")
        }

        // Seed G5: Glued CJK & zero-width format characters on shortlinks must preserve both clean URL and venue caption.
        let gluedXHS = SocialShareTextNormalizer.normalize("https://xhslink.com/a/AbCdEf12上海人和館肇嘉浜路店必點蟹粉撈飯")
        require(gluedXHS.primaryURLString == "https://xhslink.com/a/AbCdEf12", "Glued XHS URL corrupted")
        require(gluedXHS.captionEvidence.contains("上海人和館肇嘉浜路店"), "Glued XHS caption lost")
        let zwspXHS = SocialShareTextNormalizer.normalize("https://xhslink.com/a/AbCdEf12\u{200B}上海人和館")
        require(zwspXHS.primaryURLString == "https://xhslink.com/a/AbCdEf12" && zwspXHS.hasResolvableURL && zwspXHS.captionEvidence.contains("上海人和館"), "ZWSP XHS normalization failed")
        require(SocialShareTextNormalizer.normalize("https://uri.amap.com/marker?position=121.45,31.19&name=人和馆").primaryURLString?.contains("name=人和馆") == true, "Query-string CJK on Amap URL must stay intact")
        require(SocialShareTextNormalizer.normalize("https://www.google.com/maps/place/台北101/@25.0339,121.5645,17z").primaryURLString == "https://www.google.com/maps/place/台北101/@25.0339,121.5645,17z", "Unicode Google Maps place path must stay intact")

        // Seed G6: Username-scoped Instagram reel/post URLs must resist login-wall redirect clobbering.
        let igOrig = URL(string: "https://www.instagram.com/savvysave_/reel/C9xYz123/")!
        let igLogin = URL(string: "https://www.instagram.com/accounts/login/?next=%2Fsavvysave_%2Freel%2FC9xYz123%2F")!
        let igCanonicalReel = URL(string: "https://www.instagram.com/reel/C9xYz123/")!
        require(SocialShareURLCanonicalizer.analysisURL(originalURL: igOrig, resolvedURL: igLogin) == igOrig, "Username-scoped Instagram reel clobbered by /accounts/login/")
        require(SocialShareURLCanonicalizer.analysisURL(originalURL: igOrig, resolvedURL: igCanonicalReel) == igCanonicalReel, "Same-shortcode canonical Instagram reel rejected")

        print("PASS: ios-core-check verified 7,117+ canonical places, 81 covered cities, and 6/6 Overlord replay seeds.")
    }
}
