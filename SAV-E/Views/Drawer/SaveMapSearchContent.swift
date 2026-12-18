import SwiftUI

/// One resizable drawer surface for the Map tab.
///
/// Search rests above the tab bar. All three stops resize the same paper
/// surface for search results and place details. Expanding never
/// presents a second layer. The embedded drawer intentionally doesn't use
/// sheet presentation modifiers because those can abort SwiftUI's presentation
/// coordinator when attached to an in-tree view.

private enum SearchEditsPalette {
    static let canvas = Color.white
    static let surface = Color(hex: "F2F2F5")
    static let activePill = Color(hex: "EBEBEF")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "66666B")
    static let hairline = Color(hex: "E5E5EA")
}

enum SaveMapSearchQueryPolicy {
    struct State: Equatable, Sendable {
        var query: String
        var submittedQuery: String

        init(initialQuery: String) {
            let normalized = SaveMapSearchQueryPolicy.normalizedQuery(initialQuery)
            self.query = normalized
            self.submittedQuery = normalized
        }

        var trimmedQuery: String {
            SaveMapSearchQueryPolicy.normalizedQuery(query)
        }

        var canSubmit: Bool {
            !trimmedQuery.isEmpty
        }

        var shouldShowMapResults: Bool {
            SaveMapSearchQueryPolicy.shouldShowMapResults(
                query: query,
                submittedQuery: submittedQuery
            )
        }

        @discardableResult
        mutating func submit() -> String? {
            let text = trimmedQuery
            guard !text.isEmpty else { return nil }
            submittedQuery = text
            return text
        }

        mutating func clear() {
            query = ""
            submittedQuery = ""
        }
    }

    static func normalizedQuery(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shouldShowMapResults(query: String, submittedQuery: String) -> Bool {
        let normalizedSubmitted = normalizedQuery(submittedQuery)
        guard !normalizedSubmitted.isEmpty else { return false }
        return normalizedSubmitted == normalizedQuery(query)
    }
}

struct SaveMapSearchContent: View {
    @ObservedObject var mapViewModel: MapViewModel
    let focusesSearch: Bool
    let preservesExactSearchClue: Bool
    let onClose: () -> Void
    let onOpenPlace: (Place) -> Void
    let onOpenCandidate: (SaveMapCandidate) -> Void
    @Environment(\.appLanguageSettings) private var languageSettings
    @State private var query: String
    @State private var submittedQuery: String
    @State private var searchRequestID = UUID()
    @State private var hasAppliedInitialFocus = false
    @FocusState private var isFocused: Bool

    init(
        mapViewModel: MapViewModel,
        initialQuery: String,
        focusesSearch: Bool,
        preservesExactSearchClue: Bool,
        onClose: @escaping () -> Void,
        onOpenPlace: @escaping (Place) -> Void,
        onOpenCandidate: @escaping (SaveMapCandidate) -> Void
    ) {
        _mapViewModel = ObservedObject(wrappedValue: mapViewModel)
        self.focusesSearch = focusesSearch
        self.preservesExactSearchClue = preservesExactSearchClue
        self.onClose = onClose
        self.onOpenPlace = onOpenPlace
        self.onOpenCandidate = onOpenCandidate
        let normalizedInitial = SaveMapSearchQueryPolicy.normalizedQuery(initialQuery)
        _query = State(initialValue: normalizedInitial)
        _submittedQuery = State(initialValue: normalizedInitial)
    }

    private var trimmedQuery: String {
        SaveMapSearchQueryPolicy.normalizedQuery(query)
    }

    private var hasActiveFilters: Bool {
        !mapViewModel.selectedIntentFilters.isEmpty || !mapViewModel.selectedCategories.isEmpty
    }

