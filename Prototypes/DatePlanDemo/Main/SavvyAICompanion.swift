#if SAVVY_MAIN_APP
import SwiftUI

enum SavvyAIMode: String, CaseIterable, Identifiable {
    case explore = "Explore", date = "Date", foodie = "Foodie", planner = "Planner"
    var id: String { rawValue }

    func shifted(_ step: Int) -> Self {
        let modes = Self.allCases
        let index = modes.firstIndex(of: self) ?? 0
        return modes[(index + step % modes.count + modes.count) % modes.count]
    }

    var tint: Color {
        switch self {
        case .explore: Color(hex: "6AC4FC")
        case .date: Color(hex: "FF8198")
        case .foodie: Color(hex: "FFB66C")
        case .planner: Color(hex: "968BFA")
        }
    }

    func prompt(_ language: AppLanguage, hasPlaces: Bool) -> String {
        switch self {
        case .explore where !hasPlaces:
            return language.localized(english: "Help me discover a neighborhood. Ask me which city first.",
                traditionalChinese: "我想探索新街區，先問我想去哪座城市。", simplifiedChinese: "我想探索新街区，先问我想去哪座城市。",
                japanese: "街歩きがしたい。まず行きたい都市を聞いて。", korean: "동네를 탐색하고 싶어요. 먼저 도시를 물어봐 줘.")
        case .explore:
            return language.localized(english: "Pick three of my saves for a weekend walk.",
                traditionalChinese: "從我的收藏挑三站，排一趟週末散步。", simplifiedChinese: "从我的收藏挑三站，安排周末散步。",
                japanese: "保存した場所から週末の散歩に合う3か所を選んで。", korean: "저장한 장소 세 곳으로 주말 산책 코스를 짜 줘.")
        case .date:
            return language.localized(english: "Plan a relaxed date with coffee and a walk.",
                traditionalChinese: "幫我安排一場喝咖啡、散步的午後約會。", simplifiedChinese: "帮我安排一场喝咖啡、散步的午后约会。",
                japanese: "カフェと散歩を楽しむ午後のデートを考えて。", korean: "커피와 산책을 즐길 오후 데이트를 짜 줘.")
        case .foodie:
            return language.localized(english: "Find a lunch spot and a dessert nearby.",
                traditionalChinese: "幫我挑一家午餐，再找附近的甜點。", simplifiedChinese: "帮我挑一家午餐，再找附近的甜点。",
                japanese: "ランチと近くのデザートのお店を教えて。", korean: "점심과 근처 디저트 가게를 추천해 줘.")
        case .planner:
            return language.localized(english: "Plan a half day with short walks between stops.",
                traditionalChinese: "幫我排半日行程，每站之間走路就能到。", simplifiedChinese: "帮我排半日行程，每站之间步行可达。",
                japanese: "徒歩で回れる半日コースを組んで。", korean: "걸어서 둘러볼 수 있는 반나절 코스를 짜 줘.")
        }
    }
}

struct SavvyAISky: View {
    let mode: SavvyAIMode
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { bounds in
            let height = compact ? min(bounds.size.height, 230) : bounds.size.height * 0.58
            ZStack {
                LinearGradient(stops: [
                    .init(color: mode.tint.opacity(0.56), location: 0),
                    .init(color: mode.tint, location: 0.32),
                    .init(color: mode.tint.opacity(0.86), location: 0.54),
                    .init(color: .white, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || phase != .active)) { clock in
                    let time = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        for i in 0..<46 {
                            let x = Double((i * 83 + 13) % 101) / 101 * size.width
                            let y = Double((i * 47 + 5) % 89) / 110 * size.height
                            let wave = sin(time * 1.7 + Double(i))
                            let radius = (i.isMultiple(of: 5) ? 2.9 : 1.1) + wave * 0.5
                            context.opacity = 0.55 + wave * 0.4
                            let rect = CGRect(x: x, y: y + wave * 4, width: radius, height: radius)
                            context.fill(Path(ellipseIn: rect), with: .color(.white))
                            if i.isMultiple(of: 5) {
                                context.fill(Path(ellipseIn: rect.insetBy(dx: -radius, dy: radius * 0.32)), with: .color(.white))
                                context.fill(Path(ellipseIn: rect.insetBy(dx: radius * 0.32, dy: -radius)), with: .color(.white))
                            }
                        }
                    }
                }
            }
            .frame(height: height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: mode)
            .animation(reduceMotion ? nil : .smooth(duration: 0.55), value: compact)
        }
        .background(.white)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SavvyAIWelcome: View {
    @Binding var mode: SavvyAIMode
    let prompt: String
    let namespace: Namespace.ID
    let onAsk: () -> Void
    let onClose: () -> Void
    let onHistory: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.scenePhase) private var phase
    @State private var floating = false
    @State private var reverse = false

