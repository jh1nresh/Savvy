#if SAVVY_MAIN_APP
import SwiftUI

/// Account-scoped persistence for real user check-in timestamps (`visitedAt`).
/// Never leaks timestamps across accounts; falls back cleanly to `Place.createdAt`
/// with explicit `"Saved"` provenance for older visited places without a recorded check-in.
@MainActor
final class SaveVisitDateStore {
    static let shared = SaveVisitDateStore()

    private let defaults: UserDefaults
    private let keyPrefix = "save.mosey.visitDates.v1."
    private let historyKeyPrefix = "save.mosey.visitDayHistory.v1."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func storageKey(for ownerSubject: String) -> String {
        let trimmed = ownerSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        return keyPrefix + (trimmed.isEmpty ? "anonymous" : trimmed)
    }

    private func historyStorageKey(for ownerSubject: String) -> String {
        let trimmed = ownerSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        return historyKeyPrefix + (trimmed.isEmpty ? "anonymous" : trimmed)
    }

    func allVisitDates(ownerSubject: String) -> [UUID: Date] {
        guard let raw = defaults.dictionary(forKey: storageKey(for: ownerSubject)) as? [String: Double] else {
            return [:]
        }
        var result: [UUID: Date] = [:]
        result.reserveCapacity(raw.count)
        for (key, seconds) in raw {
            guard let id = UUID(uuidString: key), seconds.isFinite else { continue }
            result[id] = Date(timeIntervalSince1970: seconds)
        }
        return result
    }

    /// Account-scoped daily check-in history (`"yyyy-MM-dd"` -> ordered unique place IDs) so checking in
    /// at the same place on consecutive days preserves every streak day without overwriting yesterday.
    func allVisitDayHistory(ownerSubject: String) -> [String: [UUID]] {
        guard let raw = defaults.dictionary(forKey: historyStorageKey(for: ownerSubject)) as? [String: [String]] else {
            return [:]
        }
        var result: [String: [UUID]] = [:]
        result.reserveCapacity(raw.count)
        for (dayKey, idStrings) in raw {
            let ids = idStrings.compactMap(UUID.init(uuidString:))
            if !ids.isEmpty {
                result[dayKey] = ids
            }
        }
        return result
    }

    func visitedAt(for placeID: UUID, ownerSubject: String) -> Date? {
        allVisitDates(ownerSubject: ownerSubject)[placeID]
    }

    func recordVisit(for placeID: UUID, at date: Date = Date(), ownerSubject: String, calendar: Calendar = .current) {
        let key = storageKey(for: ownerSubject)
        var raw = (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
        raw[placeID.uuidString] = date.timeIntervalSince1970
        defaults.set(raw, forKey: key)

        let hKey = historyStorageKey(for: ownerSubject)
        var history = (defaults.dictionary(forKey: hKey) as? [String: [String]]) ?? [:]
        let dayKey = LiveMoseyStreakCalculator.dayKey(for: date, calendar: calendar)
        var ids = history[dayKey] ?? []
        if !ids.contains(placeID.uuidString) {
            ids.append(placeID.uuidString)
            history[dayKey] = ids
            defaults.set(history, forKey: hKey)
        }
    }

    func removeVisit(for placeID: UUID, ownerSubject: String) {
        let key = storageKey(for: ownerSubject)
        if var raw = defaults.dictionary(forKey: key) as? [String: Double] {
            raw.removeValue(forKey: placeID.uuidString)
            defaults.set(raw, forKey: key)
        }
        let hKey = historyStorageKey(for: ownerSubject)
        if var history = defaults.dictionary(forKey: hKey) as? [String: [String]] {
            var updated: [String: [String]] = [:]
            for (dayKey, ids) in history {
                let remaining = ids.filter { $0 != placeID.uuidString }
                if !remaining.isEmpty {
                    updated[dayKey] = remaining
                }
            }
            defaults.set(updated, forKey: hKey)
        }
    }

    func clear(ownerSubject: String) {
        defaults.removeObject(forKey: storageKey(for: ownerSubject))
        defaults.removeObject(forKey: historyStorageKey(for: ownerSubject))
    }
}

/// City passport stamp summary derived purely from confirmed visited places.
struct LiveMemoryPassportStamp: Identifiable, Equatable {
    let city: LiveCityFilter
    let visitedCount: Int
    var id: String { city.rawValue }
}

/// Top-level segment for the Memory (`紀錄`) tab: horizontal gallery walk vs collectible city passport badges.
enum LiveMemorySegment: String, CaseIterable, Identifiable, Equatable {
    case timeline
    case badges

    var id: String { rawValue }
}

/// Progression tiers for collectible city passport badges (purely derived from confirmed visited count).
enum LiveCityBadgeTier: Int, CaseIterable, Equatable, Comparable {
    case locked = 0
    case lv1 = 1
    case lv2 = 2
    case lv3 = 3

    static func < (lhs: LiveCityBadgeTier, rhs: LiveCityBadgeTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func tier(for visitedCount: Int) -> LiveCityBadgeTier {
        if visitedCount >= 15 { return .lv3 }
        if visitedCount >= 5 { return .lv2 }
        if visitedCount >= 1 { return .lv1 }
        return .locked
    }

    var nextThreshold: Int? {
        switch self {
        case .locked: return 1
        case .lv1: return 5
        case .lv2: return 15
        case .lv3: return nil
        }
    }

    func progress(for visitedCount: Int) -> Double {
        let clamped = max(0, visitedCount)
        switch self {
        case .locked:
            return 0
        case .lv1:
            return min(1.0, Double(clamped) / 5.0)
        case .lv2:
            return min(1.0, Double(clamped - 5) / 10.0)
        case .lv3:
            return 1.0
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .locked:
            return language.localized(
                english: "Locked",
                traditionalChinese: "尚未解鎖",
                simplifiedChinese: "尚未解锁",
                japanese: "未解放",
                korean: "잠김"
            )
        case .lv1:
            return language.localized(
                english: "Lv.1 First Visit",
                traditionalChinese: "Lv.1 初訪",
                simplifiedChinese: "Lv.1 初访",
                japanese: "Lv.1 初訪問",
                korean: "Lv.1 첫 방문"
            )
        case .lv2:
            return language.localized(
                english: "Lv.2 Regular",
                traditionalChinese: "Lv.2 熟客",
                simplifiedChinese: "Lv.2 熟客",
                japanese: "Lv.2 常連",
                korean: "Lv.2 단골"
            )
        case .lv3:
            return language.localized(
                english: "Lv.3 Local",
                traditionalChinese: "Lv.3 在地通",
                simplifiedChinese: "Lv.3 本地通",
                japanese: "Lv.3 地元通",
                korean: "Lv.3 현지통"
            )
        }
    }

    func progressHint(visitedCount: Int, language: AppLanguage) -> String {
        let clamped = max(0, visitedCount)
        switch self {
        case .locked:
            return language.localized(
                english: "Visit 1 place to unlock",
                traditionalChinese: "去過 1 間即解鎖",
                simplifiedChinese: "去过 1 家即解锁",
                japanese: "1件訪問で解放",
                korean: "1곳 방문 시 잠금 해제"
            )
        case .lv1:
            return language.localized(
                english: "\(clamped) / 5 · Next: Regular",
                traditionalChinese: "\(clamped) / 5 · 下一級 熟客",
                simplifiedChinese: "\(clamped) / 5 · 下一级 熟客",
                japanese: "\(clamped) / 5 · 次は常連",
                korean: "\(clamped) / 5 · 다음: 단골"
            )
        case .lv2:
            return language.localized(
                english: "\(clamped) / 15 · Next: Local",
                traditionalChinese: "\(clamped) / 15 · 下一級 在地通",
                simplifiedChinese: "\(clamped) / 15 · 下一级 本地通",
                japanese: "\(clamped) / 15 · 次は地元通",
                korean: "\(clamped) / 15 · 다음: 현지통"
            )
        case .lv3:
            return language.localized(
                english: "\(clamped) visited · Max tier",
                traditionalChinese: "已訪 \(clamped) 間 · 最高等級",
                simplifiedChinese: "已访 \(clamped) 家 · 最高等级",
                japanese: "\(clamped)件訪問 · 最高ランク",
                korean: "\(clamped)곳 방문 · 최고 등급"
            )
        }
    }
}

/// Collectible city passport badge for the `城市徽章 / City Badges` tab.
struct LiveCityBadge: Identifiable, Equatable {
    let id: String
    let code: String
    let englishName: String
    let traditionalChineseName: String
    var simplifiedChineseName: String = ""
    var japaneseName: String = ""
    var koreanName: String = ""
    let visitedCount: Int

    var isUnlocked: Bool { visitedCount >= 1 }
    var tier: LiveCityBadgeTier { LiveCityBadgeTier.tier(for: visitedCount) }
    var progress: Double { tier.progress(for: visitedCount) }

    func displayName(language: AppLanguage) -> String {
        let zhHans = simplifiedChineseName.isEmpty ? traditionalChineseName : simplifiedChineseName
        let ja = japaneseName.isEmpty ? englishName : japaneseName
        let ko = koreanName.isEmpty ? englishName : koreanName
        return language.localized(
            english: englishName,
            traditionalChinese: traditionalChineseName,
            simplifiedChinese: zhHans,
            japanese: ja,
            korean: ko
        )
    }
}

/// Unified bottom-navbar Expandable Liquid Glass mode shared across Memory (`紀錄`), Saved (`收藏`), and Trips (`旅程`).
enum LiveDockExpandMode: String, Equatable, CaseIterable, Sendable {
    case collapsed
    case primary
    case secondary

    mutating func toggle(_ target: LiveDockExpandMode) {
        self = (self == target) ? .collapsed : target
    }

    mutating func dismiss() {
        self = .collapsed
    }
}

/// Expandable Liquid Glass control state machine (`rit3zh/expandable-bottom-tabs` pattern).
enum LiveMoseyGlassBarMode: String, Equatable, CaseIterable {
    case collapsed
    case cityPassport
    case quickCheckIn

    mutating func toggle(_ target: LiveMoseyGlassBarMode) {
        self = (self == target) ? .collapsed : target
    }

    mutating func dismiss() {
        self = .collapsed
    }

    var dockMode: LiveDockExpandMode {
        switch self {
        case .collapsed: .collapsed
        case .cityPassport: .primary
        case .quickCheckIn: .secondary
        }
    }

    init(dockMode: LiveDockExpandMode) {
        switch dockMode {
        case .collapsed: self = .collapsed
        case .primary: self = .cityPassport
        case .secondary: self = .quickCheckIn
        }
    }
}

@MainActor
struct SavvyMoseyHomeView: View {
    let places: [Place]
    let isActive: Bool
    let onOpen: (Place) -> Void
    let onCapture: () -> Void
    let ownerSubject: String
    let visitDateStore: SaveVisitDateStore
    let onCheckIn: (@MainActor (Place, String?) async throws -> Void)?
    private let externalSearchVisible: Binding<Bool>?
    private let externalSearchQuery: Binding<String>?
    private let externalSelectedSegment: Binding<LiveMemorySegment>?
    private let externalSelectedBadgeID: Binding<String?>?
    private let externalShowCheckInSheet: Binding<Bool>?
    private let externalVisitDatesVersion: Int
    private let overrideMemoryViewMode: String?
    @AppStorage("savvy.memory.viewMode") private var memoryViewModeRaw: String = "walk"

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var localSelectedSegment: LiveMemorySegment
    @State private var localSearchVisible: Bool
    @State private var localSearchQuery: String
    @State private var localSelectedBadgeID: String?
    @State private var localShowCheckInSheet = false
    @State private var selectedCalendarDay: LiveMoseyArchCalendarDay? = nil
    @State private var activePlaceID: UUID?
    @State private var viewportWidth: CGFloat = 0
    @State private var isWalking = false
    @State private var walkingLeft = false
    @State private var lastScrollOffset: CGFloat?
    @State private var settleTask: Task<Void, Never>?
    @State private var localVisitDatesVersion = 0

    init(
        places: [Place],
        isActive: Bool,
        onOpen: @escaping (Place) -> Void,
        onCapture: @escaping () -> Void,
        ownerSubject: String = "local",
        visitDateStore: SaveVisitDateStore = .shared,
        onCheckIn: (@MainActor (Place, String?) async throws -> Void)? = nil,
        isSearchVisible: Binding<Bool>? = nil,
        searchQuery: Binding<String>? = nil,
        selectedSegment: Binding<LiveMemorySegment>? = nil,
        selectedBadgeID: Binding<String?>? = nil,
        showCheckInSheet: Binding<Bool>? = nil,
        visitDatesVersion: Int = 0,
        initialSegment: LiveMemorySegment = .timeline,
        initialSearchVisible: Bool = false,
        initialSearchQuery: String = "",
        overrideMemoryViewMode: String? = nil
    ) {
        self.places = places
        self.isActive = isActive
        self.onOpen = onOpen
        self.onCapture = onCapture
        self.ownerSubject = ownerSubject
        self.visitDateStore = visitDateStore
        self.onCheckIn = onCheckIn
        self.externalSearchVisible = isSearchVisible
        self.externalSearchQuery = searchQuery
        self.externalSelectedSegment = selectedSegment
        self.externalSelectedBadgeID = selectedBadgeID
        self.externalShowCheckInSheet = showCheckInSheet
        self.externalVisitDatesVersion = visitDatesVersion
        self.overrideMemoryViewMode = overrideMemoryViewMode
        self._localSelectedSegment = State(initialValue: initialSegment)
        self._localSearchVisible = State(initialValue: initialSearchVisible)
        self._localSearchQuery = State(initialValue: initialSearchQuery)
    }

    private var effectiveMemoryViewMode: String {
        overrideMemoryViewMode ?? memoryViewModeRaw
    }

    private var isSearchVisibleBinding: Binding<Bool> {
        externalSearchVisible ?? $localSearchVisible
    }

    private var searchQueryBinding: Binding<String> {
        externalSearchQuery ?? $localSearchQuery
    }

    private var selectedSegmentBinding: Binding<LiveMemorySegment> {
        externalSelectedSegment ?? $localSelectedSegment
    }

    private var selectedBadgeIDBinding: Binding<String?> {
        externalSelectedBadgeID ?? $localSelectedBadgeID
    }

    private var showCheckInSheetBinding: Binding<Bool> {
        externalShowCheckInSheet ?? $localShowCheckInSheet
    }

    static var liquidGlassSpring: Animation {
        .interpolatingSpring(mass: 0.9, stiffness: 260, damping: 20)
    }

    static var liquidGlassCloseSpring: Animation {
        .interpolatingSpring(mass: 0.9, stiffness: 260, damping: 20)
    }

    static func glassTransitionAnimation(expanding: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.18) }
        return expanding ? liquidGlassSpring : liquidGlassCloseSpring
    }

    private var glassAnimation: Animation {
        Self.glassTransitionAnimation(expanding: true, reduceMotion: reduceMotion)
    }

    private struct ShowcaseCitySpec {
        let id: String
        let code: String
        let englishName: String
        let traditionalChineseName: String
        let simplifiedChineseName: String
        let japaneseName: String
        let koreanName: String
    }

    private static let showcaseCities: [ShowcaseCitySpec] = [
        ShowcaseCitySpec(id: "taipei", code: "TPE", englishName: "Taipei", traditionalChineseName: "台北", simplifiedChineseName: "台北", japaneseName: "台北", koreanName: "타이베이"),
        ShowcaseCitySpec(id: "shanghai", code: "SHA", englishName: "Shanghai", traditionalChineseName: "上海", simplifiedChineseName: "上海", japaneseName: "上海", koreanName: "상하이"),
        ShowcaseCitySpec(id: "beijing", code: "BJS", englishName: "Beijing", traditionalChineseName: "北京", simplifiedChineseName: "北京", japaneseName: "北京", koreanName: "베이징"),
        ShowcaseCitySpec(id: "tokyo", code: "TYO", englishName: "Tokyo", traditionalChineseName: "東京", simplifiedChineseName: "东京", japaneseName: "東京", koreanName: "도쿄"),
    ]