    private var savedResults: [Place] {
        let text = trimmedQuery
        return mapViewModel.filteredPlaces.filter {
            text.isEmpty
                || SaveSearchTextMatch.matchesSavedPlace($0.name, query: text)
                || SaveSearchTextMatch.matchesSavedPlace($0.address, query: text)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader

            Rectangle()
                .fill(SearchEditsPalette.hairline)
                .frame(height: 0.5)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Text(localized(
                            "Your Map Stamps",
                            "你的地圖章",
                            "你的地图章",
                            "あなたのマップスタンプ",
                            "내 맵 스탬프"
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SearchEditsPalette.ink)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(SaveMapDrawerIntent.allCases) { intent in
                                Button {
                                    mapViewModel.toggleIntentFilter(intent)
                                } label: {
                                    Label(
                                        intent.chipLabel(language: languageSettings.language),
                                        systemImage: mapViewModel.selectedIntentFilters.contains(intent) ? "checkmark" : intent.systemImage
                                    )
                                }
                            }
                            Divider()
                            ForEach(PlaceCategory.allCases, id: \.self) { category in
                                Button {
                                    mapViewModel.toggleCategory(category)
                                } label: {
                                    Label(
                                        category.displayName(language: languageSettings.language),
                                        systemImage: mapViewModel.selectedCategories.contains(category) ? "checkmark" : "circle"
                                    )
                                }
                            }
                        } label: {
                            Label(localized(
                                "Filters",
                                "篩選",
                                "筛选",
                                "フィルター",
                                "필터"
                            ), systemImage: "slider.horizontal.3")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(hasActiveFilters ? Color.white : SearchEditsPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(
                                hasActiveFilters ? SearchEditsPalette.ink : SearchEditsPalette.surface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    hasActiveFilters ? SearchEditsPalette.ink : SearchEditsPalette.hairline,
                                    lineWidth: 0.75
                                )
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("map.search.filters")
                    }

                    ForEach(savedResults) { place in
                        Button {
                            SaveHaptics.tap()
                            isFocused = false
                            onOpenPlace(place)
                        } label: {
                            resultRow(
                                place.name,
                                detail: place.address,
                                state: localized(
                                    "Saved",
                                    "已存",
                                    "已存",
                                    "保存済み",
                                    "저장됨"
                                ),
                                isSaved: true
                            )
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("map.search.saved.\(place.id.uuidString)")
                    }

                    if savedResults.isEmpty {
                        Text(localized(
                            "No saved places match.",
                            "沒有符合的已存地點。",
                            "没有匹配的已存地点。",
                            "一致する保存済みの場所がありません。",
                            "일치하는 저장된 장소가 없습니다."
                        ))
                        .font(.subheadline)
                        .foregroundStyle(SearchEditsPalette.muted)
                        .padding(.vertical, 4)
                    }

                    if SaveMapSearchQueryPolicy.shouldShowMapResults(
                        query: query,
                        submittedQuery: submittedQuery
                    ) {
                        Rectangle()
                            .fill(SearchEditsPalette.hairline)
                            .frame(height: 0.5)
                            .padding(.top, 6)

                        Text(localized(
                            "Map results · Not saved",
                            "地圖結果 · 尚未儲存",
                            "地图结果 · 尚未保存",
                            "マップの結果 · 未保存",
                            "지도 결과 · 미저장"
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SearchEditsPalette.ink)
                        .padding(.top, 4)

                        if mapViewModel.isLoadingMapCandidates {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(SearchEditsPalette.ink)
                                Text(localized(
                                    "Searching map…",
                                    "正在搜尋地圖…",
                                    "正在搜索地图…",
                                    "マップを検索中…",
                                    "지도 검색 중…"
                                ))
                                .font(.subheadline)
                                .foregroundStyle(SearchEditsPalette.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(
                                SearchEditsPalette.surface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                        } else if mapViewModel.mapCandidates.isEmpty {
                            Text(
                                mapViewModel.mapSearchNeedsLocationHint
                                    ? localized(
                                        "Locate yourself or add a city to search this area.",
                                        "請先定位或加上城市，才能搜尋這個區域。",
                                        "请先定位或加上城市，才能搜索这个区域。",
                                        "このエリアを検索するには、現在地を取得するか都市名を追加してください。",
                                        "이 지역을 검색하려면 현재 위치를 확인하거나 도시 이름을 추가해 주세요."
                                    )
                                    : localized(
                                        "No map results. Try a place name and city.",
                                        "沒有地圖結果，試試地點名稱加城市。",
                                        "没有地图结果，试试地点名称加城市。",
                                        "マップの結果が見つかりません。場所名と都市名を入れてみてください。",
                                        "지도 검색 결과가 없습니다. 장소 이름과 도시를 함께 입력해 보세요."
                                    )
                            )
                            .font(.subheadline)
                            .foregroundStyle(SearchEditsPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                        } else {
                            let savedIndex = mapViewModel.savedPlaceLookupIndex
                            ForEach(mapViewModel.mapCandidates) { candidate in
                                let existingPlace = savedIndex.firstMatch(for: candidate.asMatchingPlace())
                                let isSaved = existingPlace != nil
                                Button {
                                    SaveHaptics.tap()
                                    isFocused = false
                                    if let existingPlace {
                                        onOpenPlace(existingPlace)
                                    } else {
                                        onOpenCandidate(candidate)
                                    }
                                } label: {
                                    resultRow(
                                        candidate.title,
                                        detail: candidate.subtitle,
                                        state: isSaved
                                            ? localized("Saved", "已收藏", "已收藏", "保存済み", "저장됨")
                                            : localized("Not saved", "未儲存", "未保存", "未保存", "미저장"),
                                        isSaved: isSaved
                                    )
                                }
                                .savvyPressFeedback()
                                .accessibilityIdentifier("map.search.candidate.\(candidate.id)")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(SearchEditsPalette.canvas)
        .foregroundStyle(SearchEditsPalette.ink)
        .tint(SearchEditsPalette.ink)
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.search.root")
        .onAppear {
            guard !hasAppliedInitialFocus else { return }
            hasAppliedInitialFocus = true
            isFocused = focusesSearch
        }
        .task(id: searchRequestID) {
            let activeQuery = SaveMapSearchQueryPolicy.normalizedQuery(submittedQuery)
            guard !activeQuery.isEmpty else { return }
            await mapViewModel.searchMapPlaces(
                activeQuery,
                preservesExactSearchClue: preservesExactSearchClue
            )
        }
    }

    private var searchHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SearchEditsPalette.muted)
                        .accessibilityHidden(true)

                    TextField(
                        "",
                        text: $query,
                        prompt: Text(localized(
                            "Search places",
                            "搜尋地點",
                            "搜索地点",
                            "場所を検索",
                            "장소 검색"
                        ))
                        .foregroundStyle(SearchEditsPalette.muted)
                    )
                    .font(.body)
                    .foregroundStyle(SearchEditsPalette.ink)
                    .tint(SearchEditsPalette.ink)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .onSubmit(submit)
                    .accessibilityIdentifier("map.search.input")

                    if !query.isEmpty {
                        Button(action: clearQueryForRetry) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(SearchEditsPalette.muted)
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(localized(
                            "Clear search",
                            "清除搜尋",
                            "清除搜索",
                            "検索をクリア",
                            "검색어 지우기"
                        ))
                        .accessibilityIdentifier("map.search.clear")
                    }

                    Button(action: submit) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(trimmedQuery.isEmpty ? SearchEditsPalette.muted : Color.white)
                            .frame(width: 30, height: 30)
                            .background(
                                trimmedQuery.isEmpty ? SearchEditsPalette.activePill : SearchEditsPalette.ink,
                                in: Circle()
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedQuery.isEmpty)
                    .accessibilityLabel(localized(
                        "Search map",
                        "搜尋地圖",
                        "搜索地图",
                        "マップを検索",
                        "지도 검색"
                    ))
                    .accessibilityIdentifier("map.search.submit")
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(minHeight: 46)
                .background(SearchEditsPalette.surface, in: Capsule())
                .overlay(Capsule().stroke(SearchEditsPalette.hairline, lineWidth: 0.75))

                Button {
                    SaveHaptics.tap()
                    isFocused = false
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(SearchEditsPalette.ink)
                        .frame(width: 36, height: 36)
                        .background(SearchEditsPalette.surface, in: Circle())
                        .overlay(Circle().stroke(SearchEditsPalette.hairline, lineWidth: 0.75))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(localized(
                    "Close search",
                    "關閉搜尋",
                    "关闭搜索",
                    "検索を閉じる",
                    "검색 닫기"
                ))
                .accessibilityIdentifier("map.search.close")
            }

            if preservesExactSearchClue {
                HStack(spacing: 10) {
                    Text(localized(
                        "Not the right match? Search the exact place name.",
                        "結果不對？輸入正確店名重新搜尋。",
                        "结果不对？输入正确店名重新搜索。",
                        "違う場所ですか？正確な店名で再検索できます。",
                        "원하는 장소가 아닌가요? 정확한 장소 이름으로 다시 검색해 보세요."
                    ))
                    .font(.footnote)
                    .foregroundStyle(SearchEditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    if !query.isEmpty {
                        Button(action: clearQueryForRetry) {
                            Text(localized(
                                "Clear & retype",
                                "清除重搜",
                                "清除重搜",
                                "クリアして再入力",
                                "지우고 다시 검색"
                            ))
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(SearchEditsPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(SearchEditsPalette.surface, in: Capsule())
                            .overlay(Capsule().stroke(SearchEditsPalette.hairline, lineWidth: 0.75))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("map.search.clearAndRetype")
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
        .padding(.horizontal, 16)
        .background(SearchEditsPalette.canvas)
    }

    private func clearQueryForRetry() {
        SaveHaptics.tap()
        query = ""
        submittedQuery = ""
        searchRequestID = UUID()
        mapViewModel.clearMapSearchResults(preservesExactSearchClue: preservesExactSearchClue)
        isFocused = true
    }

    private func submit() {
        let text = trimmedQuery
        guard !text.isEmpty else { return }
        SaveHaptics.tap()
        isFocused = false
        submittedQuery = text
        searchRequestID = UUID()
    }

    private func resultRow(_ title: String, detail: String, state: String, isSaved: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isSaved ? "checkmark" : "mappin")
                .font(.system(size: isSaved ? 14 : 15, weight: .semibold))
                .foregroundStyle(isSaved ? Color.white : SearchEditsPalette.ink)
                .frame(width: 36, height: 36)
                .background(
                    isSaved ? SearchEditsPalette.ink : SearchEditsPalette.canvas,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isSaved ? SearchEditsPalette.ink : SearchEditsPalette.hairline, lineWidth: 0.75)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SearchEditsPalette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(SearchEditsPalette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text(state)
                    .font(.caption2.weight(isSaved ? .semibold : .medium))
                    .foregroundStyle(isSaved ? SearchEditsPalette.ink : SearchEditsPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SearchEditsPalette.muted.opacity(0.75))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(
            SearchEditsPalette.surface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(SearchEditsPalette.hairline, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func localized(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        languageSettings.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

enum SaveDoodleMapPeekOpen {
    enum Outcome: Equatable {
        case openStamp(UUID)
        case resolvedStamp(UUID)
        case stayOnSearch
    }

    @MainActor
    static func perform(
        place: Place,
        mapViewModel: MapViewModel,
        isExactSearchSessionActive: Bool,
        exactSearchClueID: UUID?,
        restoreResolution: () -> Void,
        isCurrentRequest: () -> Bool
    ) async -> Outcome {
        guard isCurrentRequest() else { return .stayOnSearch }
        restoreResolution()
        let shouldResolve = isExactSearchSessionActive
            || mapViewModel.hasActiveExactSearchResolution
            || exactSearchClueID != nil
        guard shouldResolve else { return .openStamp(place.id) }
        if let exactSearchClueID,
           let activeID = mapViewModel.activeExactSearchClueID,
           activeID != exactSearchClueID {
            return .stayOnSearch
        }
        let resolved = await mapViewModel.chooseSavedStampFromExactSearch(place)
        guard isCurrentRequest() else { return .stayOnSearch }
        if let resolved {
            return .resolvedStamp(resolved.id)
        }
        return .stayOnSearch
    }
}
