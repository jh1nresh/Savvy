import CoreLocation
import Foundation
import MapKit

// MARK: - Models

enum StarterBundleSource: String, Codable, Equatable, Sendable {
    case savvyConsensus = "savvy_consensus"
    case localFavorites = "local_favorites"
    case appleMapsNearby = "apple_maps_nearby"

    func badgeTitle(language: AppLanguage) -> String {
        switch self {
        case .savvyConsensus:
            return language.localized(
                english: "Savvy Zero-Ad Picks",
                traditionalChinese: "Savvy 無業配精選",
                simplifiedChinese: "Savvy 无广精选",
                japanese: "Savvy PRなし厳選",
                korean: "Savvy 광고 없는 추천"
            )
        case .localFavorites:
            return language.localized(
                english: "Local Starter Picks",
                traditionalChinese: "在地精選入門包",
                simplifiedChinese: "本地精选入门包",
                japanese: "ローカル厳選スターター",
                korean: "로컬 추천 스타터"
            )
        case .appleMapsNearby:
            return language.localized(
                english: "Nearby Local Spots",
                traditionalChinese: "附近在地好店",
                simplifiedChinese: "附近本地好店",
                japanese: "近くのローカルスポット",
                korean: "주변 로컬 스팟"
            )
        }
    }

    var isZeroAdConsensus: Bool {
        self == .savvyConsensus
    }
}

struct StarterBundlePlace: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let savvyPlaceID: String?
    let googlePlaceID: String?
    let name: String
    let address: String
    let city: String
    let category: String
    let latitude: Double
    let longitude: Double
    let summary: String?
    let rating: Double?
    let reviewCount: Int?
    let sourceURL: String?
    let isZeroAdConsensus: Bool

    var placeCategory: PlaceCategory {
        PlaceCategory.fromClipSnapshot(StarterBundleFilter.normalizeCategory(category))
    }

    func toMapCandidate() -> SaveMapCandidate {
        let trimmedSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        var evidence: [String] = []
        if let trimmedSummary, !trimmedSummary.isEmpty {
            evidence.append(trimmedSummary)
        } else {
            evidence.append(isZeroAdConsensus ? "Savvy zero-ad starter pick" : "Local starter bundle pick")
        }

        return SaveMapCandidate(
            id: id,
            title: name,
            subtitle: address.isEmpty ? city : address,
            latitude: latitude,
            longitude: longitude,
            category: placeCategory,
            rating: rating,
            reviewCount: reviewCount,
            sourceURL: (trimmedURL?.isEmpty == false) ? trimmedURL : nil,
            sourcePlatform: .other,
            evidence: evidence
        )
    }
}

nonisolated enum StarterBundleFocus: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case all
    case food
    case travel

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .all:
            return language.localized(
                english: "All",
                traditionalChinese: "全部精選",
                simplifiedChinese: "全部精选",
                japanese: "すべて",
                korean: "전체"
            )
        case .food:
            return language.localized(
                english: "Food",
                traditionalChinese: "美食包",
                simplifiedChinese: "美食包",
                japanese: "グルメ",
                korean: "맛집"
            )
        case .travel:
            return language.localized(
                english: "Travel",
                traditionalChinese: "旅遊包",
                simplifiedChinese: "旅游包",
                japanese: "観光",
                korean: "여행"
            )
        }
    }

    func matches(rawCategory: String?) -> Bool {
        switch self {
        case .all:
            return true
        case .food:
            let normalized = StarterBundleFilter.normalizeCategory(rawCategory)
            return normalized == "food"
                || normalized == "cafe"
                || normalized == "dessert"
                || normalized == "bar"
                || normalized == "night_market"
        case .travel:
            let normalized = StarterBundleFilter.normalizeCategory(rawCategory)
            return normalized == "attraction"
                || normalized == "shopping"
                || normalized == "hotel"
        }
    }
}

struct StarterBundle: Equatable, Sendable {
    let cityLabel: String
    let source: StarterBundleSource
    let places: [StarterBundlePlace]
    let focus: StarterBundleFocus

    init(
        cityLabel: String,
        source: StarterBundleSource,
        places: [StarterBundlePlace],
        focus: StarterBundleFocus = .all
    ) {
        self.cityLabel = cityLabel
        self.source = source
        self.places = places
        self.focus = focus
    }
}

struct StarterBundleCityPreset: Identifiable, Equatable, Sendable {
    fileprivate struct PreparedSearchKey: Sendable {
        let normalized: String
        let compact: String
        let tailWords: [String]
    }

    fileprivate final class PreparedSearchIndex: Equatable, Sendable {
        let keys: [PreparedSearchKey]
        init(keys: [PreparedSearchKey]) { self.keys = keys }
        static func == (lhs: PreparedSearchIndex, rhs: PreparedSearchIndex) -> Bool { true }
    }

    let id: String
    let englishName: String
    let chineseName: String
    let simplifiedChineseName: String
    let japaneseName: String
    let koreanName: String
    let queryCity: String
    let latitude: Double
    let longitude: Double
    let placeCount: Int
    let aliases: [String]
    fileprivate let searchIndex: PreparedSearchIndex

    init(
        id: String,
        englishName: String,
        chineseName: String,
        simplifiedChineseName: String? = nil,
        japaneseName: String? = nil,
        koreanName: String? = nil,
        queryCity: String,
        latitude: Double,
        longitude: Double,
        placeCount: Int = 0,
        aliases: [String] = []
    ) {
        self.id = id
        self.englishName = englishName
        self.chineseName = chineseName
        self.simplifiedChineseName = simplifiedChineseName ?? chineseName
        self.japaneseName = japaneseName ?? englishName
        self.koreanName = koreanName ?? englishName
        self.queryCity = queryCity
        self.latitude = latitude
        self.longitude = longitude
        self.placeCount = placeCount
        self.aliases = aliases
        self.searchIndex = PreparedSearchIndex(keys: Self.buildPreparedSearchKeys(
            id: id, englishName: englishName, chineseName: chineseName,
            simplifiedChineseName: self.simplifiedChineseName, japaneseName: self.japaneseName,
            koreanName: self.koreanName, queryCity: queryCity, aliases: aliases
        ))
    }

    func label(language: AppLanguage) -> String {
        language.localized(
            english: englishName,
            traditionalChinese: chineseName,
            simplifiedChinese: simplifiedChineseName,
            japanese: japaneseName,
            korean: koreanName
        )
    }

    func placeCountLabel(language: AppLanguage) -> String {
        if placeCount <= 0 {
            return language.localized(
                english: "Curated",
                traditionalChinese: "精選",
                simplifiedChinese: "精选",
                japanese: "厳選",
                korean: "엄선"
            )
        }
        return language.localized(
            english: placeCount == 1 ? "1 spot" : "\(placeCount) spots",
            traditionalChinese: "\(placeCount) 間",
            simplifiedChinese: "\(placeCount) 家",
            japanese: "\(placeCount)件",
            korean: "\(placeCount)곳"
        )
    }

    /// Clean static fallback catalog used only when the bundled canonical snapshot is unavailable or empty.
    static let fallbackDefaults: [StarterBundleCityPreset] = [
        StarterBundleCityPreset(
            id: "taipei",
            englishName: "Taipei",
            chineseName: "台北",
            simplifiedChineseName: "台北",
            japaneseName: "台北",
            koreanName: "타이베이",
            queryCity: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            placeCount: 0,
            aliases: ["taipei city", "tpe", "臺北", "台北市", "臺北市"]
        ),
        StarterBundleCityPreset(
            id: "shanghai",
            englishName: "Shanghai",
            chineseName: "上海",
            simplifiedChineseName: "上海",
            japaneseName: "上海",
            koreanName: "상하이",
            queryCity: "Shanghai",
            latitude: 31.2227,
            longitude: 121.4599,
            placeCount: 0,
            aliases: ["sha", "pvg", "上海市"]
        ),
        StarterBundleCityPreset(
            id: "los_angeles",
            englishName: "Los Angeles",
            chineseName: "洛杉磯",
            simplifiedChineseName: "洛杉矶",
            japaneseName: "ロサンゼルス",
            koreanName: "로스앤젤레스",
            queryCity: "Los Angeles, CA",
            latitude: 34.0755,
            longitude: -118.3143,
            placeCount: 0,
            aliases: ["la", "l.a.", "losangeles", "socal", "洛杉矶"]
        ),
        StarterBundleCityPreset(
            id: "tokyo",
            englishName: "Tokyo",
            chineseName: "東京",
            simplifiedChineseName: "东京",
            japaneseName: "東京",
            koreanName: "도쿄",
            queryCity: "Tokyo",
            latitude: 35.6883,
            longitude: 139.7098,
            placeCount: 0,
            aliases: ["tyo", "东京", "東京都", "东京都"]
        ),
        StarterBundleCityPreset(
            id: "seoul",
            englishName: "Seoul",
            chineseName: "首爾",
            simplifiedChineseName: "首尔",
            japaneseName: "ソウル",
            koreanName: "서울",
            queryCity: "Seoul",
            latitude: 37.5534,
            longitude: 126.9942,
            placeCount: 0,
            aliases: ["sel", "icn", "首尔", "서울"]
        ),
        StarterBundleCityPreset(
            id: "hong_kong",
            englishName: "Hong Kong",
            chineseName: "香港",
            simplifiedChineseName: "香港",
            japaneseName: "香港",
            koreanName: "홍콩",
            queryCity: "Hong Kong",
            latitude: 22.2870,
            longitude: 114.1572,
            placeCount: 0,
            aliases: ["hk", "hkg", "hongkong"]
        ),
        StarterBundleCityPreset(
            id: "new_york",
            englishName: "New York",
            chineseName: "紐約",
            simplifiedChineseName: "纽约",
            japaneseName: "ニューヨーク",
            koreanName: "뉴욕",
            queryCity: "New York, NY",
            latitude: 40.7369,
            longitude: -73.9882,
            placeCount: 0,
            aliases: ["nyc", "ny", "new york city", "newyork", "manhattan", "brooklyn", "纽约"]
        ),
        StarterBundleCityPreset(
            id: "austin",
            englishName: "Austin",
            chineseName: "奧斯汀",
            simplifiedChineseName: "奥斯汀",
            japaneseName: "オースティン",
            koreanName: "오스틴",
            queryCity: "Austin, TX",
            latitude: 30.2699,
            longitude: -97.7391,
            placeCount: 0,
            aliases: ["atx", "奥斯汀"]
        ),
    ]

    private static var defaultsCache: (rev: UInt64, count: Int, presets: [StarterBundleCityPreset])?

    /// Data-driven covered cities derived from Savvy's bundled canonical places,
    /// cached in O(1) by `CanonicalSocialConsensusStore.shared.revision` and falling back
    /// cleanly to `fallbackDefaults` if the snapshot is not loaded yet.
    static var defaults: [StarterBundleCityPreset] {
        let store = CanonicalSocialConsensusStore.shared
        if let cache = defaultsCache, cache.rev == store.revision, cache.count == store.places.count, !cache.presets.isEmpty {
            return cache.presets
        }
        let computed = coveredCities(from: store.places)
        defaultsCache = (store.revision, store.places.count, computed)
        return computed
    }

    private struct CityMetadata: Sendable {
        let englishName: String
        let chineseName: String
        let simplifiedChineseName: String
        let japaneseName: String
        let koreanName: String
        let queryCity: String
        let aliases: [String]

        init(
            englishName: String,
            chineseName: String,
            simplifiedChineseName: String? = nil,
            japaneseName: String? = nil,
            koreanName: String? = nil,
            queryCity: String,
            aliases: [String]
        ) {
            self.englishName = englishName
            self.chineseName = chineseName
            self.simplifiedChineseName = simplifiedChineseName ?? chineseName
            self.japaneseName = japaneseName ?? englishName
            self.koreanName = koreanName ?? englishName
            self.queryCity = queryCity
            self.aliases = aliases
        }
    }