    private static let monthDayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MMM d"
        return fmt
    }()

    static func reconciledCheckInDate(for place: Place, visitDates: [UUID: Date]) -> Date? {
        switch (visitDates[place.id], place.visitedAt) {
        case let (local?, synced?):
            return max(local, synced)
        case let (local?, nil):
            return local
        case let (nil, synced?):
            return synced
        case (nil, nil):
            return nil
        }
    }

    static func effectiveWalkDate(for place: Place, visitDates: [UUID: Date]) -> Date {
        reconciledCheckInDate(for: place, visitDates: visitDates) ?? place.createdAt
    }

    /// Chronological ordering (`oldest -> newest`) so `Today` sits naturally at the far right of the walk wall.
    static func orderedVisitedPlaces(from places: [Place], visitDates: [UUID: Date] = [:]) -> [Place] {
        places
            .filter { $0.status == .visited }
            .sorted { lhs, rhs in
                let lhsDate = effectiveWalkDate(for: lhs, visitDates: visitDates)
                let rhsDate = effectiveWalkDate(for: rhs, visitDates: visitDates)
                if lhsDate != rhsDate { return lhsDate < rhsDate }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    static func hasCheckedInToday(
        in visitedPlaces: [Place],
        visitDates: [UUID: Date],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        visitedPlaces.contains { place in
            guard let visitedAt = reconciledCheckInDate(for: place, visitDates: visitDates) else { return false }
            return calendar.isDate(visitedAt, inSameDayAs: now)
        }
    }

    /// Returns clean speech bubble copy, strictly stripping machine-imported `Source URL:` / `Venue name:` / `Highlight:`
    /// metadata via `LivePlaceNotePersistence.split(rawNote:)` so raw URLs never leak above the walker.
    static func speechBubbleCopy(for place: Place) -> (title: String, note: String?) {
        let split = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl)
        let cleanLine = split.personalNote
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        return (place.name, cleanLine)
    }

    static func cardDateLabel(
        for place: Place,
        visitDates: [UUID: Date],
        language: AppLanguage,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        if let visitedAt = reconciledCheckInDate(for: place, visitDates: visitDates) {
            if calendar.isDate(visitedAt, inSameDayAs: now) {
                return language.localized(
                    english: "Today",
                    traditionalChinese: "今天",
                    simplifiedChinese: "今天",
                    japanese: "今日",
                    korean: "오늘"
                )
            }
            return formattedMonthDay(for: visitedAt)
        }
        // Fallback timestamps come from Place.createdAt (save date); keep provenance explicit.
        let formatted = formattedMonthDay(for: place.createdAt)
        return language.localized(
            english: "Saved \(formatted)",
            traditionalChinese: "收藏於 \(formatted)",
            simplifiedChinese: "收藏于 \(formatted)",
            japanese: "\(formatted) に保存",
            korean: "\(formatted) 저장"
        )
    }

    static func walkDateRangePill(
        for visitedPlaces: [Place],
        visitDates: [UUID: Date],
        language: AppLanguage,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let todayText = language.localized(
            english: "Today",
            traditionalChinese: "今天",
            simplifiedChinese: "今天",
            japanese: "今日",
            korean: "오늘"
        )
        guard let first = visitedPlaces.first else { return todayText }
        let startDate = effectiveWalkDate(for: first, visitDates: visitDates)
        if calendar.isDate(startDate, inSameDayAs: now) {
            return todayText
        }
        let startLabel = formattedMonthDay(for: startDate)
        return "\(startLabel) – \(todayText)"
    }

    static func passportStamps(from visitedPlaces: [Place]) -> [LiveMemoryPassportStamp] {
        var counts: [LiveCityFilter: Int] = [:]
        for place in visitedPlaces {
            guard let city = LiveCityFilter.detect(
                address: place.address,
                coordinate: place.hasValidCoordinate ? place.coordinate : nil
            ) else { continue }
            counts[city, default: 0] += 1
        }
        return counts
            .map { LiveMemoryPassportStamp(city: $0.key, visitedCount: $0.value) }
            .sorted {
                if $0.visitedCount != $1.visitedCount { return $0.visitedCount > $1.visitedCount }
                return $0.city.rawValue < $1.city.rawValue
            }
    }

    static func detectBadgeCityID(for place: Place) -> String? {
        if let city = LiveCityFilter.detect(
            address: place.address,
            coordinate: place.hasValidCoordinate ? place.coordinate : nil
        ) {
            return city.rawValue
        }
        let lowered = place.address.lowercased()
        if lowered.contains("tokyo") || place.address.contains("東京") || place.address.contains("东京") {
            return "tokyo"
        }
        if place.hasValidCoordinate,
           (35.40...36.00).contains(place.latitude),
           (139.30...140.10).contains(place.longitude) {
            return "tokyo"
        }
        return nil
    }

    static func cityCode(for place: Place) -> String? {
        guard let cityID = detectBadgeCityID(for: place) else { return nil }
        return showcaseCities.first(where: { $0.id == cityID })?.code
    }

    /// Builds collectible city badges with unlocked cities first (highest visited count first),
    /// followed by locked showcase cities (`TPE`, `SHA`, `BJS`, `TYO`) to inspire collection.
    static func cityBadges(from visitedPlaces: [Place]) -> [LiveCityBadge] {
        var counts: [String: Int] = [:]
        for place in visitedPlaces {
            guard let cityID = detectBadgeCityID(for: place) else { continue }
            counts[cityID, default: 0] += 1
        }
        let orderIndex = Dictionary(uniqueKeysWithValues: showcaseCities.enumerated().map { ($1.id, $0) })
        let allBadges = showcaseCities.map { spec in
            LiveCityBadge(
                id: spec.id,
                code: spec.code,
                englishName: spec.englishName,
                traditionalChineseName: spec.traditionalChineseName,
                simplifiedChineseName: spec.simplifiedChineseName,
                japaneseName: spec.japaneseName,
                koreanName: spec.koreanName,
                visitedCount: counts[spec.id] ?? 0
            )
        }
        return allBadges.sorted { lhs, rhs in
            if lhs.isUnlocked != rhs.isUnlocked { return lhs.isUnlocked && !rhs.isUnlocked }
            if lhs.visitedCount != rhs.visitedCount { return lhs.visitedCount > rhs.visitedCount }
            return (orderIndex[lhs.id] ?? Int.max) < (orderIndex[rhs.id] ?? Int.max)
        }
    }

    static func filterVisitedPlaces(
        _ visitedPlaces: [Place],
        by badgeID: String?,
        searchQuery: String = ""
    ) -> [Place] {
        let cityScoped: [Place]
        if let badgeID {
            cityScoped = visitedPlaces.filter { detectBadgeCityID(for: $0) == badgeID }
        } else {
            cityScoped = visitedPlaces
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return cityScoped }
        return cityScoped.filter { matchesMemorySearch(place: $0, query: q) }
    }

    /// Matches live Memory search against place name, address, localized city name/code,
    /// and clean personal note (strictly stripped via `LivePlaceNotePersistence.split`
    /// so raw `Source URL:` / `Venue name:` / `Highlight:` metadata never matches falsely).
    static func matchesMemorySearch(place: Place, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        if place.name.localizedCaseInsensitiveContains(q) { return true }
        if place.address.localizedCaseInsensitiveContains(q) { return true }
        if let cityID = detectBadgeCityID(for: place),
           let spec = showcaseCities.first(where: { $0.id == cityID }) {
            if spec.englishName.localizedCaseInsensitiveContains(q)
                || spec.traditionalChineseName.localizedCaseInsensitiveContains(q)
                || spec.simplifiedChineseName.localizedCaseInsensitiveContains(q)
                || spec.japaneseName.localizedCaseInsensitiveContains(q)
                || spec.koreanName.localizedCaseInsensitiveContains(q)
                || spec.code.localizedCaseInsensitiveContains(q) {
                return true
            }
        }
        let cleanPersonal = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
        if !cleanPersonal.isEmpty && cleanPersonal.localizedCaseInsensitiveContains(q) {
            return true
        }
        return false
    }

    static func formattedMonthDay(for date: Date) -> String {
        monthDayFormatter.string(from: date)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let _ = localVisitDatesVersion &+ externalVisitDatesVersion
        let visitDates = visitDateStore.allVisitDates(ownerSubject: ownerSubject)
        let visitDayHistory = visitDateStore.allVisitDayHistory(ownerSubject: ownerSubject)
        let allMemories = Self.orderedVisitedPlaces(from: places, visitDates: visitDates)
        let badges = Self.cityBadges(from: allMemories)
        let activeBadge = badges.first(where: { $0.id == selectedBadgeIDBinding.wrappedValue && $0.isUnlocked })
        let activeSearchQuery = isSearchVisibleBinding.wrappedValue ? searchQueryBinding.wrappedValue : ""
        let trimmedSearchQuery = activeSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let memories = Self.filterVisitedPlaces(allMemories, by: activeBadge?.id, searchQuery: activeSearchQuery)
        let activePlace = memories.first(where: { $0.id == activePlaceID }) ?? memories.first
        let checkedInToday = Self.hasCheckedInToday(in: allMemories, visitDates: visitDates)
        let rangePill = Self.walkDateRangePill(for: memories, visitDates: visitDates, language: language.language)
        let streakSummary = LiveMoseyStreakCalculator.compute(
            places: allMemories,
            visitDates: visitDates,
            visitDayHistory: visitDayHistory
        )
        let isStreakMode = effectiveMemoryViewMode == "streak"

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy("Check-ins", "到店打卡", "到店打卡", "チェックイン", "체크인"))
                        .font(.system(size: 26, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(allMemories.isEmpty
                         ? copy("Check in at places you’ve saved", "去過收藏的好店，就在這裡打卡", "去过收藏的好店，就在这里打卡", "保存したお店に行ったらここでチェックイン", "저장한 장소에 다녀오면 여기서 체크인하세요")
                         : (allMemories.count == 1
                            ? copy("1 place visited", "已造訪 1 個地點", "已到访 1 个地点", "1件訪問済み", "1곳 방문")
                            : "\(allMemories.count) " + copy("places visited", "個造訪地點", "个到访地点", "件訪問済み", "곳 방문")))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                }
                Spacer(minLength: 6)

                Button {
                    SaveHaptics.tap()
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.34, dampingFraction: 0.82)) {
                        memoryViewModeRaw = isStreakMode ? "walk" : "streak"
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("🔥")
                            .font(.caption2)
                        Text("\(streakSummary.currentStreakDays) " + copy("d", "天", "天", "日", "일"))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(isStreakMode ? EditsPalette.canvas : EditsPalette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(isStreakMode ? EditsPalette.ink : EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Check-in streak", "連續打卡", "连续打卡", "連続チェックイン", "연속 체크인"))
                .accessibilityIdentifier("live.mosey.streakPill")

                Text(rangePill)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                    .accessibilityIdentifier("live.mosey.dateRange")
            }

            if isSearchVisibleBinding.wrappedValue {
                inlineSearchBar
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

            if selectedSegmentBinding.wrappedValue == .badges {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(glassAnimation) {
                            selectedSegmentBinding.wrappedValue = .timeline
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                            Text(copy("Back to Check-ins", "返回打卡牆", "返回打卡墙", "チェックイン一覧に戻る", "체크인으로 돌아가기"))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(EditsPalette.card, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.mosey.badges.backToWalk")
                    Spacer(minLength: 0)
                }

                cityBadgesGrid(badges)
            } else if effectiveMemoryViewMode == "streak" {
                LiveMoseyPaperDollStreakView(
                    memories: allMemories,
                    visitDates: visitDates,
                    visitDayHistory: visitDayHistory,
                    onTapCheckInToday: {
                        SaveHaptics.tap()
                        showCheckInSheetBinding.wrappedValue = true
                    },
                    onOpenCalendar: {
                        SaveHaptics.tap()
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.34, dampingFraction: 0.82)) {
                            memoryViewModeRaw = "calendar"
                        }
                    },
                    onSelectVisitedDay: { day in
                        SaveHaptics.tap()
                        let calDay = LiveMoseyArchCalendarDay(
                            id: day.id,
                            date: day.date,
                            dayNumber: day.dayNumber,
                            isToday: day.isToday,
                            places: day.places
                        )
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.82)) {
                            selectedCalendarDay = calDay
                        }
                    }
                )
            } else if effectiveMemoryViewMode == "calendar" {
                if let activeBadge {
                    activeCityFilterBar(badge: activeBadge)
                }

                LiveMoseyArchCalendarView(
                    memories: memories,
                    visitDates: visitDates,
                    onTapTodayBlank: {
                        SaveHaptics.tap()
                        showCheckInSheetBinding.wrappedValue = true
                    },
                    onSelectVisitedDay: { day in
                        SaveHaptics.tap()
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.82)) {
                            selectedCalendarDay = day
                        }
                    }
                )
            } else {
                if let activeBadge {
                    activeCityFilterBar(badge: activeBadge)
                }

                if !trimmedSearchQuery.isEmpty && memories.isEmpty {
                    emptySearchState(query: trimmedSearchQuery)
                } else {
                    horizontalWalkGallery(
                        memories: memories,
                        visitDates: visitDates,
                        activePlace: activePlace,
                        checkedInToday: checkedInToday
                    )
                }

                Spacer(minLength: 0)

                walkerStage(activePlace: activePlace)
            }
        }
        .overlay {
            if let day = selectedCalendarDay {
                LiveMoseyArchDayDetailOverlay(
                    day: day,
                    onOpenPlace: { place in
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.84)) {
                            selectedCalendarDay = nil
                        }
                        onOpen(place)
                    },
                    onLogDay: {
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.84)) {
                            selectedCalendarDay = nil
                        }
                        showCheckInSheetBinding.wrappedValue = true
                    },
                    onClose: {
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.84)) {
                            selectedCalendarDay = nil
                        }
                    }
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .background(EditsPalette.canvas)
        .foregroundStyle(EditsPalette.ink)
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey")
        .sheet(isPresented: showCheckInSheetBinding) {
            LiveMoseyCheckInSheet(
                places: places,
                onCheckIn: { place, note in
                    if let onCheckIn {
                        try await onCheckIn(place, note)
                    }
                    visitDateStore.recordVisit(for: place.id, at: Date(), ownerSubject: ownerSubject)
                    localVisitDatesVersion &+= 1
                    activePlaceID = place.id
                    selectedBadgeIDBinding.wrappedValue = nil
                    selectedSegmentBinding.wrappedValue = .timeline
                },
                onCaptureNew: {
                    showCheckInSheetBinding.wrappedValue = false
                    onCapture()
                },
                onClose: { showCheckInSheetBinding.wrappedValue = false }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: isActive) { _, active in
            if !active {
                stopWalking()
                lastScrollOffset = nil
            }
        }
        .onChange(of: ownerSubject) { _, _ in
            localVisitDatesVersion &+= 1
            activePlaceID = nil
            selectedBadgeIDBinding.wrappedValue = nil
        }
        .onDisappear { stopWalking() }
    }

    // MARK: - Inline Memory Search

    private var inlineSearchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                TextField(
                    copy("Search footprints, city, or note…", "搜尋足跡、城市或筆記…", "搜索足迹、城市或笔记…", "足跡・都市・メモを検索…", "발자취, 도시 또는 메모 검색…"),
                    text: searchQueryBinding
                )
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("live.mosey.searchField")
                if !searchQueryBinding.wrappedValue.isEmpty {
                    Button {
                        SaveHaptics.tap()
                        searchQueryBinding.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(EditsPalette.muted)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"))
                    .accessibilityIdentifier("live.mosey.search.clear")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, searchQueryBinding.wrappedValue.isEmpty ? 12 : 2)
            .frame(minHeight: 44)
            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))

            Button {
                SaveHaptics.tap()
                withAnimation(glassAnimation) {
                    searchQueryBinding.wrappedValue = ""
                    isSearchVisibleBinding.wrappedValue = false
                }
            } label: {
                Text(copy("Cancel", "取消", "取消", "キャンセル", "취소"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 4)
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.mosey.search.cancel")
        }
    }

    private func emptySearchState(query: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3.weight(.semibold))
                .foregroundStyle(EditsPalette.muted)
            Text(copy("No matching footprints", "找不到符合的足跡", "找不到符合的足迹", "一致する足跡がありません", "일치하는 발자취가 없어요"))
                .font(.headline.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
            Text(copy("No visited places matched “\(query)”. Try a city name, venue name, or personal note.", "沒有去過的地點符合「\(query)」，試試其他城市、店名或心得關鍵字。", "没有去过的地点符合“\(query)”，试试其他城市、店名或心得关键词。", "「\(query)」に一致する訪問済みの場所がありません。都市名や店名、メモの言葉で試してみてください。", "‘\(query)’과(와) 일치하는 방문 장소가 없어요. 도시명, 가게 이름 또는 메모 키워드로 검색해 보세요."))
                .font(.caption)
                .foregroundStyle(EditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                withAnimation(glassAnimation) {
                    searchQueryBinding.wrappedValue = ""
                }
            } label: {
                Text(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 38)
                    .background(EditsPalette.ink, in: Capsule())
                    .frame(minHeight: 44)
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.mosey.search.emptyClear")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .padding(.top, 8)
    }

    // MARK: - Horizontal Staggered Gallery Wall

    private func horizontalWalkGallery(
        memories: [Place],
        visitDates: [UUID: Date],
        activePlace: Place?,
        checkedInToday: Bool
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 14) {
                ForEach(Array(memories.enumerated()), id: \.element.id) { idx, place in
                    staggeredGalleryColumn(
                        place: place,
                        index: idx,
                        visitDates: visitDates,
                        isActive: activePlace?.id == place.id
                    )
                }

                todayCheckInColumn(
                    checkedInToday: checkedInToday,
                    isEmptyWalk: memories.isEmpty,
                    staggerTop: memories.count % 2 == 0
                )
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .onGeometryChange(for: MoseyScrollSample.self) { geometry in
                MoseyScrollSample(
                    offset: -geometry.frame(in: .named("mosey.scroll")).minX,
                    travel: max(1, geometry.size.width - viewportWidth)
                )
            } action: { sample in
                guard isActive, viewportWidth > 0 else { return }
                defer { lastScrollOffset = sample.offset }
                guard let previous = lastScrollOffset,
                      abs(sample.offset - previous) > 0.25 else { return }
                walkingLeft = sample.offset < previous
                if let index = sample.index(count: memories.count) {
                    activePlaceID = memories[index].id
                }
                isWalking = true
                settleTask?.cancel()
                settleTask = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(0.22)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        isWalking = false
                    }
                }
            }
        }
        .coordinateSpace(name: "mosey.scroll")
        .accessibilityIdentifier("live.mosey.cards")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            viewportWidth = width
            lastScrollOffset = nil
            stopWalking()
        }
    }

    private func staggeredGalleryColumn(
        place: Place,
        index: Int,
        visitDates: [UUID: Date],
        isActive: Bool
    ) -> some View {
        let isTopAligned = index % 2 == 0
        let frameStyle = MoseyGalleryFrameStyle.style(for: index)
        let dateText = Self.cardDateLabel(for: place, visitDates: visitDates, language: language.language)

        return VStack(spacing: 12) {
            if !isTopAligned {
                galleryMiniAccent(for: place, index: index)
                    .frame(height: 54, alignment: .bottom)
            }

            VStack(spacing: 8) {
                framedGalleryCard(place: place, style: frameStyle, isActive: isActive)
                Text(dateText)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isActive ? EditsPalette.ink : EditsPalette.muted)
                    .lineLimit(1)
                    .accessibilityIdentifier("live.mosey.savedDate.\(place.id.uuidString)")
            }

            if isTopAligned {
                galleryMiniAccent(for: place, index: index)
                    .frame(height: 54, alignment: .top)
            }
        }
        .frame(width: 162, height: 318, alignment: .center)
    }

    private func framedGalleryCard(
        place: Place,
        style: MoseyGalleryFrameStyle,
        isActive: Bool
    ) -> some View {
        Button {
            activePlaceID = place.id
            onOpen(place)
        } label: {
            ZStack(alignment: .bottomLeading) {
                LiveSavedPlaceCover(place: place)
                    .frame(width: 142, height: 188)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.10), .black.opacity(0.68)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                Text(place.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("live.mosey.name.\(place.id.uuidString)")
            }
            .frame(width: 142, height: 188)
            .clipShape(RoundedRectangle(cornerRadius: style.innerCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: style.innerCornerRadius, style: .continuous)
                    .stroke(EditsPalette.ink.opacity(style == .blushMat ? 0.85 : 0.14), lineWidth: style == .blushMat ? 1 : 0.75)
            )
            .padding(style.matPadding)
            .background {
                switch style {
                case .museumMat:
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(EditsPalette.ink, lineWidth: isActive ? 2.2 : 1.5)
                        )
                case .postageStamp:
                    MoseyPostageStampShape(scallopRadius: 4.5, scallopSpacing: 14)
                        .fill(Color.white)
                        .overlay(
                            MoseyPostageStampShape(scallopRadius: 4.5, scallopSpacing: 14)
                                .stroke(EditsPalette.ink, lineWidth: isActive ? 2.2 : 1.6)
                        )
                case .blushMat:
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(hex: "FADCE8"))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(EditsPalette.ink, lineWidth: isActive ? 2.2 : 1.5)
                        )
                }
            }
            .shadow(color: .black.opacity(isActive ? 0.10 : 0.04), radius: isActive ? 10 : 5, y: 4)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback(prominent: isActive)
        .accessibilityIdentifier("live.mosey.card.\(place.id.uuidString)")
        .accessibilityHint(copy("Open place details", "開啟地點詳細資訊", "打开地点详情", "場所の詳細を開く", "장소 상세 정보 열기"))
    }

    private func galleryMiniAccent(for place: Place, index: Int) -> some View {
        let code = Self.cityCode(for: place)
        let symbol: String = switch place.category {
        case .food: "fork.knife"
        case .cafe: "cup.and.saucer.fill"
        case .bar: "wineglass.fill"
        case .attraction: "star.fill"
        case .stay: "bed.double.fill"
        case .shopping: "bag.fill"
        }
        let isCircular = index % 2 == 1

        return HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(EditsPalette.ink)
            if let code {
                Text(code)
                    .font(.caption2.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(EditsPalette.ink)
            }
        }
        .padding(.horizontal, isCircular ? 12 : 11)
        .padding(.vertical, 8)
        .background(
            Group {
                if isCircular {
                    Capsule().fill(Color.white)
                } else {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(EditsPalette.card)
                }
            }
        )
        .overlay(
            Group {
                if isCircular {
                    Capsule().stroke(EditsPalette.ink.opacity(0.85), lineWidth: 1.4)
                } else {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(EditsPalette.ink.opacity(0.85), lineWidth: 1.4)
                }
            }
        )
        .accessibilityHidden(true)
    }

    private func todayCheckInColumn(
        checkedInToday: Bool,
        isEmptyWalk: Bool,
        staggerTop: Bool
    ) -> some View {
        VStack(spacing: 12) {
            if !staggerTop {
                Spacer().frame(height: 54)
            }

            VStack(spacing: 8) {
                Button {
                    SaveHaptics.tap()
                    showCheckInSheetBinding.wrappedValue = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 12) {
                            Image(systemName: checkedInToday ? "plus.circle" : "figure.walk")
                                .font(.system(size: 32, weight: .regular))
                                .foregroundStyle(EditsPalette.ink.opacity(0.28))
                            VStack(spacing: 4) {
                                Text(checkedInToday
                                     ? copy("Log another stop", "再記一站", "再记一站", "もう1件記録", "한 곳 더 기록")
                                     : (isEmptyWalk
                                        ? copy("Check in at a spot", "記錄去過的好店", "记录去过的好店", "訪れたスポットを記録", "다녀온 장소 체크인")
                                        : copy("Check in today", "今天去哪了？", "今天去哪了？", "今日チェックイン", "오늘 체크인")))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .multilineTextAlignment(.center)
                                Text(copy("Mark a saved place as visited", "從已收藏的地點打卡", "从已收藏的地点打卡", "保存した場所を訪問済みに記録", "저장한 장소에서 방문 체크인"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(EditsPalette.muted)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .padding(14)
                        .frame(width: 154, height: 202)
                        .background(Color(hex: "F5F5F7"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(
                                    EditsPalette.ink.opacity(0.32),
                                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                                )
                        )

                        // Top-right circular pencil/plus badge matching 01-mosey.mp4 frame_03
                        ZStack {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 36, height: 36)
                                .overlay(Circle().stroke(EditsPalette.ink, lineWidth: 1.5))
                                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                            Image(systemName: checkedInToday ? "plus" : "pencil")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(EditsPalette.ink)
                        }
                        .frame(width: 44, height: 44)
                        .offset(x: 8, y: -10)
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 8)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Check in today", "今天去哪打卡", "今天去哪打卡", "今日チェックイン", "오늘 어디로 체크인할까요"))
                .accessibilityIdentifier("live.mosey.todayCheckIn")

                Text(copy("Today", "今天", "今天", "今日", "오늘"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
            }

            if staggerTop {
                Spacer().frame(height: 54)
            }
        }
        .frame(width: 166, height: 318, alignment: .center)
    }

    // MARK: - Walker Stage + Bordered Speech Bubble

    private func walkerStage(activePlace: Place?) -> some View {
        GeometryReader { geo in
            let safeWidth = geo.size.width.isFinite ? max(0, geo.size.width) : 0
            let safeHeight = geo.size.height.isFinite ? max(0, geo.size.height) : 0
            ZStack(alignment: .bottom) {
                VStack(spacing: 5) {
                    Rectangle()
                        .fill(EditsPalette.ink)
                        .frame(height: 1.5)
                    Path { p in
                        guard safeWidth > 24 else { return }
                        for x in stride(from: CGFloat(12), to: safeWidth - 12, by: 26) {
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x + 10, y: 0))
                        }
                    }
                    .stroke(EditsPalette.muted.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(height: 2)
                }
                .padding(.bottom, 2)

                VStack(alignment: .center, spacing: 3) {
                    if !isWalking || reduceMotion {
                        speechBubbleButton(activePlace: activePlace)
                            .transition(reduceMotion ? .identity : .opacity)
                    }

                    MoseyWalker(
                        isWalking: isWalking,
                        walkingLeft: walkingLeft,
                        isActive: isActive,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 96, height: 122)
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
                .offset(y: -6)
            }
            .frame(width: safeWidth, height: safeHeight, alignment: .bottom)
        }
        .frame(height: 178)
    }

    @ViewBuilder
    private func speechBubbleButton(activePlace: Place?) -> some View {
        if let active = activePlace {
            let bubble = Self.speechBubbleCopy(for: active)
            Button {
                onOpen(active)
            } label: {
                VStack(spacing: 0) {
                    VStack(alignment: .center, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(bubble.title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(EditsPalette.ink)
                                .lineLimit(1)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        if let note = bubble.note {
                            Text(note)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(EditsPalette.muted)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 276)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(EditsPalette.ink, lineWidth: 1.5)
                    )
                    MoseyBorderedBubbleTail()
                        .offset(y: -1.5)
                }
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.mosey.caption")
        } else {
            Button {
                SaveHaptics.tap()
                showCheckInSheetBinding.wrappedValue = true
            } label: {
                VStack(spacing: 0) {
                    Text(copy("Tap Today to log your first stop", "點一下「今天」記錄第一站", "点一下“今天”记录第一站", "「今日」をタップして最初のスポットを記録", "‘오늘’을 탭해 첫 발자취를 남겨 보세요"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(EditsPalette.ink, lineWidth: 1.5)
                        )
                    MoseyBorderedBubbleTail()
                        .offset(y: -1.5)
                }
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.mosey.caption")
        }
    }

    // MARK: - City Badges

    private func activeCityFilterBar(badge: LiveCityBadge) -> some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    selectedBadgeIDBinding.wrappedValue = nil
                }
            } label: {
                HStack(spacing: 6) {
                    Text(badge.code)
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                    Text(badge.displayName(language: language.language))
                        .font(.caption.weight(.semibold))
                    Text("\(badge.visitedCount)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.22), in: Capsule())
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(EditsPalette.ink, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityLabel(copy("Clear \(badge.englishName) filter", "清除\(badge.traditionalChineseName)篩選", "清除\(badge.displayName(language: .simplifiedChinese))筛选", "\(badge.displayName(language: .japanese))のフィルターを解除", "\(badge.displayName(language: .korean)) 필터 해제"))
            .accessibilityIdentifier("live.mosey.activeCityFilter")
            Spacer(minLength: 0)
        }
    }

    private func cityBadgesGrid(_ badges: [LiveCityBadge]) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(badges) { badge in
                    cityBadgeCard(badge)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey.badgesGrid")
    }

    @ViewBuilder
    private func cityBadgeCard(_ badge: LiveCityBadge) -> some View {
        if badge.isUnlocked {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    selectedBadgeIDBinding.wrappedValue = badge.id
                    selectedSegmentBinding.wrappedValue = .timeline
                }
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(badge.code)
                                .font(.system(size: 22, weight: .black))
                                .tracking(1.2)
                                .foregroundStyle(EditsPalette.ink)
                            Text(badge.displayName(language: language.language))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            Image(systemName: "seal.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(badge.visitedCount)")
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(EditsPalette.ink, in: Capsule())
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(badge.tier.title(language: language.language))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                        }

                        GeometryReader { geo in
                            let safeWidth = geo.size.width.isFinite ? max(0, geo.size.width) : 0
                            let safeProgress = badge.progress.isFinite ? min(1, max(0, badge.progress)) : 0
                            ZStack(alignment: .leading) {
                                Capsule().fill(EditsPalette.card)
                                Capsule()
                                    .fill(EditsPalette.ink)
                                    .frame(width: max(8, safeWidth * safeProgress))
                            }
                        }
                        .frame(height: 5)

                        Text(badge.tier.progressHint(visitedCount: badge.visitedCount, language: language.language))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(EditsPalette.ink.opacity(0.85), lineWidth: 1.25)
                )
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.mosey.badge.\(badge.id)")
            .accessibilityHint(copy("Filter walk wall by \(badge.englishName)", "於散步牆篩選\(badge.traditionalChineseName)足跡", "在散步墙筛选\(badge.displayName(language: .simplifiedChinese))足迹", "お散歩ウォールを\(badge.displayName(language: .japanese))の足跡で絞り込む", "산책 월에서 \(badge.displayName(language: .korean)) 발자취 필터링"))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(badge.code)
                            .font(.system(size: 22, weight: .black))
                            .tracking(1.2)
                            .foregroundStyle(EditsPalette.muted.opacity(0.65))
                        Text(badge.displayName(language: language.language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(EditsPalette.muted)
                        .frame(width: 26, height: 26)
                        .background(Color.white, in: Circle())
                        .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(copy("Locked", "尚未解鎖", "尚未解锁", "未解放", "잠김"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.muted)
                    Text(copy("Visit 1 place to unlock", "去過 1 間即解鎖", "去过 1 家即解锁", "1件訪問で解放", "1곳 방문 시 잠금 해제"))
                        .font(.caption2)
                        .foregroundStyle(EditsPalette.muted.opacity(0.85))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
            .background(Color(hex: "F5F5F7"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        EditsPalette.ink.opacity(0.18),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live.mosey.badge.locked.\(badge.id)")
        }
    }

    private func stopWalking() {
        settleTask?.cancel()
        settleTask = nil
        isWalking = false
    }
}

// MARK: - Today Check-In Sheet

@MainActor
struct LiveMoseyCheckInSheet: View {
    let places: [Place]
    let onCheckIn: @MainActor (Place, String?) async throws -> Void
    let onCaptureNew: () -> Void
    let onClose: () -> Void

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selectedPlaceID: UUID?
    @State private var personalNote = ""
    @State private var isSubmitting = false
    @State private var submitError: String?

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var filteredWantToGo: [Place] {
        filter(places.filter { $0.status == .wantToGo })
    }

    private var filteredVisited: [Place] {
        filter(places.filter { $0.status == .visited })
    }

    private func filter(_ items: [Place]) -> [Place] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = items.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        guard !q.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.address.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedPlace: Place? {
        guard let selectedPlaceID else { return nil }
        return places.first(where: { $0.id == selectedPlaceID })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(EditsPalette.muted)
                            TextField(
                                copy("Search your saved places…", "搜尋你想去的地點…", "搜索你想去的地点…", "保存した場所を検索…", "저장한 장소 검색…"),
                                text: $query
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            if !query.isEmpty {
                                Button {
                                    SaveHaptics.tap()
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(EditsPalette.muted)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .savvyPressFeedback()
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
                        .accessibilityIdentifier("live.mosey.checkin.search")

                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("Today's note (optional)", "今天的心得（選填）", "今天的心得（选填）", "今日のメモ（任意）", "오늘의 메모 (선택)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                            TextField(
                                copy("Write a short note for today…", "寫一句今天的心得（選填）", "写一句今天的心得（选填）", "今日のひとことメモを入力…", "오늘의 짧은 메모를 남겨 보세요…"),
                                text: $personalNote
                            )
                            .font(.subheadline)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
                            .accessibilityIdentifier("live.mosey.checkin.note")
                        }

                        if let submitError {
                            Label(submitError, systemImage: "exclamationmark.circle")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.saveError)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        if !filteredWantToGo.isEmpty {
                            sectionHeader(copy("Want to go", "想去清單", "想去清单", "行きたいリスト", "가고 싶은 곳"), count: filteredWantToGo.count)
                            VStack(spacing: 8) {
                                ForEach(filteredWantToGo) { place in
                                    placeSelectionRow(place)
                                }
                            }
                        }

                        if !filteredVisited.isEmpty {
                            sectionHeader(copy("Already visited · log again", "已去過・再次打卡", "已去过·再次打卡", "訪問済み・もう一度記録", "방문함 · 다시 체크인"), count: filteredVisited.count)
                            VStack(spacing: 8) {
                                ForEach(filteredVisited) { place in
                                    placeSelectionRow(place)
                                }
                            }
                        }

                        if filteredWantToGo.isEmpty && filteredVisited.isEmpty {
                            let isCollectionEmpty = places.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            VStack(spacing: 10) {
                                Image(systemName: isCollectionEmpty ? "bookmark" : "magnifyingglass")
                                    .font(.system(size: 28, weight: .medium))
                                    .foregroundStyle(EditsPalette.muted)
                                    .frame(width: 64, height: 64)
                                    .background(Color.white, in: Circle())
                                    .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                                    .accessibilityHidden(true)
                                Text(isCollectionEmpty
                                     ? copy("No saved places yet", "還沒有收藏的地點", "还没有收藏的地点", "保存した場所がまだありません", "아직 저장한 장소가 없어요")
                                     : copy("No matching saved places", "找不到符合的收藏地點", "找不到符合的收藏地点", "一致する保存スポットがありません", "일치하는 저장 장소가 없어요"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .multilineTextAlignment(.center)
                                Text(isCollectionEmpty
                                     ? copy("Save a spot first, then log your visits here in one tap.", "先匯入或新增一間店，就能在這裡一鍵記錄今天去過哪裡。", "先导入或添加一家店，就能在这里一键记录今天去过哪里。", "先にスポットを保存すると、ここからワンタップで訪問を記録できます。", "먼저 장소를 저장하면 여기에서 한 번의 탭으로 오늘 방문을 기록할 수 있어요.")
                                     : copy("Try a shorter keyword, city name, or capture a new spot below.", "試試更短的關鍵字或城市名，或直接新增一間新地點。", "试试更短的关键词或城市名，或直接添加一个新地点。", "短いキーワードや都市名で試すか、下から新しい場所を追加してください。", "더 짧은 키워드나 도시 이름으로 검색하거나 아래에서 새 장소를 추가해 보세요."))
                                    .font(.caption)
                                    .foregroundStyle(EditsPalette.muted)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 22)
                            .frame(maxWidth: .infinity)
                            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }

                        Button(action: onCaptureNew) {
                            HStack(spacing: 10) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                Text(copy("Capture a new spot", "新增其他地點", "添加其他地点", "新しいスポットを追加", "새 장소 추가"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 1))
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("live.mosey.checkin.captureNew")
                    }
                    .padding(16)
                }

                VStack(spacing: 0) {
                    Divider().overlay(EditsPalette.hairline)
                    Button {
                        guard let place = selectedPlace, !isSubmitting else { return }
                        submitError = nil
                        isSubmitting = true
                        let note = LivePlaceNotePersistence.normalize(personalNote)
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            do {
                                try await onCheckIn(place, note)
                                SaveHaptics.stamp()
                                onClose()
                            } catch {
                                SaveHaptics.warning()
                                submitError = copy(
                                    "Couldn’t save your check-in right now. Please try again.",
                                    "暫時無法完成打卡，請稍後再試一次。",
                                    "暂时无法完成打卡，请稍后再试一次。",
                                    "チェックインを保存できませんでした。もう一度お試しください。",
                                    "지금은 체크인을 저장할 수 없어요. 다시 시도해 주세요."
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView().tint(.white).controlSize(.small)
                            }
                            Text(copy("Check in", "打卡", "打卡", "チェックイン", "체크인"))
                                .font(.headline.weight(.bold))
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(
                            (selectedPlace == nil || isSubmitting) ? EditsPalette.ink.opacity(0.32) : EditsPalette.ink,
                            in: Capsule()
                        )
                    }
                    .savvyPressFeedback(prominent: true)
                    .disabled(selectedPlace == nil || isSubmitting)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("live.mosey.checkin.confirm")
                }
                .background(Color.white)
            }
            .background(Color.white)
            .navigationTitle(copy("Check in today", "今天去哪打卡", "今天去哪打卡", "今日チェックイン", "오늘 어디로 체크인할까요"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Close", "關閉", "关闭", "閉じる", "닫기"), action: onClose)
                        .accessibilityIdentifier("live.mosey.checkin.close")
                }
            }
        }
        .tint(EditsPalette.ink)
        .foregroundStyle(EditsPalette.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey.checkin.sheet")
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(EditsPalette.muted)
            Text("\(count)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(EditsPalette.muted)
        }
        .padding(.top, 4)
    }

    private func placeSelectionRow(_ place: Place) -> some View {
        let isSelected = selectedPlaceID == place.id
        return Button {
            SaveHaptics.select()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                selectedPlaceID = place.id
            }
            if personalNote.isEmpty {
                let existing = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                if !existing.isEmpty { personalNote = existing }
            }
        } label: {
            HStack(spacing: 12) {
                LiveSavedPlaceCover(place: place)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(place.address)
                        .font(.caption)
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.muted.opacity(0.45))
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(isSelected ? Color.white : EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1.5 : 0.75)
            )
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier("live.mosey.checkin.row.\(place.id.uuidString)")
    }
}

// MARK: - Gallery Frame & Speech Bubble Shapes

private enum MoseyGalleryFrameStyle {
    case museumMat
    case postageStamp
    case blushMat

    static func style(for index: Int) -> MoseyGalleryFrameStyle {
        switch abs(index) % 3 {
        case 0: return .museumMat
        case 1: return .postageStamp
        default: return .blushMat
        }
    }

    var matPadding: CGFloat {
        switch self {
        case .museumMat: return 7
        case .postageStamp: return 11
        case .blushMat: return 7
        }
    }

    var innerCornerRadius: CGFloat {
        switch self {
        case .museumMat: return 10
        case .postageStamp: return 8
        case .blushMat: return 10
        }
    }
}

nonisolated private struct MoseyPostageStampShape: Shape {
    let scallopRadius: CGFloat
    let scallopSpacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset: CGFloat = scallopRadius * 0.55
        let box = rect.insetBy(dx: inset, dy: inset)

        func addEdge(from start: CGPoint, to end: CGPoint) {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > scallopSpacing else {
                path.addLine(to: end)
                return
            }
            let count = max(2, Int((length / scallopSpacing).rounded()))
            let ux = dx / length
            let uy = dy / length
            // Outward normal for clockwise traversal in SwiftUI coordinates (y downward)
            let nx = uy
            let ny = -ux
            let step = length / CGFloat(count)
            for i in 0..<count {
                let p0 = CGPoint(x: start.x + ux * (CGFloat(i) * step), y: start.y + uy * (CGFloat(i) * step))
                let p1 = CGPoint(x: start.x + ux * (CGFloat(i + 1) * step), y: start.y + uy * (CGFloat(i + 1) * step))
                let mid = CGPoint(x: (p0.x + p1.x) * 0.5 + nx * scallopRadius, y: (p0.y + p1.y) * 0.5 + ny * scallopRadius)
                path.addQuadCurve(to: p1, control: mid)
            }
        }

        let tl = CGPoint(x: box.minX, y: box.minY)
        let tr = CGPoint(x: box.maxX, y: box.minY)
        let br = CGPoint(x: box.maxX, y: box.maxY)
        let bl = CGPoint(x: box.minX, y: box.maxY)

        path.move(to: tl)
        addEdge(from: tl, to: tr)
        addEdge(from: tr, to: br)
        addEdge(from: br, to: bl)
        addEdge(from: bl, to: tl)
        path.closeSubpath()
        return path
    }
}

private struct MoseyBorderedBubbleTail: View {
    var body: some View {
        ZStack {
            MoseyBubbleTail()
                .fill(Color.white)
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0))
                p.addLine(to: CGPoint(x: 6.5, y: 8))
                p.addLine(to: CGPoint(x: 13, y: 0))
            }
            .stroke(EditsPalette.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 13, height: 8)
    }
}

nonisolated private struct MoseyBubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

// Offsets stay in points: the walking trigger must not shrink with collection size.
nonisolated struct MoseyScrollSample: Equatable {
    let offset: CGFloat
    let travel: CGFloat

    func index(count: Int) -> Int? {
        guard count > 0, offset.isFinite, travel.isFinite else { return nil }
        let progress = travel > 0 ? min(1, max(0, offset / travel)) : 0
        return min(count - 1, max(0, Int((progress * CGFloat(count - 1)).rounded())))
    }
}

nonisolated enum MoseyWalkCycle {
    static let frameCount = 8
    static let frameDuration = 1.0 / 12

    static func frame(at time: TimeInterval, walking: Bool, active: Bool, reduceMotion: Bool) -> Int? {
        guard walking, active, !reduceMotion, time.isFinite, time >= 0 else { return nil }
        let cycle = time.truncatingRemainder(dividingBy: Double(frameCount) * frameDuration)
        return min(frameCount - 1, Int(cycle / frameDuration))
    }
}

// Selected photo-outfit character: registered idle plus eight walking poses.
private struct MoseyWalker: View {
    @Environment(\.appLanguageSettings) private var language
    let isWalking: Bool
    let walkingLeft: Bool
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: MoseyWalkCycle.frameDuration,
                                paused: !isWalking || !isActive || reduceMotion)) { timeline in
            let frame = MoseyWalkCycle.frame(at: timeline.date.timeIntervalSinceReferenceDate,
                                            walking: isWalking, active: isActive, reduceMotion: reduceMotion)
            Image(frame.map { String(format: "MemoryWalkerWalk%02d", $0) } ?? "MemoryWalkerIdle")
                .resizable()
                .scaledToFit()
                .scaleEffect(x: walkingLeft && !reduceMotion ? -1 : 1, y: 1)
                .transaction { $0.animation = nil }
                .accessibilityHidden(false)
                .accessibilityLabel(language.localized(english: "Memory walking illustration", traditionalChinese: "記憶散步插畫", simplifiedChinese: "记忆散步插画", japanese: "メモリー散歩イラスト", korean: "메모리 산책 일러스트"))
                .accessibilityValue(isWalking && isActive && !reduceMotion
                    ? language.localized(english: "Walking", traditionalChinese: "走路中", simplifiedChinese: "走路中", japanese: "歩行中", korean: "걷는 중")
                    : language.localized(english: "Standing", traditionalChinese: "站立", simplifiedChinese: "站立", japanese: "立ち止まり", korean: "서 있음"))
                .accessibilityIdentifier("live.mosey.walker")
        }
    }
}

/// Native iOS 26 Liquid Glass surface with graceful `.ultraThinMaterial` + hairline + soft shadow fallback on iOS 17–25.
struct MoseyLiquidGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var enabled: Bool = true

    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: shape)
                .overlay(shape.stroke(Color(hex: "E5E5EA").opacity(0.6), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background(Color.white.opacity(0.86), in: shape)
                .overlay(shape.stroke(Color(hex: "E5E5EA"), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.10), radius: 14, y: 4)
        }
    }
}

/// Pure circular matte silhouette for the Savvy Trip Planner Companion Avatar
nonisolated struct SavvyLogoAvatarBodyShape: Shape {
    @MainActor static let bodyFill = Color(hex: "1E1D1B")
    @MainActor static let eyeFill = Color(hex: "FAF9F4")

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }

        let side = min(rect.width, rect.height)
        let square = CGRect(
            x: rect.midX - side * 0.5,
            y: rect.midY - side * 0.5,
            width: side,
            height: side
        )
        return Circle().path(in: square)
    }
}

/// All 9 Bible Strong Avatar Lab (`avatars.bible-strong.app`) procedural expressions.
nonisolated enum SavvyAvatarFace: String, CaseIterable, Equatable, Hashable, Sendable {
    case neutral
    case happy
    case surprised
    case sad
    case sleepy
    case squinted
    case calm
    case inspecting
    case confused

    var supportsBlinking: Bool {
        switch self {
        case .happy, .sleepy, .squinted:
            return false
        case .neutral, .surprised, .sad, .calm, .inspecting, .confused:
            return true
        }
    }
}

/// Interactive tap impulses for the Savvy Companion Avatar (e.g., chat header tap).
nonisolated enum SavvyAvatarImpulse: String, CaseIterable, Equatable, Hashable, Sendable {
    case bounce
    case nod
    case spin
    case surprised

    var duration: Double {
        switch self {
        case .bounce: return 0.76
        case .nod: return 0.72
        case .spin: return 0.85
        case .surprised: return 0.78
        }
    }
}

/// Expressive animated states for `SavvyMiniCompanionEyes` inspired by Bible Strong Avatar Lab.
nonisolated enum SavvyCompanionMood: String, CaseIterable, Equatable, Hashable, Sendable {
    case idle
    case listening
    case searching
    case typing
    case thinking
    case happy
    case celebrate
    case confused
    case failed
    case sleeping

    var defaultFace: SavvyAvatarFace {
        switch self {
        case .idle, .typing:
            return .neutral
        case .listening:
            return .calm
        case .searching:
            return .inspecting
        case .thinking:
            return .squinted
        case .happy, .celebrate:
            return .happy
        case .confused:
            return .confused
        case .failed:
            return .sad
        case .sleeping:
            return .sleepy
        }
    }
}

/// Pure, unit-testable Grokbot / Pixar saccade pose model for `SavvyMiniCompanionEyes`.
/// Encodes normalized gaze (`-1...1`), 3D spherical head foreshortening (`leftEyeScaleX` vs `rightEyeScaleX`),
/// expressive lid height (`eyeHeightScale`), subtle head tilt, and one-shot happy scale pop.
nonisolated struct SavvyCompanionPose: Equatable, Sendable {
    var gazeX: CGFloat
    var gazeY: CGFloat
    var eyeHeightScale: CGFloat
    var headTiltDegrees: Double
    var headScale: CGFloat = 1.0
    var eyeVerticalOffset: CGFloat = 0.0
    var isHappyArcs: Bool = false

    /// 3D spherical foreshortening: when looking right (`gazeX > 0`), the near right eye widens (`up to 1.15x`)
    /// while the far left eye foreshortens (`down to 0.72x`), and symmetrically when looking left.
    var leftEyeScaleX: CGFloat {
        let gx = max(-1.0, min(1.0, gazeX))
        return gx >= 0 ? (1.0 - gx * 0.28) : (1.0 + (-gx) * 0.15)
    }

    var rightEyeScaleX: CGFloat {
        let gx = max(-1.0, min(1.0, gazeX))
        return gx >= 0 ? (1.0 + gx * 0.15) : (1.0 - (-gx) * 0.28)
    }

    /// Gentle horizontal squish when eyelids close into a blink so blinks feel soft and organic.
    var pupilSquish: CGFloat {
        let closedAmount = max(0.0, 1.0 - min(1.0, eyeHeightScale))
        return 1.0 + closedAmount * 0.12
    }

    /// Subtle spherical spacing tightening as eyes turn toward the edge of the head.
    var spacingScale: CGFloat {
        1.0 - min(1.0, abs(gazeX)) * 0.10
    }

    /// Returns a blinked copy preserving current gaze direction and head tilt.
    func blinking() -> SavvyCompanionPose {
        var copy = self
        copy.eyeHeightScale = 0.10
        return copy
    }

    /// Expressive static pose used for initial render and strict `accessibilityReduceMotion` mode.
    static func staticPose(for mood: SavvyCompanionMood) -> SavvyCompanionPose {
        switch mood {
        case .idle:
            return SavvyCompanionPose(gazeX: 0, gazeY: 0, eyeHeightScale: 1.0, headTiltDegrees: 0)
        case .listening:
            return SavvyCompanionPose(gazeX: 0.36, gazeY: -0.04, eyeHeightScale: 1.0, headTiltDegrees: 3.5)
        case .searching:
            return SavvyCompanionPose(gazeX: 0.28, gazeY: -0.10, eyeHeightScale: 0.92, headTiltDegrees: 2.0)
        case .typing:
            return SavvyCompanionPose(gazeX: 0.78, gazeY: -0.08, eyeHeightScale: 1.06, headTiltDegrees: 2.0)
        case .thinking:
            return forReadingStep(0)
        case .happy:
            return SavvyCompanionPose(gazeX: 0, gazeY: -0.08, eyeHeightScale: 1.0, headTiltDegrees: 0, isHappyArcs: true)
        case .celebrate:
            return SavvyCompanionPose(gazeX: 0, gazeY: -0.12, eyeHeightScale: 1.0, headTiltDegrees: 6.0, headScale: 1.06, isHappyArcs: true)
        case .confused:
            return SavvyCompanionPose(gazeX: -0.22, gazeY: -0.05, eyeHeightScale: 0.92, headTiltDegrees: -7.5)
        case .failed:
            return SavvyCompanionPose(gazeX: 0, gazeY: 0.18, eyeHeightScale: 0.85, headTiltDegrees: -5.0)
        case .sleeping:
            return SavvyCompanionPose(gazeX: 0, gazeY: 0.10, eyeHeightScale: 0.45, headTiltDegrees: -4.0)
        }
    }

    /// Smooth left-to-right word-tracking eye progression as the user types (NO head bounce!).
    static func typingScanPose(pulse: Int) -> SavvyCompanionPose {
        let step = abs(pulse) % 6
        let progress = CGFloat(step) / 5.0
        let scanX: CGFloat = 0.55 + progress * (0.88 - 0.55)
        return SavvyCompanionPose(
            gazeX: scanX,
            gazeY: -0.08,
            eyeHeightScale: 1.06,
            headTiltDegrees: 1.5 + Double(progress) * 1.5,
            headScale: 1.0
        )
    }

    /// 4 distinct Grokbot reading/scanning saccade keyframes for `.thinking` ("在看東西 / 查你的收藏"):
    /// 0: up-right curious squint (`0.58x`, `+8°`) | 1: up-left squint (`0.64x`, `-7.5°`) |
    /// 2: down-right glance (`0.94x`, `+4.5°`) | 3: up-center wide "aha!" (`1.20x`, `0°`)
    static func forReadingStep(_ step: Int) -> SavvyCompanionPose {
        let normalized = ((step % 4) + 4) % 4
        switch normalized {
        case 0:
            return SavvyCompanionPose(gazeX: 0.90, gazeY: -0.64, eyeHeightScale: 0.58, headTiltDegrees: 8.0, eyeVerticalOffset: -0.10)
        case 1:
            return SavvyCompanionPose(gazeX: -0.86, gazeY: -0.58, eyeHeightScale: 0.64, headTiltDegrees: -7.5, eyeVerticalOffset: -0.06)
        case 2:
            return SavvyCompanionPose(gazeX: 0.78, gazeY: 0.42, eyeHeightScale: 0.94, headTiltDegrees: 4.5, eyeVerticalOffset: 0.08)
        default:
            return SavvyCompanionPose(gazeX: 0.08, gazeY: -0.72, eyeHeightScale: 1.20, headTiltDegrees: 0.0, eyeVerticalOffset: -0.14)
        }
    }
}

/// Pure, 120Hz-ready procedural animation frame for `SavvyMiniCompanionEyes`.
/// Drives 3D spherical eye projection, squash-and-stretch body transforms, Bible-Strong `radar` rings,
/// Bible-Strong 3-dot spinner morph, `Done_A` hop, `Blocked_B` horizontal shake, and tap impulses.
nonisolated struct SavvyAvatarFrame: Equatable, Sendable {
    var face: SavvyAvatarFace
    var gazeX: CGFloat
    var gazeY: CGFloat
    var blinkAmount: CGFloat
    var rotationZDegrees: Double
    var rotationYDegrees: Double
    var rotationXDegrees: Double
    var scaleX: CGFloat
    var scaleY: CGFloat
    var offsetXFraction: CGFloat
    var offsetYFraction: CGFloat
    var radarPhase: Double?
    var dotsMorph: CGFloat
    var dotsTime: Double

    /// Combined horizontal spherical projection combining direct gaze + 3D yaw turn (`rotationYDegrees`).
    var projectedGazeX: CGFloat {
        max(-1.0, min(1.0, gazeX + CGFloat(sin(rotationYDegrees * .pi / 180.0)) * 0.85))
    }

    /// Combined vertical spherical projection combining direct gaze + 3D pitch turn (`rotationXDegrees`).
    var projectedGazeY: CGFloat {
        max(-1.0, min(1.0, gazeY + CGFloat(sin(rotationXDegrees * .pi / 180.0)) * 0.75))
    }

    /// 3D spherical foreshortening on left/right eyes.
    var leftEyeScaleX: CGFloat {
        let gx = projectedGazeX
        return gx >= 0 ? (1.0 - gx * 0.28) : (1.0 + (-gx) * 0.14)
    }

    var rightEyeScaleX: CGFloat {
        let gx = projectedGazeX
        return gx >= 0 ? (1.0 + gx * 0.14) : (1.0 - (-gx) * 0.28)
    }

    var spacingScale: CGFloat {
        1.0 - min(1.0, abs(projectedGazeX)) * 0.12
    }
}

nonisolated enum SavvyAvatarAnimationEngine {
    static let idleBreathPeriod: Double = 6.0
    static let idleSwayPeriod: Double = 9.0
    static let idleBlinkPeriod: Double = 5.6
    static let searchingRadarPeriod: Double = 2.6
    static let thinkingWavePeriod: Double = 1.75
    static let happyHopDuration: Double = 1.30
    static let confusedShakeDuration: Double = 1.10

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let u = max(0.0, min(1.0, (x - edge0) / max(0.0001, edge1 - edge0)))
        return u * u * (3.0 - 2.0 * u)
    }

    /// Relaxed natural blink pulse in `[0...1]` (~0.18s soft close/open, 4.5s–6.5s interval).
    private static func blinkPulse(elapsed t: Double, period: Double = 5.6) -> CGFloat {
        let local = t.truncatingRemainder(dividingBy: period)
        func pulse(center: Double, halfWidth: Double = 0.09) -> CGFloat {
            let d = abs(local - center)
            guard d < halfWidth else { return 0 }
            let u = 1.0 - d / halfWidth
            return CGFloat(sin(u * .pi * 0.5))
        }
        let primary = pulse(center: period - 0.42)
        let cycleIndex = Int(floor(t / period))
        let secondary: CGFloat = (cycleIndex % 4 == 3) ? pulse(center: period - 0.16, halfWidth: 0.08) : 0
        return max(primary, secondary)
    }

    /// Calm idle gaze choreography: 3.8s–4.5s steady holds separated by silky 0.65s easeInOut glides.
    private static func calmIdleGaze(elapsed t: Double) -> (x: CGFloat, y: CGFloat) {
        let loop = t.truncatingRemainder(dividingBy: 19.4)
        let gx: Double
        let gy: Double
        if loop < 4.50 {
            gx = 0.0
            gy = 0.0
        } else if loop < 5.15 {
            let u = smoothstep(4.50, 5.15, loop)
            gx = 0.34 * u
            gy = -0.04 * u
        } else if loop < 9.15 {
            gx = 0.34
            gy = -0.04
        } else if loop < 9.80 {
            let u = smoothstep(9.15, 9.80, loop)
            gx = 0.34 * (1.0 - u)
            gy = -0.04 * (1.0 - u)
        } else if loop < 14.30 {
            gx = 0.0
            gy = 0.0
        } else if loop < 14.95 {
            let u = smoothstep(14.30, 14.95, loop)
            gx = -0.34 * u
            gy = -0.04 * u
        } else if loop < 18.75 {
            gx = -0.34
            gy = -0.04
        } else {
            let u = smoothstep(18.75, 19.40, loop)
            gx = -0.34 * (1.0 - u)
            gy = -0.04 * (1.0 - u)
        }
        return (CGFloat(gx), CGFloat(gy))
    }

    static func evaluate(
        mood: SavvyCompanionMood,
        elapsed rawElapsed: Double,
        typingPulse: Int = 0,
        typingPulseAge: Double = 1.0,
        impulse: SavvyAvatarImpulse? = nil,
        impulseElapsed: Double = 1.0,
        faceOverride: SavvyAvatarFace? = nil,
        reduceMotion: Bool = false
    ) -> SavvyAvatarFrame {
        let t = max(0, rawElapsed)

        if reduceMotion {
            let staticPose = SavvyCompanionPose.staticPose(for: mood)
            return SavvyAvatarFrame(
                face: faceOverride ?? mood.defaultFace,
                gazeX: staticPose.gazeX,
                gazeY: staticPose.gazeY,
                blinkAmount: 0,
                rotationZDegrees: 0,
                rotationYDegrees: 0,
                rotationXDegrees: 0,
                scaleX: 1.0,
                scaleY: 1.0,
                offsetXFraction: 0,
                offsetYFraction: 0,
                radarPhase: mood == .searching ? 0.28 : nil,
                dotsMorph: mood == .thinking ? 1.0 : 0.0,
                dotsTime: 0.35
            )
        }

        var face: SavvyAvatarFace = mood.defaultFace
        var gazeX: CGFloat = 0
        var gazeY: CGFloat = 0
        var blink: CGFloat = 0
        var rotZ: Double = 0
        var rotY: Double = 0
        var rotX: Double = 0
        var scaleX: CGFloat = 1.0
        var scaleY: CGFloat = 1.0
        var offX: CGFloat = 0
        var offY: CGFloat = 0
        var radarPhase: Double? = nil
        var dotsMorph: CGFloat = 0

        switch mood {
        case .idle:
            // Meditative, unhurried 120Hz idle pacing:
            // - 6.0s breathing cycle (±1.2% scale, ±0.014 float ≈ ±0.36pt at 26pt)
            // - 9.0s gentle drift sway (max ±3.2° tilt)
            // - 3.8s–4.5s calm gaze holds with smooth 0.65s easeInOut glides
            // - 5.6s relaxed natural blink interval (~0.18s soft lid)
            let breathWave = sin(t * (2.0 * .pi / Self.idleBreathPeriod))
            let zoom = 1.0 + CGFloat(breathWave) * 0.012
            scaleX = zoom
            scaleY = zoom
            offY = CGFloat(-breathWave) * 0.014

            let swayWave = sin(t * (2.0 * .pi / Self.idleSwayPeriod))
            rotZ = swayWave * 3.2
            rotY = swayWave * 5.5

            let idleGaze = Self.calmIdleGaze(elapsed: t)
            gazeX = idleGaze.x
            gazeY = idleGaze.y
            blink = blinkPulse(elapsed: t, period: Self.idleBlinkPeriod)

        case .listening:
            // Calm wide circular eyes + gentle unhurried lean toward input field
            face = .calm
            let breath = sin(t * (2.0 * .pi / 5.8))
            gazeX = 0.36 + CGFloat(sin(t * (2.0 * .pi / 8.5))) * 0.05
            gazeY = -0.03 + CGFloat(breath) * 0.02
            rotZ = 2.4 + breath * 1.0
            rotY = 8.0 + sin(t * (2.0 * .pi / 8.5)) * 2.5
            offX = 0.028
            scaleX = 1.0 + CGFloat(breath) * 0.012
            scaleY = 1.0 - CGFloat(breath) * 0.008
            blink = blinkPulse(elapsed: t, period: 5.4)

        case .searching:
            // Inspecting focused eyes + calm Bible-Strong radar spinner (~2.6s expand cycle)
            face = .inspecting
            let scan = sin(t * 1.15)
            let scanY = cos(t * 0.85)
            gazeX = CGFloat(scan) * 0.42
            gazeY = CGFloat(scanY) * 0.14 - 0.04
            rotZ = scan * 2.8
            rotY = scan * 8.5
            let breath = (sin(t * (2.0 * .pi / 4.2)) + 1.0) * 0.5
            let typingDecay = max(0.0, 1.0 - min(1.0, typingPulseAge / 0.34))
            let typingKick = sin(typingDecay * .pi) * 0.035
            scaleX = 0.992 + CGFloat(breath) * 0.02 + CGFloat(typingKick)
            scaleY = 0.992 + CGFloat(breath) * 0.02 - CGFloat(typingKick * 0.8)
            radarPhase = (t / Self.searchingRadarPeriod).truncatingRemainder(dividingBy: 1.0)
            blink = blinkPulse(elapsed: t, period: 5.8)

        case .typing:
            // Unhurried word-tracking eye scan + soft micro cushion per keystroke
            face = .neutral
            let scanPose = SavvyCompanionPose.typingScanPose(pulse: typingPulse)
            gazeX = scanPose.gazeX
            gazeY = scanPose.gazeY
            rotZ = scanPose.headTiltDegrees
            rotY = Double(scanPose.gazeX) * 10.0
            let decay = max(0.0, 1.0 - min(1.0, typingPulseAge / 0.36))
            let kick = sin(decay * .pi) * 0.045
            scaleX = 1.0 + CGFloat(kick)
            scaleY = 1.0 - CGFloat(kick * 0.85)
            offY = CGFloat(kick * 0.18)
            blink = blinkPulse(elapsed: t, period: 5.4)

        case .thinking:
            // Smooth 0.42s Bible-Strong `dots` spinner morph into 3 serene oscillating dots (~1.75s wave)
            face = .squinted
            let morphIn = min(1.0, t / 0.42)
            dotsMorph = CGFloat(morphIn * morphIn * (3.0 - 2.0 * morphIn))
            rotZ = sin(t * 1.1) * 2.0

        case .happy:
            // Gentle single `Done_A` hop & settle over 1.30s, followed by serene warm resting glow
            face = .happy
            let cycle = t.truncatingRemainder(dividingBy: 4.6)
            if cycle < Self.happyHopDuration {
                let u = cycle / Self.happyHopDuration
                if u < 0.22 {
                    // Soft anticipation cushion
                    let s = sin((u / 0.22) * .pi)
                    scaleX = 1.0 + CGFloat(s) * 0.055
                    scaleY = 1.0 - CGFloat(s) * 0.048
                    offY = CGFloat(s) * 0.025
                } else if u < 0.72 {
                    // Graceful upward hop stretch (`scaleY ~1.075`)
                    let air = (u - 0.22) / 0.50
                    let arc = sin(air * .pi)
                    scaleY = 1.0 + CGFloat(arc) * 0.075
                    scaleX = 1.0 - CGFloat(arc) * 0.05
                    offY = -CGFloat(arc) * 0.115
                    rotZ = sin(air * .pi * 2.0) * 4.2
                } else {
                    // Gentle landing cushion
                    let land = (u - 0.72) / 0.28
                    let s = sin(land * .pi)
                    scaleX = 1.0 + CGFloat(s) * 0.04
                    scaleY = 1.0 - CGFloat(s) * 0.032
                    offY = CGFloat(s) * 0.018
                }
            } else {
                // Calm resting joy glow sway
                let rest = (cycle - Self.happyHopDuration) / (4.6 - Self.happyHopDuration)
                rotZ = sin(rest * .pi * 2.0) * 2.2
                let glow = (sin(rest * .pi * 2.0) + 1.0) * 0.5
                scaleX = 1.0 + CGFloat(glow) * 0.014
                scaleY = 1.0 + CGFloat(glow) * 0.014
            }
            gazeY = -0.05

        case .celebrate:
            // Unhurried celebratory hop & settle with joyful crescent eyes
            face = .happy
            let cycle = t.truncatingRemainder(dividingBy: 4.0)
            if cycle < 1.55 {
                let u = cycle / 1.55
                let hop = abs(sin(u * .pi * 1.5))
                let decay = exp(-u * 1.8)
                scaleY = 1.0 + CGFloat(hop * decay) * 0.095
                scaleX = 1.0 - CGFloat(hop * decay) * 0.06
                offY = -CGFloat(hop * decay) * 0.14
                rotZ = sin(u * .pi * 2.0) * 8.0 * decay
                rotY = sin(u * .pi * 2.0) * 14.0 * decay
            } else {
                let rest = (cycle - 1.55) / 2.45
                rotZ = sin(rest * .pi * 2.0) * 2.4
            }
            gazeY = -0.08

        case .confused, .failed:
            // Gentle `Blocked_B` damped horizontal shake over 1.10s, then calm recovery tilt
            face = (mood == .failed) ? .sad : .confused
            let cycle = t.truncatingRemainder(dividingBy: 4.6)
            if cycle < Self.confusedShakeDuration {
                let u = cycle / Self.confusedShakeDuration
                let damping = exp(-u * 3.0)
                let wave = sin(u * .pi * 3.5)
                offX = CGFloat(wave * damping) * 0.095
                rotZ = wave * damping * 7.2
                rotY = wave * damping * 11.0
                scaleX = 1.0 + CGFloat(abs(wave) * damping) * 0.025
                scaleY = 1.0 - CGFloat(abs(wave) * damping) * 0.02
            } else {
                // Serene recovery curiosity tilt
                let rest = (cycle - Self.confusedShakeDuration) / (4.6 - Self.confusedShakeDuration)
                rotZ = -4.2 + sin(rest * .pi * 2.0) * 1.5
                gazeX = (mood == .confused) ? -0.18 : 0.0
                gazeY = (mood == .failed) ? 0.14 : -0.03
            }
            blink = blinkPulse(elapsed: t, period: 5.2)

        case .sleeping:
            // Soft closed-lid curves + slow 6.4s meditative breathing
            face = .sleepy
            let breath = (sin(t * (2.0 * .pi / 6.4)) + 1.0) * 0.5
            scaleX = 0.986 + CGFloat(breath) * 0.028
            scaleY = 0.982 + CGFloat(breath) * 0.034
            rotZ = -3.0 + sin(t * (2.0 * .pi / 10.0)) * 1.5
            offY = CGFloat(1.0 - breath) * 0.018
            gazeY = 0.08
        }

        // Layer silky interactive tap impulse on top (AI Trip Planner header tap!)
        if let impulse, impulseElapsed >= 0, impulseElapsed < impulse.duration {
            let u = impulseElapsed / impulse.duration
            let env = sin(u * .pi)
            switch impulse {
            case .bounce:
                scaleY *= (1.0 + CGFloat(env) * 0.11)
                scaleX *= (1.0 - CGFloat(env) * 0.07)
                offY -= CGFloat(env) * 0.14
                face = .happy
                dotsMorph = 0
            case .nod:
                rotX += sin(u * .pi * 3.0) * 16.0 * (1.0 - u * 0.45)
                offY += CGFloat(sin(u * .pi * 3.0)) * 0.05 * CGFloat(1.0 - u * 0.45)
                gazeY += CGFloat(sin(u * .pi * 3.0)) * 0.16
                dotsMorph = 0
            case .spin:
                let easedSpin = smoothstep(0.0, 1.0, u)
                rotZ += easedSpin * 360.0
                scaleX *= (1.0 + CGFloat(env) * 0.045)
                scaleY *= (1.0 + CGFloat(env) * 0.045)
                face = .happy
                dotsMorph = 0
            case .surprised:
                face = .surprised
                scaleX *= (1.0 + CGFloat(env) * 0.08)
                scaleY *= (1.0 + CGFloat(env) * 0.10)
                offY -= CGFloat(env) * 0.08
                blink = 0
                dotsMorph = 0
            }
        }

        if let faceOverride {
            face = faceOverride
        }
        if !face.supportsBlinking {
            blink = 0
        }

        return SavvyAvatarFrame(
            face: face,
            gazeX: gazeX,
            gazeY: gazeY,
            blinkAmount: blink,
            rotationZDegrees: rotZ,
            rotationYDegrees: rotY,
            rotationXDegrees: rotX,
            scaleX: scaleX,
            scaleY: scaleY,
            offsetXFraction: offX,
            offsetYFraction: offY,
            radarPhase: radarPhase,
            dotsMorph: dotsMorph,
            dotsTime: t
        )
    }
}

nonisolated private struct HappyCompanionEyeArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.25)
        )
        return p
    }
}