    var body: some View {
        GeometryReader { bounds in
            let height = bounds.size.height
            let diameter = min(156, max(64, height * 0.235))
            ZStack(alignment: .top) {
                HStack {
                    Button(action: onClose) {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(language.localized(english: "Close", traditionalChinese: "關閉", simplifiedChinese: "关闭", japanese: "閉じる", korean: "닫기"))
                    .accessibilityIdentifier("live.searchAI.close")
                    Spacer()
                    if let onHistory {
                        Button(action: onHistory) {
                            Image(systemName: "clock.arrow.circlepath").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(language.localized(english: "History", traditionalChinese: "歷史對話", simplifiedChinese: "历史对话", japanese: "履歴", korean: "기록"))
                        .accessibilityIdentifier("live.searchAI.history")
                    }
                }
                .font(.headline)
                .padding(16)
                SavvyAIAvatar(size: diameter, mood: .listening, interactive: true)
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.23), lineWidth: 2)
                            .overlay(alignment: .topTrailing) {
                                if mode == .date {
                                    Image(systemName: "heart.fill").font(.title).foregroundStyle(.white).rotationEffect(.degrees(15))
                                }
                            }
                            .overlay {
                                if mode == .planner {
                                    HStack(spacing: 0) {
                                        Circle().strokeBorder(lineWidth: diameter * 0.024)
                                        Rectangle().frame(width: diameter * 0.07, height: diameter * 0.024)
                                        Circle().strokeBorder(lineWidth: diameter * 0.024)
                                    }.foregroundStyle(.white.opacity(0.7)).frame(width: diameter * 0.77)
                                } else if mode == .foodie {
                                    UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20)
                                        .fill(Color(hex: "FFB183")).frame(width: diameter * 0.19, height: diameter * 0.09)
                                        .overlay(alignment: .top) { Rectangle().fill(.white).frame(height: diameter * 0.026) }
                                        .offset(y: diameter * 0.245)
                                }
                            }
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.15), radius: 14, y: 10)
                    .accessibilityLabel("Savvy AI")
                    .accessibilityIdentifier("live.searchAI.companion")
                    .offset(y: floating ? -6 : 4)
                    .id(mode)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(y: reverse ? -65 : 65).combined(with: .scale(scale: 0.45)).combined(with: .opacity),
                        removal: .offset(y: reverse ? 46 : -46).combined(with: .scale(scale: 0.6)).combined(with: .opacity)))
                    .matchedGeometryEffect(id: "assistant", in: namespace)
                    .position(x: bounds.size.width / 2, y: height * 0.29)
                HStack(spacing: 10) {
                    ScrollView {
                        Button(action: onAsk) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(language.localized(english: "Where to?", traditionalChinese: "今天想去哪？", simplifiedChinese: "今天想去哪？",
                                    japanese: "どこに行く？", korean: "어디로 갈까요?"))
                                    .font(.largeTitle.bold()).tracking(-1).multilineTextAlignment(.leading)
                                Text(prompt).font(.body).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("live.searchAI.modePrompt")
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.center)
                    .padding(.leading, 22)
                    wheel
                        .scaleEffect(min(1, height * 0.58 / 210), anchor: .trailing)
                }
                .frame(height: min(252, height * 0.48))
                .position(x: bounds.size.width / 2, y: height * 0.751)
            }
        }
        .foregroundStyle(EditsPalette.ink)
        .task(id: !reduceMotion && phase == .active) {
            guard !reduceMotion, phase == .active else { floating = false; return }
            withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { floating = true }
        }
    }

    private var wheel: some View {
        VStack(spacing: 0) {
            ForEach([mode.shifted(-1), mode, mode.shifted(1)]) { item in
                Button { select(item) } label: {
                    VStack(spacing: 6) {
                        SavvyAIAvatarFace(size: 21, expression: .rest)
                            .padding(3).background(item.tint, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(mode == item ? 0.35 : 0), lineWidth: 3))
                        Text(item.rawValue).font(.system(size: 10, weight: .medium))
                    }
                    .opacity(item == mode ? 1 : 0.72)
                    .frame(width: 58, height: 62)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
                .accessibilityIdentifier("live.searchAI.mode." + item.rawValue)
            }
        }
        .padding(.vertical, 12)
        .foregroundStyle(.white)
        .background(Color(hex: "101011"), in: UnevenRoundedRectangle(topLeadingRadius: 27, bottomLeadingRadius: 27))
        .clipped()
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.height) > abs(value.translation.width) else { return }
            select(mode.shifted(value.translation.height < 0 ? 1 : -1))
        })
    }

    private func select(_ next: SavvyAIMode) {
        guard next != mode else { return }
        SaveHaptics.tap()
        reverse = next == mode.shifted(-1)
        withAnimation(reduceMotion ? nil : .spring(duration: 0.48, bounce: 0.18)) { mode = next }
    }
}