    private static let metadataBySlug: [String: CityMetadata] = [
        // Taiwan
        "taipei": CityMetadata(englishName: "Taipei", chineseName: "台北", simplifiedChineseName: "台北", japaneseName: "台北", koreanName: "타이베이", queryCity: "Taipei", aliases: ["taipei city", "tpe", "臺北", "台北市", "臺北市"]),
        "new_taipei": CityMetadata(englishName: "New Taipei", chineseName: "新北", simplifiedChineseName: "新北", japaneseName: "新北", koreanName: "신베이", queryCity: "New Taipei", aliases: ["new taipei city", "newtaipei", "新北市", "板橋"]),
        "tainan": CityMetadata(englishName: "Tainan", chineseName: "台南", simplifiedChineseName: "台南", japaneseName: "台南", koreanName: "타이난", queryCity: "Tainan", aliases: ["臺南", "台南市", "臺南市"]),
        "kaohsiung": CityMetadata(englishName: "Kaohsiung", chineseName: "高雄", simplifiedChineseName: "高雄", japaneseName: "高雄", koreanName: "가오슝", queryCity: "Kaohsiung", aliases: ["khh", "高雄市"]),
        "taichung": CityMetadata(englishName: "Taichung", chineseName: "台中", simplifiedChineseName: "台中", japaneseName: "台中", koreanName: "타이중", queryCity: "Taichung", aliases: ["臺中", "台中市", "臺中市"]),
        "taoyuan": CityMetadata(englishName: "Taoyuan", chineseName: "桃園", simplifiedChineseName: "桃园", japaneseName: "桃園", koreanName: "타오위안", queryCity: "Taoyuan", aliases: ["桃园", "桃園市"]),
        "chiayi": CityMetadata(englishName: "Chiayi", chineseName: "嘉義", simplifiedChineseName: "嘉义", japaneseName: "嘉義", koreanName: "자이", queryCity: "Chiayi", aliases: ["嘉义", "嘉義市"]),
        "hsinchu": CityMetadata(englishName: "Hsinchu", chineseName: "新竹", simplifiedChineseName: "新竹", japaneseName: "新竹", koreanName: "신주", queryCity: "Hsinchu", aliases: ["新竹市"]),
        "yilan": CityMetadata(englishName: "Yilan", chineseName: "宜蘭", simplifiedChineseName: "宜兰", japaneseName: "宜蘭", koreanName: "이란", queryCity: "Yilan", aliases: ["宜兰", "宜蘭縣"]),
        "hualien": CityMetadata(englishName: "Hualien", chineseName: "花蓮", simplifiedChineseName: "花莲", japaneseName: "花蓮", koreanName: "화롄", queryCity: "Hualien", aliases: ["花莲", "花蓮縣"]),
        "pingtung": CityMetadata(englishName: "Pingtung", chineseName: "屏東", simplifiedChineseName: "屏东", japaneseName: "屏東", koreanName: "핑둥", queryCity: "Pingtung", aliases: ["屏东", "屏東縣", "墾丁"]),
        "changhua": CityMetadata(englishName: "Changhua", chineseName: "彰化", simplifiedChineseName: "彰化", japaneseName: "彰化", koreanName: "장화", queryCity: "Changhua", aliases: ["彰化縣"]),
        "taitung": CityMetadata(englishName: "Taitung", chineseName: "台東", simplifiedChineseName: "台东", japaneseName: "台東", koreanName: "타이둥", queryCity: "Taitung", aliases: ["臺東", "台东", "台東縣", "臺東縣"]),
        "nantou": CityMetadata(englishName: "Nantou", chineseName: "南投", simplifiedChineseName: "南投", japaneseName: "南投", koreanName: "난터우", queryCity: "Nantou", aliases: ["南投縣"]),
        "keelung": CityMetadata(englishName: "Keelung", chineseName: "基隆", simplifiedChineseName: "基隆", japaneseName: "基隆", koreanName: "지룽", queryCity: "Keelung", aliases: ["基隆市"]),
        "yunlin": CityMetadata(englishName: "Yunlin", chineseName: "雲林", simplifiedChineseName: "云林", japaneseName: "雲林", koreanName: "윈린", queryCity: "Yunlin", aliases: ["云林", "雲林縣"]),
        "miaoli": CityMetadata(englishName: "Miaoli", chineseName: "苗栗", simplifiedChineseName: "苗栗", japaneseName: "苗栗", koreanName: "먀오리", queryCity: "Miaoli", aliases: ["苗栗縣"]),
        "penghu": CityMetadata(englishName: "Penghu", chineseName: "澎湖", simplifiedChineseName: "澎湖", japaneseName: "澎湖", koreanName: "펑후", queryCity: "Penghu", aliases: ["澎湖縣"]),
        "kinmen": CityMetadata(englishName: "Kinmen", chineseName: "金門", simplifiedChineseName: "金门", japaneseName: "金門", koreanName: "진먼", queryCity: "Kinmen", aliases: ["金门", "金門縣"]),
        "lienchiang": CityMetadata(englishName: "Matsu", chineseName: "馬祖", simplifiedChineseName: "马祖", japaneseName: "馬祖", koreanName: "마쭈", queryCity: "Lienchiang", aliases: ["lienchiang", "連江", "连江", "马祖", "連江縣"]),

        // Mainland China (all 18 bundled cities)
        "shanghai": CityMetadata(englishName: "Shanghai", chineseName: "上海", simplifiedChineseName: "上海", japaneseName: "上海", koreanName: "상하이", queryCity: "Shanghai", aliases: ["sha", "pvg", "上海市"]),
        "beijing": CityMetadata(englishName: "Beijing", chineseName: "北京", simplifiedChineseName: "北京", japaneseName: "北京", koreanName: "베이징", queryCity: "Beijing", aliases: ["pek", "pkx", "peking", "北京市"]),
        "guangzhou": CityMetadata(englishName: "Guangzhou", chineseName: "廣州", simplifiedChineseName: "广州", japaneseName: "広州", koreanName: "광저우", queryCity: "Guangzhou", aliases: ["can", "canton", "广州", "廣州市"]),
        "shenzhen": CityMetadata(englishName: "Shenzhen", chineseName: "深圳", simplifiedChineseName: "深圳", japaneseName: "深圳", koreanName: "선전", queryCity: "Shenzhen", aliases: ["szx", "深圳市"]),
        "chengdu": CityMetadata(englishName: "Chengdu", chineseName: "成都", simplifiedChineseName: "成都", japaneseName: "成都", koreanName: "청두", queryCity: "Chengdu", aliases: ["ctu", "tfu", "成都市"]),
        "hangzhou": CityMetadata(englishName: "Hangzhou", chineseName: "杭州", simplifiedChineseName: "杭州", japaneseName: "杭州", koreanName: "항저우", queryCity: "Hangzhou", aliases: ["hgh", "杭州市"]),
        "xiamen": CityMetadata(englishName: "Xiamen", chineseName: "廈門", simplifiedChineseName: "厦门", japaneseName: "厦門", koreanName: "샤먼", queryCity: "Xiamen", aliases: ["xmn", "厦门", "廈門市"]),
        "xian": CityMetadata(englishName: "Xi'an", chineseName: "西安", simplifiedChineseName: "西安", japaneseName: "西安", koreanName: "시안", queryCity: "Xi'an", aliases: ["xi'an", "xi an", "xi_an", "xiy", "西安市"]),
        "suzhou": CityMetadata(englishName: "Suzhou", chineseName: "蘇州", simplifiedChineseName: "苏州", japaneseName: "蘇州", koreanName: "쑤저우", queryCity: "Suzhou", aliases: ["苏州", "蘇州市"]),
        "chongqing": CityMetadata(englishName: "Chongqing", chineseName: "重慶", simplifiedChineseName: "重庆", japaneseName: "重慶", koreanName: "충칭", queryCity: "Chongqing", aliases: ["ckg", "重庆", "重慶市"]),
        "nanjing": CityMetadata(englishName: "Nanjing", chineseName: "南京", simplifiedChineseName: "南京", japaneseName: "南京", koreanName: "난징", queryCity: "Nanjing", aliases: ["nkg", "nanking", "南京市"]),
        "wuhan": CityMetadata(englishName: "Wuhan", chineseName: "武漢", simplifiedChineseName: "武汉", japaneseName: "武漢", koreanName: "우한", queryCity: "Wuhan", aliases: ["wuh", "武汉", "武漢市", "武汉市"]),
        "changsha": CityMetadata(englishName: "Changsha", chineseName: "長沙", simplifiedChineseName: "长沙", japaneseName: "長沙", koreanName: "창사", queryCity: "Changsha", aliases: ["csx", "长沙", "長沙市", "长沙市"]),
        "qingdao": CityMetadata(englishName: "Qingdao", chineseName: "青島", simplifiedChineseName: "青岛", japaneseName: "青島", koreanName: "칭다오", queryCity: "Qingdao", aliases: ["tao", "tsingtao", "青岛", "青島市", "青岛市"]),
        "kunming": CityMetadata(englishName: "Kunming", chineseName: "昆明", simplifiedChineseName: "昆明", japaneseName: "昆明", koreanName: "쿤밍", queryCity: "Kunming", aliases: ["kmg", "昆明市"]),
        "lijiang": CityMetadata(englishName: "Lijiang", chineseName: "麗江", simplifiedChineseName: "丽江", japaneseName: "麗江", koreanName: "리장", queryCity: "Lijiang", aliases: ["ljg", "丽江", "麗江市", "丽江市"]),
        "sanya": CityMetadata(englishName: "Sanya", chineseName: "三亞", simplifiedChineseName: "三亚", japaneseName: "三亜", koreanName: "싼야", queryCity: "Sanya", aliases: ["syx", "三亚", "三亞市", "三亚市"]),
        "harbin": CityMetadata(englishName: "Harbin", chineseName: "哈爾濱", simplifiedChineseName: "哈尔滨", japaneseName: "ハルビン", koreanName: "하얼빈", queryCity: "Harbin", aliases: ["hrb", "哈尔滨", "哈爾濱市", "哈尔滨市"]),

        // Hong Kong & Macau
        "hong_kong": CityMetadata(englishName: "Hong Kong", chineseName: "香港", simplifiedChineseName: "香港", japaneseName: "香港", koreanName: "홍콩", queryCity: "Hong Kong", aliases: ["hk", "hkg", "hongkong"]),
        "macau": CityMetadata(englishName: "Macau", chineseName: "澳門", simplifiedChineseName: "澳门", japaneseName: "マカオ", koreanName: "마카오", queryCity: "Macau", aliases: ["macao", "mfm", "澳门"]),

        // Japan
        "tokyo": CityMetadata(englishName: "Tokyo", chineseName: "東京", simplifiedChineseName: "东京", japaneseName: "東京", koreanName: "도쿄", queryCity: "Tokyo", aliases: ["tyo", "东京", "東京都", "东京都"]),
        "osaka": CityMetadata(englishName: "Osaka", chineseName: "大阪", simplifiedChineseName: "大阪", japaneseName: "大阪", koreanName: "오사카", queryCity: "Osaka", aliases: ["osa", "kix", "大阪市", "大阪府"]),
        "kyoto": CityMetadata(englishName: "Kyoto", chineseName: "京都", simplifiedChineseName: "京都", japaneseName: "京都", koreanName: "교토", queryCity: "Kyoto", aliases: ["京都市", "京都府"]),
        "sapporo": CityMetadata(englishName: "Sapporo", chineseName: "札幌", simplifiedChineseName: "札幌", japaneseName: "札幌", koreanName: "삿포로", queryCity: "Sapporo", aliases: ["cts", "hokkaido", "北海道", "札幌市"]),
        "fukuoka": CityMetadata(englishName: "Fukuoka", chineseName: "福岡", simplifiedChineseName: "福冈", japaneseName: "福岡", koreanName: "후쿠오카", queryCity: "Fukuoka", aliases: ["fuk", "福冈", "福岡市"]),
        "okinawa": CityMetadata(englishName: "Okinawa", chineseName: "沖繩", simplifiedChineseName: "冲绳", japaneseName: "沖縄", koreanName: "오키나와", queryCity: "Okinawa", aliases: ["oka", "naha", "冲绳", "那霸"]),
        "nagoya": CityMetadata(englishName: "Nagoya", chineseName: "名古屋", simplifiedChineseName: "名古屋", japaneseName: "名古屋", koreanName: "나고야", queryCity: "Nagoya", aliases: ["ngo", "名古屋市"]),

        // South Korea
        "seoul": CityMetadata(englishName: "Seoul", chineseName: "首爾", simplifiedChineseName: "首尔", japaneseName: "ソウル", koreanName: "서울", queryCity: "Seoul", aliases: ["sel", "icn", "首尔", "서울"]),
        "busan": CityMetadata(englishName: "Busan", chineseName: "釜山", simplifiedChineseName: "釜山", japaneseName: "釜山", koreanName: "부산", queryCity: "Busan", aliases: ["pus", "부산"]),
        "jeju": CityMetadata(englishName: "Jeju", chineseName: "濟州", simplifiedChineseName: "济州", japaneseName: "済州", koreanName: "제주", queryCity: "Jeju", aliases: ["cju", "济州", "濟州島", "济州岛", "제주"]),

        // United States
        "los_angeles": CityMetadata(englishName: "Los Angeles", chineseName: "洛杉磯", simplifiedChineseName: "洛杉矶", japaneseName: "ロサンゼルス", koreanName: "로스앤젤레스", queryCity: "Los Angeles, CA", aliases: ["la", "l.a.", "losangeles", "socal", "洛杉矶"]),
        "new_york": CityMetadata(englishName: "New York", chineseName: "紐約", simplifiedChineseName: "纽约", japaneseName: "ニューヨーク", koreanName: "뉴욕", queryCity: "New York, NY", aliases: ["nyc", "ny", "new york city", "newyork", "manhattan", "brooklyn", "纽约"]),
        "san_francisco": CityMetadata(englishName: "San Francisco", chineseName: "舊金山", simplifiedChineseName: "旧金山", japaneseName: "サンフランシスコ", koreanName: "샌프란시스코", queryCity: "San Francisco, CA", aliases: ["sf", "sfo", "bay area", "sanfrancisco", "旧金山", "三藩市"]),
        "austin": CityMetadata(englishName: "Austin", chineseName: "奧斯汀", simplifiedChineseName: "奥斯汀", japaneseName: "オースティン", koreanName: "오스틴", queryCity: "Austin, TX", aliases: ["atx", "奥斯汀"]),
        "minneapolis": CityMetadata(englishName: "Minneapolis", chineseName: "明尼阿波利斯", simplifiedChineseName: "明尼阿波利斯", japaneseName: "ミネアポリス", koreanName: "미니애폴리스", queryCity: "Minneapolis, MN", aliases: ["msp", "twin cities"]),
        "atlanta": CityMetadata(englishName: "Atlanta", chineseName: "亞特蘭大", simplifiedChineseName: "亚特兰大", japaneseName: "アトランタ", koreanName: "애틀랜타", queryCity: "Atlanta, GA", aliases: ["atl", "亚特兰大"]),
        "dallas": CityMetadata(englishName: "Dallas", chineseName: "達拉斯", simplifiedChineseName: "达拉斯", japaneseName: "ダラス", koreanName: "댈러스", queryCity: "Dallas, TX", aliases: ["dfw", "dal", "达拉斯"]),
        "denver": CityMetadata(englishName: "Denver", chineseName: "丹佛", simplifiedChineseName: "丹佛", japaneseName: "デンバー", koreanName: "덴버", queryCity: "Denver, CO", aliases: ["den"]),
        "houston": CityMetadata(englishName: "Houston", chineseName: "休士頓", simplifiedChineseName: "休斯顿", japaneseName: "ヒューストン", koreanName: "휴스턴", queryCity: "Houston, TX", aliases: ["hou", "iah", "休斯顿", "休斯敦"]),
        "new_orleans": CityMetadata(englishName: "New Orleans", chineseName: "紐奧良", simplifiedChineseName: "新奥尔良", japaneseName: "ニューオーリンズ", koreanName: "뉴올리언스", queryCity: "New Orleans, LA", aliases: ["nola", "msy", "新奥尔良"]),
        "san_jose": CityMetadata(englishName: "San Jose", chineseName: "聖荷西", simplifiedChineseName: "圣何塞", japaneseName: "サンノゼ", koreanName: "산호세", queryCity: "San Jose, CA", aliases: ["sj", "sjc", "silicon valley", "圣何塞", "矽谷"]),
        "san_diego": CityMetadata(englishName: "San Diego", chineseName: "聖地牙哥", simplifiedChineseName: "圣地亚哥", japaneseName: "サンディエゴ", koreanName: "샌디에이고", queryCity: "San Diego, CA", aliases: ["sd", "san", "圣地亚哥"]),
        "honolulu": CityMetadata(englishName: "Honolulu", chineseName: "檀香山", simplifiedChineseName: "檀香山", japaneseName: "ホノルル", koreanName: "호놀룰루", queryCity: "Honolulu, HI", aliases: ["hnl", "hawaii", "oahu", "夏威夷", "火奴魯魯", "火奴鲁鲁"]),
        "philadelphia": CityMetadata(englishName: "Philadelphia", chineseName: "費城", simplifiedChineseName: "费城", japaneseName: "フィラデルフィア", koreanName: "필라델피아", queryCity: "Philadelphia, PA", aliases: ["philly", "phl", "费城"]),
        "portland": CityMetadata(englishName: "Portland", chineseName: "波特蘭", simplifiedChineseName: "波特兰", japaneseName: "ポートランド", koreanName: "포틀랜드", queryCity: "Portland, OR", aliases: ["pdx", "波特兰"]),
        "chicago": CityMetadata(englishName: "Chicago", chineseName: "芝加哥", simplifiedChineseName: "芝加哥", japaneseName: "シカゴ", koreanName: "시카고", queryCity: "Chicago, IL", aliases: ["chi", "ord"]),
        "orlando": CityMetadata(englishName: "Orlando", chineseName: "奧蘭多", simplifiedChineseName: "奥兰多", japaneseName: "オーランド", koreanName: "올랜도", queryCity: "Orlando, FL", aliases: ["mco", "奥兰多"]),
        "nashville": CityMetadata(englishName: "Nashville", chineseName: "納什維爾", simplifiedChineseName: "纳什维尔", japaneseName: "ナッシュビル", koreanName: "내슈빌", queryCity: "Nashville, TN", aliases: ["bna", "纳什维尔"]),
        "salt_lake_city": CityMetadata(englishName: "Salt Lake City", chineseName: "鹽湖城", simplifiedChineseName: "盐湖城", japaneseName: "ソルトレイクシティ", koreanName: "솔트레이크시티", queryCity: "Salt Lake City, UT", aliases: ["slc", "盐湖城"]),
        "las_vegas": CityMetadata(englishName: "Las Vegas", chineseName: "拉斯維加斯", simplifiedChineseName: "拉斯维加斯", japaneseName: "ラスベガス", koreanName: "라스베이거스", queryCity: "Las Vegas, NV", aliases: ["vegas", "las", "拉斯维加斯"]),
        "miami": CityMetadata(englishName: "Miami", chineseName: "邁阿密", simplifiedChineseName: "迈阿密", japaneseName: "マイアミ", koreanName: "마이애미", queryCity: "Miami, FL", aliases: ["mia", "迈阿密"]),
        "washington_dc": CityMetadata(englishName: "Washington, D.C.", chineseName: "華盛頓特區", simplifiedChineseName: "华盛顿特区", japaneseName: "ワシントンD.C.", koreanName: "워싱턴 D.C.", queryCity: "Washington, DC", aliases: ["dc", "d.c.", "washington", "washington dc", "dmv", "華盛頓", "华盛顿"]),
        "phoenix": CityMetadata(englishName: "Phoenix", chineseName: "鳳凰城", simplifiedChineseName: "凤凰城", japaneseName: "フェニックス", koreanName: "피닉스", queryCity: "Phoenix, AZ", aliases: ["phx", "凤凰城"]),
        "seattle": CityMetadata(englishName: "Seattle", chineseName: "西雅圖", simplifiedChineseName: "西雅图", japaneseName: "シアトル", koreanName: "시애틀", queryCity: "Seattle, WA", aliases: ["sea", "西雅图"]),
        "boston": CityMetadata(englishName: "Boston", chineseName: "波士頓", simplifiedChineseName: "波士顿", japaneseName: "ボストン", koreanName: "보스턴", queryCity: "Boston, MA", aliases: ["bos", "波士顿"]),

        // Australia
        "melbourne": CityMetadata(englishName: "Melbourne", chineseName: "墨爾本", simplifiedChineseName: "墨尔本", japaneseName: "メルボルン", koreanName: "멜버른", queryCity: "Melbourne", aliases: ["mel", "墨尔本"]),
        "cairns": CityMetadata(englishName: "Cairns", chineseName: "凱恩斯", simplifiedChineseName: "凯恩斯", japaneseName: "ケアンズ", koreanName: "케언스", queryCity: "Cairns", aliases: ["cns", "凯恩斯"]),
        "sydney": CityMetadata(englishName: "Sydney", chineseName: "雪梨", simplifiedChineseName: "悉尼", japaneseName: "シドニー", koreanName: "시드니", queryCity: "Sydney", aliases: ["syd", "悉尼"]),
        "brisbane": CityMetadata(englishName: "Brisbane", chineseName: "布里斯本", simplifiedChineseName: "布里斯班", japaneseName: "ブリスベン", koreanName: "브리즈번", queryCity: "Brisbane", aliases: ["bne", "布里斯班"]),
        "perth": CityMetadata(englishName: "Perth", chineseName: "伯斯", simplifiedChineseName: "珀斯", japaneseName: "パース", koreanName: "퍼스", queryCity: "Perth", aliases: ["per", "珀斯"]),
        "gold_coast": CityMetadata(englishName: "Gold Coast", chineseName: "黃金海岸", simplifiedChineseName: "黄金海岸", japaneseName: "ゴールドコースト", koreanName: "골드코스트", queryCity: "Gold Coast", aliases: ["ool", "黄金海岸"]),
    ]