nonisolated private struct SleepyCompanionEyeArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.25)
        )
        return p
    }
}

/// SwiftUI interpolates between eye poses. The face stays still between events.
nonisolated enum SavvyAIEyePose: CaseIterable, Sendable {
    case rest, blink, alert, reading, glance, dotLeft, dotCenter, dotRight, smile, unsure

    // Avatar Lab's thinking wave peaks at the next dot every third of a cycle.
    static let dotStep: TimeInterval = 0.46

    static func initial(for mood: SavvyCompanionMood, animated: Bool, previous: SavvyCompanionMood? = nil) -> Self {
        guard animated else { return .rest }
        // Opening history or clearing a follow-up should not replay the last reply.
        if previous == mood || previous == .searching {
            if mood == .happy || mood == .confused { return .rest }
        }
        switch mood {
        case .idle, .sleeping: return .rest
        case .listening: return .alert
        case .typing, .searching: return .reading
        case .thinking: return .glance
        case .happy, .celebrate: return .smile
        case .confused, .failed: return .unsure
        }
    }

    var next: Self {
        switch self {
        case .rest: return .blink
        case .glance, .dotRight: return .dotLeft
        case .dotLeft: return .dotCenter
        case .dotCenter: return .dotRight
        case .reading: return .reading
        case .blink, .alert, .smile, .unsure: return .rest
        }
    }

    var hold: Duration {
        switch self {
        case .rest: return .milliseconds(Int.random(in: 5_000...8_000))
        case .blink: return .milliseconds(85)
        case .alert: return .milliseconds(540)
        // A quick answer can interrupt the glance before any progress dots appear.
        case .glance: return .milliseconds(300)
        case .dotLeft, .dotCenter, .dotRight: return .seconds(Self.dotStep)
        case .smile, .unsure: return .milliseconds(800)
        case .reading: return .zero
        }
    }

    var activeDot: Int? {
        switch self {
        case .dotLeft: return 0
        case .dotCenter: return 1
        case .dotRight: return 2
        default: return nil
        }
    }

    var transitionDuration: TimeInterval {
        if activeDot != nil { return Self.dotStep }
        return self == .blink ? 0.075 : 0.20
    }
}