struct SavvyAIAnchor: ViewModifier {
    let space: Namespace.ID?

    @ViewBuilder func body(content: Content) -> some View {
        if let space {
            content.matchedGeometryEffect(id: "assistant", in: space)
        } else {
            content
        }
    }
}

struct SavvyAIPhotoFan: View {
    let places: [Place]
    let onOpen: (Place) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        HStack(spacing: -16) {
            ForEach(Array(places.prefix(3).enumerated()), id: \.element.id) { index, place in
                Button { onOpen(place) } label: {
                    LiveSavedPlaceCover(place: place)
                        .frame(width: 94, height: 118)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place.name)
                .rotationEffect(.degrees(Double(index - 1) * 5))
                .zIndex(index == 1 ? 1 : 0)
                .scaleEffect(x: 1, y: revealed || reduceMotion ? 1 : 0.04, anchor: .bottom)
                .opacity(revealed || reduceMotion ? 1 : 0)
                .animation(reduceMotion ? nil : .spring(duration: 0.58, bounce: 0.12).delay(Double(index) * 0.15), value: revealed)
            }
        }
        .padding(8)
        .onAppear { revealed = true }
    }
}

struct SavvyAIDayRoute: Identifiable {
    let id = UUID()
    let places: [Place]

    static func matches(_ turn: LiveUnifiedSearchChatTurn, in saved: [UUID: Place]) -> [Place] {
        guard turn.role == .assistant, !turn.isError, !turn.isDailyAILimitReached else { return [] }
        var seen = Set<UUID>()
        return turn.matchedPlaceIDs.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return saved[id]
        }
    }

    var stops: [TripPlanPersistableStop] {
        places.enumerated().map { index, place in
            TripPlanPersistableStop(placeID: place.id, placeName: place.name, day: 1, orderIndex: index,
                                    startTime: nil, duration: nil, note: nil)
        }
    }
}