    private static let slugAliasNormalization: [String: String] = [
        "xi_an": "xian",
        "la": "los_angeles",
        "nyc": "new_york",
        "new_york_city": "new_york",
        "sf": "san_francisco",
        "hk": "hong_kong",
        "dc": "washington_dc",
        "washington_d_c": "washington_dc",
    ]

    private static let usCountryQualifiers: Set<String> = [
        "us", "usa", "u s", "u s a", "united states", "united states of america", "america", "美國", "美国",
    ]
    private static let taiwanCountryQualifiers: Set<String> = [
        "tw", "taiwan", "roc", "台灣", "台湾", "臺灣",
    ]
    private static let chinaCountryQualifiers: Set<String> = [
        "cn", "prc", "china", "mainland china", "中国", "中國",
    ]
    private static let japanCountryQualifiers: Set<String> = [
        "jp", "japan", "日本",
    ]
    private static let koreaCountryQualifiers: Set<String> = [
        "kr", "korea", "south korea", "republic of korea", "韓國", "韩国", "한국",
    ]
    private static let australiaCountryQualifiers: Set<String> = [
        "au", "aus", "australia", "澳洲", "澳大利亞", "澳大利亚",
    ]
    private static let usStateFullNamesByCode: [String: String] = [
        "az": "arizona",
        "ca": "california",
        "co": "colorado",
        "dc": "district of columbia",
        "fl": "florida",
        "ga": "georgia",
        "hi": "hawaii",
        "il": "illinois",
        "la": "louisiana",
        "ma": "massachusetts",
        "mn": "minnesota",
        "nv": "nevada",
        "ny": "new york",
        "or": "oregon",
        "pa": "pennsylvania",
        "tn": "tennessee",
        "tx": "texas",
        "ut": "utah",
        "wa": "washington",
    ]