@MainActor
struct SavvyAIAvatar: View {
    static let headerSize: CGFloat = 36
    let size: CGFloat
    let mood: SavvyCompanionMood
    var interactive = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var pose: SavvyAIEyePose = .rest
    @State private var bounceScale = CGSize(width: 1, height: 1)
    @State private var bounceOffsetY: CGFloat = 0
    @State private var bounceTask: Task<Void, Never>?

    private var animated: Bool { !reduceMotion && scenePhase == .active }

    var body: some View {
        Group {
            if interactive {
                Button {
                    SaveHaptics.tap()
                    if animated {
                        if mood != .thinking { pose = .smile }
                        triggerBounce()
                    }
                } label: {
                    face.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                face.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onChange(of: animated ? mood : nil, initial: true) { previous, current in
            pose = .initial(for: mood, animated: current != nil, previous: previous ?? current)
            if animated, previous != current, (current == .happy || current == .celebrate) {
                triggerBounce()
            }
        }
        .onDisappear {
            bounceTask?.cancel()
            bounceTask = nil
            bounceScale = CGSize(width: 1, height: 1)
            bounceOffsetY = 0
        }
        .task(id: animated ? pose : nil) {
            guard animated else { return }
            let current = pose
            guard current.next != current else { return }
            do { try await Task.sleep(for: current.hold) } catch { return }
            guard !Task.isCancelled, current == pose else { return }
            if current == .smile && mood == .searching {
                pose = .reading
            } else {
                pose = current.next
            }
        }
    }

    private func triggerBounce() {
        guard animated else { return }
        bounceTask?.cancel()
        withAnimation(.spring(response: 0.14, dampingFraction: 0.72)) {
            bounceScale = CGSize(width: 1.09, height: 0.91)
            bounceOffsetY = size * 0.03
        }
        bounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.56)) {
                bounceScale = CGSize(width: 0.95, height: 1.07)
                bounceOffsetY = -size * 0.06
            }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.64)) {
                bounceScale = CGSize(width: 1, height: 1)
                bounceOffsetY = 0
            }
            bounceTask = nil
        }
    }

    private var face: some View {
        SavvyAIAvatarFace(size: size, expression: animated ? pose : .rest)
            .scaleEffect(x: bounceScale.width, y: bounceScale.height, anchor: .bottom)
            .offset(y: bounceOffsetY)
            .animation(animated ? .easeInOut(duration: pose.transitionDuration) : nil, value: pose)
    }
}

@MainActor
struct SavvyAIAvatarFace: View {
    let size: CGFloat
    let expression: SavvyAIEyePose
    var bodyFill: Color = SavvyLogoAvatarBodyShape.bodyFill

    private var gaze: (tilt: Double, x: CGFloat, y: CGFloat) {
        switch expression {
        case .alert: return (-5, 0, 0)
        case .reading: return (4, 0, size * 0.045)
        case .glance: return (0, size * 0.045, -size * 0.05)
        default: return (0, 0, 0)
        }
    }

    var body: some View {
        SavvyLogoAvatarBodyShape()
            .fill(bodyFill)
            .overlay {
                // The two eyes become the outer dots. Only the middle mark fades in.
                ZStack {
                    ForEach(0..<3, id: \.self) { index in
                        mark(at: index)
                    }
                }
                .rotationEffect(.degrees(gaze.tilt))
                .offset(x: gaze.x, y: gaze.y)
            }
            .frame(width: size, height: size)
    }

    private func mark(at index: Int) -> some View {
        let thinking = expression.activeDot != nil
        let elevated = expression.activeDot == index
        let middle = index == 1
        let smiling = expression == .smile
        let dimmed = thinking && !elevated
        let hidden = smiling || (middle && !thinking)
        let openness: CGFloat = expression == .blink ? 0.12 : (expression == .alert ? 1.08 : 1)
        let scale: CGFloat = middle && !thinking ? 0.4 : (dimmed ? 0.8 : 1)
        let lift: CGFloat = elevated ? 0.04 : (expression == .unsure && index == 0 ? 0.055 : 0)
        return Capsule()
            .fill(SavvyLogoAvatarBodyShape.eyeFill)
            .frame(width: size * 0.135, height: size * (thinking || middle ? 0.135 : 0.285))
            .scaleEffect(y: smiling ? 0.16 : openness)
            .opacity(hidden ? 0 : (dimmed ? 0.56 : 1))
            .overlay {
                if !middle {
                    HappyCompanionEyeArc()
                        .stroke(SavvyLogoAvatarBodyShape.eyeFill, style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round))
                        .frame(width: size * 0.17, height: size * 0.135)
                        .opacity(smiling ? 1 : 0)
                }
            }
            .scaleEffect(scale)
            .offset(x: CGFloat(index - 1) * size * (thinking ? 0.19 : 0.145), y: -size * lift)
    }
}

/// Living 120Hz procedural Savvy Companion Avatar shaped like the `brand-g4d` Savvy logo
/// (`#1E1D1B` matte sculptural silhouette + clipped `#FAF9F4` procedural eyes),
/// inspired by Bible Strong Avatar Lab (`avatars.bible-strong.app`).
///
/// Supports all 9 expressions (`SavvyAvatarFace`), all animated moods (`SavvyCompanionMood`),
/// expanding `radar` rings (`.searching`), smooth 3-dot spinner morph (`.thinking`),
/// `Done_A` squash-and-stretch hop (`.happy`/`.celebrate`), `Blocked_B` shake (`.confused`/`.failed`),
/// interactive tap impulses (`bounce`, `nod`, `spin`, `surprised`), and strict `accessibilityReduceMotion`.
@MainActor
struct SavvyMiniCompanionEyes: View {
    var size: CGFloat = 24
    var mood: SavvyCompanionMood = .idle
    var typingPulse: Int = 0
    var faceOverride: SavvyAvatarFace? = nil
    var interactive: Bool = false
    var frozenPhase: Double? = nil
    var showsRadarOverlay: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var moodOriginDate: Date = Date()
    @State private var lastTypingPulseDate: Date = .distantPast
    @State private var activeImpulse: SavvyAvatarImpulse? = nil
    @State private var impulseStartDate: Date = .distantPast
    @State private var impulseCounter: Int = 0

    private static let bodyFill = SavvyLogoAvatarBodyShape.bodyFill
    private static let eyeFill = SavvyLogoAvatarBodyShape.eyeFill

    init(
        size: CGFloat = 24,
        mood: SavvyCompanionMood = .idle,
        typingPulse: Int = 0,
        faceOverride: SavvyAvatarFace? = nil,
        interactive: Bool = false,
        frozenPhase: Double? = nil,
        showsRadarOverlay: Bool = true
    ) {
        self.size = size
        self.mood = mood
        self.typingPulse = typingPulse
        self.faceOverride = faceOverride
        self.interactive = interactive
        self.frozenPhase = frozenPhase
        self.showsRadarOverlay = showsRadarOverlay
    }

    init(size: CGFloat = 24, lookingRight: Bool, isThinking: Bool = false) {
        let resolvedMood: SavvyCompanionMood = isThinking ? .thinking : (lookingRight ? .typing : .idle)
        self.init(size: size, mood: resolvedMood, typingPulse: 0)
    }

    private var isPaused: Bool {
        reduceMotion || frozenPhase != nil || scenePhase != .active
    }

    private var timelineBody: some View {
        TimelineView(.animation(paused: isPaused)) { timeline in
            let now = timeline.date
            let elapsed = frozenPhase ?? max(0, now.timeIntervalSince(moodOriginDate))
            let typingAge = frozenPhase != nil ? 1.0 : max(0, now.timeIntervalSince(lastTypingPulseDate))
            let impAge = frozenPhase != nil ? 10.0 : max(0, now.timeIntervalSince(impulseStartDate))
            let frame = SavvyAvatarAnimationEngine.evaluate(
                mood: mood,
                elapsed: elapsed,
                typingPulse: typingPulse,
                typingPulseAge: typingAge,
                impulse: activeImpulse,
                impulseElapsed: impAge,
                faceOverride: faceOverride,
                reduceMotion: reduceMotion && frozenPhase == nil
            )
            avatarContent(frame: frame)
        }
        .frame(width: size, height: size)
    }

    private func triggerInteractiveImpulse() {
        SaveHaptics.tap()
        let all = SavvyAvatarImpulse.allCases
        activeImpulse = all[impulseCounter % all.count]
        impulseCounter += 1
        impulseStartDate = Date()
    }