struct SavvyAITripReview: View {
    let route: SavvyAIDayRoute
    let mode: SavvyAIMode
    @ObservedObject var store: TripPackStore
    let canSave: ([UUID]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saved: Trip?
    @State private var saving = false
    @State private var failed = false
    @State private var showDetails = false

    private var name: String {
        guard let first = route.places.first, let last = route.places.last else { return "Savvy" }
        return String(first.name.prefix(24)) + " → " + String(last.name.prefix(24))
    }

    var body: some View {
        let title = language.localized(english: "Day trip", traditionalChinese: "一日行程", simplifiedChinese: "一日行程", japanese: "日帰りプラン", korean: "당일 코스")
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).background(.white.opacity(0.5), in: Circle())
                }
                .accessibilityLabel(language.localized(english: "Close", traditionalChinese: "關閉", simplifiedChinese: "关闭", japanese: "閉じる", korean: "닫기"))
                .disabled(saving)
            }
            SavvyAIAvatar(size: 122, mood: saving ? .thinking : saved == nil ? .listening : .happy)
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: saved != nil && !reduceMotion) { face, lift in
                    face.offset(y: lift)
                } keyframes: { _ in
                    CubicKeyframe(-36, duration: 0.22)
                    CubicKeyframe(4, duration: 0.21)
                    CubicKeyframe(-16, duration: 0.15)
                    SpringKeyframe(0, duration: 0.30, spring: .bouncy)
                }
                .offset(y: saving && !reduceMotion ? 34 : 0)
                .animation(reduceMotion ? nil : .spring(duration: 0.72, bounce: 0.28), value: saving)
            if saving {
                ProgressView().padding(.top, 54)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        if saved != nil {
                            Image(systemName: "checkmark.circle.fill").font(.largeTitle)
                            Text(language.localized(english: "Trip saved", traditionalChinese: "行程已儲存", simplifiedChinese: "行程已保存", japanese: "プランを保存しました", korean: "일정을 저장했어요"))
                                .font(.largeTitle.bold())
                        } else {
                            Text(title).font(.largeTitle.bold())
                            Text(language.localized(english: "Only these saved places will be added, in this order. Other suggestions are excluded.",
                                traditionalChinese: "只會依序加入下列已收藏地點，不含其他推薦。",
                                simplifiedChinese: "只会依次加入下列已收藏地点，不含其他推荐。",
                                japanese: "下の保存済みスポットだけをこの順番で追加します。", korean: "아래 저장된 장소만 이 순서대로 추가합니다."))
                                .font(.subheadline)
                        }
                        if saved == nil || showDetails {
                            ForEach(Array(route.places.enumerated()), id: \.element.id) { i, place in
                                HStack {
                                    Text(String(i + 1)).monospacedDigit()
                                    LiveSavedPlaceCover(place: place)
                                        .frame(width: 50, height: 50).clipShape(.rect(cornerRadius: 12))
                                    Text(place.name).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            Text(name).font(.headline)
                            Label(String(route.places.count), systemImage: "mappin.and.ellipse")
                                .font(.title.bold()).contentTransition(.numericText())
                        }
                        if failed {
                            Text(language.localized(english: "Couldn’t save. Check your places and try again.", traditionalChinese: "儲存失敗，請確認地點後重試。", simplifiedChinese: "保存失败，请确认地点后重试。", japanese: "保存できません。場所を確認してください。", korean: "저장하지 못했어요. 장소를 확인하세요."))
                                .foregroundStyle(Color.saveError)
                        }
                    }
                    .padding(.vertical)
                }
                HStack {
                    if saved == nil {
                        Button { save() } label: {
                            Text(language.localized(english: "Save trip", traditionalChinese: "儲存行程", simplifiedChinese: "保存行程", japanese: "旅行を保存", korean: "일정 저장"))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(mode.tint.opacity(0.8), in: Capsule())
                        }
                        .disabled(store.isSaving || store.isLoading)
                        .accessibilityIdentifier("live.searchAI.saveTrip")
                    } else if !showDetails {
                        Button { showDetails = true } label: {
                            Text(language.localized(english: "View trip", traditionalChinese: "查看行程", simplifiedChinese: "查看行程", japanese: "プランを見る", korean: "일정 보기"))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(mode.tint.opacity(0.8), in: Capsule())
                        }
                    }
                    Button { dismiss() } label: {
                        Text(language.localized(english: "Back to chat", traditionalChinese: "回到對話", simplifiedChinese: "回到对话", japanese: "チャットに戻る", korean: "채팅으로 돌아가기"))
                            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 46)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                }
                .font(.subheadline.bold())
            }
        }
        .padding(20)
        .foregroundStyle(EditsPalette.ink)
        .background(SavvyAISky(mode: mode, compact: false))
        .interactiveDismissDisabled(saving)
        .animation(reduceMotion ? nil : .smooth(duration: 0.34), value: saving)
    }

    private func save() {
        guard !saving, saved == nil, !store.isLoading, !store.isSaving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            let ids = route.places.map(\.id)
            guard canSave(ids) else { failed = true; return }
            let result = await store.createTrip(fromPlanNamed: name, city: "", stops: route.stops)
            guard canSave(ids) else { dismiss(); return }
            saved = result
            failed = result == nil
        }
    }
}

struct SavvyAITrips: View {
    @ObservedObject var store: TripPackStore
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let title = language.localized(english: "My trips", traditionalChinese: "我的行程", simplifiedChinese: "我的行程", japanese: "旅行プラン", korean: "내 일정")
        NavigationStack {
            List(store.trips) { trip in
                NavigationLink(trip.name) {
                    List(trip.places) { stop in
                        Text(stop.placeName)
                    }.navigationTitle(trip.name)
                }
            }
            .overlay {
                if store.isLoading { ProgressView() }
                else if let message = store.errorMessage, store.trips.isEmpty {
                    ContentUnavailableView(title, systemImage: "exclamationmark.triangle", description: Text(message))
                } else if store.trips.isEmpty {
                    ContentUnavailableView(title, systemImage: "bookmark", description: Text(language.localized(
                        english: "No trips to show.", traditionalChinese: "目前沒有可顯示的行程。", simplifiedChinese: "目前没有可显示的行程。",
                        japanese: "表示できるプランはありません。", korean: "표시할 일정이 없어요.")))
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
    }
}
#endif