    private static let citySpecificQualifiersBySlug: [String: Set<String>] = [
        // Taiwan
        "taipei": taiwanCountryQualifiers,
        "new_taipei": taiwanCountryQualifiers,
        "tainan": taiwanCountryQualifiers,
        "kaohsiung": taiwanCountryQualifiers,
        "taichung": taiwanCountryQualifiers,
        "taoyuan": taiwanCountryQualifiers,
        "chiayi": taiwanCountryQualifiers,
        "hsinchu": taiwanCountryQualifiers,
        "yilan": taiwanCountryQualifiers,
        "hualien": taiwanCountryQualifiers,
        "pingtung": taiwanCountryQualifiers,
        "changhua": taiwanCountryQualifiers,
        "taitung": taiwanCountryQualifiers,
        "nantou": taiwanCountryQualifiers,
        "keelung": taiwanCountryQualifiers,
        "yunlin": taiwanCountryQualifiers,
        "miaoli": taiwanCountryQualifiers,
        "penghu": taiwanCountryQualifiers,
        "kinmen": taiwanCountryQualifiers,
        "lienchiang": taiwanCountryQualifiers,

        // Mainland China (all 18 bundled cities)
        "shanghai": chinaCountryQualifiers,
        "beijing": chinaCountryQualifiers,
        "guangzhou": chinaCountryQualifiers.union(["gd", "guangdong", "廣東", "广东"]),
        "shenzhen": chinaCountryQualifiers.union(["gd", "guangdong", "廣東", "广东"]),
        "chengdu": chinaCountryQualifiers.union(["sc", "sichuan", "四川"]),
        "hangzhou": chinaCountryQualifiers.union(["zj", "zhejiang", "浙江"]),
        "xiamen": chinaCountryQualifiers.union(["fj", "fujian", "福建"]),
        "xian": chinaCountryQualifiers.union(["sn", "shaanxi", "陝西", "陕西"]),
        "suzhou": chinaCountryQualifiers.union(["js", "jiangsu", "江蘇", "江苏"]),
        "chongqing": chinaCountryQualifiers,
        "nanjing": chinaCountryQualifiers.union(["js", "jiangsu", "江蘇", "江苏"]),
        "wuhan": chinaCountryQualifiers.union(["hb", "hubei", "湖北"]),
        "changsha": chinaCountryQualifiers.union(["hn", "hunan", "湖南"]),
        "qingdao": chinaCountryQualifiers.union(["sd", "shandong", "山東", "山东"]),
        "kunming": chinaCountryQualifiers.union(["yn", "yunnan", "雲南", "云南"]),
        "lijiang": chinaCountryQualifiers.union(["yn", "yunnan", "雲南", "云南"]),
        "sanya": chinaCountryQualifiers.union(["hi", "hainan", "海南"]),
        "harbin": chinaCountryQualifiers.union(["hl", "heilongjiang", "黑龍江", "黑龙江"]),

        // Hong Kong & Macau
        "hong_kong": chinaCountryQualifiers.union(["hk", "hong kong", "hong kong sar", "香港"]),
        "macau": chinaCountryQualifiers.union(["mo", "macau", "macao", "macau sar", "澳門", "澳门"]),

        // Japan
        "tokyo": japanCountryQualifiers,
        "osaka": japanCountryQualifiers.union(["kansai", "關西", "关西"]),
        "kyoto": japanCountryQualifiers.union(["kansai", "關西", "关西"]),
        "sapporo": japanCountryQualifiers.union(["hokkaido", "北海道"]),
        "fukuoka": japanCountryQualifiers.union(["kyushu", "九州"]),
        "okinawa": japanCountryQualifiers,
        "nagoya": japanCountryQualifiers.union(["aichi", "愛知", "爱知"]),

        // South Korea
        "seoul": koreaCountryQualifiers,
        "busan": koreaCountryQualifiers,
        "jeju": koreaCountryQualifiers,

        // Australia
        "melbourne": australiaCountryQualifiers.union(["vic", "victoria"]),
        "cairns": australiaCountryQualifiers.union(["qld", "queensland"]),
        "sydney": australiaCountryQualifiers.union(["nsw", "new south wales"]),
        "brisbane": australiaCountryQualifiers.union(["qld", "queensland"]),
        "perth": australiaCountryQualifiers.union(["wa", "western australia"]),
        "gold_coast": australiaCountryQualifiers.union(["qld", "queensland"]),
    ]

    /// Returns `true` when `query` either omits explicit comma-separated geographic qualifiers
    /// (e.g. `"Portland"`) or every explicit qualifier matches the covered city's state/region/country
    /// (e.g. `"Portland, OR"`, `"Portland, Oregon"`, `"Portland, OR, USA"`).
    /// Returns `false` when an explicit qualifier conflicts (e.g. `"Portland, ME"` vs covered Portland, OR).
    static func matchesGeographicQualifiers(query: String, forCitySlug slug: String) -> Bool {
        let segments = query
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { normalizeSearchToken(String($0)) }
            .filter { !$0.isEmpty }
        guard segments.count > 1 else { return true }

        let qualifiers = segments.dropFirst()
        guard let allowed = allowedQualifiers(forCitySlug: slug) else {
            return false
        }
        return qualifiers.allSatisfy { qualifier in
            let compact = compactSearchToken(qualifier)
            return allowed.contains(qualifier) || (!compact.isEmpty && allowed.contains(compact))
        }
    }

    private static func allowedQualifiers(forCitySlug slug: String) -> Set<String>? {
        if let explicit = citySpecificQualifiersBySlug[slug] {
            return explicit
        }
        guard let meta = metadataBySlug[slug] else { return nil }
        let queryParts = meta.queryCity
            .split(separator: ",")
            .map { normalizeSearchToken(String($0)) }
            .filter { !$0.isEmpty }
        guard queryParts.count > 1 else { return nil }

        let stateCode = queryParts[1]
        var allowed = usCountryQualifiers
        allowed.insert(stateCode)
        if let fullState = usStateFullNamesByCode[stateCode] {
            allowed.insert(fullState)
        }
        if stateCode == "dc" {
            allowed.insert("d c")
        }
        return allowed
    }

    static func normalizeCitySlug(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        let primary = trimmed.split(separator: ",", maxSplits: 1).first.map(String.init) ?? trimmed
        let parts = primary
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        let slug = parts.joined(separator: "_")
        guard !slug.isEmpty else { return "" }
        return slugAliasNormalization[slug] ?? slug
    }

    /// Derives the deterministically sorted covered-cities catalog from canonical places.
    /// Ignores invalid `(0,0)` / `NaN` / out-of-bounds coordinates, deduplicates places by `savvyPlaceId`,
    /// computes median city center coordinates, and falls back cleanly when no valid cities exist.
    static func coveredCities(
        from places: [CanonicalPlaceRecord],
        fallback: [StarterBundleCityPreset] = fallbackDefaults
    ) -> [StarterBundleCityPreset] {
        struct Bucket {
            var seenPlaceKeys: Set<String> = []
            var latitudes: [Double] = []
            var longitudes: [Double] = []
        }

        var buckets: [String: Bucket] = [:]
        for record in places {
            let slug = normalizeCitySlug(record.city)
            guard !slug.isEmpty else { continue }
            let lat = record.canonicalWgs84.lat
            let lng = record.canonicalWgs84.lng
            guard StarterBundleFilter.isUsableCoordinate(latitude: lat, longitude: lng) else { continue }

            let trimmedID = record.savvyPlaceId.trimmingCharacters(in: .whitespacesAndNewlines)
            let dedupKey = trimmedID.isEmpty
                ? record.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                : trimmedID
            guard !dedupKey.isEmpty else { continue }

            var bucket = buckets[slug] ?? Bucket()
            guard bucket.seenPlaceKeys.insert(dedupKey).inserted else { continue }
            bucket.latitudes.append(lat)
            bucket.longitudes.append(lng)
            buckets[slug] = bucket
        }

        var derived: [StarterBundleCityPreset] = []
        derived.reserveCapacity(buckets.count)

        for (slug, bucket) in buckets {
            guard !bucket.latitudes.isEmpty else { continue }
            var centerLat = median(bucket.latitudes)
            var centerLng = median(bucket.longitudes)
            if !StarterBundleFilter.isUsableCoordinate(latitude: centerLat, longitude: centerLng) {
                centerLat = bucket.latitudes[0]
                centerLng = bucket.longitudes[0]
            }
            guard StarterBundleFilter.isUsableCoordinate(latitude: centerLat, longitude: centerLng) else {
                continue
            }

            let meta = metadataBySlug[slug]
            let fallbackTitle = slug
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")

            derived.append(
                StarterBundleCityPreset(
                    id: slug,
                    englishName: meta?.englishName ?? fallbackTitle,
                    chineseName: meta?.chineseName ?? fallbackTitle,
                    simplifiedChineseName: meta?.simplifiedChineseName ?? meta?.chineseName ?? fallbackTitle,
                    japaneseName: meta?.japaneseName ?? meta?.englishName ?? fallbackTitle,
                    koreanName: meta?.koreanName ?? meta?.englishName ?? fallbackTitle,
                    queryCity: meta?.queryCity ?? fallbackTitle,
                    latitude: centerLat,
                    longitude: centerLng,
                    placeCount: bucket.seenPlaceKeys.count,
                    aliases: meta?.aliases ?? []
                )
            )
        }

        guard !derived.isEmpty else {
            return sortDeterministically(fallback)
        }
        return sortDeterministically(derived)
    }

    static func sortDeterministically(_ cities: [StarterBundleCityPreset]) -> [StarterBundleCityPreset] {
        cities.sorted { lhs, rhs in
            if lhs.placeCount != rhs.placeCount {
                return lhs.placeCount > rhs.placeCount
            }
            return lhs.id < rhs.id
        }
    }