    var body: some View {
        Group {
            if interactive {
                Button {
                    triggerInteractiveImpulse()
                } label: {
                    timelineBody
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
            } else {
                timelineBody
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: mood) { _, _ in
            moodOriginDate = Date()
        }
        .onChange(of: typingPulse) { _, _ in
            lastTypingPulseDate = Date()
        }
    }

    @ViewBuilder
    private func avatarContent(frame: SavvyAvatarFrame) -> some View {
        ZStack {
            // Bible-Strong `radar` spinner rings expanding around the silhouette in `.searching`
            if showsRadarOverlay, let phase = frame.radarPhase {
                radarRings(phase: phase)
                    .allowsHitTesting(false)
            }

            // Sculptural brand-g4d Savvy-logo body + clipped procedural `#FAF9F4` eyes
            if frame.dotsMorph < 0.99 {
                let bodyOpacity = Double(1.0 - frame.dotsMorph)
                let morphScale = 1.0 - frame.dotsMorph * 0.30
                ZStack {
                    SavvyLogoAvatarBodyShape()
                        .fill(Self.bodyFill)
                        .overlay(
                            SavvyLogoAvatarBodyShape()
                                .stroke(Self.eyeFill.opacity(0.08), lineWidth: max(0.5, size * 0.018))
                        )

                    proceduralEyes(frame: frame)
                }
                .frame(width: size, height: size)
                .clipShape(SavvyLogoAvatarBodyShape())
                .scaleEffect(
                    x: frame.scaleX * morphScale,
                    y: frame.scaleY * morphScale,
                    anchor: .center
                )
                .rotationEffect(.degrees(frame.rotationZDegrees))
                .offset(
                    x: frame.offsetXFraction * size,
                    y: frame.offsetYFraction * size
                )
                .opacity(bodyOpacity)
            }

            // Bible-Strong `dots` spinner morph (`.thinking`): 3 matte `#1E1D1B` pulsing/oscillating dots
            if frame.dotsMorph > 0.01 {
                thinkingDotsMorph(morph: frame.dotsMorph, time: frame.dotsTime)
            }
        }
    }

    @ViewBuilder
    private func radarRings(phase: Double) -> some View {
        ZStack {
            ForEach(0..<2, id: \.self) { index in
                let p = (phase + Double(index) * 0.5).truncatingRemainder(dividingBy: 1.0)
                let scale = 1.04 + CGFloat(p) * 0.56
                let opacity = (1.0 - p) * (1.0 - p) * 0.58
                Circle()
                    .stroke(Self.bodyFill.opacity(opacity), lineWidth: max(1.4, size * 0.052))
                    .frame(width: size, height: size)
                    .scaleEffect(scale)
            }
        }
    }

    @ViewBuilder
    private func thinkingDotsMorph(morph: CGFloat, time: Double) -> some View {
        let dotDiameter = max(4.2, size * 0.22)
        let dotSpacing = max(2.4, size * 0.11) * morph
        let angularVelocity = (2.0 * .pi) / SavvyAvatarAnimationEngine.thinkingWavePeriod
        HStack(spacing: dotSpacing) {
            ForEach(0..<3, id: \.self) { index in
                let wave = sin(time * angularVelocity - Double(index) * 0.90)
                let lift = CGFloat(wave) * size * 0.085 * morph
                let pulseScale = (0.88 + CGFloat((wave + 1.0) * 0.5) * 0.22) * (0.65 + 0.35 * morph)
                Circle()
                    .fill(Self.bodyFill)
                    .frame(width: dotDiameter, height: dotDiameter)
                    .shadow(color: Self.eyeFill.opacity(0.75), radius: 2.5, y: 0)
                    .scaleEffect(pulseScale)
                    .offset(y: -lift)
            }
        }
        .opacity(Double(morph))
    }

    @ViewBuilder
    private func proceduralEyes(frame: SavvyAvatarFrame) -> some View {
        let baseEyeW = max(2.6, size * 0.135)
        let baseEyeH = max(5.2, size * 0.285)
        let baseSpacing = max(2.8, size * 0.155) * frame.spacingScale
        let offsetX = frame.projectedGazeX * (size * 0.17)
        let offsetY = frame.projectedGazeY * (size * 0.13)
        let lidOpen = max(0.11, 1.0 - frame.blinkAmount * 0.89)
        let blinkSquish = 1.0 + frame.blinkAmount * 0.14
        let strokeW = max(1.8, size * 0.085)

        Group {
            switch frame.face {
            case .neutral:
                HStack(spacing: baseSpacing) {
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW, height: baseEyeH)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW, height: baseEyeH)
                        .scaleEffect(x: frame.rightEyeScaleX * blinkSquish, y: lidOpen)
                }

            case .happy:
                let arcW = max(4.8, size * 0.225)
                let arcH = max(3.0, size * 0.135)
                HStack(spacing: max(2.6, size * 0.13) * frame.spacingScale) {
                    HappyCompanionEyeArc()
                        .stroke(Self.eyeFill, style: StrokeStyle(lineWidth: strokeW, lineCap: .round))
                        .frame(width: arcW * frame.leftEyeScaleX, height: arcH)
                    HappyCompanionEyeArc()
                        .stroke(Self.eyeFill, style: StrokeStyle(lineWidth: strokeW, lineCap: .round))
                        .frame(width: arcW * frame.rightEyeScaleX, height: arcH)
                }

            case .surprised:
                HStack(spacing: baseSpacing * 1.06) {
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW * 1.16, height: baseEyeH * 1.24)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW * 1.16, height: baseEyeH * 1.24)
                        .scaleEffect(x: frame.rightEyeScaleX * blinkSquish, y: lidOpen)
                }

            case .sad:
                let pillW = baseEyeW * 1.62
                let pillH = max(2.2, baseEyeH * 0.38)
                HStack(spacing: baseSpacing * 0.92) {
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: pillW, height: pillH)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                        .rotationEffect(.degrees(-24))
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: pillW, height: pillH)
                        .scaleEffect(x: frame.rightEyeScaleX * blinkSquish, y: lidOpen)
                        .rotationEffect(.degrees(24))
                }
                .offset(y: size * 0.03)

            case .sleepy:
                let arcW = max(4.8, size * 0.22)
                let arcH = max(2.8, size * 0.12)
                HStack(spacing: max(2.8, size * 0.14) * frame.spacingScale) {
                    SleepyCompanionEyeArc()
                        .stroke(Self.eyeFill, style: StrokeStyle(lineWidth: strokeW * 0.92, lineCap: .round))
                        .frame(width: arcW * frame.leftEyeScaleX, height: arcH)
                    SleepyCompanionEyeArc()
                        .stroke(Self.eyeFill, style: StrokeStyle(lineWidth: strokeW * 0.92, lineCap: .round))
                        .frame(width: arcW * frame.rightEyeScaleX, height: arcH)
                }

            case .squinted:
                let dashW = max(4.6, size * 0.21)
                let dashH = max(2.0, size * 0.088)
                HStack(spacing: max(2.6, size * 0.13) * frame.spacingScale) {
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: dashW * frame.leftEyeScaleX, height: dashH)
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: dashW * frame.rightEyeScaleX, height: dashH)
                }

            case .calm:
                let dotD = max(3.6, size * 0.175)
                HStack(spacing: baseSpacing * 1.15) {
                    Circle()
                        .fill(Self.eyeFill)
                        .frame(width: dotD, height: dotD)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                    Circle()
                        .fill(Self.eyeFill)
                        .frame(width: dotD, height: dotD)
                        .scaleEffect(x: frame.rightEyeScaleX * blinkSquish, y: lidOpen)
                }

            case .inspecting:
                let dotD = max(2.8, size * 0.125)
                HStack(spacing: max(2.4, size * 0.12) * frame.spacingScale) {
                    Circle()
                        .fill(Self.eyeFill)
                        .frame(width: dotD, height: dotD)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                    Circle()
                        .fill(Self.eyeFill)
                        .frame(width: dotD, height: dotD)
                        .scaleEffect(x: frame.rightEyeScaleX * blinkSquish, y: lidOpen)
                }

            case .confused:
                HStack(spacing: baseSpacing * 0.98) {
                    // Left eye: curious raised taller capsule
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW * 1.05, height: baseEyeH * 1.06)
                        .scaleEffect(x: frame.leftEyeScaleX * blinkSquish, y: lidOpen)
                        .rotationEffect(.degrees(7))
                        .offset(y: -size * 0.025)
                    // Right eye: pinched/tilted skeptical dash
                    Capsule()
                        .fill(Self.eyeFill)
                        .frame(width: baseEyeW * 1.38, height: max(2.2, size * 0.105))
                        .scaleEffect(x: frame.rightEyeScaleX, y: 1.0)
                        .rotationEffect(.degrees(-14))
                        .offset(y: size * 0.03)
                }
            }
        }
        .offset(x: offsetX, y: offsetY)
    }
}

/// Pure geometry metrics for `LiveDynamicIslandAIMascot` across Dynamic Island iPhones
/// (`topSafeAreaInset >= 54`) and non-island / Simulator displays.
nonisolated struct LiveDynamicIslandLayout: Equatable, Sendable {
    static let dynamicIslandThreshold: CGFloat = 54
    static let hitTargetWidth: CGFloat = 96
    static let hitTargetMinHeight: CGFloat = 44

    let hasDynamicIsland: Bool
    /// Top Y offset from screen edge (`y = 0`) where the pure `#000000` shape begins.
    let topOffset: CGFloat
    /// Width of the upper bridge that hugs/merges beneath the Dynamic Island or top bezel.
    let bridgeWidth: CGFloat
    /// Height of the hidden/merged upper anchor band before the visible peeking chin starts.
    let anchorHeight: CGFloat
    /// Visible peeking chin height below the Dynamic Island (or top bezel) housing the eyes.
    let peekingHeight: CGFloat
    /// Width of the rounded chin lobe housing `SavvyAIAvatarFace`.
    let chinWidth: CGFloat
    /// Side concave fillet flare width.
    let filletRadius: CGFloat
    /// Size of `SavvyAIAvatarFace` centered in the visible chin.
    let avatarFaceSize: CGFloat

    var totalShapeWidth: CGFloat { bridgeWidth + filletRadius * 2 }
    var totalShapeHeight: CGFloat { anchorHeight + peekingHeight }
    /// Optical Y center of the white eyes relative to the top of the shape, guaranteed strictly
    /// below the physical Dynamic Island hardware cutout (`y ≈ 48.7pt`) when `hasDynamicIsland == true`.
    var eyeCenterYInShape: CGFloat { anchorHeight + peekingHeight * 0.44 }
    var eyeCenterYOnScreen: CGFloat { topOffset + eyeCenterYInShape }
    var bottomEdgeOnScreen: CGFloat { topOffset + totalShapeHeight }

    static func resolve(topSafeAreaInset: CGFloat) -> LiveDynamicIslandLayout {
        let safeTop = topSafeAreaInset.isFinite ? max(0, topSafeAreaInset) : 0
        if safeTop >= dynamicIslandThreshold {
            // Dynamic Island physical pill spans y ≈ 11.3 .. 48.7pt (width ~126pt).
            // Start at y = 14pt inside the black hardware pill so the concave bridge merges
            // with zero seam, then extend a sleek 31pt peeking chin (y = 47..78pt) below it.
            return LiveDynamicIslandLayout(
                hasDynamicIsland: true,
                topOffset: 14,
                bridgeWidth: 94,
                anchorHeight: 33,
                peekingHeight: 31,
                chinWidth: 62,
                filletRadius: 15,
                avatarFaceSize: 27
            )
        } else {
            // Non-island iPhones / Simulator: hug y = 0 top bezel smoothly with a 32pt organic drop.
            return LiveDynamicIslandLayout(
                hasDynamicIsland: false,
                topOffset: 0,
                bridgeWidth: 68,
                anchorHeight: 2,
                peekingHeight: 32,
                chinWidth: 60,
                filletRadius: 15,
                avatarFaceSize: 26
            )
        }
    }
}

/// 120Hz `Animatable` pure `#000000` organic liquid-drop shape anchored at top-center,
/// matching `TopRightMorphingEarShape`'s exact liquid-bezel aesthetic:
/// concave left/right top fillets flowing smoothly down into a rounded chin lobe.
nonisolated struct DynamicIslandLiquidDropShape: Shape {
    /// Elastic squash-and-stretch factor (`0` = resting, positive = stretched downward on tap,
    /// negative = subtle upward recoil).
    var stretch: CGFloat = 0
    var chinWidth: CGFloat = 62
    var anchorHeight: CGFloat = 33
    var filletRadius: CGFloat = 15

    var animatableData: CGFloat {
        get { stretch }
        set { stretch = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 4, rect.height > 4,
              rect.width.isFinite, rect.height.isFinite else { return Path() }

        let safeStretch = stretch.isFinite ? min(max(stretch, -0.18), 0.28) : 0
        let midX = rect.midX
        let effectiveChinW = min(rect.width * 0.86, max(28, chinWidth * (1.0 - safeStretch * 0.14)))
        let halfChin = effectiveChinW * 0.5
        let effectiveAnchorH = min(max(0, anchorHeight), rect.height * 0.65)
        let chinStartY = rect.minY + effectiveAnchorH
        let chinBottomY = min(rect.maxY + safeStretch * 10.0, rect.maxY + 8.0)
        let peekingH = max(8, chinBottomY - chinStartY)

        let leftChinX = midX - halfChin
        let rightChinX = midX + halfChin
        let flare = min(filletRadius, max(4, (rect.width - effectiveChinW) * 0.5))
        let topLeftX = max(rect.minX, leftChinX - flare)
        let topRightX = min(rect.maxX, rightChinX + flare)
        let bottomRadius = min(halfChin * 0.92, peekingH * 0.72)

        var p = Path()
        if effectiveAnchorH > 4 {
            // Rounded top cap sitting seamlessly inside the physical Dynamic Island pill.
            let capR = min(effectiveAnchorH * 0.48, (topRightX - topLeftX) * 0.25)
            p.move(to: CGPoint(x: topLeftX + capR, y: rect.minY))
            p.addLine(to: CGPoint(x: topRightX - capR, y: rect.minY))
            p.addQuadCurve(
                to: CGPoint(x: topRightX, y: rect.minY + capR),
                control: CGPoint(x: topRightX, y: rect.minY)
            )
            p.addLine(to: CGPoint(x: topRightX, y: chinStartY - min(flare * 0.55, effectiveAnchorH * 0.4)))
        } else {
            // Flush against top screen bezel (y = 0) on non-island devices.
            p.move(to: CGPoint(x: topLeftX, y: rect.minY))
            p.addLine(to: CGPoint(x: topRightX, y: rect.minY))
        }

        // Right concave liquid-black fillet curving smoothly inward into the chin lobe
        p.addCurve(
            to: CGPoint(x: rightChinX, y: chinStartY + peekingH * 0.42),
            control1: CGPoint(x: rightChinX + flare * 0.35, y: chinStartY),
            control2: CGPoint(x: rightChinX, y: chinStartY + peekingH * 0.14)
        )

        // Smooth continuous U-curve bottom chin
        p.addCurve(
            to: CGPoint(x: midX, y: chinBottomY),
            control1: CGPoint(x: rightChinX, y: chinBottomY - bottomRadius * 0.12),
            control2: CGPoint(x: midX + halfChin * 0.54, y: chinBottomY)
        )
        p.addCurve(
            to: CGPoint(x: leftChinX, y: chinStartY + peekingH * 0.42),
            control1: CGPoint(x: midX - halfChin * 0.54, y: chinBottomY),
            control2: CGPoint(x: leftChinX, y: chinBottomY - bottomRadius * 0.12)
        )

        // Left concave liquid-black fillet curving smoothly back into the island/bezel
        if effectiveAnchorH > 4 {
            let capR = min(effectiveAnchorH * 0.48, (topRightX - topLeftX) * 0.25)
            p.addCurve(
                to: CGPoint(x: topLeftX, y: chinStartY - min(flare * 0.55, effectiveAnchorH * 0.4)),
                control1: CGPoint(x: leftChinX, y: chinStartY + peekingH * 0.14),
                control2: CGPoint(x: leftChinX - flare * 0.35, y: chinStartY)
            )
            p.addLine(to: CGPoint(x: topLeftX, y: rect.minY + capR))
            p.addQuadCurve(
                to: CGPoint(x: topLeftX + capR, y: rect.minY),
                control: CGPoint(x: topLeftX, y: rect.minY)
            )
        } else {
            p.addCurve(
                to: CGPoint(x: topLeftX, y: rect.minY),
                control1: CGPoint(x: leftChinX, y: chinStartY + peekingH * 0.14),
                control2: CGPoint(x: leftChinX - flare * 0.35, y: chinStartY)
            )
        }
        p.closeSubpath()
        return p
    }
}

/// Top-center pure `#000000` Dynamic Island Savvy AI mascot ear/liquid-drop:
/// merges invisibly beneath the hardware Dynamic Island (or top bezel on non-island devices),
/// displays `SavvyAIAvatarFace`'s crisp white capsule eyes with subtle periodic ambient blink
/// and tactile squash-and-stretch bounce, and opens Ask Savvy on tap (`live.ai.open`).
@MainActor
struct LiveDynamicIslandAIMascot: View {
    var mood: SavvyCompanionMood = .idle
    var topSafeAreaInset: CGFloat = 59
    let onTap: () -> Void

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var pose: SavvyAIEyePose = .rest
    @State private var dropStretch: CGFloat = 0
    @State private var eyeScale = CGSize(width: 1, height: 1)
    @State private var eyeOffsetY: CGFloat = 0
    @State private var bounceTask: Task<Void, Never>?

    private var animated: Bool { !reduceMotion && scenePhase == .active }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let layout = LiveDynamicIslandLayout.resolve(topSafeAreaInset: topSafeAreaInset)

        Button {
            SaveHaptics.tap()
            triggerTapBounce()
            onTap()
        } label: {
            ZStack(alignment: .top) {
                DynamicIslandLiquidDropShape(
                    stretch: dropStretch,
                    chinWidth: layout.chinWidth,
                    anchorHeight: layout.anchorHeight,
                    filletRadius: layout.filletRadius
                )
                .fill(Color.black)
                .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 3)
                .frame(width: layout.totalShapeWidth, height: layout.totalShapeHeight)

                SavvyAIAvatarFace(
                    size: layout.avatarFaceSize,
                    expression: animated ? pose : .rest,
                    bodyFill: .clear
                )
                .scaleEffect(x: eyeScale.width, y: eyeScale.height, anchor: .center)
                .offset(y: layout.eyeCenterYInShape - layout.avatarFaceSize * 0.5 + eyeOffsetY)
                .animation(animated ? .easeInOut(duration: pose.transitionDuration) : nil, value: pose)
                .allowsHitTesting(false)
            }
            .frame(
                width: max(layout.totalShapeWidth, LiveDynamicIslandLayout.hitTargetWidth),
                height: max(layout.totalShapeHeight + 10, LiveDynamicIslandLayout.hitTargetMinHeight),
                alignment: .top
            )
            .contentShape(Rectangle())
        }
        .padding(.top, layout.topOffset)
        .buttonStyle(.plain)
        .accessibilityLabel(
            copy(
                "Ask Savvy AI",
                "問 Savvy AI",
                "问 Savvy AI",
                "Savvy AI に相談",
                "Savvy AI에게 물어보기"
            )
        )
        .accessibilityIdentifier("live.ai.open")
        .onChange(of: animated ? mood : nil, initial: true) { previous, current in
            pose = .initial(for: mood, animated: current != nil, previous: previous ?? current)
            if animated, previous != current, (current == .happy || current == .celebrate) {
                triggerTapBounce()
            }
        }
        .onDisappear {
            bounceTask?.cancel()
            bounceTask = nil
            dropStretch = 0
            eyeScale = CGSize(width: 1, height: 1)
            eyeOffsetY = 0
        }
        .task(id: animated ? pose : nil) {
            guard animated else { return }
            let current = pose
            guard current.next != current else { return }
            do { try await Task.sleep(for: current.hold) } catch { return }
            guard !Task.isCancelled, current == pose else { return }
            pose = current.next
        }
    }

    private func triggerTapBounce() {
        guard animated else { return }
        bounceTask?.cancel()
        if mood != .thinking { pose = .smile }
        withAnimation(.spring(response: 0.16, dampingFraction: 0.68)) {
            dropStretch = 0.22
            eyeScale = CGSize(width: 1.12, height: 0.86)
            eyeOffsetY = 2.5
        }
        bounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.56)) {
                dropStretch = -0.10
                eyeScale = CGSize(width: 0.94, height: 1.08)
                eyeOffsetY = -1.5
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.68)) {
                dropStretch = 0
                eyeScale = CGSize(width: 1, height: 1)
                eyeOffsetY = 0
            }
            bounceTask = nil
        }
    }
}

/// Pure, deterministic classifier for the one-handed upward swipe gesture on the collapsed bottom dock
/// that summons Ask Savvy without ever colliding with horizontal page swipes or tab taps.
nonisolated enum LiveDockUpwardSwipeDetector {
    static let minimumDragDistance: CGFloat = 18
    static let upwardThreshold: CGFloat = -28
    static let verticalDominanceRatio: CGFloat = 1.45

    static func shouldSummonAskSavvy(translation: CGSize, dockIsCollapsed: Bool) -> Bool {
        guard dockIsCollapsed,
              translation.width.isFinite,
              translation.height.isFinite else { return false }
        guard translation.height <= upwardThreshold else { return false }
        return abs(translation.height) > abs(translation.width) * verticalDominanceRatio
    }
}

/// Ampersand-style (`@rafa_b_g`) live `HH:mm` status clock optically aligned left of Dynamic Island,
/// gently shifting left when the top-right bezel cutout menu expands.
@MainActor
struct LiveAmpersandStatusClock: View {
    let isShiftedLeft: Bool
    var topSafeAreaInset: CGFloat = 54
    var fixedDate: Date? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let displayDate = fixedDate ?? timeline.date
            Text(Self.clockFormatter.string(from: displayDate))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(EditsPalette.ink)
                .padding(.leading, 28)
                .padding(.top, max(14, topSafeAreaInset * 0.28))
                .offset(x: isShiftedLeft && !reduceMotion ? -6 : 0)
                .animation(
                    reduceMotion ? nil : LiveTopRightSettingsEar.transitionAnimation(expanding: isShiftedLeft, reduceMotion: false),
                    value: isShiftedLeft
                )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Pure `#000000` Ampersand-style 45°-symmetric cubic Bézier liquid-bezel drop anchored flush to `(top: 0, right: 0)`:
/// zero straight inner lines, zero boxy corner — one continuous organic diagonal curve bulging ~28pt past
/// iPhone 14 Pro's 55pt physical OLED display corner.
nonisolated struct TopRightCornerCutoutShape: Shape {
    var bottomLeftRadius: CGFloat = 20
    var fillet: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let ext = min(w, h) * 0.20
        var p = Path()
        // Tangent horizontal along top screen bezel
        p.move(to: CGPoint(x: rect.minX - ext, y: rect.minY))
        // Curve 1: concave top bezel flare -> 45° convex diagonal belly
        p.addCurve(
            to: CGPoint(x: rect.minX + w * 0.30, y: rect.maxY - h * 0.30),
            control1: CGPoint(x: rect.minX + w * 0.12, y: rect.minY),
            control2: CGPoint(x: rect.minX + w * 0.08, y: rect.maxY - h * 0.54)
        )
        // Curve 2: exact 45° mirror back into right screen bezel
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY + ext),
            control1: CGPoint(x: rect.minX + w * 0.54, y: rect.maxY - h * 0.08),
            control2: CGPoint(x: rect.maxX, y: rect.maxY - h * 0.12)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Stepped Dynamic-Island-safe pure `#000000` top-right bezel cutout shape:
/// - Top neck (`y = 0 .. neckHeight`) stays strictly `neckWidth` (`54pt`) wide so it clears
///   Dynamic Island by >75pt on every iPhone.
/// - Below `neckHeight` (cleanly below Dynamic Island), curves leftward via an inner concave
///   fillet into the compact `196pt` rounded-left menu body, flowing back into the right bezel.
nonisolated struct TopRightSteppedExpandedEarShape: Shape {
    var neckWidth: CGFloat = 54
    var neckHeight: CGFloat = 52
    var topFillet: CGFloat = 10
    var innerFillet: CGFloat = 14
    var bodyTopLeftRadius: CGFloat = 22
    var bottomLeftRadius: CGFloat = 24
    var bottomFillet: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let nw = min(neckWidth, rect.width * 0.45)
        let nh = min(neckHeight, rect.height * 0.45)
        let neckLeftX = rect.maxX - nw
        let tf = min(topFillet, nw * 0.35, nh * 0.35)
        let inf = min(innerFillet, nh * 0.4, max(0, (neckLeftX - rect.minX) * 0.25))
        let tlr = min(bodyTopLeftRadius, (rect.height - nh) * 0.4, max(0, neckLeftX - rect.minX - inf))
        let blr = min(bottomLeftRadius, (rect.height - nh) * 0.45, rect.width * 0.45)
        let bf = min(bottomFillet, rect.width * 0.22)

        var p = Path()
        // Top concave fillet flowing into top bezel (minY = 0)
        p.move(to: CGPoint(x: neckLeftX - tf, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: neckLeftX, y: rect.minY + tf),
            control: CGPoint(x: neckLeftX, y: rect.minY)
        )
        // Narrow neck vertical edge clearing Dynamic Island
        p.addLine(to: CGPoint(x: neckLeftX, y: nh - inf))
        // Smooth inner concave fillet stepping leftward below Dynamic Island
        p.addQuadCurve(
            to: CGPoint(x: neckLeftX - inf, y: nh),
            control: CGPoint(x: neckLeftX, y: nh)
        )
        // Menu body top edge leftward to rounded top-left corner
        p.addLine(to: CGPoint(x: rect.minX + tlr, y: nh))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: nh + tlr),
            control: CGPoint(x: rect.minX, y: nh)
        )
        // Menu body left edge down to rounded bottom-left corner
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - blr))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + blr, y: rect.maxY),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        // Bottom edge rightward into concave bezel fillet
        p.addLine(to: CGPoint(x: rect.maxX - bf, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY + bf),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        // Right bezel edge back to top-right
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Legacy alias kept compiling for any external callers.
nonisolated struct TopRightConcaveEarShape: Shape {
    var fillet: CGFloat = 10
    func path(in rect: CGRect) -> Path {
        TopRightCornerCutoutShape(bottomLeftRadius: 20, fillet: fillet).path(in: rect)
    }
}

/// Legacy alias kept compiling for any external callers.
nonisolated struct TopRightExpandedEarShape: Shape {
    var cornerRadius: CGFloat = 24
    var fillet: CGFloat = 10
    func path(in rect: CGRect) -> Path {
        TopRightSteppedExpandedEarShape(bottomLeftRadius: cornerRadius, bottomFillet: fillet).path(in: rect)
    }
}

/// 120Hz `Animatable` liquid-morph shape for `LiveTopRightSettingsEar` (true Ampersand geometry):
/// Uses ONE unified 5-segment cubic Bézier contour inside the expanded bounding box (`rect`) so SwiftUI
/// smoothly interpolates EVERY vertex & control point at 120fps ProMotion between:
/// - `progress == 0`: exact `52×52pt` 45°-symmetric liquid-bezel drop clearing iPhone 14 Pro's `55pt` OLED corner
/// - `progress == 1`: true Ampersand `#000000` top-right drawer (`272pt` wide) that seamlessly swallows
///   Dynamic Island invisibly inside `#000000`, with a smooth `26pt` top-left bezel fillet beside the clock,
///   a generous `40pt` bottom-left continuous corner, and a `26pt` bottom-right bezel fillet.
nonisolated struct TopRightMorphingEarShape: Shape {
    var progress: CGFloat
    var collapsedWidth: CGFloat = 52
    var collapsedHeight: CGFloat = 52
    var topFillet: CGFloat = 26
    var bottomLeftRadius: CGFloat = 40
    var bottomFillet: CGFloat = 26

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private struct CubicSegment {
        var p0: CGPoint
        var c1: CGPoint
        var c2: CGPoint
        var p3: CGPoint

        static func lerp(_ a: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        static func line(_ a: CGPoint, _ b: CGPoint) -> CubicSegment {
            CubicSegment(p0: a, c1: lerp(a, b, t: 1.0 / 3.0), c2: lerp(a, b, t: 2.0 / 3.0), p3: b)
        }

        static func quad(_ p0: CGPoint, control c: CGPoint, to p2: CGPoint) -> CubicSegment {
            let c1 = CGPoint(x: p0.x + (2.0 / 3.0) * (c.x - p0.x), y: p0.y + (2.0 / 3.0) * (c.y - p0.y))
            let c2 = CGPoint(x: p2.x + (2.0 / 3.0) * (c.x - p2.x), y: p2.y + (2.0 / 3.0) * (c.y - p2.y))
            return CubicSegment(p0: p0, c1: c1, c2: c2, p3: p2)
        }

        func split(at t: CGFloat) -> (CubicSegment, CubicSegment) {
            let p01 = Self.lerp(p0, c1, t: t)
            let p12 = Self.lerp(c1, c2, t: t)
            let p23 = Self.lerp(c2, p3, t: t)
            let p012 = Self.lerp(p01, p12, t: t)
            let p123 = Self.lerp(p12, p23, t: t)
            let mid = Self.lerp(p012, p123, t: t)
            return (
                CubicSegment(p0: p0, c1: p01, c2: p012, p3: mid),
                CubicSegment(p0: mid, c1: p123, c2: p23, p3: p3)
            )
        }

        func subcurve(from u0: CGFloat, to u1: CGFloat) -> CubicSegment {
            let prefix = split(at: u1).0
            guard u1 > 0 else { return prefix }
            return prefix.split(at: u0 / u1).1
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 1, rect.height > 1 else { return Path() }

        let cw = min(collapsedWidth, rect.width)
        let ch = min(collapsedHeight, rect.height)
        let cMinX = rect.maxX - cw
        let cMaxY = rect.minY + ch
        let ext = min(cw, ch) * 0.20

        // Collapsed state (progress == 0): exact 45°-symmetric liquid-bezel drop
        let curveA = CubicSegment(
            p0: CGPoint(x: cMinX - ext, y: rect.minY),
            c1: CGPoint(x: cMinX + cw * 0.12, y: rect.minY),
            c2: CGPoint(x: cMinX + cw * 0.08, y: cMaxY - ch * 0.54),
            p3: CGPoint(x: cMinX + cw * 0.30, y: cMaxY - ch * 0.30)
        )
        let curveB = CubicSegment(
            p0: curveA.p3,
            c1: CGPoint(x: cMinX + cw * 0.54, y: cMaxY - ch * 0.08),
            c2: CGPoint(x: rect.maxX, y: cMaxY - ch * 0.12),
            p3: CGPoint(x: rect.maxX, y: cMaxY + ext)
        )

        let startSegs: [CubicSegment] = [
            curveA.subcurve(from: 0.00, to: 0.45),
            curveA.subcurve(from: 0.45, to: 1.00),
            curveB.subcurve(from: 0.00, to: 0.42),
            curveB.subcurve(from: 0.42, to: 0.75),
            curveB.subcurve(from: 0.75, to: 1.00)
        ]

        // Expanded state (progress == 1): single smooth Ampersand contour swallowing Dynamic Island into #000000
        let tf = min(topFillet, rect.width * 0.22, rect.height * 0.25)
        let blr = min(bottomLeftRadius, rect.width * 0.42, max(0, rect.height - tf) * 0.50)
        let bf = min(bottomFillet, rect.width * 0.22, rect.height * 0.25)
        let k: CGFloat = 0.58 // continuous superellipse corner handle weight

        let endSegs: [CubicSegment] = [
            // 1. Top-left smooth concave fillet flowing down from top bezel beside the status clock
            .quad(
                CGPoint(x: rect.minX - tf, y: rect.minY),
                control: CGPoint(x: rect.minX, y: rect.minY),
                to: CGPoint(x: rect.minX, y: rect.minY + tf)
            ),
            // 2. Clean left vertical wall
            .line(
                CGPoint(x: rect.minX, y: rect.minY + tf),
                CGPoint(x: rect.minX, y: rect.maxY - blr)
            ),
            // 3. Generous 40pt continuous bottom-left curve
            CubicSegment(
                p0: CGPoint(x: rect.minX, y: rect.maxY - blr),
                c1: CGPoint(x: rect.minX, y: rect.maxY - blr * (1.0 - k)),
                c2: CGPoint(x: rect.minX + blr * (1.0 - k), y: rect.maxY),
                p3: CGPoint(x: rect.minX + blr, y: rect.maxY)
            ),
            // 4. Clean bottom horizontal edge
            .line(
                CGPoint(x: rect.minX + blr, y: rect.maxY),
                CGPoint(x: rect.maxX - bf, y: rect.maxY)
            ),
            // 5. Smooth bottom-right concave fillet melting back into the right bezel
            .quad(
                CGPoint(x: rect.maxX - bf, y: rect.maxY),
                control: CGPoint(x: rect.maxX, y: rect.maxY),
                to: CGPoint(x: rect.maxX, y: rect.maxY + bf)
            )
        ]

        let clamped = min(max(progress, 0), 1)
        let overshoot = max(0, min(progress - 1, 0.06))

        func morphPoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            var x = a.x + (b.x - a.x) * clamped
            var y = a.y + (b.y - a.y) * clamped
            if overshoot > 0 {
                if b.x <= rect.minX + 0.5 {
                    x -= overshoot * 4.5
                }
                if b.y >= rect.maxY - 0.5 {
                    y += overshoot * 5.0
                }
            }
            return CGPoint(x: x, y: y)
        }

        var p = Path()
        p.move(to: morphPoint(startSegs[0].p0, endSegs[0].p0))
        for i in 0..<startSegs.count {
            let s = startSegs[i]
            let e = endSegs[i]
            p.addCurve(
                to: morphPoint(s.p3, e.p3),
                control1: morphPoint(s.c1, e.c1),
                control2: morphPoint(s.c2, e.c2)
            )
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// True Ampersand top-right pure `#000000` diagonal liquid-bezel drop (`(top: 0, right: 0)`):
/// - ONE persistent 120Hz `Animatable` morphing shape (`TopRightMorphingEarShape`) — zero `if/else` shape swap!
/// - Collapsed (`progress = 0`): `52×52pt` 45°-symmetric diagonal bezel drop (`demo.tab.passport`) with ONLY
///   the crisp white `gearshape.fill` at `(W - 25.5, 25.5)` — zero extra dot, completely clear of `55pt` OLED corner.
/// - Expanded (`progress = 1`): `272pt` wide pure `#000000` drawer seamlessly swallowing Dynamic Island invisibly
///   into `#000000`, bare white `✕` at `(W - 25.5, 25.5)`, ultra-clean icon-free white rows + `›`, zero backdrop blur.
@MainActor
struct LiveTopRightSettingsEar: View {
    static let collapsedWidth: CGFloat = 52
    static let collapsedHeight: CGFloat = 52
    static let collapsedHitTargetSize: CGFloat = 52
    static let iconInsetFromCorner: CGFloat = 25.5
    static let expandedNeckWidth: CGFloat = 52
    static let expandedMenuWidth: CGFloat = 272
    static let expandedLeftClockAllowance: CGFloat = 116

    @Binding var isExpanded: Bool
    let pendingReviewCount: Int
    var topSafeAreaInset: CGFloat = 54
    var expandedWidth: CGFloat = LiveTopRightSettingsEar.expandedMenuWidth
    var debugMorphProgressOverride: CGFloat? = nil
    let onOpenAccount: () -> Void
    let onOpenPaywall: () -> Void
    let onOpenReviewInbox: () -> Void
    var onSignOut: (() -> Void)? = nil
    var onBeforeExpand: () -> Void = {}
    var onOpenFriends: (() -> Void)? = nil

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Silky organic liquid pour with feather-soft settle (`ζ ≈ 0.82`).
    static var openSpring: Animation {
        .interpolatingSpring(mass: 0.72, stiffness: 230, damping: 21)
    }

    /// Crisp critically-damped retraction straight back into the top-right bezel (`ζ ≈ 1.01`).
    static var closeSpring: Animation {
        .interpolatingSpring(mass: 0.62, stiffness: 290, damping: 27)
    }

    /// Backward-compatible alias.
    static var earSpring: Animation { openSpring }

    static func transitionAnimation(expanding: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.2)
        }
        return expanding ? openSpring : closeSpring
    }

    static func expandedNeckHeight(for topSafeAreaInset: CGFloat) -> CGFloat {
        max(58, topSafeAreaInset + 3)
    }

    static func resolvedExpandedWidth(for screenWidth: CGFloat) -> CGFloat {
        min(expandedMenuWidth, max(220, screenWidth - expandedLeftClockAllowance))
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let menuTopInset = Self.expandedNeckHeight(for: topSafeAreaInset)
        let morphProgress: CGFloat = debugMorphProgressOverride ?? (isExpanded ? 1 : 0)
        let isVisuallyExpanded = morphProgress > 0.5
        let morphShape = TopRightMorphingEarShape(
            progress: morphProgress,
            collapsedWidth: Self.collapsedWidth,
            collapsedHeight: Self.collapsedHeight,
            topFillet: 26,
            bottomLeftRadius: 40,
            bottomFillet: 26
        )
        let shapeAnimation = Self.transitionAnimation(expanding: isExpanded, reduceMotion: reduceMotion)

        ZStack(alignment: .topTrailing) {
            // Persistent menu body clipped strictly to the 120Hz liquid morphing shape so text NEVER bleeds outside.
            // Hit-testing is disabled while collapsed so taps pass 100% through to Saved/Map/Memory below.
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: menuTopInset)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 2) {
                    let friendsOffset = onOpenFriends != nil ? 1 : 0
                    let reviewOffset = pendingReviewCount > 0 ? 1 : 0

                    earRow(
                        title: copy("Profile", "個人檔案", "个人资料", "プロフィール", "프로필"),
                        id: "live.settingsEar.profile",
                        staggerIndex: 0
                    ) {
                        collapseAndRun(onOpenAccount)
                    }

                    if let onOpenFriends {
                        earRow(
                            title: copy("Friends & Following", "朋友與追蹤", "朋友与关注", "友だちとフォロー", "친구 및 팔로우"),
                            id: "live.settingsEar.friends",
                            staggerIndex: 1
                        ) {
                            collapseAndRun(onOpenFriends)
                        }
                    }

                    earRow(
                        title: "Savvy Pro",
                        id: "live.settingsEar.pro",
                        staggerIndex: 1 + friendsOffset
                    ) {
                        collapseAndRun(onOpenPaywall)
                    }

                    if pendingReviewCount > 0 {
                        earRow(
                            title: copy("To review (\(pendingReviewCount))", "待確認線索 (\(pendingReviewCount))", "待确认线索 (\(pendingReviewCount))", "確認待ち (\(pendingReviewCount))", "확인 대기 단서 (\(pendingReviewCount))"),
                            id: "live.settingsEar.review",
                            staggerIndex: 2 + friendsOffset
                        ) {
                            collapseAndRun(onOpenReviewInbox)
                        }
                    }

                    earLanguageMenuRow(staggerIndex: 2 + friendsOffset + reviewOffset)

                    if let onSignOut {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                            .frame(height: 0.5)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 6)
                            .modifier(EarMenuRowMorph(
                                isVisible: debugMorphProgressOverride.map { $0 > 0.6 } ?? isExpanded,
                                staggerIndex: 3 + friendsOffset + reviewOffset,
                                reduceMotion: reduceMotion
                            ))
                            .accessibilityHidden(true)

                        earRow(
                            title: copy("Sign Out", "登出", "退出登录", "サインアウト", "로그아웃"),
                            id: "live.settingsEar.signOut",
                            staggerIndex: 3 + friendsOffset + reviewOffset,
                            isDestructive: true
                        ) {
                            collapseAndRun(onSignOut)
                        }
                    }
                }
                .padding(.bottom, 22)
                .contentShape(Rectangle())
            }
            .frame(width: expandedWidth, alignment: .leading)
            .clipShape(morphShape)
            .background(
                morphShape
                    .fill(Color.black)
                    .shadow(
                        color: .black.opacity(isVisuallyExpanded ? 0.16 : 0.10),
                        radius: isVisuallyExpanded ? 14 : 4,
                        x: isVisuallyExpanded ? -2 : -1,
                        y: isVisuallyExpanded ? 6 : 2
                    )
                    .allowsHitTesting(false)
            )
            .allowsHitTesting(isExpanded)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(!isExpanded)
            .accessibilityIdentifier("live.settingsEar.menu")
            .animation(shapeAnimation, value: isExpanded)

            // ONE persistent corner toggle button at exact optical center (W - 25.5, 25.5):
            // Clean white gear (ZERO extra dot!) <-> bare crisp white `✕` (NO gray circle!) via rotating MorphBlur.
            Button {
                SaveHaptics.tap()
                let nextExpanded = !isExpanded
                if nextExpanded {
                    onBeforeExpand()
                }
                withAnimation(Self.transitionAnimation(expanding: nextExpanded, reduceMotion: reduceMotion)) {
                    isExpanded = nextExpanded
                }
            } label: {
                ZStack {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .rotationEffect(.degrees(isVisuallyExpanded && !reduceMotion ? 90 : 0))
                        .scaleEffect(isVisuallyExpanded && !reduceMotion ? 0.62 : 1.0)
                        .blur(radius: isVisuallyExpanded && !reduceMotion ? 6 : 0)
                        .opacity(isVisuallyExpanded ? 0 : 1)
                        .position(
                            x: Self.collapsedWidth - Self.iconInsetFromCorner,
                            y: Self.iconInsetFromCorner
                        )

                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .rotationEffect(.degrees(isVisuallyExpanded || reduceMotion ? 0 : -90))
                        .scaleEffect(isVisuallyExpanded || reduceMotion ? 1.0 : 0.62)
                        .blur(radius: isVisuallyExpanded || reduceMotion ? 0 : 6)
                        .opacity(isVisuallyExpanded ? 1 : 0)
                        .position(
                            x: Self.collapsedWidth - Self.iconInsetFromCorner,
                            y: Self.iconInsetFromCorner
                        )
                }
                .frame(width: Self.collapsedWidth, height: Self.collapsedHeight)
                .contentShape(Rectangle())
            }
            .savvyPressFeedback()
            .accessibilityLabel(isExpanded ? copy("Close settings", "關閉設定", "关闭设置", "設定を閉じる", "설정 닫기") : copy("Settings and account", "設定與帳號", "设置与账号", "設定とアカウント", "설정 및 계정"))
            .accessibilityIdentifier(isExpanded ? "live.settingsEar.close" : "demo.tab.passport")
            .animation(shapeAnimation, value: isExpanded)
        }
    }

    private func collapseAndRun(_ action: @escaping () -> Void) {
        SaveHaptics.tap()
        withAnimation(Self.transitionAnimation(expanding: false, reduceMotion: reduceMotion)) {
            isExpanded = false
        }
        action()
    }

    private func earRow(
        title: String,
        id: String,
        staggerIndex: Int,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let rowVisible = debugMorphProgressOverride.map { $0 > 0.6 } ?? isExpanded
        let foreground = isDestructive ? Color(hex: "FF6B6B") : Color.white
        return Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(foreground.opacity(0.86))
            }
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier(id)
        .modifier(EarMenuRowMorph(isVisible: rowVisible, staggerIndex: staggerIndex, reduceMotion: reduceMotion))
    }

    private func earLanguageMenuRow(staggerIndex: Int) -> some View {
        let rowVisible = debugMorphProgressOverride.map { $0 > 0.6 } ?? isExpanded
        let currentName = language.language.displayName
        return Menu {
            ForEach(AppLanguagePreference.allCases) { preference in
                Button {
                    SaveHaptics.select()
                    language.preference = preference
                } label: {
                    if language.preference == preference {
                        Label(preference.displayName(language: language.language), systemImage: "checkmark")
                    } else {
                        Text(preference.displayName(language: language.language))
                    }
                }
                .accessibilityIdentifier("live.settingsEar.languageOption.\(preference.id)")
            }
        } label: {
            HStack(spacing: 8) {
                Text(
                    copy(
                        "Language: \(currentName)",
                        "語言：\(currentName)",
                        "语言：\(currentName)",
                        "言語：\(currentName)",
                        "언어: \(currentName)"
                    )
                )
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.86)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
            }
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier("live.settingsEar.language")
        .modifier(EarMenuRowMorph(isVisible: rowVisible, staggerIndex: staggerIndex, reduceMotion: reduceMotion))
    }
}

/// Asymmetric micro-stagger un-blur + subtle slide-in on open, rapid fade-out (`0.11s`) on close so
/// zero ghost text lingers while `TopRightMorphingEarShape` retracts back into the top-right bezel.
private struct EarMenuRowMorph: ViewModifier {
    let isVisible: Bool
    let staggerIndex: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let rowAnimation: Animation = {
            if reduceMotion {
                return .easeInOut(duration: isVisible ? 0.18 : 0.11)
            }
            if isVisible {
                return LiveTopRightSettingsEar.openSpring.delay(0.025 + Double(staggerIndex) * 0.02)
            }
            return .easeOut(duration: 0.11)
        }()

        content
            .opacity(isVisible ? 1 : 0)
            .offset(
                x: isVisible || reduceMotion ? 0 : 10,
                y: isVisible || reduceMotion ? 0 : -6
            )
            .blur(radius: isVisible || reduceMotion ? 0 : 5)
            .animation(rowAnimation, value: isVisible)
    }
}

// MARK: - Build 230 PR A: `@rakshaa_t` Arch-Card Month Calendar + Day Detail Overlay

/// Signature `@rakshaa_t` Arch Card shape: full semicircular dome top + `8pt` subtle bottom corners.
nonisolated struct MoseyArchCardShape: Shape {
    var bottomCornerRadius: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let domeRadius = rect.width / 2
        let br = min(bottomCornerRadius, rect.width * 0.35, max(0, (rect.height - domeRadius) * 0.5))
        var p = Path()
        p.addArc(
            center: CGPoint(x: rect.midX, y: rect.minY + domeRadius),
            radius: domeRadius,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - br, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.minX + br, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - br),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        p.closeSubpath()
        return p
    }
}

struct LiveMoseyArchCalendarDay: Identifiable, Equatable {
    let id: String
    let date: Date
    let dayNumber: Int
    let isToday: Bool
    let places: [Place]
}

struct LiveMoseyArchCalendarMonth: Identifiable, Equatable {
    let id: String
    let year: Int
    let month: Int
    let leadingEmptySlots: Int
    let days: [LiveMoseyArchCalendarDay]
    let totalVisits: Int

    func title(language: AppLanguage) -> String {
        switch language {
        case .english:
            let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            let label = (1...12).contains(month) ? names[month - 1] : "\(month)"
            return "\(label) \(year)"
        case .traditionalChinese, .simplifiedChinese, .japanese:
            return "\(month)月"
        case .korean:
            return "\(month)월"
        }
    }
}

enum LiveMoseyArchCalendarModel {
    static let weekdayLabels = ["M", "T", "W", "T", "F", "S", "S"]

    /// Builds deterministic newest-first monthly calendar sections (Monday-first 7-column grid).
    /// Always includes `today`'s month so Today's `#FF4D6D` focal dot & quick check-in arch are reachable.
    static func buildMonths(
        from memories: [Place],
        visitDates: [UUID: Date],
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> [LiveMoseyArchCalendarMonth] {
        var cal = calendar
        cal.firstWeekday = 2

        let todayDay = cal.startOfDay(for: today)
        var placesByDay: [Date: [Place]] = [:]
        var monthKeys = Set<DateComponents>()

        let todayYM = cal.dateComponents([.year, .month], from: todayDay)
        monthKeys.insert(todayYM)

        for place in memories {
            let effective = SavvyMoseyHomeView.effectiveWalkDate(for: place, visitDates: visitDates)
            let dayStart = cal.startOfDay(for: effective)
            placesByDay[dayStart, default: []].append(place)
            monthKeys.insert(cal.dateComponents([.year, .month], from: dayStart))
        }

        let sortedYM = monthKeys.sorted { lhs, rhs in
            let ly = lhs.year ?? 0, ry = rhs.year ?? 0
            if ly != ry { return ly > ry }
            return (lhs.month ?? 0) > (rhs.month ?? 0)
        }

        return sortedYM.compactMap { ym in
            guard let year = ym.year, let month = ym.month,
                  let firstOfMonth = cal.date(from: DateComponents(year: year, month: month, day: 1)),
                  let range = cal.range(of: .day, in: .month, for: firstOfMonth) else { return nil }

            let weekday = cal.component(.weekday, from: firstOfMonth)
            let leadingSlots = (weekday + 5) % 7

            var days: [LiveMoseyArchCalendarDay] = []
            var monthTotal = 0
            days.reserveCapacity(range.count)
            for dayNum in range {
                guard let dayDate = cal.date(from: DateComponents(year: year, month: month, day: dayNum)) else { continue }
                let start = cal.startOfDay(for: dayDate)
                let dayPlaces = placesByDay[start] ?? []
                monthTotal += dayPlaces.count
                days.append(
                    LiveMoseyArchCalendarDay(
                        id: String(format: "%04d-%02d-%02d", year, month, dayNum),
                        date: start,
                        dayNumber: dayNum,
                        isToday: start == todayDay,
                        places: dayPlaces
                    )
                )
            }
            return LiveMoseyArchCalendarMonth(
                id: String(format: "%04d-%02d", year, month),
                year: year,
                month: month,
                leadingEmptySlots: leadingSlots,
                days: days,
                totalVisits: monthTotal
            )
        }
    }
}

/// `@rakshaa_t` 7-column Arch-Card Month Calendar for Memory (`拱門月曆`).
@MainActor
struct LiveMoseyArchCalendarView: View {
    let memories: [Place]
    let visitDates: [UUID: Date]
    var today: Date = Date()
    let onTapTodayBlank: () -> Void
    let onSelectVisitedDay: (LiveMoseyArchCalendarDay) -> Void

    @Environment(\.appLanguageSettings) private var language