    /// Pure, deterministic bilingual + alias filter for covered cities.
    /// Matches English name, Traditional/Simplified Chinese name, slug, and aliases (e.g. `LA` -> Los Angeles)
    /// case-insensitively while avoiding false mid-word matches on 1-2 character Latin queries.
    static func filterCoveredCities(
        _ cities: [StarterBundleCityPreset],
        query: String,
        language: AppLanguage = .english
    ) -> [StarterBundleCityPreset] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return cities }

        let normalizedQuery = normalizeSearchToken(trimmed)
        let compactQuery = compactSearchToken(trimmed)
        guard !normalizedQuery.isEmpty || !compactQuery.isEmpty else { return [] }

        let allowSubstringMatch = !compactQuery.unicodeScalars.allSatisfy(\.isASCII) || compactQuery.count >= 3

        var scored: [(tier: Int, index: Int)] = []
        scored.reserveCapacity(cities.count)
        for idx in cities.indices {
            if let tier = matchTier(
                for: cities[idx],
                normalizedQuery: normalizedQuery,
                compactQuery: compactQuery,
                allowSubstringMatch: allowSubstringMatch
            ) {
                scored.append((tier, idx))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            let lp = cities[lhs.index], rp = cities[rhs.index]
            return lp.placeCount != rp.placeCount ? lp.placeCount > rp.placeCount : lp.id < rp.id
        }
        return scored.map { cities[$0.index] }
    }

    static func filterCoveredCities(
        query: String,
        language: AppLanguage = .english
    ) -> [StarterBundleCityPreset] {
        filterCoveredCities(defaults, query: query, language: language)
    }

    /// Returns a covered city when the user's free-text query is an exact match for a covered city's
    /// name, Chinese name, slug, or alias (so pressing Enter on "LA" or "洛杉磯" routes directly to it).
    static func exactCoveredCityMatch(
        for query: String,
        in cities: [StarterBundleCityPreset]
    ) -> StarterBundleCityPreset? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalizedQuery = normalizeSearchToken(trimmed)
        let compactQuery = compactSearchToken(trimmed)
        guard !normalizedQuery.isEmpty || !compactQuery.isEmpty else { return nil }

        let exactMatches = cities.filter { preset in
            preset.searchIndex.keys.contains { entry in
                (!normalizedQuery.isEmpty && entry.normalized == normalizedQuery)
                    || (!compactQuery.isEmpty && entry.compact == compactQuery)
            }
        }
        return sortDeterministically(exactMatches).first
    }

    private static func matchTier(
        for preset: StarterBundleCityPreset,
        normalizedQuery: String,
        compactQuery: String,
        allowSubstringMatch: Bool
    ) -> Int? {
        var bestTier: Int?

        for entry in preset.searchIndex.keys {
            // Tier 0: exact match on name, slug, or alias (e.g. "LA" -> Los Angeles)
            if (!normalizedQuery.isEmpty && entry.normalized == normalizedQuery)
                || (!compactQuery.isEmpty && entry.compact == compactQuery) {
                return 0
            }

            // Tier 1: prefix match on full label or any word boundary (e.g. "tai" -> Taipei, "vegas" -> Las Vegas)
            let isPrefixMatch = (!normalizedQuery.isEmpty && entry.normalized.hasPrefix(normalizedQuery))
                || (!compactQuery.isEmpty && entry.compact.hasPrefix(compactQuery))
                || (!normalizedQuery.isEmpty && entry.tailWords.contains { $0.hasPrefix(normalizedQuery) })
            if isPrefixMatch {
                bestTier = min(bestTier ?? 1, 1)
                continue
            }

            // Tier 2: substring match for CJK queries or 3+ character ASCII queries
            if allowSubstringMatch {
                let isSubstringMatch = (!normalizedQuery.isEmpty && entry.normalized.contains(normalizedQuery))
                    || (!compactQuery.isEmpty && entry.compact.contains(compactQuery))
                if isSubstringMatch {
                    bestTier = min(bestTier ?? 2, 2)
                }
            }
        }
        return bestTier
    }

    private static func buildPreparedSearchKeys(
        id: String,
        englishName: String,
        chineseName: String,
        simplifiedChineseName: String,
        japaneseName: String,
        koreanName: String,
        queryCity: String,
        aliases: [String]
    ) -> [PreparedSearchKey] {
        // Use the primary city segment of queryCity (before any ", ST" state suffix)
        // so state codes like "New Orleans, LA" never hijack "LA" queries.
        let primaryQueryCity = queryCity.split(separator: ",", maxSplits: 1).first.map(String.init) ?? queryCity
        let spacedID = id.replacingOccurrences(of: "_", with: " ")
        let rawKeys = [englishName, chineseName, simplifiedChineseName, japaneseName, koreanName, primaryQueryCity, id, spacedID] + aliases
        var seen = Set<String>()
        var prepared: [PreparedSearchKey] = []
        prepared.reserveCapacity(rawKeys.count)
        for raw in rawKeys {
            let norm = normalizeSearchToken(raw)
            let comp = compactSearchToken(raw)
            guard (!norm.isEmpty || !comp.isEmpty), seen.insert("\(norm)|\(comp)").inserted else { continue }
            let parts = norm.split(separator: " ")
            prepared.append(PreparedSearchKey(
                normalized: norm,
                compact: comp,
                tailWords: parts.count > 1 ? parts.dropFirst().map(String.init) : []
            ))
        }
        return prepared
    }

    private static func normalizeSearchToken(_ raw: String) -> String {
        let folded = raw
            .replacingOccurrences(of: "臺", with: "台")
            .lowercased()
        let separated = folded.map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : " "
        }
        return String(separated)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func compactSearchToken(_ raw: String) -> String {
        let folded = raw
            .replacingOccurrences(of: "臺", with: "台")
            .lowercased()
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    /// A locality name alone is ambiguous. Never substitute a city based on language or region.
    static func localPreset(for fix: ResolvedCityLocation, in cities: [Self]) -> Self? {
        guard StarterBundleFilter.isUsableCoordinate(latitude: fix.latitude, longitude: fix.longitude) else { return nil }
        let primary = String(fix.cityLabel.prefix { $0 != "," })
        let slug = normalizeCitySlug(primary)
        let match = cities.first { $0.id == slug } ?? exactCoveredCityMatch(for: primary, in: cities)
        func distance(_ city: Self) -> Double {
            CanonicalSocialConsensusStore.metersDistance(
                lat1: fix.latitude, lng1: fix.longitude, lat2: city.latitude, lng2: city.longitude
            )
        }
        if let match, distance(match) <= SavvyStarterBundleService.bundledCoordinateFallbackMaxDistanceMeters {
            return match
        }
        // If reverse geocoding failed, only infer a city close to its covered center.
        guard primary.isEmpty, let nearest = cities.min(by: { distance($0) < distance($1) }),
              distance(nearest) <= 12_000 else { return nil }
        return nearest
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }
}

enum StarterBundleLocationMode: Equatable, Sendable {
    case ready
    case permissionDenied
    case locationUnavailable

    var emphasizesCoveredCities: Bool {
        self != .ready
    }

    static func from(
        authorizationStatus: CLAuthorizationStatus,
        lastError: StarterLocationError? = nil
    ) -> StarterBundleLocationMode {
        if authorizationStatus == .denied || authorizationStatus == .restricted {
            return .permissionDenied
        }
        switch lastError {
        case .permissionDenied:
            return .permissionDenied
        case .unavailable, .cityNotFound:
            return .locationUnavailable
        case nil:
            return .ready
        }
    }

    func guidanceTitle(language: AppLanguage) -> String? {
        switch self {
        case .ready:
            return nil
        case .permissionDenied:
            return language.localized(
                english: "Location is off — pick a Savvy city below",
                traditionalChinese: "定位已關閉，直接挑選 Savvy 已收錄城市",
                simplifiedChinese: "定位已关闭，直接挑选 Savvy 已收录城市",
                japanese: "位置情報がオフです — 下の Savvy 対応都市から選択",
                korean: "위치가 꺼져 있어요 — 아래 Savvy 지원 도시를 선택하세요"
            )
        case .locationUnavailable:
            return language.localized(
                english: "Couldn’t detect your city — pick a Savvy city below",
                traditionalChinese: "暫時無法取得定位，直接挑選 Savvy 已收錄城市",
                simplifiedChinese: "暂时无法获取定位，直接挑选 Savvy 已收录城市",
                japanese: "現在地を取得できませんでした — 下の Savvy 対応都市から選択",
                korean: "현재 도시를 확인할 수 없어요 — 아래 Savvy 지원 도시를 선택하세요"
            )
        }
    }

    func guidanceBody(coveredCityCount: Int, language: AppLanguage) -> String? {
        let count = max(0, coveredCityCount)
        switch self {
        case .ready:
            return nil
        case .permissionDenied:
            return language.localized(
                english: "Browse \(count) covered cities with zero-ad local picks, or search any city by name. Nothing is saved until you confirm.",
                traditionalChinese: "瀏覽 \(count) 座已收錄的無業配精選城市，或直接輸入任何城市名稱搜尋。確認之前不會加入任何地點。",
                simplifiedChinese: "浏览 \(count) 座已收录的无广精选城市，或直接输入任何城市名称搜索。确认前不会保存任何地点。",
                japanese: "PRなしの地元厳選スポットが揃う\(count)の対応都市を見るか、都市名で検索できます。確認するまで保存されません。",
                korean: "광고 없는 로컬 추천이 담긴 \(count)개 지원 도시를 둘러보거나 원하는 도시를 검색해 보세요. 확인 전에는 저장되지 않아요."
            )
        case .locationUnavailable:
            return language.localized(
                english: "Pick from \(count) covered cities below, or type any city above to build a local bundle. Nothing is saved until you confirm.",
                traditionalChinese: "從下方 \(count) 座已收錄城市挑選，或在上方輸入任何城市建立精選包。確認之前不會加入任何地點。",
                simplifiedChinese: "从下方 \(count) 座已收录城市挑选，或在上方输入任何城市生成精选包。确认前不会保存任何地点。",
                japanese: "下の\(count)の対応都市から選ぶか、上で都市名を入力してローカルパックを作成できます。確認するまで保存されません。",
                korean: "아래 \(count)개 지원 도시에서 고르거나 위에서 도시를 입력해 로컬 팩을 만들어 보세요. 확인 전에는 저장되지 않아요."
            )
        }
    }

    func locateButtonTitle(language: AppLanguage) -> String {
        switch self {
        case .ready:
            return language.localized(
                english: "Use my current city",
                traditionalChinese: "定位我現在的城市",
                simplifiedChinese: "定位我当前的城市",
                japanese: "現在の都市を使う",
                korean: "현재 도시 사용"
            )
        case .permissionDenied:
            return language.localized(
                english: "Try locating again",
                traditionalChinese: "重新嘗試定位",
                simplifiedChinese: "重新尝试定位",
                japanese: "もう一度現在地を取得",
                korean: "위치 다시 시도"
            )
        case .locationUnavailable:
            return language.localized(
                english: "Retry current city",
                traditionalChinese: "重新定位目前城市",
                simplifiedChinese: "重新定位当前城市",
                japanese: "現在地を再取得",
                korean: "현재 도시 다시 찾기"
            )
        }
    }
}

// MARK: - Pure Filtering & Diversity Invariants

nonisolated enum StarterBundleFilter {
    private static let excludedChainTokens: [String] = [
        "starbucks",
        "mcdonald's",
        "mcdonalds",
        "subway",
        "dunkin'",
        "dunkin donuts",
        "wendy's",
        "wendys",
        "taco bell",
        "burger king",
        "kfc",
        "kentucky fried chicken",
        "domino's",
        "dominos",
        "pizza hut",
        "7-eleven",
        "7 eleven",
        "chipotle",
        "chick-fil-a",
        "panera bread",
        "panda express",
        "popeyes",
        "jack in the box",
        "carl's jr",
        "sonic drive-in",
        "little caesars",
        "papa john's",
        "arby's",
        "whataburger",
        "denny's",
        "ihop",
        "applebee's",
        "chili's",
        "olive garden",
        "cheesecake factory",
        "familymart",
        "lawson",
        "luckin coffee",
        "星巴克",
        "麥當勞",
        "麦当劳",
        "肯德基",
        "瑞幸咖啡",
    ]

    static func isUsableCoordinate(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite
            && longitude.isFinite
            && (-90.0...90.0).contains(latitude)
            && (-180.0...180.0).contains(longitude)
            && !(abs(latitude) < 0.0001 && abs(longitude) < 0.0001)
    }

    static func isExcludedChain(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let folded = trimmed.lowercased()
        for token in excludedChainTokens {
            if token.unicodeScalars.allSatisfy({ $0.isASCII }) {
                if matchesWordBoundary(folded, token: token) {
                    return true
                }
            } else if folded.contains(token) {
                return true
            }
        }
        return false
    }

    private static func matchesWordBoundary(_ haystack: String, token: String) -> Bool {
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: token, range: searchStart..<haystack.endIndex) {
            let beforeOK: Bool
            if range.lowerBound == haystack.startIndex {
                beforeOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                beforeOK = !prev.isLetter && !prev.isNumber
            }
            let afterOK: Bool
            if range.upperBound == haystack.endIndex {
                afterOK = true
            } else {
                let next = haystack[range.upperBound]
                afterOK = !next.isLetter && !next.isNumber
            }
            if beforeOK && afterOK { return true }
            searchStart = range.upperBound
        }
        return false
    }

    static func normalizeCategory(_ raw: String?) -> String {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return "food" }
        let tokens = Set(
            value
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
        )
        if value.contains("cafe") || value.contains("coffee") || value.contains("espresso") || value.contains("tea") || value.contains("bakery") {
            return "cafe"
        }
        if value.contains("dessert") || value.contains("pastry") || value.contains("ice") {
            return "dessert"
        }
        // Check barbecue/restaurant/sushi/salad before bar so compound food types never match "bar".
        if value.contains("barbecue")
            || value.contains("bbq")
            || value.contains("restaurant")
            || value.contains("food")
            || value.contains("bistro")
            || value.contains("diner")
            || value.contains("ramen")
            || value.contains("sushi")
            || value.contains("salad")
            || value.contains("taco")
            || value.contains("pizza")
            || value.contains("steak")
            || value.contains("brunch")
            || value.contains("noodle")
        {
            return "food"
        }
        if tokens.contains("bar")
            || tokens.contains("pub")
            || value.contains("cocktail")
            || value.contains("brewery")
            || value.contains("winery")
            || value.contains("nightlife")
        {
            return "bar"
        }
        if value.contains("night_market") || value.contains("night market") {
            return "night_market"
        }
        if value.contains("attraction")
            || value.contains("street_walk")
            || value.contains("street walk")
            || value.contains("museum")
            || value.contains("park")
            || value.contains("gallery")
            || value.contains("landmark")
            || value.contains("temple")
            || value.contains("shrine")
            || value.contains("viewpoint")
            || value.contains("sightseeing")
        {
            return "attraction"
        }
        if value.contains("shop") || value.contains("market") || value.contains("book") {
            return "shopping"
        }
        if value.contains("hotel") || value.contains("lodging") {
            return "hotel"
        }
        return "food"
    }

    /// Deduplicates by normalized name, removes invalid coordinates and chain stores,
    /// and interleaves categories so starter packs offer a balanced mix.
    static func selectDiverse(_ candidates: [StarterBundlePlace], limit: Int) -> [StarterBundlePlace] {
        let clampedLimit = max(1, min(limit, 10))
        var seenNames: Set<String> = []
        var categoryOrder: [String] = []
        var buckets: [String: [StarterBundlePlace]] = [:]

        for item in candidates {
            guard isUsableCoordinate(latitude: item.latitude, longitude: item.longitude) else { continue }
            let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, !isExcludedChain(cleanName) else { continue }
            let nameKey = cleanName
                .lowercased()
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            guard seenNames.insert(nameKey).inserted else { continue }

            let category = normalizeCategory(item.category)
            if buckets[category] == nil {
                categoryOrder.append(category)
            }
            buckets[category, default: []].append(item)
        }

        var selected: [StarterBundlePlace] = []
        selected.reserveCapacity(min(clampedLimit, seenNames.count))
        var round = 0
        while selected.count < clampedLimit {
            var addedAny = false
            for category in categoryOrder {
                guard let bucket = buckets[category], round < bucket.count else { continue }
                selected.append(bucket[round])
                addedAny = true
                if selected.count >= clampedLimit { break }
            }
            if !addedAny { break }
            round += 1
        }
        return selected
    }
}

// MARK: - One-Shot City Locator

enum StarterLocationError: Equatable, Error {
    case permissionDenied
    case unavailable
    case cityNotFound
}

struct ResolvedCityLocation: Equatable, Sendable {
    let cityLabel: String
    let latitude: Double
    let longitude: Double
}

@MainActor
final class StarterBundleCityLocator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Result<CLLocationCoordinate2D, StarterLocationError>, Never>?
    private var timeoutTask: Task<Void, Never>?

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    var isDenied: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    func locationMode(lastError: StarterLocationError? = nil) -> StarterBundleLocationMode {
        StarterBundleLocationMode.from(authorizationStatus: authorizationStatus, lastError: lastError)
    }

    func resolveCurrentCity(language: AppLanguage) async -> Result<ResolvedCityLocation, StarterLocationError> {
        let coordResult = await requestCurrentCoordinate()
        switch coordResult {
        case .failure(let error):
            return .failure(error)
        case .success(let coordinate):
            let cityLabel = await reverseGeocodeCity(coordinate: coordinate, language: language) ?? ""
            return .success(
                ResolvedCityLocation(
                    cityLabel: cityLabel,
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude
                )
            )
        }
    }

    func resolveCityQuery(_ query: String, language: AppLanguage) async -> Result<ResolvedCityLocation, StarterLocationError> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.cityNotFound) }
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.geocodeAddressString(trimmed, in: nil, preferredLocale: Locale(identifier: language.rawValue))
            guard let first = placemarks.first,
                  let location = first.location,
                  StarterBundleFilter.isUsableCoordinate(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                  ) else {
                return .failure(.cityNotFound)
            }
            let label = Self.formatPlacemarkCity(first) ?? trimmed
            return .success(
                ResolvedCityLocation(
                    cityLabel: label,
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                )
            )
        } catch {
            return .failure(.cityNotFound)
        }
    }

    private func requestCurrentCoordinate() async -> Result<CLLocationCoordinate2D, StarterLocationError> {
        await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if Task.isCancelled {
                    cont.resume(returning: .failure(.unavailable))
                    return
                }
                if continuation != nil {
                    finish(.failure(.unavailable))
                }
                continuation = cont
                manager.delegate = self
                manager.desiredAccuracy = kCLLocationAccuracyKilometer

                switch manager.authorizationStatus {
                case .notDetermined:
                    manager.requestWhenInUseAuthorization()
                case .denied, .restricted:
                    finish(.failure(.permissionDenied))
                case .authorizedWhenInUse, .authorizedAlways:
                    requestFix()
                @unknown default:
                    finish(.failure(.unavailable))
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                self?.finish(.failure(.unavailable))
            }
        }
    }

    private func requestFix() {
        // Waiting for the permission decision must not consume the location timeout.
        guard timeoutTask == nil else { return }
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.finish(.failure(.unavailable))
        }
        manager.requestLocation()
    }

    private func reverseGeocodeCity(coordinate: CLLocationCoordinate2D, language: AppLanguage) async -> String? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: language.rawValue)).first else {
            return nil
        }
        return Self.formatPlacemarkCity(placemark)
    }

    private static func formatPlacemarkCity(_ placemark: CLPlacemark) -> String? {
        let locality = placemark.locality?.trimmingCharacters(in: .whitespacesAndNewlines)
        let admin = placemark.administrativeArea?.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = placemark.country?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let locality, !locality.isEmpty {
            if let admin, !admin.isEmpty, admin.count <= 4, admin.lowercased() != locality.lowercased() {
                return "\(locality), \(admin)"
            }
            return locality
        }
        if let admin, !admin.isEmpty { return admin }
        if let country, !country.isEmpty { return country }
        return nil
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, StarterLocationError>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(returning: result)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard continuation != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                requestFix()
            case .denied, .restricted:
                finish(.failure(.permissionDenied))
            case .notDetermined:
                break
            @unknown default:
                finish(.failure(.unavailable))
            }
        }
    }

    static func isUsableFix(_ fix: CLLocation, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(fix.timestamp)
        return age >= -5 && age < SaveLocationFreshness.maxAge
            && (0...10_000).contains(fix.horizontalAccuracy)
            && StarterBundleFilter.isUsableCoordinate(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fix = locations.last
        Task { @MainActor in
            guard isAuthorized, let fix, Self.isUsableFix(fix) else {
                finish(.failure(.unavailable))
                return
            }
            finish(.success(fix.coordinate))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            finish(.failure(.unavailable))
        }
    }
}

// MARK: - 2-Tier Starter Bundle Service (Backend + On-Device Apple MapKit Fallback)

@MainActor
final class SavvyStarterBundleService {
    static let shared = SavvyStarterBundleService()

    static let backendStarterPackPath = "/public/v0/starter-pack"

    private enum CanonicalIndexFingerprint: Equatable {
        case storeRevision(UInt64)
        case contentDigest(count: Int, digest: Int)
    }

    private struct CanonicalCityIndex {
        let fingerprint: CanonicalIndexFingerprint
        let bySlug: [String: [CanonicalPlaceRecord]]
        let validCoordinateRecords: [CanonicalPlaceRecord]
    }

    private let apiBaseURL: String?
    private let session: URLSession
    private let canonicalPlacesProvider: @MainActor () -> [CanonicalPlaceRecord]
    private let canonicalRevisionProvider: (@MainActor () -> UInt64)?
    private let verifiedSourcesProvider: @MainActor (String) -> [PlaceSocialSource]?
    private let mapKitPlacesProvider: (String, Double, Double, Int, StarterBundleFocus) async -> [StarterBundlePlace]
    private var bundleCache: [String: StarterBundle] = [:]
    private var bundleCacheOrder: [String] = []
    private var canonicalIndex: CanonicalCityIndex?
    private var lastBundleCacheFingerprint: CanonicalIndexFingerprint?
    private static let maxCachedCities = 36
    static let bundledCitySlugMaxDistanceMeters: Double = 100_000.0
    static let bundledCoordinateFallbackMaxDistanceMeters: Double = 24_000.0

    init(
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
        session: URLSession = .shared,
        canonicalPlacesProvider: (@MainActor () -> [CanonicalPlaceRecord])? = nil,
        canonicalRevisionProvider: (@MainActor () -> UInt64)? = nil,
        verifiedSourcesProvider: @escaping @MainActor (String) -> [PlaceSocialSource]? = { savvyPlaceID in
            CanonicalSocialConsensusStore.shared.resolvedPlace(bySavvyID: savvyPlaceID)?.verifiedSources
        },
        mapKitPlacesProvider: ((String, Double, Double, Int) async -> [StarterBundlePlace])? = nil
    ) {
        self.apiBaseURL = apiBaseURL
        self.session = session
        if let canonicalPlacesProvider {
            self.canonicalPlacesProvider = canonicalPlacesProvider
            self.canonicalRevisionProvider = canonicalRevisionProvider
        } else {
            self.canonicalPlacesProvider = { CanonicalSocialConsensusStore.shared.places }
            self.canonicalRevisionProvider = canonicalRevisionProvider ?? { CanonicalSocialConsensusStore.shared.revision }
        }
        self.verifiedSourcesProvider = verifiedSourcesProvider
        if let customProvider = mapKitPlacesProvider {
            self.mapKitPlacesProvider = { city, latitude, longitude, limit, focus in
                let results = await customProvider(city, latitude, longitude, limit)
                return results.filter { focus.matches(rawCategory: $0.category) }
            }
        } else {
            self.mapKitPlacesProvider = { city, latitude, longitude, limit, focus in
                await Self.searchAppleMapKitStarterPlaces(
                    city: city,
                    latitude: latitude,
                    longitude: longitude,
                    limit: limit,
                    focus: focus
                )
            }
        }
    }