    private static let todayFocalPink = Color(hex: "FF4D6D")
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 7)

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let months = LiveMoseyArchCalendarModel.buildMonths(
            from: memories,
            visitDates: visitDates,
            today: today
        )
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 20, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(months) { month in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(month.title(language: language.language))
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(EditsPalette.ink)
                                Text("· \(month.totalVisits) " + copy(month.totalVisits == 1 ? "footprint" : "footprints", "個足跡", "个足迹", "件の足跡", "개의 발자취"))
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(EditsPalette.muted)
                                Spacer(minLength: 0)
                            }

                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(0..<month.leadingEmptySlots, id: \.self) { slot in
                                    Color.clear
                                        .frame(height: 1)
                                        .accessibilityHidden(true)
                                        .id("\(month.id)-pad-\(slot)")
                                }
                                ForEach(month.days) { day in
                                    archDayCell(day)
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("live.mosey.calendar.month.\(month.id)")
                    }
                } header: {
                    LazyVGrid(columns: columns, spacing: 7) {
                        ForEach(Array(LiveMoseyArchCalendarModel.weekdayLabels.enumerated()), id: \.offset) { _, label in
                            Text(label)
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(EditsPalette.muted)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 6)
                    .background(EditsPalette.canvas.opacity(0.96))
                }
            }
            .padding(.bottom, 96)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey.calendar")
    }

    private func archDayCell(_ day: LiveMoseyArchCalendarDay) -> some View {
        let heroPlace = day.places.first
        let isInteractive = heroPlace != nil || day.isToday
        return Button {
            if !day.places.isEmpty {
                onSelectVisitedDay(day)
            } else if day.isToday {
                onTapTodayBlank()
            }
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    if let heroPlace {
                        LiveSavedPlaceCover(place: heroPlace)
                            .clipShape(MoseyArchCardShape(bottomCornerRadius: 8))
                            .overlay(
                                MoseyArchCardShape(bottomCornerRadius: 8)
                                    .stroke(day.isToday ? Self.todayFocalPink : Color.black.opacity(0.08), lineWidth: day.isToday ? 1.5 : 0.6)
                            )
                        if day.places.count > 1 {
                            Text("+\(day.places.count - 1)")
                                .font(.system(size: 8.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(EditsPalette.ink.opacity(0.86), in: Capsule())
                                .padding(3)
                        }
                    } else {
                        MoseyArchCardShape(bottomCornerRadius: 8)
                            .fill(Color(hex: "F2F2F5"))
                            .overlay(
                                MoseyArchCardShape(bottomCornerRadius: 8)
                                    .stroke(
                                        day.isToday ? Self.todayFocalPink.opacity(0.65) : EditsPalette.hairline,
                                        style: day.isToday ? StrokeStyle(lineWidth: 1.25, dash: [3, 2.5]) : StrokeStyle(lineWidth: 0.5)
                                    )
                            )
                            .overlay {
                                if day.isToday {
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Self.todayFocalPink)
                                }
                            }
                    }
                }
                .aspectRatio(0.76, contentMode: .fit)

                VStack(spacing: 2) {
                    Text("\(day.dayNumber)")
                        .font(.system(size: 11, weight: day.isToday ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(day.isToday ? EditsPalette.ink : EditsPalette.muted)
                    Circle()
                        .fill(day.isToday ? Self.todayFocalPink : Color.clear)
                        .frame(width: 4.5, height: 4.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .accessibilityIdentifier("live.mosey.calendar.day.\(day.id)")
    }
}

/// Centered oversized Arch Hero Card + Vertical Day Timeline overlay when tapping a visited day in `LiveMoseyArchCalendarView`.
@MainActor
struct LiveMoseyArchDayDetailOverlay: View {
    let day: LiveMoseyArchCalendarDay
    let onOpenPlace: (Place) -> Void
    let onLogDay: () -> Void
    let onClose: () -> Void

    @Environment(\.appLanguageSettings) private var language

    private static let monthDayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MMM d"
        return fmt
    }()

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let hero = day.places.first
        let cityLabel: String? = hero.flatMap { place in
            LiveCityFilter.detect(
                address: place.address,
                coordinate: place.hasValidCoordinate ? place.coordinate : nil
            )?.displayName(language: language.language)
        }

        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.monthDayFormatter.string(from: day.date))
                            .font(.system(size: 20, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.ink)
                        Text("\(day.places.count) " + copy(day.places.count == 1 ? "footprint" : "footprints", "個足跡", "个足迹", "件の足跡", "개의 발자취"))
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                    }
                    Spacer(minLength: 8)
                    Button {
                        SaveHaptics.tap()
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: 34, height: 34)
                            .background(EditsPalette.card, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(copy("Close day detail", "關閉當日足跡", "关闭当日足迹", "この日の詳細を閉じる", "오늘의 발자취 닫기"))
                    .accessibilityIdentifier("live.mosey.calendar.detail.close")
                }

                // Centered Oversized Arch Hero Card
                if let hero {
                    ZStack(alignment: .bottomLeading) {
                        LiveSavedPlaceCover(place: hero)
                            .frame(width: 210, height: 258)
                            .clipShape(MoseyArchCardShape(bottomCornerRadius: 16))

                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.62)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                        .frame(width: 210, height: 258)
                        .clipShape(MoseyArchCardShape(bottomCornerRadius: 16))
                        .allowsHitTesting(false)

                        VStack(alignment: .leading, spacing: 4) {
                            if let cityLabel {
                                Text(cityLabel)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.92), in: Capsule())
                            }
                            Text(hero.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.white)
                                .lineLimit(2)
                        }
                        .padding(14)
                    }
                    .frame(width: 210, height: 258)
                    .overlay(
                        MoseyArchCardShape(bottomCornerRadius: 16)
                            .stroke(Color.black.opacity(0.08), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
                }

                // Vertical timeline of places visited on this day
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(day.places) { place in
                            let cleanNote = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                            Button {
                                SaveHaptics.tap()
                                onOpenPlace(place)
                            } label: {
                                HStack(spacing: 10) {
                                    LiveSavedPlaceCover(place: place)
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(EditsPalette.ink)
                                            .lineLimit(1)
                                        Text(cleanNote.isEmpty ? place.address : cleanNote)
                                            .font(.caption2)
                                            .foregroundStyle(EditsPalette.muted)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.muted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(minHeight: 52)
                                .background(Color(hex: "F5F5F7"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.mosey.calendar.detail.place.\(place.id.uuidString)")
                        }
                    }
                }
                .frame(maxHeight: 168)

                Button {
                    SaveHaptics.tap()
                    onLogDay()
                } label: {
                    Label(copy("Log another stop for this day", "補記這一天", "补记这一天", "この日にスポットを追加", "이 날 장소 추가 기록"), systemImage: "plus")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.mosey.calendar.detail.logDay")
            }
            .padding(18)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.20), radius: 24, y: 10)
            .padding(.horizontal, 20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey.calendar.detail")
    }
}

// MARK: - Build 234: `08-zoomies.mp4` Paper-Doll Accordion Chain Streak (`LiveMoseyPaperDollStreakView`)

/// Pure, unit-testable streak & 3D paper-doll accordion fold calculator.
@MainActor
enum LiveMoseyStreakCalculator {
    struct StreakDay: Identifiable, Equatable {
        let id: String
        let date: Date
        let weekdayInitial: String
        let dayNumber: Int
        let isVisited: Bool
        let isToday: Bool
        let places: [Place]
    }

    struct StreakSummary: Equatable {
        let currentStreakDays: Int
        let visitedCountInWindow: Int
        let days: [StreakDay]
    }

    private static let weekdayLetters = ["S", "M", "T", "W", "T", "F", "S"]

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func compute(
        places: [Place],
        visitDates: [UUID: Date],
        visitDayHistory: [String: [UUID]] = [:],
        today: Date = Date(),
        windowDays: Int = 14,
        calendar: Calendar = .current
    ) -> StreakSummary {
        let todayStart = calendar.startOfDay(for: today)
        let placesByID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        var byKey: [String: [Place]] = [:]
        var seenPerDay: [String: Set<UUID>] = [:]

        // 1. Seed from durable day-keyed check-in history (preserves same-place consecutive-day check-ins!)
        for (dayKey, ids) in visitDayHistory {
            for id in ids {
                guard let place = placesByID[id], place.status == .visited else { continue }
                if seenPerDay[dayKey, default: []].insert(id).inserted {
                    byKey[dayKey, default: []].append(place)
                }
            }
        }

        // 2. Merge reconciled local/synced visit dates (preserving both days on cross-device check-ins, falling back to createdAt)
        for place in places where place.status == .visited {
            let checkInDates = [visitDates[place.id], place.visitedAt].compactMap { $0 }
            let datesToCredit = checkInDates.isEmpty ? [place.createdAt] : checkInDates
            for date in datesToCredit {
                let k = dayKey(for: date, calendar: calendar)
                if seenPerDay[k, default: []].insert(place.id).inserted {
                    byKey[k, default: []].append(place)
                }
            }
        }

        // Current consecutive walk streak (counting backwards from today, or yesterday if today not yet checked in)
        let todayKey = dayKey(for: todayStart, calendar: calendar)
        var cursor = byKey[todayKey] != nil
            ? todayStart
            : (calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart)
        var streak = 0
        while streak < 3650 {
            let k = dayKey(for: cursor, calendar: calendar)
            guard byKey[k] != nil else { break }
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        // Chronological paper-doll chain ending on Today
        let span = max(7, windowDays)
        var days: [StreakDay] = []
        days.reserveCapacity(span)
        var visitedInWindow = 0
        for offset in stride(from: -(span - 1), through: 0, by: 1) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: todayStart) else { continue }
            let k = dayKey(for: date, calendar: calendar)
            let dayPlaces = byKey[k] ?? []
            let visited = !dayPlaces.isEmpty
            if visited { visitedInWindow += 1 }
            let weekdayIdx = max(0, min(6, calendar.component(.weekday, from: date) - 1))
            days.append(
                StreakDay(
                    id: k,
                    date: date,
                    weekdayInitial: weekdayLetters[weekdayIdx],
                    dayNumber: calendar.component(.day, from: date),
                    isVisited: visited,
                    isToday: offset == 0,
                    places: dayPlaces
                )
            )
        }

        return StreakSummary(
            currentStreakDays: streak,
            visitedCountInWindow: visitedInWindow,
            days: days
        )
    }

    /// Alternating 3D Y-axis paper-doll accordion fold angle:
    /// Flattens cleanly to `0°` inside the center focus zone (`|distance| <= 55pt`), then folds
    /// symmetrically in alternating `+ / -` directions as dolls move away from center.
    static func accordionFoldDegrees(distanceFromCenter: CGFloat, index: Int) -> Double {
        let absDist = abs(distanceFromCenter)
        let deadZone: CGFloat = 55
        guard absDist > deadZone else { return 0 }
        let excess = absDist - deadZone
        let magnitude = min(56.0, Double(excess) * 0.28)
        let sign: Double = (index % 2 == 0) ? 1.0 : -1.0
        return sign * magnitude
    }
}

/// Interactive `08-zoomies.mp4`-inspired 3D Paper-Doll Accordion Chain Streak view using our walking girl
/// (`MemoryWalkerWalk00`): visited full-color dolls, missed-day translucent dolls with witty speech bubble,
/// far-right Today dashed cutout, and bottom `今天打卡` + Calendar + Share controls.
@MainActor
struct LiveMoseyPaperDollStreakView: View {
    let memories: [Place]
    let visitDates: [UUID: Date]
    var visitDayHistory: [String: [UUID]] = [:]
    var today: Date = Date()
    let onTapCheckInToday: () -> Void
    let onOpenCalendar: () -> Void
    let onSelectVisitedDay: (LiveMoseyStreakCalculator.StreakDay) -> Void

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private func shareMessage(for summary: LiveMoseyStreakCalculator.StreakSummary) -> String {
        let dayWord = summary.currentStreakDays == 1 ? "day" : "days"
        let footprintWord = memories.count == 1 ? "footprint" : "footprints"
        return copy(
            "My Savvy walk streak: \(summary.currentStreakDays) \(dayWord) (\(memories.count) \(footprintWord))!",
            "我在 Savvy 已經連續散步打卡 \(summary.currentStreakDays) 天（累計 \(memories.count) 個足跡）！",
            "我在 Savvy 已经连续散步打卡 \(summary.currentStreakDays) 天（累计 \(memories.count) 个足迹）！",
            "Savvy で \(summary.currentStreakDays) 日連続お散歩チェックイン中（累計 \(memories.count) 件の足跡）！",
            "Savvy에서 \(summary.currentStreakDays)일 연속 산책 체크인 중(누적 발자취 \(memories.count)개)!"
        )
    }

    var body: some View {
        let summary = LiveMoseyStreakCalculator.compute(
            places: memories,
            visitDates: visitDates,
            visitDayHistory: visitDayHistory,
            today: today
        )
        let missedDayID = summary.days.last(where: { !$0.isVisited && !$0.isToday })?.id
        let isDark = colorScheme == .dark

        VStack(alignment: .leading, spacing: 14) {
            // Bold top display streak counter (`08-zoomies.mp4`)
            VStack(alignment: .leading, spacing: 2) {
                Text(copy("Walk streak", "連續散步", "连续散步", "連続お散歩", "연속 산책"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(summary.currentStreakDays)")
                        .font(.system(size: 62, weight: .black))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy(summary.currentStreakDays == 1 ? "day" : "days", "天", "天", "日", "일"))
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                }
            }
            .accessibilityIdentifier("live.mosey.streak.counter")

            // Interactive Horizontal 3D Paper-Doll Accordion Chain
            GeometryReader { outerGeo in
                let centerX = outerGeo.frame(in: .named("savvy.streak.accordion")).midX
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: -6) {
                            ForEach(Array(summary.days.enumerated()), id: \.element.id) { idx, day in
                                paperDollCard(
                                    day: day,
                                    index: idx,
                                    centerX: centerX,
                                    showsMissedBubble: day.id == missedDayID,
                                    isDark: isDark
                                )
                                .id(day.id)
                            }
                        }
                        .padding(.horizontal, max(24, (outerGeo.size.width - 104) / 2))
                        .padding(.top, 42)
                        .padding(.bottom, 12)
                    }
                    .coordinateSpace(name: "savvy.streak.accordion")
                    .onAppear {
                        if let focusID = missedDayID ?? summary.days.last?.id {
                            proxy.scrollTo(focusID, anchor: .center)
                        }
                    }
                }
            }
            .frame(height: 244)

            // Subtitle below accordion chain
            HStack {
                Spacer(minLength: 0)
                Text(copy(
                    "\(summary.visitedCountInWindow) \(summary.visitedCountInWindow == 1 ? "walk day" : "walk days") in the last 2 weeks",
                    "近 14 天散步了 \(summary.visitedCountInWindow) 天",
                    "近 14 天散步了 \(summary.visitedCountInWindow) 天",
                    "直近2週間で \(summary.visitedCountInWindow) 日お散歩",
                    "최근 2주간 \(summary.visitedCountInWindow)일 산책"
                ))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(EditsPalette.muted)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            // Bottom action bar: Calendar | Centered `#111111` `今天打卡` pill | Share
            HStack(spacing: 12) {
                Button(action: onOpenCalendar) {
                    Image(systemName: "calendar")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 46, height: 46)
                        .background(EditsPalette.card, in: Circle())
                        .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 1))
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Open arch calendar", "打開拱門月曆", "打开拱门月历", "アーチカレンダーを開く", "아치 캘린더 열기"))
                .accessibilityIdentifier("live.mosey.streak.openCalendar")

                Button {
                    SaveHaptics.tap()
                    onTapCheckInToday()
                } label: {
                    Text(copy("Check in today", "今天打卡", "今天打卡", "今日チェックイン", "오늘 체크인"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(EditsPalette.canvas)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.mosey.streak.checkInToday")

                ShareLink(item: shareMessage(for: summary)) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 46, height: 46)
                        .background(EditsPalette.card, in: Circle())
                        .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 1))
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Share walk streak", "分享連續散步", "分享连续散步", "連続お散歩をシェア", "연속 산책 공유"))
                .accessibilityIdentifier("live.mosey.streak.share")
            }
            .padding(.bottom, 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.mosey.streak")
    }

    private func paperDollCard(
        day: LiveMoseyStreakCalculator.StreakDay,
        index: Int,
        centerX: CGFloat,
        showsMissedBubble: Bool,
        isDark: Bool
    ) -> some View {
        let paperFill = isDark ? Color(hex: "262629") : Color(hex: "F6F3EC")
        let paperStroke = isDark ? Color.white.opacity(0.22) : EditsPalette.ink.opacity(0.16)

        return GeometryReader { geo in
            let midX = geo.frame(in: .named("savvy.streak.accordion")).midX
            let dist = midX - centerX
            let fold = reduceMotion
                ? 0.0
                : LiveMoseyStreakCalculator.accordionFoldDegrees(distanceFromCenter: dist, index: index)

            Button {
                if day.isVisited {
                    onSelectVisitedDay(day)
                } else if day.isToday {
                    onTapCheckInToday()
                }
            } label: {
                ZStack(alignment: .top) {
                    // Witty black-bordered speech bubble on missed gap day (`08-zoomies.mp4`)
                    if showsMissedBubble {
                        VStack(spacing: 0) {
                            Text(copy("Missed a walk day", "這天沒出門找吃的耶", "这天没出门找吃的耶", "この日はお散歩お休み", "이날은 산책을 쉬었어요"))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(isDark ? Color.white : Color(hex: "111111"))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(isDark ? Color(hex: "242426") : Color.white, in: Capsule())
                                .overlay(Capsule().stroke(EditsPalette.ink, lineWidth: 1.5))
                            MoseyBubbleTail()
                                .fill(isDark ? Color(hex: "242426") : Color.white)
                                .overlay(MoseyBubbleTail().stroke(EditsPalette.ink, lineWidth: 1.5))
                                .frame(width: 10, height: 6)
                        }
                        .offset(y: -38)
                        .zIndex(5)
                    }

                    // Paper-doll silhouette card with connecting outstretched hands at mid-height
                    ZStack {
                        // Left & right connecting hands bridging adjacent dolls in the accordion chain
                        HStack(spacing: 0) {
                            Capsule()
                                .fill(day.isVisited ? paperFill : Color.clear)
                                .overlay(
                                    Capsule().stroke(
                                        paperStroke,
                                        style: day.isVisited ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 1, dash: [3, 2])
                                    )
                                )
                                .frame(width: 14, height: 10)
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(day.isVisited ? paperFill : Color.clear)
                                .overlay(
                                    Capsule().stroke(
                                        paperStroke,
                                        style: day.isVisited ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 1, dash: [3, 2])
                                    )
                                )
                                .frame(width: 14, height: 10)
                        }
                        .offset(y: -16)

                        VStack(spacing: 6) {
                            Image("MemoryWalkerWalk00")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 72, height: 112)
                                .saturation(day.isVisited ? 1.0 : 0.0)
                                .opacity(day.isVisited ? 1.0 : (day.isToday ? 0.42 : 0.30))

                            if day.isToday && !day.isVisited {
                                Text(copy("Today", "今天", "今天", "今日", "오늘"))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(EditsPalette.canvas)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(EditsPalette.ink, in: Capsule())
                            } else {
                                HStack(spacing: 3) {
                                    Text(day.weekdayInitial)
                                        .font(.system(size: 10, weight: .black))
                                        .foregroundStyle(day.isVisited ? EditsPalette.ink : EditsPalette.muted)
                                    Text("\(day.dayNumber)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(EditsPalette.muted)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .frame(width: 92, height: 164)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(day.isVisited ? paperFill : paperFill.opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(
                                    day.isToday && !day.isVisited ? EditsPalette.ink.opacity(0.65) : paperStroke,
                                    style: day.isVisited
                                        ? StrokeStyle(lineWidth: 1.2)
                                        : StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                )
                        )
                    }
                    .shadow(color: .black.opacity(day.isVisited ? 0.08 : 0.02), radius: 6, y: 3)
                }
            }
            .buttonStyle(.plain)
            .rotation3DEffect(
                .degrees(fold),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.45
            )
            .frame(width: 98, height: 184)
        }
        .frame(width: 98, height: 184)
        .accessibilityIdentifier("live.mosey.streak.day.\(day.id)")
    }
}

/// Unified bottom-navbar Expandable Liquid Glass control (`rit3zh/expandable-bottom-tabs` pattern)
/// rendered on the actual bottom `dock` row (`height: 52pt`) across all main tabs.
@MainActor
struct LiveExpandableBottomDock<CollapsedTabs: View, PrimaryExpanded: View>: View {
    @Binding var mode: LiveDockExpandMode
    let collapsedTabIcon: String
    let primaryIcon: String
    var primaryAvatarMood: SavvyCompanionMood? = nil
    var primaryBadgeSymbol: String? = nil
    let primaryLabel: String
    let primaryExpandedTitle: String
    var primaryExpandedSubtitle: String? = nil
    var primaryHasIndicator: Bool = false
    let primaryID: String
    let primaryExpandedID: String
    let secondaryIcon: String
    let secondaryLabel: String
    let secondaryExpandedTitle: String
    var secondaryHasIndicator: Bool = false
    let secondaryID: String
    let secondaryExpandedID: String
    var dockID: String = "live.dock.expandable"
    var showsPrimaryButton: Bool = true
    var hidesSecondaryWhenPrimaryExpanded: Bool = false
    var usesLightPrimaryExpandedSurface: Bool = false
    var onPrimaryTap: (() -> Void)? = nil
    var onSwipeUpToAskSavvy: (() -> Void)? = nil
    var onBeforeToggle: () -> Void = {}
    var onBeforeCollapse: () -> Void = {}
    @ViewBuilder let collapsedTabs: () -> CollapsedTabs
    let customPrimaryExpanded: ((CGFloat) -> PrimaryExpanded)?

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var dockMorphNS

    init(
        mode: Binding<LiveDockExpandMode>,
        collapsedTabIcon: String,
        primaryIcon: String,
        primaryAvatarMood: SavvyCompanionMood? = nil,
        primaryBadgeSymbol: String? = nil,
        primaryLabel: String,
        primaryExpandedTitle: String,
        primaryExpandedSubtitle: String? = nil,
        primaryHasIndicator: Bool = false,
        primaryID: String,
        primaryExpandedID: String,
        secondaryIcon: String,
        secondaryLabel: String,
        secondaryExpandedTitle: String,
        secondaryHasIndicator: Bool = false,
        secondaryID: String,
        secondaryExpandedID: String,
        dockID: String = "live.dock.expandable",
        showsPrimaryButton: Bool = true,
        hidesSecondaryWhenPrimaryExpanded: Bool = false,
        usesLightPrimaryExpandedSurface: Bool = false,
        onPrimaryTap: (() -> Void)? = nil,
        onSwipeUpToAskSavvy: (() -> Void)? = nil,
        onBeforeToggle: @escaping () -> Void = {},
        onBeforeCollapse: @escaping () -> Void = {},
        @ViewBuilder collapsedTabs: @escaping () -> CollapsedTabs,
        @ViewBuilder primaryExpandedContent: @escaping (CGFloat) -> PrimaryExpanded
    ) {
        self._mode = mode
        self.collapsedTabIcon = collapsedTabIcon
        self.primaryIcon = primaryIcon
        self.primaryAvatarMood = primaryAvatarMood
        self.primaryBadgeSymbol = primaryBadgeSymbol
        self.primaryLabel = primaryLabel
        self.primaryExpandedTitle = primaryExpandedTitle
        self.primaryExpandedSubtitle = primaryExpandedSubtitle
        self.primaryHasIndicator = primaryHasIndicator
        self.primaryID = primaryID
        self.primaryExpandedID = primaryExpandedID
        self.secondaryIcon = secondaryIcon
        self.secondaryLabel = secondaryLabel
        self.secondaryExpandedTitle = secondaryExpandedTitle
        self.secondaryHasIndicator = secondaryHasIndicator
        self.secondaryID = secondaryID
        self.secondaryExpandedID = secondaryExpandedID
        self.dockID = dockID
        self.showsPrimaryButton = showsPrimaryButton
        self.hidesSecondaryWhenPrimaryExpanded = hidesSecondaryWhenPrimaryExpanded
        self.usesLightPrimaryExpandedSurface = usesLightPrimaryExpandedSurface
        self.onPrimaryTap = onPrimaryTap
        self.onSwipeUpToAskSavvy = onSwipeUpToAskSavvy
        self.onBeforeToggle = onBeforeToggle
        self.onBeforeCollapse = onBeforeCollapse
        self.collapsedTabs = collapsedTabs
        self.customPrimaryExpanded = primaryExpandedContent
    }

    init(
        mode: Binding<LiveDockExpandMode>,
        collapsedTabIcon: String,
        primaryIcon: String,
        primaryAvatarMood: SavvyCompanionMood? = nil,
        primaryBadgeSymbol: String? = nil,
        primaryLabel: String,
        primaryExpandedTitle: String,
        primaryExpandedSubtitle: String? = nil,
        primaryHasIndicator: Bool = false,
        primaryID: String,
        primaryExpandedID: String,
        secondaryIcon: String,
        secondaryLabel: String,
        secondaryExpandedTitle: String,
        secondaryHasIndicator: Bool = false,
        secondaryID: String,
        secondaryExpandedID: String,
        dockID: String = "live.dock.expandable",
        showsPrimaryButton: Bool = true,
        onPrimaryTap: (() -> Void)? = nil,
        onSwipeUpToAskSavvy: (() -> Void)? = nil,
        onBeforeToggle: @escaping () -> Void = {},
        @ViewBuilder collapsedTabs: @escaping () -> CollapsedTabs
    ) where PrimaryExpanded == EmptyView {
        self._mode = mode
        self.collapsedTabIcon = collapsedTabIcon
        self.primaryIcon = primaryIcon
        self.primaryAvatarMood = primaryAvatarMood
        self.primaryBadgeSymbol = primaryBadgeSymbol
        self.primaryLabel = primaryLabel
        self.primaryExpandedTitle = primaryExpandedTitle
        self.primaryExpandedSubtitle = primaryExpandedSubtitle
        self.primaryHasIndicator = primaryHasIndicator
        self.primaryID = primaryID
        self.primaryExpandedID = primaryExpandedID
        self.secondaryIcon = secondaryIcon
        self.secondaryLabel = secondaryLabel
        self.secondaryExpandedTitle = secondaryExpandedTitle
        self.secondaryHasIndicator = secondaryHasIndicator
        self.secondaryID = secondaryID
        self.secondaryExpandedID = secondaryExpandedID
        self.dockID = dockID
        self.showsPrimaryButton = showsPrimaryButton
        self.hidesSecondaryWhenPrimaryExpanded = false
        self.usesLightPrimaryExpandedSurface = false
        self.onPrimaryTap = onPrimaryTap
        self.onSwipeUpToAskSavvy = onSwipeUpToAskSavvy
        self.onBeforeToggle = onBeforeToggle
        self.collapsedTabs = collapsedTabs
        self.customPrimaryExpanded = nil
    }