    static func clampedLimit(_ limit: Int) -> Int {
        max(3, min(limit, 10))
    }

    static func cacheKey(
        city: String,
        latitude: Double?,
        longitude: Double?,
        limit: Int,
        language: AppLanguage = .english,
        focus: StarterBundleFocus = .all
    ) -> String {
        let slug = city
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let langTag = language.rawValue
        let focusSuffix = focus == .all ? "" : ":f\(focus.rawValue)"
        if let latitude, let longitude,
           StarterBundleFilter.isUsableCoordinate(latitude: latitude, longitude: longitude) {
            let latBucket = String(format: "%.1f", (latitude * 5).rounded() / 5)
            let lngBucket = String(format: "%.1f", (longitude * 5).rounded() / 5)
            return "\(slug)@\(latBucket),\(lngBucket):\(langTag):l\(limit)\(focusSuffix)"
        }
        return "\(slug):\(langTag):l\(limit)\(focusSuffix)"
    }

    /// Resolves a location-aware Starter Bundle via 3 tiers with in-memory city caching:
    /// 1. Backend cached `GET /public/v0/starter-pack` (serves Savvy zero-ad canonical consensus for covered cities,
    ///    or cached Google Places local favorites for any other city)
    /// 2. Bundled on-device `CanonicalSocialConsensusStore` zero-ad picks for covered cities (instant offline fallback)
    /// 3. Parallel on-device Apple MapKit `MKLocalSearch` fallback (works in any uncovered city even offline)
    func fetchStarterBundle(
        city: String,
        latitude: Double?,
        longitude: Double?,
        limit: Int = 6,
        language: AppLanguage = .english,
        displayCityLabel: String? = nil,
        focus: StarterBundleFocus = .all
    ) async -> StarterBundle {
        let clampedLimit = Self.clampedLimit(limit)
        let trimmedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryCity = trimmedCity.isEmpty ? "Nearby" : String(trimmedCity.prefix(80))
        let trimmedDisplay = displayCityLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDisplayCity = (trimmedDisplay?.isEmpty == false) ? String(trimmedDisplay!.prefix(80)) : queryCity
        let key = Self.cacheKey(
            city: queryCity,
            latitude: latitude,
            longitude: longitude,
            limit: clampedLimit,
            language: language,
            focus: focus
        )

        invalidateCachesIfCanonicalDataChanged()

        if let cached = bundleCache[key] {
            if cached.cityLabel == resolvedDisplayCity {
                return cached
            }
            return StarterBundle(
                cityLabel: resolvedDisplayCity,
                source: cached.source,
                places: cached.places,
                focus: cached.focus
            )
        }

        // Tier 1: Backend `/public/v0/starter-pack` (canonical consensus + cached Google local favorites)
        if let remote = await fetchRemoteStarterPack(
            city: queryCity,
            latitude: latitude,
            longitude: longitude,
            limit: clampedLimit,
            language: language,
            focus: focus
        ), !remote.places.isEmpty {
            // Protect against legacy/un-deployed servers that ignore `?focus=food|travel` and return a
            // mixed pack that starves down to 1–2 places after client-side focus filtering.
            if focus != .all, remote.places.count < clampedLimit {
                let bundledCanonical = buildBundledCanonicalPlaces(
                    city: queryCity,
                    latitude: latitude,
                    longitude: longitude,
                    limit: clampedLimit,
                    language: language,
                    focus: focus
                )
                if bundledCanonical.count > remote.places.count {
                    let result = StarterBundle(
                        cityLabel: resolvedDisplayCity,
                        source: .savvyConsensus,
                        places: bundledCanonical,
                        focus: focus
                    )
                    storeInCache(key: key, bundle: result)
                    return result
                }
            }
            let result = StarterBundle(
                cityLabel: (trimmedDisplay?.isEmpty == false) ? resolvedDisplayCity : remote.cityLabel,
                source: remote.source,
                places: remote.places,
                focus: focus
            )
            storeInCache(key: key, bundle: result)
            return result
        }

        // Tier 2: Bundled on-device Savvy canonical places for covered cities (O(1) city-slug index)
        let bundledCanonical = buildBundledCanonicalPlaces(
            city: queryCity,
            latitude: latitude,
            longitude: longitude,
            limit: clampedLimit,
            language: language,
            focus: focus
        )
        if !bundledCanonical.isEmpty {
            let result = StarterBundle(
                cityLabel: resolvedDisplayCity,
                source: .savvyConsensus,
                places: bundledCanonical,
                focus: focus
            )
            storeInCache(key: key, bundle: result)
            return result
        }

        // Tier 3: Parallel on-device Apple MapKit search around the user's coordinate/city
        if let lat = latitude, let lng = longitude,
           StarterBundleFilter.isUsableCoordinate(latitude: lat, longitude: lng) {
            let mapKitPlaces = await mapKitPlacesProvider(queryCity, lat, lng, clampedLimit, focus)
            let filtered = mapKitPlaces.filter {
                focus.matches(rawCategory: $0.category) && Self.isNearby($0.latitude, $0.longitude, lat, lng)
            }
            let diverse = StarterBundleFilter.selectDiverse(filtered, limit: clampedLimit)
            if !diverse.isEmpty {
                let result = StarterBundle(
                    cityLabel: resolvedDisplayCity,
                    source: .appleMapsNearby,
                    places: diverse,
                    focus: focus
                )
                storeInCache(key: key, bundle: result)
                return result
            }
        }

        return StarterBundle(cityLabel: resolvedDisplayCity, source: .localFavorites, places: [], focus: focus)
    }

    private static func isNearby(_ lat: Double, _ lng: Double, _ centerLat: Double, _ centerLng: Double) -> Bool {
        CanonicalSocialConsensusStore.metersDistance(lat1: lat, lng1: lng, lat2: centerLat, lng2: centerLng)
            <= bundledCoordinateFallbackMaxDistanceMeters
    }

    /// Empty Saved previews are local only. The confirmation sheet uses the same records.
    func preview(for fix: ResolvedCityLocation, cities: [StarterBundleCityPreset],
                 language: AppLanguage, focus: StarterBundleFocus = .all) -> StarterBundle? {
        guard let city = StarterBundleCityPreset.localPreset(for: fix, in: cities) else { return nil }
        let places = buildBundledCanonicalPlaces(
            city: city.queryCity, latitude: fix.latitude, longitude: fix.longitude,
            limit: 6, language: language, focus: focus
        ).filter { Self.isNearby($0.latitude, $0.longitude, fix.latitude, fix.longitude) }
        guard !places.isEmpty else { return nil }
        return StarterBundle(cityLabel: city.label(language: language), source: .savvyConsensus, places: places, focus: focus)
    }

    private static func contentFingerprint(for records: [CanonicalPlaceRecord]) -> CanonicalIndexFingerprint {
        var hasher = Hasher()
        hasher.combine(records.count)
        for record in records {
            hasher.combine(record.savvyPlaceId)
            hasher.combine(record.canonicalName)
            hasher.combine(record.category)
            hasher.combine(record.city)
            hasher.combine(record.packVersion)
            hasher.combine(record.updatedAt)
            hasher.combine(record.canonicalWgs84.lat.bitPattern)
            hasher.combine(record.canonicalWgs84.lng.bitPattern)
            hasher.combine(record.unbiasedConsensus.sourceCount)
            hasher.combine(record.unbiasedConsensus.summary)
            hasher.combine(record.unbiasedConsensus.summaryEn)
        }
        return .contentDigest(count: records.count, digest: hasher.finalize())
    }

    private func currentCanonicalFingerprint(records: [CanonicalPlaceRecord]? = nil) -> CanonicalIndexFingerprint {
        if let canonicalRevisionProvider {
            return .storeRevision(canonicalRevisionProvider())
        }
        return Self.contentFingerprint(for: records ?? canonicalPlacesProvider())
    }

    private func invalidateCachesIfCanonicalDataChanged() {
        let fingerprint = currentCanonicalFingerprint()
        guard lastBundleCacheFingerprint != fingerprint else { return }
        lastBundleCacheFingerprint = fingerprint
        canonicalIndex = nil
        bundleCache.removeAll()
        bundleCacheOrder.removeAll()
    }

    private func resolvedCanonicalIndex(from allCanonical: [CanonicalPlaceRecord]) -> CanonicalCityIndex {
        let count = allCanonical.count
        let fingerprint = currentCanonicalFingerprint(records: allCanonical)
        if let existing = canonicalIndex, existing.fingerprint == fingerprint {
            return existing
        }

        var grouped: [String: [CanonicalPlaceRecord]] = [:]
        var validCoordinateRecords: [CanonicalPlaceRecord] = []
        validCoordinateRecords.reserveCapacity(count)

        for record in allCanonical {
            let slug = StarterBundleCityPreset.normalizeCitySlug(record.city)
            if !slug.isEmpty {
                grouped[slug, default: []].append(record)
            }
            if StarterBundleFilter.isUsableCoordinate(
                latitude: record.canonicalWgs84.lat,
                longitude: record.canonicalWgs84.lng
            ) {
                validCoordinateRecords.append(record)
            }
        }

        let rankOrder: (CanonicalPlaceRecord, CanonicalPlaceRecord) -> Bool = { lhs, rhs in
            if lhs.unbiasedConsensus.sourceCount != rhs.unbiasedConsensus.sourceCount {
                return lhs.unbiasedConsensus.sourceCount > rhs.unbiasedConsensus.sourceCount
            }
            return lhs.savvyPlaceId < rhs.savvyPlaceId
        }
        for slug in grouped.keys {
            grouped[slug]?.sort(by: rankOrder)
        }
        validCoordinateRecords.sort(by: rankOrder)

        let built = CanonicalCityIndex(
            fingerprint: fingerprint,
            bySlug: grouped,
            validCoordinateRecords: validCoordinateRecords
        )
        canonicalIndex = built
        return built
    }

    func buildBundledCanonicalPlaces(
        city: String,
        latitude: Double?,
        longitude: Double?,
        limit: Int,
        language: AppLanguage,
        focus: StarterBundleFocus = .all
    ) -> [StarterBundlePlace] {
        let allCanonical = canonicalPlacesProvider()
        guard !allCanonical.isEmpty else { return [] }

        let index = resolvedCanonicalIndex(from: allCanonical)
        let targetSlug = StarterBundleCityPreset.normalizeCitySlug(city)
        let validQueryCoordinate: (lat: Double, lng: Double)? = {
            guard let lat = latitude, let lng = longitude,
                  StarterBundleFilter.isUsableCoordinate(latitude: lat, longitude: lng) else {
                return nil
            }
            return (lat, lng)
        }()
        var rankedMatches: [CanonicalPlaceRecord] = []

        if !targetSlug.isEmpty, let slugMatches = index.bySlug[targetSlug], !slugMatches.isEmpty {
            if let coord = validQueryCoordinate {
                // Constrain name matches geographically when valid coordinates are supplied
                // so homonym cities (e.g. Portland, ME vs bundled Portland, OR) fall through to MapKit.
                rankedMatches = slugMatches.filter { record in
                    StarterBundleFilter.isUsableCoordinate(
                        latitude: record.canonicalWgs84.lat,
                        longitude: record.canonicalWgs84.lng
                    )
                        && CanonicalSocialConsensusStore.metersDistance(
                            lat1: coord.lat,
                            lng1: coord.lng,
                            lat2: record.canonicalWgs84.lat,
                            lng2: record.canonicalWgs84.lng
                        ) <= Self.bundledCitySlugMaxDistanceMeters
                }
            } else if StarterBundleCityPreset.matchesGeographicQualifiers(query: city, forCitySlug: targetSlug) {
                rankedMatches = slugMatches
            }
        }

        if rankedMatches.isEmpty, let coord = validQueryCoordinate {
            rankedMatches = index.validCoordinateRecords.filter { record in
                CanonicalSocialConsensusStore.metersDistance(
                    lat1: coord.lat,
                    lng1: coord.lng,
                    lat2: record.canonicalWgs84.lat,
                    lng2: record.canonicalWgs84.lng
                ) <= Self.bundledCoordinateFallbackMaxDistanceMeters
            }
        }

        guard !rankedMatches.isEmpty else { return [] }

        let clampedLimit = max(1, min(limit, 10))
        // Prune before expensive source-link & string mapping: selectDiverse can pick at most
        // `clampedLimit` unique non-chain items per normalized category.
        var seenNames: Set<String> = []
        var perCategoryCount: [String: Int] = [:]
        var prunedRecords: [(record: CanonicalPlaceRecord, displayName: String, normalizedCategory: String)] = []
        prunedRecords.reserveCapacity(min(rankedMatches.count, clampedLimit * 6))

        for record in rankedMatches {
            let normalizedCategory = StarterBundleFilter.normalizeCategory(record.category)
            guard focus.matches(rawCategory: normalizedCategory) else { continue }
            guard (perCategoryCount[normalizedCategory] ?? 0) < clampedLimit else { continue }
            guard StarterBundleFilter.isUsableCoordinate(
                latitude: record.canonicalWgs84.lat,
                longitude: record.canonicalWgs84.lng
            ) else { continue }
            let name = record.displayName(language: language)
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, !StarterBundleFilter.isExcludedChain(cleanName) else { continue }
            let nameKey = cleanName
                .lowercased()
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            guard seenNames.insert(nameKey).inserted else { continue }
            perCategoryCount[normalizedCategory, default: 0] += 1
            prunedRecords.append((record, name, normalizedCategory))
        }

        guard !prunedRecords.isEmpty else { return [] }

        let mapped = prunedRecords.map { entry -> StarterBundlePlace in
            let record = entry.record
            let address: String = {
                if let addr = record.address?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
                    return addr
                }
                let parts = [record.district?.trimmingCharacters(in: .whitespacesAndNewlines), record.formattedCityName]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                return parts.isEmpty ? city : parts.joined(separator: ", ")
            }()
            let trimmedSummary = record.unbiasedConsensus.displaySummary(language: language)
            let candidateSources = verifiedSourcesProvider(record.savvyPlaceId) ?? record.socialLinks ?? []
            let verifiedSourceURL = candidateSources
                .first(where: \.isVerifiedUnbiased)?
                .externalURL?
                .absoluteString
            return StarterBundlePlace(
                id: "savvy:\(record.savvyPlaceId)",
                savvyPlaceID: record.savvyPlaceId,
                googlePlaceID: record.externalRefs.googlePlaceId,
                name: entry.displayName,
                address: address,
                city: record.formattedCityName.isEmpty ? city : record.formattedCityName,
                category: entry.normalizedCategory,
                latitude: record.canonicalWgs84.lat,
                longitude: record.canonicalWgs84.lng,
                summary: trimmedSummary.isEmpty ? nil : trimmedSummary,
                rating: nil,
                reviewCount: record.unbiasedConsensus.sourceCount > 0 ? record.unbiasedConsensus.sourceCount : nil,
                sourceURL: verifiedSourceURL,
                isZeroAdConsensus: record.unbiasedConsensus.antiAdBadge.zeroPaidAds
            )
        }
        return StarterBundleFilter.selectDiverse(mapped, limit: clampedLimit)
    }

    private func storeInCache(key: String, bundle: StarterBundle) {
        guard !bundle.places.isEmpty else { return }
        if bundleCache[key] == nil, bundleCacheOrder.count >= Self.maxCachedCities,
           let oldest = bundleCacheOrder.first {
            bundleCacheOrder.removeFirst()
            bundleCache.removeValue(forKey: oldest)
        }
        bundleCache[key] = bundle
        bundleCacheOrder.removeAll { $0 == key }
        bundleCacheOrder.append(key)
    }

    private struct RemoteStarterPackResponse: Decodable {
        let city: String
        let source: String
        let places: [RemoteStarterPackPlace]
    }

    private struct RemoteStarterPackPlace: Decodable {
        let id: String
        let savvyPlaceId: String?
        let googlePlaceId: String?
        let name: String
        let address: String
        let city: String
        let category: String
        let latitude: Double
        let longitude: Double
        let summary: String?
        let rating: Double?
        let reviewCount: Int?
        let sourceUrl: String?
        let isZeroAdConsensus: Bool

        enum CodingKeys: String, CodingKey {
            case id
            case savvyPlaceId = "savvy_place_id"
            case googlePlaceId = "google_place_id"
            case name
            case address
            case city
            case category
            case latitude
            case longitude
            case summary
            case rating
            case reviewCount = "review_count"
            case sourceUrl = "source_url"
            case isZeroAdConsensus = "is_zero_ad_consensus"
        }
    }

    private func fetchRemoteStarterPack(
        city: String,
        latitude: Double?,
        longitude: Double?,
        limit: Int,
        language: AppLanguage,
        focus: StarterBundleFocus = .all
    ) async -> StarterBundle? {
        guard let rawBase = apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBase.isEmpty else {
            return nil
        }
        let normalizedBase = rawBase.hasSuffix("/") ? String(rawBase.dropLast()) : rawBase
        guard var components = URLComponents(string: normalizedBase + Self.backendStarterPackPath) else {
            return nil
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "city", value: city),
            URLQueryItem(name: "lang", value: language.rawValue),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if focus != .all {
            items.append(URLQueryItem(name: "focus", value: focus.rawValue))
        }
        if let latitude, let longitude,
           StarterBundleFilter.isUsableCoordinate(latitude: latitude, longitude: longitude) {
            items.append(URLQueryItem(name: "lat", value: String(format: "%.5f", latitude)))
            items.append(URLQueryItem(name: "lng", value: String(format: "%.5f", longitude)))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(RemoteStarterPackResponse.self, from: data) else {
            return nil
        }

        let mapped = decoded.places.compactMap { item -> StarterBundlePlace? in
            if let latitude, let longitude,
               !Self.isNearby(item.latitude, item.longitude, latitude, longitude) { return nil }
            let normalizedCategory = StarterBundleFilter.normalizeCategory(item.category)
            guard focus.matches(rawCategory: normalizedCategory) else { return nil }
            return StarterBundlePlace(
                id: item.id,
                savvyPlaceID: item.savvyPlaceId,
                googlePlaceID: item.googlePlaceId,
                name: item.name,
                address: item.address,
                city: item.city,
                category: normalizedCategory,
                latitude: item.latitude,
                longitude: item.longitude,
                summary: item.summary,
                rating: item.rating,
                reviewCount: item.reviewCount,
                sourceURL: item.sourceUrl,
                isZeroAdConsensus: item.isZeroAdConsensus
            )
        }
        let diverse = StarterBundleFilter.selectDiverse(mapped, limit: limit)
        let source: StarterBundleSource = decoded.source == StarterBundleSource.savvyConsensus.rawValue
            ? .savvyConsensus
            : .localFavorites
        return StarterBundle(
            cityLabel: decoded.city.isEmpty ? city : decoded.city,
            source: source,
            places: diverse,
            focus: focus
        )
    }

    private static func searchAppleMapKitStarterPlaces(
        city: String,
        latitude: Double,
        longitude: Double,
        limit: Int,
        focus: StarterBundleFocus = .all
    ) async -> [StarterBundlePlace] {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: 16_000,
            longitudinalMeters: 16_000
        )

        let queries: [(index: Int, query: String, fallbackCategory: String)]
        switch focus {
        case .all:
            queries = [
                (0, "local restaurant", "food"),
                (1, "specialty coffee", "cafe"),
                (2, "tourist attraction", "attraction"),
            ]
        case .food:
            queries = [
                (0, "local restaurant", "food"),
                (1, "specialty coffee", "cafe"),
                (2, "bakery dessert", "dessert"),
            ]
        case .travel:
            queries = [
                (0, "tourist attraction", "attraction"),
                (1, "museum park", "attraction"),
                (2, "local shopping", "shopping"),
            ]
        }

        // Run all 3 MapKit category queries concurrently (~3x lower cold-start latency).
        let batches: [(Int, [StarterBundlePlace])] = await withTaskGroup(of: (Int, [StarterBundlePlace]).self) { group in
            for entry in queries {
                group.addTask {
                    let request = MKLocalSearch.Request()
                    request.naturalLanguageQuery = entry.query
                    request.region = region
                    request.resultTypes = .pointOfInterest

                    guard let response = try? await MKLocalSearch(request: request).start() else {
                        return (entry.index, [])
                    }
                    var items: [StarterBundlePlace] = []
                    for item in response.mapItems {
                        guard items.count < 8 else { break }
                        guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !name.isEmpty else { continue }
                        let coord = item.placemark.coordinate
                        guard StarterBundleFilter.isUsableCoordinate(latitude: coord.latitude, longitude: coord.longitude) else {
                            continue
                        }
                        let category = Self.mapKitCategory(item.pointOfInterestCategory, fallback: entry.fallbackCategory)
                        guard focus.matches(rawCategory: category) else { continue }
                        let addressParts = [
                            item.placemark.subThoroughfare,
                            item.placemark.thoroughfare,
                            item.placemark.locality,
                        ]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        let address = addressParts.isEmpty ? city : addressParts.joined(separator: " ")
                        let slug = "\(name.lowercased())@\(String(format: "%.4f", coord.latitude)),\(String(format: "%.4f", coord.longitude))"
                        items.append(
                            StarterBundlePlace(
                                id: "apple:\(slug)",
                                savvyPlaceID: nil,
                                googlePlaceID: nil,
                                name: name,
                                address: address,
                                city: city,
                                category: category,
                                latitude: coord.latitude,
                                longitude: coord.longitude,
                                summary: nil,
                                rating: nil,
                                reviewCount: nil,
                                sourceURL: item.url?.absoluteString,
                                isZeroAdConsensus: false
                            )
                        )
                    }
                    return (entry.index, items)
                }
            }
            var gathered: [(Int, [StarterBundlePlace])] = []
            for await batch in group {
                gathered.append(batch)
            }
            return gathered
        }

        // Preserve deterministic query order and filter by focus BEFORE diversity truncation
        // so off-focus MapKit POIs can never crowd out matching Food/Travel candidates.
        let collected = batches
            .sorted { $0.0 < $1.0 }
            .flatMap(\.1)
        return Self.selectMapKitStarterPlaces(collected, limit: limit, focus: focus)
    }

    static func selectMapKitStarterPlaces(
        _ collected: [StarterBundlePlace],
        limit: Int,
        focus: StarterBundleFocus
    ) -> [StarterBundlePlace] {
        let filtered = collected.filter { focus.matches(rawCategory: $0.category) }
        return StarterBundleFilter.selectDiverse(filtered, limit: limit)
    }

    private nonisolated static func mapKitCategory(
        _ category: MKPointOfInterestCategory?,
        fallback: String
    ) -> String {
        guard let category else { return fallback }
        switch category {
        case .cafe, .bakery:
            return "cafe"
        case .brewery, .nightlife, .winery:
            return "bar"
        case .museum, .park, .nationalPark:
            return "attraction"
        case .hotel:
            return "hotel"
        case .store:
            return "shopping"
        case .restaurant, .foodMarket:
            return "food"
        default:
            return fallback
        }
    }
}