    private func glassAnimation(expanding: Bool) -> Animation {
        SavvyMoseyHomeView.glassTransitionAnimation(expanding: expanding, reduceMotion: reduceMotion)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        dockRowContent
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .simultaneousGesture(
                DragGesture(minimumDistance: LiveDockUpwardSwipeDetector.minimumDragDistance)
                    .onEnded { value in
                        guard let onSwipeUpToAskSavvy,
                              LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(
                                translation: value.translation,
                                dockIsCollapsed: mode == .collapsed
                              ) else { return }
                        SaveHaptics.select()
                        onSwipeUpToAskSavvy()
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(dockID)
    }

    @ViewBuilder
    private func glassMorphContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26.0, *), !reduceMotion, !reduceTransparency {
            GlassEffectContainer(spacing: 6) {
                content()
            }
        } else {
            content()
        }
    }

    private var dockRowContent: some View {
        GeometryReader { geo in
            let measuredWidth = geo.size.width.isFinite ? geo.size.width : 240
            let totalWidth = max(240, measuredWidth)
            let circleWidth: CGFloat = 52
            let gap: CGFloat = 6
            let isExpanded = mode != .collapsed
            let isPrimary = mode == .primary
            let isSecondary = mode == .secondary
            let rendersPrimarySegment = showsPrimaryButton || isPrimary
            let standardWideWidth = rendersPrimarySegment
                ? max(120, totalWidth - circleWidth * 2 - gap * 2)
                : max(160, totalWidth - circleWidth - gap)
            let fullWideWidth = max(160, totalWidth - circleWidth - gap)
            let hideSecondaryNow = isPrimary && (hidesSecondaryWhenPrimaryExpanded || !showsPrimaryButton)

            let leftWidth = isExpanded ? circleWidth : standardWideWidth
            let primaryWidth = isPrimary ? (hideSecondaryNow ? fullWideWidth : standardWideWidth) : (rendersPrimarySegment ? circleWidth : 0)
            let secondaryWidth = hideSecondaryNow ? 0 : (isSecondary ? (showsPrimaryButton ? standardWideWidth : fullWideWidth) : circleWidth)
            let hasStandaloneAvatar = (primaryAvatarMood != nil) && rendersPrimarySegment

            let tabsSegment = ZStack(alignment: .leading) {
                collapsedTabs()
                    .frame(width: standardWideWidth, height: 52)
                    .modifier(DockMorphBlur(isVisible: !isExpanded, reduceMotion: reduceMotion))

                Button {
                    SaveHaptics.tap()
                    onBeforeCollapse()
                    withAnimation(glassAnimation(expanding: false)) {
                        mode.dismiss()
                    }
                } label: {
                    Image(systemName: collapsedTabIcon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: circleWidth, height: 52)
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Show navigation tabs", "返回主導覽列", "返回主导航栏", "ナビゲーションタブを表示", "내비ゲーション 탭 보기"))
                .accessibilityIdentifier("\(dockID).collapse")
                .modifier(DockMorphBlur(isVisible: isExpanded, reduceMotion: reduceMotion))
            }
            .frame(width: leftWidth, height: 52, alignment: .leading)
            .clipShape(Capsule())
            .modifier(MoseyLiquidGlassSurface(shape: Capsule()))
            .modifier(DockMorphID(id: "dock.tabs", namespace: dockMorphNS))

            Group {
                if !rendersPrimarySegment {
                    // 4-Tab Clean Expandable Dock: `[ 收藏 | 地圖 | 朋友 | 旅程 ]  [ Tools Pill ]`
                    // Ask Savvy AI lives in the top Dynamic Island mascot + upward swipe on this dock.
                    glassMorphContainer {
                        HStack(spacing: 0) {
                            tabsSegment
                            Spacer().frame(width: gap)
                            dockSecondarySegment(
                                circleWidth: circleWidth,
                                standardWideWidth: fullWideWidth,
                                secondaryWidth: secondaryWidth,
                                isSecondary: isSecondary,
                                hideSecondaryNow: hideSecondaryNow
                            )
                        }
                    }
                } else if hasStandaloneAvatar {
                    // Build 248: Far-right thumb-zone layout `[ Tabs ]  [ Filter ]  [ 52pt Matte AI Avatar ]`
                    // Keep the standalone non-glass AI avatar outside GlassEffectContainer so iOS 26+
                    // does not clamp the dock's accessibility frame to the glass pills only.
                    HStack(spacing: 0) {
                        glassMorphContainer {
                            HStack(spacing: 0) {
                                tabsSegment
                                if !hideSecondaryNow {
                                    Spacer().frame(width: gap)
                                }
                                dockSecondarySegment(
                                    circleWidth: circleWidth,
                                    standardWideWidth: standardWideWidth,
                                    secondaryWidth: secondaryWidth,
                                    isSecondary: isSecondary,
                                    hideSecondaryNow: hideSecondaryNow
                                )
                            }
                        }

                        Spacer().frame(width: gap)

                        dockPrimarySegment(
                            circleWidth: circleWidth,
                            standardWideWidth: standardWideWidth,
                            fullWideWidth: fullWideWidth,
                            primaryWidth: primaryWidth,
                            isPrimary: isPrimary,
                            hideSecondaryNow: hideSecondaryNow,
                            hasStandaloneAvatar: hasStandaloneAvatar
                        )
                    }
                } else {
                    glassMorphContainer {
                        HStack(spacing: 0) {
                            tabsSegment
                            Spacer().frame(width: gap)

                            dockPrimarySegment(
                                circleWidth: circleWidth,
                                standardWideWidth: standardWideWidth,
                                fullWideWidth: fullWideWidth,
                                primaryWidth: primaryWidth,
                                isPrimary: isPrimary,
                                hideSecondaryNow: hideSecondaryNow,
                                hasStandaloneAvatar: hasStandaloneAvatar
                            )

                            if !hideSecondaryNow {
                                Spacer().frame(width: gap)
                            }

                            dockSecondarySegment(
                                circleWidth: circleWidth,
                                standardWideWidth: standardWideWidth,
                                secondaryWidth: secondaryWidth,
                                isSecondary: isSecondary,
                                hideSecondaryNow: hideSecondaryNow
                            )
                        }
                    }
                }
            }
            .frame(width: totalWidth, height: 52, alignment: .leading)
        }
    }

    @ViewBuilder
    private func dockPrimarySegment(
        circleWidth: CGFloat,
        standardWideWidth: CGFloat,
        fullWideWidth: CGFloat,
        primaryWidth: CGFloat,
        isPrimary: Bool,
        hideSecondaryNow: Bool,
        hasStandaloneAvatar: Bool
    ) -> some View {
        // Segment 1: Persistent primary circle <-> expanded primary pill / interactive search bar
        // Note: outer modifiers key ONLY on constant `hasStandaloneAvatar` (never `isPrimary`)
        // so SwiftUI never remounts `TextField` / `@FocusState` / spring morph on expand/collapse.
        // Background Capsule uses pure SwiftUI fill+shadow (zero `.glassEffect`) so `.opacity(0)`
        // stays 100% invisible when collapsed and never tints/obscures the expanded search bar.
        ZStack {
            if !usesLightPrimaryExpandedSurface {
                Capsule()
                    .fill(EditsPalette.ink)
                    .shadow(color: hasStandaloneAvatar ? .black.opacity(0.12) : .clear, radius: 14, y: 4)
                    .frame(width: primaryWidth, height: 52)
                    .opacity(isPrimary ? 1 : 0)
                    .allowsHitTesting(false)
            } else {
                Capsule()
                    .fill(Color.white.opacity(0.96))
                    .overlay(Capsule().stroke(EditsPalette.ink.opacity(0.22), lineWidth: 1))
                    .shadow(color: hasStandaloneAvatar ? .black.opacity(0.10) : .clear, radius: 14, y: 4)
                    .frame(width: primaryWidth, height: 52)
                    .opacity(isPrimary ? 1 : 0)
                    .allowsHitTesting(false)
            }

            Button {
                SaveHaptics.tap()
                onBeforeToggle()
                if let onPrimaryTap {
                    onPrimaryTap()
                } else {
                    withAnimation(glassAnimation(expanding: mode != .primary)) {
                        mode.toggle(.primary)
                    }
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    if let primaryAvatarMood {
                        SavvyAIAvatar(size: circleWidth, mood: primaryAvatarMood)
                            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
                            .frame(width: circleWidth, height: 52)
                    } else {
                        Image(systemName: primaryIcon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: circleWidth, height: 52)
                        if let primaryBadgeSymbol {
                            Image(systemName: primaryBadgeSymbol)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                                .offset(x: -10, y: 11)
                        }
                    }
                    if primaryHasIndicator {
                        Circle()
                            .fill(primaryAvatarMood != nil ? Color(hex: "FAF9F4") : EditsPalette.ink)
                            .frame(width: 6, height: 6)
                            .offset(x: -8, y: 8)
                    }
                }
                .contentShape(Circle())
            }
            .savvyPressFeedback(prominent: primaryAvatarMood != nil)
            .accessibilityLabel(primaryLabel)
            .accessibilityIdentifier(primaryID)
            .modifier(DockMorphBlur(isVisible: !isPrimary, reduceMotion: reduceMotion))

            if onPrimaryTap == nil || isPrimary {
                Group {
                    if let customPrimaryExpanded {
                        customPrimaryExpanded(hideSecondaryNow ? fullWideWidth : standardWideWidth)
                            .frame(width: hideSecondaryNow ? fullWideWidth : standardWideWidth, height: 52)
                            .disabled(!isPrimary)
                            .allowsHitTesting(isPrimary)
                    } else {
                        Button {
                            SaveHaptics.tap()
                            withAnimation(glassAnimation(expanding: false)) {
                                mode.dismiss()
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: primaryIcon)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(primaryExpandedTitle)
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                if let subtitle = primaryExpandedSubtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.white.opacity(0.82))
                                        .lineLimit(1)
                                }
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14)
                            .frame(width: standardWideWidth, height: 52)
                            .contentShape(Capsule())
                        }
                        .savvyPressFeedback(prominent: true)
                        .accessibilityIdentifier(primaryExpandedID)
                    }
                }
                .frame(width: primaryWidth, height: 52)
                .clipShape(Capsule())
                .modifier(DockMorphBlur(isVisible: isPrimary, reduceMotion: reduceMotion))
            }
        }
        .frame(width: primaryWidth, height: 52)
        .modifier(ConditionalCapsuleClip(enabled: !hasStandaloneAvatar))
        .modifier(MoseyLiquidGlassSurface(shape: Capsule(), enabled: !hasStandaloneAvatar))
        .modifier(DockMorphID(id: "dock.primary", namespace: dockMorphNS, enabled: !hasStandaloneAvatar))
    }

    @ViewBuilder
    private func dockSecondarySegment(
        circleWidth: CGFloat,
        standardWideWidth: CGFloat,
        secondaryWidth: CGFloat,
        isSecondary: Bool,
        hideSecondaryNow: Bool
    ) -> some View {
        // Segment 2: Persistent secondary circle <-> expanded secondary pill (Filter / Tools)
        // Keeps pure native Liquid Glass (no opaque #111111 slab) so the dock matches the upward glass sheet.
        ZStack {
            Capsule()
                .fill(EditsPalette.ink.opacity(0.08))
                .opacity(isSecondary ? 1 : 0)
                .allowsHitTesting(false)

            Button {
                SaveHaptics.tap()
                onBeforeToggle()
                withAnimation(glassAnimation(expanding: !isSecondary)) {
                    mode.toggle(.secondary)
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: secondaryIcon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: circleWidth, height: 52)
                    if secondaryHasIndicator {
                        Circle()
                            .fill(EditsPalette.ink)
                            .frame(width: 6, height: 6)
                            .offset(x: -11, y: 12)
                    }
                }
                .contentShape(Circle())
            }
            .savvyPressFeedback()
            .accessibilityLabel(secondaryLabel)
            .accessibilityIdentifier(secondaryID)
            .modifier(DockMorphBlur(isVisible: !isSecondary && !hideSecondaryNow, reduceMotion: reduceMotion))

            if isSecondary {
                Button {
                    SaveHaptics.tap()
                    onBeforeCollapse()
                    withAnimation(glassAnimation(expanding: false)) {
                        mode.dismiss()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: secondaryIcon)
                            .font(.system(size: 16, weight: .semibold))
                        Text(secondaryExpandedTitle)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 14)
                    .frame(width: standardWideWidth, height: 52)
                    .contentShape(Capsule())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier(secondaryExpandedID)
                .modifier(DockMorphBlur(isVisible: isSecondary, reduceMotion: reduceMotion))
            }
        }
        .frame(width: secondaryWidth, height: 52)
        .opacity(hideSecondaryNow ? 0 : 1)
        .allowsHitTesting(!hideSecondaryNow)
        .accessibilityHidden(hideSecondaryNow)
        .clipShape(Capsule())
        .modifier(MoseyLiquidGlassSurface(shape: Capsule()))
        .modifier(DockMorphID(id: "dock.secondary", namespace: dockMorphNS))
    }
}

/// `rit3zh/expandable-bottom-tabs` MorphBlur crossfade inside each persistent capsule:
/// outgoing content blurs (0 -> 14pt) and contracts (1.0 -> 0.65) while incoming content un-blurs into focus.
private struct DockMorphBlur: ViewModifier {
    let isVisible: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .scaleEffect(isVisible || reduceMotion ? 1.0 : 0.65)
            .blur(radius: isVisible || reduceMotion ? 0 : 14)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}

private struct ConditionalCapsuleClip: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.clipShape(Capsule())
        } else {
            content
        }
    }
}

private struct DockMorphID: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    var enabled: Bool = true

    func body(content: Content) -> some View {
        if enabled, #available(iOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

private struct UpwardGlassMorphModifier: ViewModifier {
    let scale: CGFloat
    let yOffset: CGFloat
    let blurRadius: CGFloat
    let opacityValue: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: .bottom)
            .offset(y: yOffset)
            .blur(radius: blurRadius)
            .opacity(opacityValue)
    }
}

/// Reusable floating Liquid Glass container anchored directly above the bottom navbar (growing UPWARD).
@MainActor
struct LiveUpwardGlassSheet<Content: View>: View {
    let identifier: String
    @ViewBuilder let content: () -> Content

    static var openSpring: Animation {
        .interpolatingSpring(mass: 0.6, stiffness: 140, damping: 15)
    }

    static var closeSpring: Animation {
        .interpolatingSpring(mass: 0.6, stiffness: 150, damping: 22)
    }

    static func upwardTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .opacity.animation(.easeInOut(duration: 0.18))
        }
        return .asymmetric(
            insertion: .modifier(
                active: UpwardGlassMorphModifier(scale: 0.95, yOffset: 14, blurRadius: 0, opacityValue: 0),
                identity: UpwardGlassMorphModifier(scale: 1.0, yOffset: 0, blurRadius: 0, opacityValue: 1)
            ).animation(openSpring),
            removal: .modifier(
                active: UpwardGlassMorphModifier(scale: 0.95, yOffset: 14, blurRadius: 0, opacityValue: 0),
                identity: UpwardGlassMorphModifier(scale: 1.0, yOffset: 0, blurRadius: 0, opacityValue: 1)
            ).animation(closeSpring)
        )
    }

    var body: some View {
        content()
            .padding(14)
            .modifier(MoseyLiquidGlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

/// Convenience wrapper for Tab 1 (`紀錄`) bottom-navbar Expandable Liquid Glass dock,
/// delegating directly to `LiveExpandableBottomDock`.
@MainActor
struct LiveMoseyExpandableBottomDock<CollapsedTabs: View>: View {
    @Binding var glassMode: LiveMoseyGlassBarMode
    let unlockedCityCount: Int
    let activeBadge: LiveCityBadge?
    let onClearQuickError: () -> Void
    @ViewBuilder let collapsedTabs: () -> CollapsedTabs

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let dockBinding = Binding<LiveDockExpandMode>(
            get: { glassMode.dockMode },
            set: { glassMode = LiveMoseyGlassBarMode(dockMode: $0) }
        )
        LiveExpandableBottomDock(
            mode: dockBinding,
            collapsedTabIcon: "book.closed.fill",
            primaryIcon: "medal.fill",
            primaryLabel: copy("City Passport", "城市護照", "城市护照", "シティパスポート", "도시 패스포트"),
            primaryExpandedTitle: copy("City Passport", "城市護照", "城市护照", "シティパスポート", "도시 패스포트"),
            primaryExpandedSubtitle: "· \(unlockedCityCount) " + copy(unlockedCityCount == 1 ? "city" : "cities", "個城市", "个城市", "都市", "개 도시"),
            primaryHasIndicator: activeBadge != nil,
            primaryID: "live.mosey.dock.passport",
            primaryExpandedID: "live.mosey.dock.passport.expanded",
            secondaryIcon: "pencil",
            secondaryLabel: copy("Quick check in today", "快速今天打卡", "快速今天打卡", "今日すぐチェックイン", "오늘 빠른 체크인"),
            secondaryExpandedTitle: copy("Quick check-in today", "快速打卡今天", "快速打卡今天", "今日すぐチェックイン", "오늘 빠른 체크인"),
            secondaryHasIndicator: false,
            secondaryID: "live.mosey.dock.quickCheckIn",
            secondaryExpandedID: "live.mosey.dock.quickCheckIn.expanded",
            dockID: "live.mosey.dock",
            onBeforeToggle: onClearQuickError,
            collapsedTabs: collapsedTabs
        )
    }
}

/// Floating Liquid Glass panel anchored directly ABOVE the bottom navbar (growing UPWARD)
/// for Mode 1 (City Passport) and Mode 2 (Quick Check-In Menu).
@MainActor
struct LiveMoseyUpwardGlassSheet: View {
    let mode: LiveMoseyGlassBarMode
    let badges: [LiveCityBadge]
    let activeBadge: LiveCityBadge?
    let quickWantToGo: [Place]
    let quickCheckingInPlaceID: UUID?
    let quickCheckInError: String?
    let onSelectCity: (String?) -> Void
    let onViewAllBadges: () -> Void
    let onQuickCheckIn: (Place) -> Void
    let onOpenFullCheckInSheet: () -> Void

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        switch mode {
        case .collapsed:
            EmptyView()
        case .cityPassport:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label(copy("City Passport", "城市護照", "城市护照", "シティパスポート", "도시 패스포트"), systemImage: "medal.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Spacer(minLength: 4)
                    if activeBadge != nil {
                        Button {
                            SaveHaptics.select()
                            onSelectCity(nil)
                        } label: {
                            Text(copy("All footprints", "全部足跡", "全部足迹", "すべての足跡", "모든 발자취"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(EditsPalette.card, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("live.mosey.glass.resetCity")
                    }
                    Button {
                        SaveHaptics.tap()
                        onViewAllBadges()
                    } label: {
                        HStack(spacing: 3) {
                            Text(copy("View all badges", "查看全部徽章", "查看全部徽章", "すべてのバッジを見る", "모든 배지 보기"))
                                .font(.caption.weight(.semibold))
                            Image(systemName: "arrow.right")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.mosey.glass.viewAllBadges")
                }

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(badges) { badge in
                        compactCityTile(badge: badge, isSelected: activeBadge?.id == badge.id)
                    }
                }
            }
            .padding(14)
            .modifier(MoseyLiquidGlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.mosey.glass.cityPassport")

        case .quickCheckIn:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(copy("Quick check-in today", "快速打卡今天", "快速打卡今天", "今日すぐチェックイン", "오늘 빠른 체크인"), systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Spacer(minLength: 4)
                    Text(copy("1-tap", "一鍵打卡", "一键打卡", "ワンタップ", "원탭"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(EditsPalette.muted)
                }

                if let quickCheckInError {
                    Label(quickCheckInError, systemImage: "exclamationmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.saveError)
                }

                if quickWantToGo.isEmpty {
                    Text(copy("No saved want-to-go spots yet. Search or capture a place to log today.", "目前沒有想去清單的地點，點下方搜尋或新增一間馬上打卡。", "目前没有想去清单的地点，点下方搜索或添加一家马上打卡。", "行きたい保存スポットがまだありません。下から検索または追加して今日の記録を残しましょう。", "아직 가고 싶은 저장 장소가 없어요. 아래에서 검색하거나 새 장소를 추가해 오늘 바로 체크인해 보세요."))
                        .font(.caption)
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 6) {
                        ForEach(quickWantToGo) { place in
                            let isBusy = quickCheckingInPlaceID == place.id
                            Button {
                                onQuickCheckIn(place)
                            } label: {
                                HStack(spacing: 10) {
                                    LiveSavedPlaceCover(place: place)
                                        .frame(width: 36, height: 36)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(place.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(EditsPalette.ink)
                                            .lineLimit(1)
                                        Text(place.address)
                                            .font(.caption2)
                                            .foregroundStyle(EditsPalette.muted)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    if isBusy {
                                        ProgressView().controlSize(.small).tint(EditsPalette.ink)
                                    } else {
                                        Text(copy("Check in", "打卡", "打卡", "チェックイン", "체크인"))
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color.white)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(EditsPalette.ink, in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(minHeight: 48)
                                .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
                                .contentShape(Rectangle())
                            }
                            .savvyPressFeedback()
                            .disabled(quickCheckingInPlaceID != nil)
                            .accessibilityIdentifier("live.mosey.glass.quickRow.\(place.id.uuidString)")
                        }
                    }
                }

                Divider().overlay(EditsPalette.hairline)

                Button {
                    SaveHaptics.tap()
                    onOpenFullCheckInSheet()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.bold))
                        Text(copy("Search more places…", "搜尋更多地點…", "搜索更多地点…", "もっと場所を検索…", "더 많은 장소 검색…"))
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                    }
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("live.mosey.glass.searchMore")
            }
            .padding(14)
            .modifier(MoseyLiquidGlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.mosey.glass.quickCheckIn")
        }
    }

    @ViewBuilder
    private func compactCityTile(badge: LiveCityBadge, isSelected: Bool) -> some View {
        if badge.isUnlocked {
            Button {
                SaveHaptics.tap()
                onSelectCity(isSelected ? nil : badge.id)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(badge.code)
                            .font(.system(size: 16, weight: .black))
                            .tracking(0.8)
                        Spacer(minLength: 4)
                        Text("\(badge.visitedCount)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                isSelected ? Color.white.opacity(0.22) : EditsPalette.card,
                                in: Capsule()
                            )
                    }
                    Text("\(badge.displayName(language: language.language)) · \(badge.tier.title(language: language.language))")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    GeometryReader { geo in
                        let safeWidth = geo.size.width.isFinite ? max(0, geo.size.width) : 0
                        let safeProgress = badge.progress.isFinite ? min(1, max(0, badge.progress)) : 0
                        ZStack(alignment: .leading) {
                            Capsule().fill(isSelected ? Color.white.opacity(0.24) : EditsPalette.card)
                            Capsule()
                                .fill(isSelected ? Color.white : EditsPalette.ink)
                                .frame(width: max(6, safeWidth * safeProgress))
                        }
                    }
                    .frame(height: 4)
                }
                .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(isSelected ? EditsPalette.ink : EditsPalette.ink.opacity(0.72), lineWidth: 1.1)
                )
            }
            .savvyPressFeedback(prominent: isSelected)
            .accessibilityIdentifier("live.mosey.glass.city.\(badge.id)")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(badge.code)
                        .font(.system(size: 16, weight: .black))
                        .tracking(0.8)
                        .foregroundStyle(EditsPalette.muted.opacity(0.65))
                    Spacer(minLength: 4)
                    Image(systemName: "lock.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(EditsPalette.muted)
                }
                Text(badge.displayName(language: language.language))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
                Text(copy("Visit 1 to unlock", "去過 1 間即解鎖", "去过 1 家即解锁", "1件訪問で解放", "1곳 방문 시 잠금 해제"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(EditsPalette.muted.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(Color(hex: "F5F5F7").opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        EditsPalette.ink.opacity(0.18),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
            )
            .accessibilityIdentifier("live.mosey.glass.city.locked.\(badge.id)")
        }
    }
}
#endif
