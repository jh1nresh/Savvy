#if SAVVY_MAIN_APP
import MapKit
import SwiftUI
import UIKit

struct SavedPlaceRemovalConfirmation: ViewModifier {
    let name: String
    @Binding var isPresented: Bool
    let onConfirm: () -> Void
    @Environment(\.appLanguageSettings) private var language

    func body(content: Content) -> some View {
        let copy = language.localized(english:traditionalChinese:simplifiedChinese:japanese:korean:)
        return content
            .confirmationDialog(
                copy("Remove \(name)?", "從收藏移除「\(name)」？", "从收藏移除“\(name)”？", "「\(name)」を保存から削除しますか？", "'\(name)'을(를) 저장 목록에서 삭제할까요?"),
                isPresented: $isPresented,
                titleVisibility: .visible
            ) {
                Button(copy("Remove from Saved", "取消收藏", "取消收藏", "保存から削除", "저장 취소"), role: .destructive) {
                    SaveHaptics.warning()
                    onConfirm()
                }
                Button(copy("Cancel", "取消", "取消", "キャンセル", "취소"), role: .cancel) {}
            } message: {
                Text(copy("This removes the saved place from your collection.", "這會將這個地點從你的收藏中移除。", "这会将该地点从你的收藏中移除。", "この場所を保存リストから削除します。", "저장한 목록에서 이 장소가 삭제됩니다."))
            }
    }
}

/// Presentation only. The owner supplies canonical save, directions and outing
/// actions; opening this view never saves a candidate or records a visit.
@MainActor
struct LivePlaceDetail: View {
    private enum ActiveChildSheet: String, Identifiable {
        case nativeCard
        case edit
        case editNote
        case addToList
        var id: String { rawValue }
    }

    let pin: LiveMapPlace
    let isSaving: Bool
    let saveError: String?
    let ownerSubject: String?
    let sessionGeneration: Int?
    let onSave: (() -> Void)?
    let onShowOnMap: (() -> Void)?
    let onDirections: () -> Void
    let onAddToOuting: (() -> Void)?
    let canAddToOuting: Bool
    let onClose: () -> Void
    let onChangeVisitStatus: ((PlaceStatus) -> Void)?
    let onSaveNote: ((String?) async throws -> Void)?
    let onUpdatePlace: ((Place) async throws -> Void)?
    let onDeletePlace: (() async throws -> Void)?
    let editableLists: [SaveCollaborativeList]
    let onCreateList: ((String) -> SaveCollaborativeList)?
    let onAddPlaceToList: ((UUID) throws -> Void)?
    let publicVenue: LivePublicDiscoveryVenue?
    @ObservedObject private var consensusStore = CanonicalSocialConsensusStore.shared
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var information: LivePlaceInformationModel
    @StateObject private var websitePhoto: LiveBusinessWebsitePhotoModel
    @State private var activeChildSheet: ActiveChildSheet?
    @State private var taxiCardPresented = false
    @State private var deleteConfirmationPresented = false
    @State private var isDeleting = false
    @State private var actionError: String?
    @State private var currentStatus: PlaceStatus
    @State private var hydratedCover: LiveSavedPlacePhotoHydrator.HydratedCover?
    @State private var hydratedExtraPhotos: [(url: URL, requiresGoogleAttribution: Bool)] = []
    @State private var isHydratingCover = false
    @State private var failedPhotoItemIDs: Set<String> = []
    @State private var failedSourceImageURL: URL?
    @State private var fallbackHydrationGeneration = 0
    @State private var didTriggerBusinessPhotoFallback = false
    @ObservedObject private var hiddenPhotos = LiveHiddenPlacePhotoStore.shared
    @ObservedObject private var photoRelevance = LivePlacePhotoRelevanceEvaluator.shared
    @State private var galleryWidth: CGFloat = GooglePlacesPhotoSourceMarkMetrics.typicalContainerWidth
    @State private var resolvedShareURL: URL?

    init(pin: LiveMapPlace, isSaving: Bool, saveError: String?,
         ownerSubject: String? = nil, sessionGeneration: Int? = nil,
         informationModel: LivePlaceInformationModel? = nil, websitePhotoModel: LiveBusinessWebsitePhotoModel? = nil,
         publicVenue: LivePublicDiscoveryVenue? = nil,
         onSave: (() -> Void)?,
         onShowOnMap: (() -> Void)? = nil, onDirections: @escaping () -> Void, onAddToOuting: (() -> Void)?,
         canAddToOuting: Bool, onClose: @escaping () -> Void,
         onChangeVisitStatus: ((PlaceStatus) -> Void)? = nil,
         onSaveNote: ((String?) async throws -> Void)? = nil,
         onUpdatePlace: ((Place) async throws -> Void)? = nil,
         onDeletePlace: (() async throws -> Void)? = nil,
         editableLists: [SaveCollaborativeList] = [],
         onCreateList: ((String) -> SaveCollaborativeList)? = nil,
         onAddPlaceToList: ((UUID) throws -> Void)? = nil) {
        self.pin = pin
        self.isSaving = isSaving
        self.saveError = saveError
        self.ownerSubject = ownerSubject
        self.sessionGeneration = sessionGeneration
        self.publicVenue = publicVenue
        _information = StateObject(wrappedValue: informationModel ?? LivePlaceInformationModel())
        _websitePhoto = StateObject(wrappedValue: websitePhotoModel ?? LiveBusinessWebsitePhotoModel())
        self.onSave = onSave
        self.onShowOnMap = onShowOnMap
        self.onDirections = onDirections
        self.onAddToOuting = onAddToOuting
        self.canAddToOuting = canAddToOuting
        self.onClose = onClose
        self.onChangeVisitStatus = onChangeVisitStatus
        self.onSaveNote = onSaveNote
        self.onUpdatePlace = onUpdatePlace
        self.onDeletePlace = onDeletePlace
        self.editableLists = editableLists
        self.onCreateList = onCreateList
        self.onAddPlaceToList = onAddPlaceToList
        _currentStatus = State(initialValue: pin.place.status)
        _resolvedShareURL = State(initialValue: LivePlaceShortLinkCache.shared.cachedURL(for: pin.place.id))
    }

    var body: some View {
        fallbackCard
            .task(id: pin.id) {
                async let infoTask: Void = loadInformation()
                async let shareTask: Void = prefetchShortShareURL()
                async let consensusTask: Void = consensusStore.fetchMatchIfNeeded(for: pin.place)
                _ = await (infoTask, shareTask, consensusTask)
            }
            .onChange(of: pin.id) { _, _ in
                currentStatus = pin.place.status
                resolvedShareURL = LivePlaceShortLinkCache.shared.cachedURL(for: pin.place.id)
                failedPhotoItemIDs = []
                failedSourceImageURL = nil
                fallbackHydrationGeneration = 0
                didTriggerBusinessPhotoFallback = false
            }
            .onChange(of: pin.place.status) { _, nextStatus in
                currentStatus = nextStatus
            }
            .onChange(of: pin.origin) { previousOrigin, nextOrigin in
                if previousOrigin != .saved && nextOrigin == .saved {
                    SaveHaptics.stamp()
                }
            }
            .onChange(of: saveError) { _, nextError in
                if let nextError, !nextError.isEmpty {
                    currentStatus = pin.place.status
                    SaveHaptics.warning()
                }
            }
            .onDisappear {
                information.cancel()
                websitePhoto.cancel()
            }
            .sheet(item: $activeChildSheet) { sheet in
                switch sheet {
                case .nativeCard:
                    if #available(iOS 18.0, *), let item = information.item {
                        LiveNativePlaceCard(item: item, onClose: { activeChildSheet = nil })
                            .presentationDetents([.large])
                    }
                case .edit:
                    if let onUpdatePlace {
                        LiveSavedPlaceEditorSheet(
                            place: pin.place,
                            onSave: onUpdatePlace
                        )
                        .environment(\.appLanguageSettings, language)
                    }
                case .editNote:
                    if canEditPersonalNote {
                        let needsHoursMigration = LivePlaceNotePersistence.needsOpeningHoursMigration(for: pin.place)
                        let canMigrateHours = onUpdatePlace != nil
                        LivePersonalNoteEditorSheet(
                            place: pin.place,
                            canMigrateOpeningHours: canMigrateHours,
                            onSaveNote: { combinedNote in
                                if let onUpdatePlace, (needsHoursMigration || onSaveNote == nil) {
                                    var updated = pin.place
                                    updated.openingHours = LivePlaceNotePersistence.effectiveOpeningHours(for: pin.place)
                                    updated.note = combinedNote
                                    try await onUpdatePlace(updated)
                                } else if let onSaveNote {
                                    try await onSaveNote(combinedNote)
                                }
                            }
                        )
                        .environment(\.appLanguageSettings, language)
                    }
                case .addToList:
                    if let onCreateList, let onAddPlaceToList {
                        LiveAddToSharedListSheet(
                            place: pin.place,
                            lists: editableLists,
                            onCreateList: onCreateList,
                            onAddToList: onAddPlaceToList
                        )
                        .environment(\.appLanguageSettings, language)
                    }
                }
            }
            .fullScreenCover(isPresented: $taxiCardPresented) {
                if let model = taxiCardModel {
                    LivePlaceTaxiCardSheet(model: model, onClose: { taxiCardPresented = false })
                }
            }
            .modifier(SavedPlaceRemovalConfirmation(
                name: displayIdentity.name, isPresented: $deleteConfirmationPresented, onConfirm: performDeletePlace
            ))
    }

    private func loadInformation() async {
        guard let ownerSubject, let sessionGeneration else { return }
        websitePhoto.cancel()
        await information.load(pin: pin, ownerSubject: ownerSubject, sessionGeneration: sessionGeneration)
        guard !Task.isCancelled else { return }
        if displayedPhoto.url != nil, failedSourceImageURL == nil { return }
        await websitePhoto.load(website: information.item?.url, ownerSubject: ownerSubject, generation: sessionGeneration)
    }

    private func prefetchShortShareURL() async {
        let placeID = pin.place.id
        if let cached = LivePlaceShortLinkCache.shared.cachedURL(for: placeID) {
            resolvedShareURL = cached
            return
        }
        guard let owner = ownerSubject?.trimmingCharacters(in: .whitespacesAndNewlines),
              !owner.isEmpty,
              owner != "component-fixture",
              owner != "public-probe",
              sessionGeneration != nil else { return }
        let url = await LivePlaceShortLinkResolver.resolve(
            for: pin.place,
            isSaved: pin.origin == .saved
        )
        guard !Task.isCancelled, pin.place.id == placeID, let url else { return }
        resolvedShareURL = url
    }

    private var fallbackCard: some View {
        let shareTarget = LivePlaceShortLinkResolver.shareTarget(
            for: pin.place,
            resolvedURL: resolvedShareURL,
            displayName: displayIdentity.name,
            displayAddress: displayIdentity.address
        )
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    identity
                    actions
                    if !fulfillment.recommendedDishes.isEmpty {
                        recommendedDishesStrip(fulfillment.recommendedDishes)
                    }
                    businessPhotos
                    if pin.origin == .saved {
                        visitStatusSection
                    } else if let saveError, !saveError.isEmpty {
                        Label(saveError, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Color.saveError)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("live.place.saveError")
                    }
                    if let guide = guideSummary {
                        guideCard(guide)
                    }
                    if pin.origin == .saved {
                        personalNoteSection
                    }
                    if let summary = socialSummary {
                        fromSocialCard(summary)
                    }
                    if let consensus = resolvedConsensus {
                        UnbiasedConsensusSection(
                            resolved: consensus,
                            style: .liveCard,
                            clientSurface: pin.origin == .saved ? .iosSaved : .iosMap
                        )
                    }
                    infoCard
                    if let creator = LiveCreatorCatalog.shared.match(pin.place) {
                        LiveCreatorSourceSection(entry: creator)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EditsPalette.canvas)
            .foregroundStyle(EditsPalette.ink).tint(EditsPalette.ink)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(EditsPalette.canvas, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    switch shareTarget {
                    case .url(let shareURL, let subject):
                        ShareLink(item: shareURL, subject: Text(subject)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .accessibilityLabel(copy("Share place", "分享地點連結", "分享地点链接", "場所を共有", "장소 공유"))
                        .accessibilityIdentifier("live.place.share")
                    case .plainText(let shareText, let subject):
                        ShareLink(item: shareText, subject: Text(subject)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .accessibilityLabel(copy("Share place", "分享地點連結", "分享地点链接", "場所を共有", "장소 공유"))
                        .accessibilityIdentifier("live.place.share")
                    }
                    Button(copy("Done", "完成", "完成", "完了", "완료"), action: onClose)
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityIdentifier("live.place.close")
                }
            }
        }
        .preferredColorScheme(.light)
    }

    private var taxiCardModel: LivePlaceTaxiCardModel? {
        LivePlaceTaxiCardModel.make(name: displayIdentity.name, address: displayIdentity.address, language: language.language)
    }

    private var socialSummary: LivePlaceSocialSummary? {
        LivePlaceSocialSummary.build(pin: pin, publicVenue: publicVenue, language: language.language)
    }

    private var guideSummary: LivePlaceGuideSummary? {
        LivePlaceGuideSummary.build(place: pin.place, language: language.language)
    }

    private var fulfillment: LivePlaceFulfillmentModel {
        LivePlaceFulfillmentModel.build(for: pin.place, language: language.language)
    }

    private var canEditPersonalNote: Bool {
        onSaveNote != nil || onUpdatePlace != nil
    }

    private var resolvedConsensus: ResolvedPlaceConsensus? {
        consensusStore.resolve(for: pin.place)
    }

    private var visitStatusSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    visitButton(.wantToGo)
                    visitButton(.visited)
                }
            } else {
                HStack(spacing: 10) {
                    visitButton(.wantToGo)
                    visitButton(.visited)
                }
            }
            if let errorMessage = actionError ?? saveError, !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.saveError)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("live.place.saveError")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.place.visitStatus")
    }

    private func guideCard(_ guide: LivePlaceGuideSummary) -> some View {
        let alreadyShownDishes = Set(fulfillment.recommendedDishes.map { $0.lowercased() })
        let remainingMustOrder = guide.mustOrder.filter { !alreadyShownDishes.contains($0.lowercased()) }
        return Group {
            if !remainingMustOrder.isEmpty || !guide.highlights.isEmpty || !guide.tips.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(EditsPalette.ink)
                        Text(copy("Guide", "攻略", "攻略", "ガイド", "가이드"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                    }

                    if !remainingMustOrder.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("Must-order", "必點", "必点", "おすすめ", "추천 메뉴"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                            FlowLayout(spacing: 6) {
                                ForEach(remainingMustOrder, id: \.self) { item in
                                    Text(verbatim: item)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(EditsPalette.ink)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.white, in: Capsule())
                                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
                                }
                            }
                        }
                    }

                    if !guide.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            if !remainingMustOrder.isEmpty {
                                Text(copy("Highlights", "重點", "亮点", "ポイント", "핵심 포인트"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                            }
                            ForEach(guide.highlights, id: \.self) { item in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(EditsPalette.ink.opacity(0.6))
                                        .frame(width: 4, height: 4)
                                        .padding(.top, 7)
                                    Text(verbatim: item)
                                        .font(.subheadline)
                                        .foregroundStyle(EditsPalette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    if !guide.tips.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("Tips", "提醒", "贴士", "メモ・注意点", "팁"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                            ForEach(guide.tips, id: \.self) { tip in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(EditsPalette.muted)
                                        .frame(width: 4, height: 4)
                                        .padding(.top, 7)
                                    Text(verbatim: tip)
                                        .font(.subheadline)
                                        .foregroundStyle(EditsPalette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live.place.guide")
            }
        }
    }

    private func recommendedDishesStrip(_ dishes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "fork.knife")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                Text(copy("Recommended dishes", "必點推薦", "必点推荐", "おすすめメニュー", "추천 메뉴"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                Text("\(dishes.count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(EditsPalette.muted)
            }
            FlowLayout(spacing: 6) {
                ForEach(dishes, id: \.self) { dish in
                    Text(verbatim: dish)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.place.dishes")
    }

    @ViewBuilder
    private var personalNoteSection: some View {
        let splitNote = LivePlaceNotePersistence.split(rawNote: pin.place.note, sourceURL: pin.place.sourceUrl)
        let displayedNote = splitNote.personalNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !displayedNote.isEmpty || canEditPersonalNote {
            Button {
                guard canEditPersonalNote else { return }
                SaveHaptics.tap()
                activeChildSheet = .editNote
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: displayedNote.isEmpty ? "note.text.badge.plus" : "note.text")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(EditsPalette.muted)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(copy("Personal note", "個人備註", "个人备注", "個人メモ", "개인 메모"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                        Text(displayedNote.isEmpty
                             ? copy("Write a personal note…", "寫下你的個人備註…", "写下你的个人备注…", "個人メモを書く…", "개인 메모를 적어보세요…")
                             : displayedNote)
                            .font(.subheadline)
                            .foregroundStyle(displayedNote.isEmpty ? EditsPalette.muted : EditsPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    if canEditPersonalNote {
                        Image(systemName: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                            .padding(.top, 2)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
            }
            .savvyPressFeedback()
            .disabled(!canEditPersonalNote || isSaving || isDeleting)
            .accessibilityIdentifier("live.place.note")
        }
    }

    private func fromSocialCard(_ summary: LivePlaceSocialSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                Text(copy("From social", "社群怎麼說", "大家怎么说", "SNSの投稿", "소셜 반응"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                if summary.items.count > 1 {
                    Text(copy("\(summary.items.count) posts", "\(summary.items.count) 則分享", "\(summary.items.count) 条分享", "投稿 \(summary.items.count) 件", "게시물 \(summary.items.count)건"))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                }
            }

            ForEach(Array(summary.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider()
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Label(item.platformBadge, systemImage: item.platformSymbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
                        if let author = item.author, !author.isEmpty {
                            Text(author)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(EditsPalette.muted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        if let dateText = item.dateText, !dateText.isEmpty {
                            Text(dateText)
                                .font(.caption2)
                                .foregroundStyle(EditsPalette.muted)
                        }
                    }

                    if let excerpt = item.excerpt, !excerpt.isEmpty {
                        Text(verbatim: excerpt)
                            .font(.subheadline)
                            .foregroundStyle(EditsPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let url = item.sourceURL {
                        Link(destination: url) {
                            HStack(spacing: 6) {
                                Text(copy("Open original", "開啟原文", "打开原文", "元の投稿を開く", "원본 열기"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                Spacer(minLength: 8)
                                Text(url.host ?? "")
                                    .font(.caption)
                                    .foregroundStyle(EditsPalette.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .accessibilityIdentifier(index == 0 ? "live.place.sourceLink" : "live.place.social.link.\(index)")
                    }
                }
            }

            Divider()
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                Text(copy("Community notes coming soon", "Savvy 社群心得即將開放", "Savvy 社区心得即将开放", "Savvy コミュニティノートは近日公開", "Savvy 커뮤니티 노트 곧 공개 예정"))
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
            }
            .accessibilityIdentifier("live.place.social.communitySlot")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.place.fromSocial")
    }

    private func handleVisitStatusToggle(_ status: PlaceStatus) {
        guard !isSaving, currentStatus != status, let onChangeVisitStatus else { return }
        SaveHaptics.select()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            currentStatus = status
        }
        onChangeVisitStatus(status)
    }

    private var infoCard: some View {
        let cleanAddress = displayIdentity.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let hours = LivePlaceNotePersistence.effectiveOpeningHours(for: pin.place)
        let phone = information.item?.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
        let website: URL? = {
            guard let url = information.item?.url,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil, url.password == nil else { return nil }
            return url
        }()
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(copy("Address", "地址", "地址", "住所", "주소"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
                Text(verbatim: cleanAddress.isEmpty ? copy("Address unavailable", "尚無地址", "暂无地址", "住所なし", "주소 정보 없음") : LivePlaceAddress.display(cleanAddress))
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let hours, !hours.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy("Hours", "營業時間", "营业时间", "営業時間", "영업시간"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.muted)
                    Text(hours)
                        .font(.subheadline)
                        .foregroundStyle(EditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let phone, !phone.isEmpty {
                Divider()
                Label(phone, systemImage: "phone")
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.ink)
                    .textSelection(.enabled)
            }
            if let website {
                Divider()
                Link(destination: website) {
                    HStack {
                        Label(website.host ?? copy("Website", "店家網站", "店家官网", "公式サイト", "웹사이트"), systemImage: "globe")
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(EditsPalette.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            if let onShowOnMap, pin.place.isMapKitMappable {
                Divider()
                Button(action: onShowOnMap) {
                    Label(copy("Show on map", "在地圖顯示", "在地图上显示", "地図で表示", "지도에서 보기"), systemImage: "map")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("live.place.map")
            }
            if #available(iOS 18.0, *), information.item != nil {
                Divider()
                Button { activeChildSheet = .nativeCard } label: {
                    HStack {
                        Label(copy("More in Apple Maps", "Apple Maps 詳細資訊", "Apple Maps 详细信息", "Apple マップで詳細を見る", "Apple 지도에서 더 보기"), systemImage: "info.circle")
                            .font(.subheadline)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(EditsPalette.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("live.place.appleDetails")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: displayIdentity.name)
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Label(pin.place.category.displayName(language: language.language), systemImage: pin.place.category.iconName)
                    .lineLimit(1)
                if let rating = pin.place.googleRating ?? pin.place.rating, rating > 0 {
                    Text("·")
                    Image(systemName: "star.fill").font(.caption2.weight(.semibold))
                    Text(String(format: "%.1f", rating)).monospacedDigit()
                }
                if let price = pin.place.priceRange?.trimmingCharacters(in: .whitespacesAndNewlines), !price.isEmpty {
                    Text("·")
                    Text(price)
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(EditsPalette.muted)
            .lineLimit(1)
            .accessibilityIdentifier("live.place.source")

            if let openNow = fulfillment.isOpenNow {
                HStack(spacing: 6) {
                    Circle()
                        .fill(openNow ? EditsPalette.ink : EditsPalette.muted.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(openNow
                         ? copy("Open now", "營業中", "营业中", "営業中", "영업 중")
                         : copy("Closed", "休息中", "休息中", "営業時間外", "영업 종료"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(openNow ? EditsPalette.ink : EditsPalette.muted)
                    if openNow, let closing = fulfillment.closingLabel {
                        Text("·")
                            .foregroundStyle(EditsPalette.muted)
                        Text(closing)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                    }
                }
                .lineLimit(1)
                .accessibilityIdentifier("live.place.hoursStatus")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var displayIdentity: (name: String, address: String) {
        // Only present a reviewed branch's display identity for search results.
        // Saved user titles, provider fields and navigation coordinates remain intact.
        if pin.origin == .search, let creator = LiveCreatorCatalog.shared.match(pin.place) {
            return (creator.name, creator.address)
        }
        return (pin.place.name, pin.place.address)
    }

    @ViewBuilder
    private var actions: some View {
        let phoneURL: URL? = {
            guard let raw = information.item?.phoneNumber else { return nil }
            let digits = raw.filter { $0.isNumber || $0 == "+" }
            return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
        }()
        let webURL: URL? = {
            guard let url = information.item?.url,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil, url.password == nil else { return nil }
            return url
        }()
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                directionsAction
                if let bookingURL = fulfillment.bookingURL {
                    bookingFulfillmentLink(url: bookingURL, providerName: fulfillment.bookingProviderName)
                }
                if pin.origin == .saved, onChangeVisitStatus != nil {
                    quickCheckInAction
                }
                if let googleMapsURL = fulfillment.googleMapsURL {
                    googleMapsFulfillmentLink(url: googleMapsURL)
                }
                if taxiCardModel != nil { showDriverAction }
                primaryAction
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.place.fulfillmentBar")
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    directionsAction
                    if taxiCardModel != nil { showDriverAction }
                    primaryAction
                }

                let hasSecondaryFulfillment = fulfillment.bookingURL != nil
                    || (pin.origin == .saved && onChangeVisitStatus != nil)
                    || fulfillment.googleMapsURL != nil
                    || phoneURL != nil
                    || webURL != nil

                if hasSecondaryFulfillment {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            if let bookingURL = fulfillment.bookingURL {
                                bookingFulfillmentLink(url: bookingURL, providerName: fulfillment.bookingProviderName)
                            }
                            if pin.origin == .saved, onChangeVisitStatus != nil {
                                quickCheckInAction
                            }
                            if let googleMapsURL = fulfillment.googleMapsURL {
                                googleMapsFulfillmentLink(url: googleMapsURL)
                            }
                            if let phoneURL {
                                Link(destination: phoneURL) {
                                    Label(copy("Call", "撥打電話", "拨打电话", "電話する", "전화 걸기"), systemImage: "phone.fill")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(EditsPalette.ink)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .background(EditsPalette.searchField, in: Capsule())
                                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                                }
                            }
                            if let webURL {
                                Link(destination: webURL) {
                                    Label(copy("Website", "開啟網站", "打开网站", "ウェブサイトを開く", "웹사이트 열기"), systemImage: "safari.fill")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(EditsPalette.ink)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .background(EditsPalette.searchField, in: Capsule())
                                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.place.fulfillmentBar")
        }
    }

    private func bookingFulfillmentLink(url: URL, providerName: String?) -> some View {
        let labelText: String = {
            if let providerName, !providerName.isEmpty {
                return copy("Book · \(providerName)", "訂位 · \(providerName)", "预订 · \(providerName)", "予約 · \(providerName)", "예약 · \(providerName)")
            }
            return copy("Book table", "立即訂位", "立即预订", "予約する", "예약하기")
        }()
        return Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "calendar.badge.clock")
                    .font(.caption.weight(.semibold))
                Text(labelText)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(EditsPalette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.white, in: Capsule())
            .overlay(Capsule().stroke(EditsPalette.ink, lineWidth: 1))
            .contentShape(Capsule())
        }
        .accessibilityIdentifier("live.place.booking")
    }

    private var quickCheckInAction: some View {
        let isVisited = currentStatus == .visited
        return Button {
            handleVisitStatusToggle(isVisited ? .wantToGo : .visited)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isVisited ? "checkmark.circle.fill" : "checkmark")
                    .font(.caption.weight(.bold))
                Text(isVisited
                     ? copy("Visited", "已去過", "已去过", "訪問済み", "방문함")
                     : copy("Check in", "去過打卡", "去过打卡", "チェックイン", "방문 체크인"))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isVisited ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isVisited ? EditsPalette.ink : EditsPalette.searchField, in: Capsule())
            .overlay(Capsule().stroke(isVisited ? EditsPalette.ink : EditsPalette.hairline, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .disabled(isSaving || onChangeVisitStatus == nil)
        .savvyPressFeedback(prominent: isVisited)
        .accessibilityAddTraits(isVisited ? .isSelected : [])
        .accessibilityIdentifier("live.place.checkin")
    }

    private func googleMapsFulfillmentLink(url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "map.fill")
                    .font(.caption2.weight(.semibold))
                Text(copy("Google Maps", "Google 地圖", "Google 地图", "Google マップ", "Google 지도"))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
            }
            .foregroundStyle(EditsPalette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(EditsPalette.searchField, in: Capsule())
            .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .accessibilityIdentifier("live.place.directions.google")
    }

    private var showDriverAction: some View {
        Button {
            SaveHaptics.tap()
            taxiCardPresented = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "car.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(copy("Show Driver", "給司機看", "给司机看", "運転手に見せる", "기사님께 보여주기"))
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.75)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(EditsPalette.ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Show driver full-screen address card", "打開給司機看的大字地址卡", "打开给司机看的大字地址卡", "運転手向けの大画面住所カードを開く", "기사님께 보여줄 큰 글씨 주소 카드 열기"))
        .accessibilityIdentifier("live.place.showDriver")
    }

    private var isSavedPlace: Bool {
        pin.origin == .saved || onUpdatePlace != nil || onDeletePlace != nil
    }

    private var canAddToSharedList: Bool {
        onCreateList != nil && onAddPlaceToList != nil
    }

    private var hasSavedMenuActions: Bool {
        onUpdatePlace != nil || canAddToSharedList || onDeletePlace != nil
    }

    @ViewBuilder
    private var primaryAction: some View {
        if isSavedPlace {
            if hasSavedMenuActions {
                Menu {
                    if onUpdatePlace != nil {
                        Button {
                            SaveHaptics.tap()
                            activeChildSheet = .edit
                        } label: {
                            Label(copy("Edit details", "編輯地點", "编辑地点", "詳細を編集", "정보 편집"), systemImage: "pencil")
                        }
                        .accessibilityIdentifier("live.place.savedMenu.edit")
                    }
                    if canAddToSharedList {
                        Button {
                            SaveHaptics.tap()
                            activeChildSheet = .addToList
                        } label: {
                            Label(copy("Add to shared list", "加入共同清單", "加入共享清单", "共有リストに追加", "공유 리스트에 추가"), systemImage: "person.2.badge.plus")
                        }
                        .accessibilityIdentifier("live.place.savedMenu.addToList")
                    }
                    if onDeletePlace != nil {
                        Divider()
                        Button(role: .destructive) {
                            SaveHaptics.warning()
                            deleteConfirmationPresented = true
                        } label: {
                            Label(copy("Remove from Saved", "取消收藏", "取消收藏", "保存から削除", "저장 취소"), systemImage: "trash")
                        }
                        .accessibilityIdentifier("live.place.savedMenu.delete")
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isDeleting {
                            ProgressView().tint(EditsPalette.ink)
                        } else {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨"))
                            .lineLimit(1)
                            .allowsTightening(true)
                            .minimumScaleFactor(0.78)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 46)
                    .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(isSaving || isDeleting)
                .accessibilityIdentifier("live.place.savedMenu")
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨"))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.78)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EditsPalette.ink)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 46)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("live.place.savedBadge")
            }
        } else {
            Button {
                SaveHaptics.tap()
                onSave?()
            } label: {
                HStack(spacing: 4) {
                    if isSaving {
                        ProgressView().controlSize(.small).tint(EditsPalette.ink)
                    } else {
                        Image(systemName: "bookmark")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(isSaving ? copy("Saving…", "儲存中…", "保存中…", "保存中…", "저장 중…") : copy("Save", "收藏", "收藏", "保存", "저장"))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.78)
                        .contentTransition(.opacity)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EditsPalette.ink)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 46)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSaving)
            }
            .savvyPressFeedback()
            .disabled(isSaving || onSave == nil)
            .accessibilityIdentifier("live.place.save")
        }
    }

    private func performDeletePlace() {
        guard let onDeletePlace, !isDeleting else { return }
        isDeleting = true
        actionError = nil
        Task {
            do {
                try await onDeletePlace()
                await MainActor.run {
                    isDeleting = false
                    onClose()
                }
            } catch {
                await MainActor.run {
                    isDeleting = false
                    SaveHaptics.warning()
                    actionError = copy(
                        "Couldn’t remove this place right now. Please try again.",
                        "暫時無法移除這個地點，請稍後再試。",
                        "暂时无法移除该地点，请稍后再试。",
                        "現在この場所を削除できませんでした。もう一度お試しください。",
                        "지금은 이 장소를 삭제할 수 없어요. 다시 시도해 주세요."
                    )
                }
            }
        }
    }

    private func visitButton(_ status: PlaceStatus) -> some View {
        let selected = currentStatus == status
        return Button {
            handleVisitStatusToggle(status)
        } label: {
            Label(status == .visited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"),
                  systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                .background(selected ? EditsPalette.ink : EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(isSaving || onChangeVisitStatus == nil)
        .savvyPressFeedback(prominent: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("live.place.visit.\(status.rawValue)")
    }

    private var directionsAction: some View {
        Button {
            SaveHaptics.tap()
            onDirections()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.turn.up.right")
                    .font(.system(size: 13, weight: .semibold))
                Text(copy("Directions", "路線", "路线", "経路", "길찾기"))
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.78)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 46)
            .background(EditsPalette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(!pin.place.isMapKitMappable)
        .savvyPressFeedback(prominent: true)
        .accessibilityIdentifier("live.place.directions")
    }

    private var excludedPhotoKeys: Set<String> {
        let _ = hiddenPhotos.revision
        let _ = photoRelevance.revision
        return hiddenPhotos.hiddenKeys.union(
            photoRelevance.rejectedOffTopicKeys(for: pin.place.category)
        )
    }

    // Saved and its map detail choose the same cover. Private source imagery is
    // never copied into business metadata or exposed on a public map pin.
    private var displayedPhoto: LiveSavedPlaceCoverSource {
        let excluded = excludedPhotoKeys
        if pin.origin != .shared {
            return LiveSavedPlaceCoverSource.resolve(pin.place, excludedPhotoKeys: excluded)
        }
        let business = LiveBusinessPhotoSource.resolve(pin.place, excludedPhotoKeys: excluded)
        return business.hasPhoto ? .business(business) : .missing
    }

    private var galleryItems: [LivePlaceDetailGallery.PhotoItem] {
        let _ = hiddenPhotos.revision
        let _ = photoRelevance.revision
        let cachedSet = LiveSavedPlacePhotoHydrator.shared.resolvedPhotoSet(for: pin.place)
        let cachedExtras = LivePlaceDetailGallery.extraPhotoInputs(from: cachedSet.urls)
        let combinedExtras = hydratedExtraPhotos + cachedExtras
        let publicCovers = LivePlaceDetailGallery.publicCoverURLs(from: publicVenue)
        let hasBundled = LiveBundledBusinessPhoto.resolve(pin.place) != nil
        let hasLegacyGoogle = combinedExtras.contains(where: \.requiresGoogleAttribution)
            || (pin.place.businessPhotoUrls ?? []).contains(where: PlaceBusinessEnricher.isPaidGooglePhotoURLString)
            || {
                switch hydratedCover {
                case .source(.googleBusiness), .proxiedGoogle: return true
                default: return false
                }
            }()
        let shouldIncludeSourceCover = pin.origin != .shared
            && failedSourceImageURL == nil
            && !hasBundled
            && hasLegacyGoogle
        return LivePlaceDetailGallery.resolveItems(
            for: pin.place,
            hydrated: hydratedCover,
            extraPhotoURLs: combinedExtras,
            publicCoverURLs: publicCovers,
            includeSavedSourceCover: shouldIncludeSourceCover,
            hiddenPhotoKeys: excludedPhotoKeys
        )
    }

    @ViewBuilder private var businessPhotos: some View {
        let items = galleryItems
        let effectiveWidth = galleryWidth > 0 ? galleryWidth : 340
        let canRenderGoogle = GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(
            in: effectiveWidth,
            dynamicType: dynamicTypeSize
        )
        let eligibleItems = (canRenderGoogle ? items : items.filter { !$0.requiresGoogleAttribution })
            .filter { !failedPhotoItemIDs.contains($0.id) }
        let itemsByID = Dictionary(uniqueKeysWithValues: eligibleItems.map { ($0.id, $0) })
        let protectedIDs = Set(eligibleItems.compactMap { item -> String? in
            if case .bundled = item.kind { return item.id }
            return nil
        })
        let orderedIDs = LivePlacePhotoRelevanceScorer.orderedVisibleIDs(
            ids: eligibleItems.map(\.id),
            keyForID: { id in
                guard let item = itemsByID[id] else { return "" }
                return Self.normalizedPhotoKey(for: item)
            },
            verdictsByKey: photoRelevance.verdictsSnapshot(for: pin.place.category),
            hiddenKeys: hiddenPhotos.hiddenKeys,
            protectedIDs: protectedIDs
        )
        let visibleItems = orderedIDs.compactMap { itemsByID[$0] }
        let hasGooglePhotos = visibleItems.contains(where: \.requiresGoogleAttribution)

        VStack(alignment: .leading, spacing: 6) {
            if hasGooglePhotos && canRenderGoogle && !visibleItems.isEmpty {
                // Single non-overlaid Google Maps attribution strip cleanly above the gallery.
                GooglePlacesPhotoSourceMark(style: .footer)
            }
            if visibleItems.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(visibleItems) { item in
                            galleryCard(for: item, width: 260, height: 196)
                        }
                    }
                }
                .frame(height: 196)
                .accessibilityIdentifier("live.place.businessPhoto")
                if visibleItems.first?.isSavedSourceCover == true {
                    Label(copy("Saved source image", "收藏來源圖片", "收藏来源图片", "保存した元画像", "저장한 출처 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                }
            } else if let first = visibleItems.first {
                galleryCard(for: first, width: nil, height: 196)
                    .accessibilityIdentifier("live.place.businessPhoto")
                if first.isSavedSourceCover {
                    Label(copy("Saved source image", "收藏來源圖片", "收藏来源图片", "保存した元画像", "저장한 출처 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                } else if case .bundled(let photo) = first.kind, let source = photo.original {
                    Link(photo.credit, destination: source).font(.caption).foregroundStyle(EditsPalette.muted)
                }
            } else if case .savedSource(let url) = displayedPhoto,
                      failedSourceImageURL != url,
                      !excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
                VStack(alignment: .leading, spacing: 6) {
                    CachedAsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                                .onAppear {
                                    if let uiImage = CachedImageStore.shared.image(for: url) {
                                        photoRelevance.evaluateIfNeeded(
                                            image: uiImage,
                                            photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: url),
                                            category: pin.place.category
                                        )
                                    }
                                }
                        case .failure:
                            galleryPlaceholder.onAppear {
                                if failedSourceImageURL != url {
                                    failedSourceImageURL = url
                                }
                            }
                        default:
                            galleryPlaceholder
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 196).clipped()
                    .background(EditsPalette.searchField)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        hidePhotoMenuButton(for: url)
                    }
                    .contextMenu {
                        hidePhotoMenuAction(for: url)
                    }
                    Label(copy("Saved source image", "收藏來源圖片", "收藏来源图片", "保存した元画像", "저장한 출처 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                }
            } else if displayedPhoto.isPostPreview {
                VStack(alignment: .leading, spacing: 6) {
                    LiveSavedPlaceCover(place: pin.place)
                        .frame(maxWidth: .infinity).frame(height: 196)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Label(copy("Original post preview image", "原文預覽圖片", "原帖预览图片", "元投稿のプレビュー画像", "원본 게시물 미리보기 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                }
            } else if case .source(.savedSource(let url)) = hydratedCover,
                      pin.origin != .shared,
                      failedSourceImageURL != url,
                      !excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
                VStack(alignment: .leading, spacing: 6) {
                    CachedAsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                                .onAppear {
                                    if let uiImage = CachedImageStore.shared.image(for: url) {
                                        photoRelevance.evaluateIfNeeded(
                                            image: uiImage,
                                            photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: url),
                                            category: pin.place.category
                                        )
                                    }
                                }
                        case .failure:
                            galleryPlaceholder.onAppear {
                                if failedSourceImageURL != url {
                                    failedSourceImageURL = url
                                }
                            }
                        default:
                            galleryPlaceholder
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 196).clipped()
                    .background(EditsPalette.searchField)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        hidePhotoMenuButton(for: url)
                    }
                    .contextMenu {
                        hidePhotoMenuAction(for: url)
                    }
                    Label(copy("Saved source image", "收藏來源圖片", "收藏来源图片", "保存した元画像", "저장한 출처 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                }
            } else if case .socialImage(let image) = hydratedCover, pin.origin != .shared {
                VStack(alignment: .leading, spacing: 6) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 196).clipped()
                        .background(EditsPalette.searchField)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Label(copy("Original post preview image", "原文預覽圖片", "原帖预览图片", "元投稿のプレビュー画像", "원본 게시물 미리보기 이미지"), systemImage: "link")
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                        .accessibilityIdentifier("live.place.sourcePhotoLabel")
                }
            } else if let image = websitePhoto.image {
                VStack(alignment: .leading, spacing: 4) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 196).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityLabel(copy("Business website image", "店家網站圖片", "店家官网图片", "店舗サイトの画像", "매장 웹사이트 이미지"))
                    if let source = websitePhoto.sourceURL {
                        Link(copy("Image · business website", "圖片來源・店家網站", "图片来源 · 店家官网", "画像提供・店舗サイト", "이미지 출처 · 매장 웹사이트"), destination: source)
                            .font(.caption).foregroundStyle(EditsPalette.muted)
                    }
                }.accessibilityIdentifier("live.place.businessPhoto")
            } else if isHydratingCover || websitePhoto.isLoading {
                // Fixed 196pt Reduce-Motion-safe monochrome skeleton prevents vertical layout shift.
                LivePlacePhotoSkeletonView(reduceMotion: reduceMotion)
                    .frame(maxWidth: .infinity).frame(height: 196)
            } else {
                // Reserve the exact 196pt gallery height so hydration never shifts content below.
                VStack(spacing: 8) {
                    Image(systemName: pin.place.category.iconName)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(EditsPalette.muted)
                    Text(copy("No photos yet", "暫無店家照片", "暂无店家照片", "写真はまだありません", "아직 사진이 없어요"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(EditsPalette.muted)
                }
                .frame(maxWidth: .infinity).frame(height: 196)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .readingGooglePhotoContainerWidth($galleryWidth)
        .task(id: pin.place.id) {
            failedPhotoItemIDs = []
            failedSourceImageURL = nil
            fallbackHydrationGeneration = 0
            didTriggerBusinessPhotoFallback = false
            let initialSet = LiveSavedPlacePhotoHydrator.shared.resolvedPhotoSet(for: pin.place)
            hydratedExtraPhotos = LivePlaceDetailGallery.extraPhotoInputs(from: initialSet.urls)
            hydratedCover = LiveSavedPlacePhotoHydrator.shared.cachedCover(for: pin.place.id)

            let currentItems = galleryItems
            let hasFreeVisual = currentItems.contains { !$0.requiresGoogleAttribution }
                || (pin.origin != .shared && displayedPhoto != .missing && !displayedPhoto.requiresGoogleAttribution)
                || PlaceBusinessEnricher.hasZeroCostPhoto(pin.place)
            if hasFreeVisual || currentItems.count >= 2 {
                isHydratingCover = false
                return
            }

            isHydratingCover = currentItems.isEmpty
            _ = await LiveSavedPlacePhotoHydrator.shared.resolveIfNeeded(
                for: pin.place,
                forceRetryWhenMissingBusinessPhotos: currentItems.isEmpty
            )
            guard !Task.isCancelled else { return }
            let updatedSet = LiveSavedPlacePhotoHydrator.shared.resolvedPhotoSet(for: pin.place)
            hydratedExtraPhotos = LivePlaceDetailGallery.extraPhotoInputs(from: updatedSet.urls)
            hydratedCover = LiveSavedPlacePhotoHydrator.shared.cachedCover(for: pin.place.id)
            isHydratingCover = false
        }
        .task(id: "\(failedSourceImageURL?.absoluteString ?? "")#\(fallbackHydrationGeneration)") {
            guard failedSourceImageURL != nil || fallbackHydrationGeneration > 0 else { return }
            isHydratingCover = galleryItems.filter { !failedPhotoItemIDs.contains($0.id) }.isEmpty
            _ = await LiveSavedPlacePhotoHydrator.shared.hydrateFallbackBusinessPhoto(pin.place)
            guard !Task.isCancelled else { return }
            let updatedSet = LiveSavedPlacePhotoHydrator.shared.resolvedPhotoSet(for: pin.place)
            hydratedExtraPhotos = LivePlaceDetailGallery.extraPhotoInputs(from: updatedSet.urls)
            hydratedCover = LiveSavedPlacePhotoHydrator.shared.cachedCover(for: pin.place.id)
            isHydratingCover = false
            if galleryItems.filter({ !failedPhotoItemIDs.contains($0.id) }).isEmpty,
               websitePhoto.image == nil, !websitePhoto.isLoading,
               let ownerSubject, let sessionGeneration {
                await websitePhoto.load(
                    website: information.item?.url,
                    ownerSubject: ownerSubject,
                    generation: sessionGeneration
                )
            }
        }
    }

    private func recordFailedGalleryItem(_ item: LivePlaceDetailGallery.PhotoItem, failedURL: URL? = nil) {
        let items = galleryItems
        failedPhotoItemIDs.insert(item.id)
        if item.isSavedSourceCover, let failedURL, failedSourceImageURL != failedURL {
            failedSourceImageURL = failedURL
        }
        if LivePlaceDetailGallery.shouldTriggerFallbackHydration(
            items: items,
            failedItemIDs: failedPhotoItemIDs,
            alreadyTriggered: didTriggerBusinessPhotoFallback
        ) {
            didTriggerBusinessPhotoFallback = true
            fallbackHydrationGeneration += 1
        }
    }

    private static func normalizedPhotoKey(for item: LivePlaceDetailGallery.PhotoItem) -> String {
        switch item.kind {
        case .bundled:
            return ""
        case .remote(let url), .proxied(let url):
            return LiveHiddenPlacePhotoStore.normalizedKey(for: url)
        }
    }

    @ViewBuilder
    private func hidePhotoMenuAction(for url: URL) -> some View {
        Button(role: .destructive) {
            SaveHaptics.tap()
            hiddenPhotos.hide(url: url)
        } label: {
            Label(
                copy(
                    "Hide irrelevant photo",
                    "隱藏這張不相關圖片",
                    "隐藏这张不相关图片",
                    "関係のない写真を非表示",
                    "관련 없는 사진 숨기기"
                ),
                systemImage: "eye.slash"
            )
        }
    }

    @ViewBuilder
    private func hidePhotoMenuButton(for url: URL) -> some View {
        Menu {
            hidePhotoMenuAction(for: url)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 28, height: 28)
                .background(Color.black.opacity(0.48), in: Circle())
                .padding(8)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Photo options", "照片選項", "照片选项", "写真オプション", "사진 옵션"))
        .accessibilityIdentifier("live.place.photoMenu")
    }

    @ViewBuilder
    private func galleryCard(for item: LivePlaceDetailGallery.PhotoItem, width: CGFloat?, height: CGFloat) -> some View {
        let hideableURL: URL? = {
            switch item.kind {
            case .bundled: return nil
            case .remote(let url), .proxied(let url): return url
            }
        }()
        Group {
            switch item.kind {
            case .bundled(let photo):
                if let url = photo.fileURL, let uiImage = SavvyLocalImageCache.immutableFileImage(at: url) {
                    Image(uiImage: uiImage).resizable().scaledToFill()
                } else {
                    galleryPlaceholder
                }
            case .remote(let url):
                CachedAsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                            .onAppear {
                                if let uiImage = CachedImageStore.shared.image(for: url) {
                                    photoRelevance.evaluateIfNeeded(
                                        image: uiImage,
                                        photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: url),
                                        category: pin.place.category
                                    )
                                }
                            }
                    case .failure:
                        if let proxied = LivePlaceDetailGallery.proxyFallbackURL(for: item) {
                            LiveAuthenticatedPhotoView(
                                url: proxied,
                                fallbackCategory: pin.place.category,
                                accessibilityLabelText: copy("Place photo", "地點照片", "地点照片", "場所の写真", "장소 사진"),
                                onFailure: {
                                    recordFailedGalleryItem(item, failedURL: url)
                                },
                                onImageLoaded: { uiImage in
                                    photoRelevance.evaluateIfNeeded(
                                        image: uiImage,
                                        photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: proxied),
                                        category: pin.place.category
                                    )
                                }
                            )
                        } else {
                            galleryPlaceholder.onAppear {
                                recordFailedGalleryItem(item, failedURL: url)
                            }
                        }
                    default:
                        galleryPlaceholder
                    }
                }
            case .proxied(let url):
                LiveAuthenticatedPhotoView(
                    url: url,
                    fallbackCategory: pin.place.category,
                    accessibilityLabelText: copy("Place photo", "地點照片", "地点照片", "場所の写真", "장소 사진"),
                    onFailure: {
                        recordFailedGalleryItem(item, failedURL: url)
                    },
                    onImageLoaded: { uiImage in
                        photoRelevance.evaluateIfNeeded(
                            image: uiImage,
                            photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: url),
                            category: pin.place.category
                        )
                    }
                )
            }
        }
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .clipped()
        .background(EditsPalette.searchField)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if let hideableURL {
                hidePhotoMenuButton(for: hideableURL)
            }
        }
        .contextMenu {
            if let hideableURL {
                hidePhotoMenuAction(for: hideableURL)
            }
        }
    }

    private var galleryPlaceholder: some View {
        Image(systemName: pin.place.category.iconName)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(EditsPalette.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(EditsPalette.searchField)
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
}

// Source links never parse or rewrite the user's private note.
enum LivePlaceSourceLink {
    static func url(for pin: LiveMapPlace) -> URL? {
        guard pin.origin != .shared, let raw = pin.place.sourceUrl,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

/// In-memory session cache of minted short place links (`https://savvy.jeezlabs.io/p/<code>`).
@MainActor
final class LivePlaceShortLinkCache {
    static let shared = LivePlaceShortLinkCache()
    private var urlsByPlaceID: [UUID: URL] = [:]

    func cachedURL(for placeID: UUID) -> URL? {
        urlsByPlaceID[placeID]
    }

    func store(_ url: URL, for placeID: UUID) {
        urlsByPlaceID[placeID] = url
    }

    func clear() {
        urlsByPlaceID.removeAll()
    }
}

/// Mints crisp short share links (`https://savvy.jeezlabs.io/p/<code>`) via
/// `POST /v0/shared-place-links`, rewriting legacy `sav-e-app.vercel.app` hosts
/// defensively to `savvy.jeezlabs.io` and falling back cleanly when offline.
@MainActor
enum LivePlaceShortLinkResolver {
    static let canonicalShareHost = "savvy.jeezlabs.io"
    private static let legacyShareHosts: Set<String> = [
        "sav-e-app.vercel.app",
        "www.sav-e-app.vercel.app"
    ]

    static func canonicalizeHost(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              legacyShareHosts.contains(host) else {
            return url
        }
        components.scheme = "https"
        components.host = canonicalShareHost
        return components.url ?? url
    }

    enum ShareTarget: Equatable {
        case url(URL, subject: String)
        case plainText(String, subject: String)
    }

    static func fallbackURL(for place: Place) -> URL? {
        let payload = SharedPlaceData.from(place: place)
        guard payload.hasValidCoordinate,
              payload.lat != 0 || payload.lng != 0 else {
            return nil
        }
        return payload.toURL().map(canonicalizeHost)
    }

    /// Always yields a shareable target (canonical URL when coordinates are valid,
    /// otherwise safe plain text matching `SavePlaceShareButton` with zero private notes)
    /// so `live.place.share` never silently disappears.
    static func shareTarget(
        for place: Place,
        resolvedURL: URL?,
        displayName: String? = nil,
        displayAddress: String? = nil
    ) -> ShareTarget {
        let trimmedDisplayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subject = trimmedDisplayName.isEmpty ? place.name : trimmedDisplayName
        if let shareURL = resolvedURL ?? fallbackURL(for: place) {
            return .url(shareURL, subject: subject)
        }
        let shareContent = SavePlaceShareContent.place(place)
        let compactText = shareContent.immediateShareText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !compactText.isEmpty {
            return .plainText(compactText, subject: subject)
        }
        let fallbackLines = [subject, displayAddress ?? place.address]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return .plainText(fallbackLines.joined(separator: "\n"), subject: subject)
    }

    static func resolve(
        for place: Place,
        isSaved: Bool,
        cache: LivePlaceShortLinkCache = .shared,
        creator: ((SharedPlaceData, UUID?) async throws -> URL)? = nil
    ) async -> URL? {
        if let cached = cache.cachedURL(for: place.id) {
            return cached
        }
        let payload = SharedPlaceData.from(place: place)
        guard payload.hasValidCoordinate,
              payload.lat != 0 || payload.lng != 0 else {
            return nil
        }
        let sourceID = isSaved ? place.id : nil
        do {
            let minted: URL
            if let creator {
                minted = try await creator(payload, sourceID)
            } else {
                guard SupabaseService.shared.isConfigured else {
                    return fallbackURL(for: place)
                }
                minted = try await SupabaseService.shared.createSharedPlaceLink(
                    payload: payload,
                    sourcePlaceId: sourceID,
                    noteConsentVersion: nil
                )
            }
            let canonical = canonicalizeHost(minted)
            if SharedPlaceData.shortCode(from: canonical) != nil {
                cache.store(canonical, for: place.id)
            }
            return canonical
        } catch {
            return fallbackURL(for: place)
        }
    }
}

enum LivePlaceNotePersistence {
    /// Legacy machine-imported metadata prefixes that must never surface as the user's
    /// personal note, while keeping lossless round-trip separation in `split`/`recombine`.
    private static let metadataPrefixes: [String] = [
        // Legacy structured & attribution labels
        "source url:", "source:", "venue name:", "place name:",
        "highlight:", "highlights:", "address:", "category:",
        "link:", "map url:", "coordinates:", "recommended item:",
        "recommender:", "platform:", "vibe:", "access:",
        "creator handle:", "source handle:", "evidence:",
        // Internal pipeline diagnostics (must never appear in Guide or Personal Note)
        "address clue:", "category clue:", "location clue:",
        "analysis pipeline:", "evidence tier:",
        "google places refined match:", "google places address:",
        "google places coordinates:",
        "confidence:", "debug:", "diagnostic:",
        "analysis failed:", "source recovery failed:",
        "stack trace:", "error:", "intent:",
        "public metadata venue anchor:",
        "direct amap map link:", "direct baidu maps map link:",
        "direct apple maps map link:", "direct google places map link:",
        "verified address:", "verified wgs84 coordinates:", "verified coordinates:",
        "amap reference coordinates", "baidu maps reference coordinates",
        "savvymemory/", "savvygenerated:",
        // Map provider search origin lines
        "google places result", "google places match",
        "apple maps result", "apple maps poi",
        "amap result", "baidu maps result",
        "coordinate system:", "search:", "distance:",
        "price:", "hours:", "external reviews:",
        "google rating:", "poi:"
    ]

    /// Pure internal pipeline / map-provider diagnostic prefixes that must never leak into
    /// either `攻略` (Guide) or `個人備註` (Personal Note) and can be stripped on edit.
    private static let internalDiagnosticOrProviderPrefixes: [String] = [
        "address clue:", "category clue:", "location clue:",
        "analysis pipeline:", "evidence tier:",
        "google places refined match:", "google places address:",
        "google places coordinates:",
        "confidence:", "debug:", "diagnostic:",
        "analysis failed:", "source recovery failed:",
        "stack trace:", "error:", "intent:",
        "public metadata venue anchor:",
        "direct amap map link:", "direct baidu maps map link:",
        "direct apple maps map link:", "direct google places map link:",
        "verified address:", "verified wgs84 coordinates:", "verified coordinates:",
        "amap reference coordinates", "baidu maps reference coordinates",
        "savvymemory/", "savvygenerated:",
        "google places result", "google places match",
        "apple maps result", "apple maps poi",
        "amap result", "baidu maps result",
        "coordinate system:", "search:", "distance:",
        "price:", "hours:", "external reviews:",
        "google rating:", "poi:",
        "source url:", "venue name:", "place name:",
        "map url:", "coordinates:", "link:", "address:", "category:"
    ]

    private static let guidePrefixes: [String] = [
        "highlight:", "highlights:", "recommended item:", "vibe:", "access:"
    ]

    private static let standaloneMetadataHeaders: Set<String> = [
        "highlight", "highlights", "source url", "source",
        "venue name", "place name", "address", "category",
        "link", "map url", "coordinates",
        "vibe", "access", "recommended item", "recommended items"
    ]

    private static let standaloneURLMetadataHeaders: Set<String> = [
        "source url", "source", "link", "map url"
    ]

    private static let standaloneGuideHeaders: Set<String> = [
        "highlight", "highlights", "vibe", "access", "recommended item", "recommended items"
    ]

    private static let hoursWeekdayPrefixes: [String] = [
        "星期一:", "星期二:", "星期三:", "星期四:", "星期五:", "星期六:", "星期日:", "星期天:",
        "週一:", "週二:", "週三:", "週四:", "週五:", "週六:", "週日:",
        "周一:", "周二:", "周三:", "周四:", "周五:", "周六:", "周日:",
        "monday:", "tuesday:", "wednesday:", "thursday:", "friday:", "saturday:", "sunday:"
    ]

    static func normalize(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func isInternalDiagnosticOrProviderLine(_ rawLine: String) -> Bool {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if SavvyGeneratedLine.isMarked(trimmed) || Place.isPipelineDiagnosticLine(trimmed) || Place.isProviderOriginEvidenceLine(trimmed) {
            return true
        }
        let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
        if internalDiagnosticOrProviderPrefixes.contains(where: { lowered.hasPrefix($0) }) {
            return true
        }
        if isStandaloneBareURL(trimmed) {
            return true
        }
        return false
    }

    private static func isStandaloneBareURL(_ trimmed: String) -> Bool {
        let lowered = trimmed.lowercased()
        guard (lowered.hasPrefix("https://") || lowered.hasPrefix("http://")),
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        return true
    }

    private static func canonicalBareURLKey(_ raw: String?) -> String? {
        guard let trimmed = normalize(raw),
              isStandaloneBareURL(trimmed),
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        components.scheme = scheme
        components.host = host
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        return components.string
    }

    private static func isWrappedTimeRangeContinuation(_ trimmed: String) -> Bool {
        guard let first = trimmed.first, first == "–" || first == "-" || first == "~" || first == "—" else {
            return false
        }
        let remainder = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        guard let firstChar = remainder.first else { return false }
        return firstChar.isASCII && firstChar.isNumber
    }

    private static func isHoursWeekdayContinuation(_ trimmed: String) -> Bool {
        let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
        return hoursWeekdayPrefixes.contains { lowered.hasPrefix($0) }
    }

    private static func isHoursContinuationLine(_ trimmed: String) -> Bool {
        isWrappedTimeRangeContinuation(trimmed) || isHoursWeekdayContinuation(trimmed)
    }

    /// Splits legacy machine-imported metadata lines (`Source URL:`, `Venue name:`, `Highlight:`,
    /// pipeline/provider diagnostics like `Analysis pipeline:`, `Evidence tier:`, `Google Places result`,
    /// standalone metadata headers, imported bare `sourceURL` duplicates, and continuations) away from
    /// the user's real personal note while preserving user-typed standalone URLs faithfully.
    static func split(
        rawNote: String?,
        sourceURL: String? = nil
    ) -> (personalNote: String, legacyMetadata: String?) {
        guard let rawNote, !rawNote.isEmpty else { return ("", nil) }
        let trimmedWhole = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedWhole.hasPrefix("SavvyMemory/") {
            let decoded = Place.decodedWireNote(trimmedWhole)
            if let decodedNote = decoded.note, decodedNote != trimmedWhole {
                return split(rawNote: decodedNote, sourceURL: sourceURL)
            }
            return (personalNote: "", legacyMetadata: trimmedWhole)
        }
        let unified = rawNote
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.components(separatedBy: "\n")
        let canonicalSourceURL = canonicalBareURLKey(sourceURL)

        var personalLines: [String] = []
        var metadataLines: [String] = []
        var previousLineWasMetadata = false
        var previousLineWasStandaloneURLHeader = false
        var previousLineWasHours = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if previousLineWasMetadata {
                    metadataLines.append("")
                } else {
                    personalLines.append("")
                }
                previousLineWasStandaloneURLHeader = false
                previousLineWasHours = false
                continue
            }

            let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
            let headerKey = lowered.trimmingCharacters(in: CharacterSet(charactersIn: ":")).trimmingCharacters(in: .whitespaces)
            let isStandaloneHeader = standaloneMetadataHeaders.contains(headerKey)
                && (lowered == headerKey || lowered == "\(headerKey):")
            let isStandaloneURLHeader = isStandaloneHeader && standaloneURLMetadataHeaders.contains(headerKey)
            let isMetadataPrefix = SavvyGeneratedLine.isMarked(trimmed)
                || Place.isPipelineDiagnosticLine(trimmed)
                || Place.isProviderOriginEvidenceLine(trimmed)
                || metadataPrefixes.contains { lowered.hasPrefix($0) }
            let isImportedSourceBareURL = canonicalSourceURL != nil
                && isStandaloneBareURL(trimmed)
                && canonicalBareURLKey(trimmed) == canonicalSourceURL
            let isColonContinuation = previousLineWasMetadata && lowered.hasPrefix(":")
            let isHeaderURLContinuation = previousLineWasStandaloneURLHeader && isStandaloneBareURL(trimmed)
            let isHoursContinuation = previousLineWasHours && isHoursContinuationLine(trimmed)

            if isMetadataPrefix || isStandaloneHeader || isImportedSourceBareURL || isColonContinuation || isHeaderURLContinuation || isHoursContinuation {
                metadataLines.append(line)
                previousLineWasMetadata = true
                previousLineWasStandaloneURLHeader = isStandaloneURLHeader
                previousLineWasHours = lowered.hasPrefix("hours:") || isHoursContinuation
            } else {
                personalLines.append(line)
                previousLineWasMetadata = false
                previousLineWasStandaloneURLHeader = false
                previousLineWasHours = false
            }
        }

        let personal = trimOuterBlankLines(personalLines).joined(separator: "\n")
        let legacy = trimOuterBlankLines(metadataLines).joined(separator: "\n")
        return (personalNote: personal, legacyMetadata: legacy.isEmpty ? nil : legacy)
    }

    /// Filters a legacy metadata block down to durable human-useful guide lines (`Highlight:`,
    /// `Recommended item:`, `Vibe:`, `Access:`) and strips raw internal pipeline/provider debug dumps
    /// when persisting user edits. When `preserveLegacyOpeningHours` is true (used only when a
    /// caller cannot persist migrated structured `place.openingHours`), also retains the recovered
    /// `Hours:` block so opening hours are never silently lost.
    static func durableLegacyGuideMetadata(
        from legacyMetadata: String?,
        preserveLegacyOpeningHours: Bool = false
    ) -> String? {
        guard let legacyMetadata = normalize(legacyMetadata) else { return nil }
        let lines = legacyMetadata
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var kept: [String] = []
        var activeGuideHeader = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                activeGuideHeader = false
                continue
            }
            let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
            let headerKey = lowered.trimmingCharacters(in: CharacterSet(charactersIn: ":")).trimmingCharacters(in: .whitespaces)

            if standaloneGuideHeaders.contains(headerKey) && (lowered == headerKey || lowered == "\(headerKey):") {
                kept.append(line)
                activeGuideHeader = true
                continue
            }

            if guidePrefixes.contains(where: { lowered.hasPrefix($0) }) {
                if let colonIndex = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                    let payload = String(trimmed[trimmed.index(after: colonIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !payload.isEmpty, !isInternalDiagnosticOrProviderLine(payload) {
                        kept.append(line)
                        activeGuideHeader = true
                        continue
                    }
                }
                activeGuideHeader = false
                continue
            }

            if activeGuideHeader && lowered.hasPrefix(":") {
                let payload = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !payload.isEmpty, !isInternalDiagnosticOrProviderLine(payload) {
                    kept.append(line)
                }
                continue
            }

            activeGuideHeader = false
        }

        // Drop a trailing standalone guide header that had no valid continuation lines.
        while let last = kept.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
            let headerKey = lowered.trimmingCharacters(in: CharacterSet(charactersIn: ":")).trimmingCharacters(in: .whitespaces)
            if standaloneGuideHeaders.contains(headerKey) && (lowered == headerKey || lowered == "\(headerKey):") {
                kept.removeLast()
            } else {
                break
            }
        }

        if preserveLegacyOpeningHours, let recoveredHours = legacyOpeningHours(from: legacyMetadata) {
            kept.append("Hours: \(recoveredHours)")
        }

        let joined = trimOuterBlankLines(kept).joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    /// Extracts clean guide items (`Highlight:`, `Recommended item:`, `Vibe:`, `Access:`)
    /// from legacy notes while rejecting internal pipeline/provider diagnostics.
    static func extractLegacyGuideFields(from rawNote: String?) -> (
        highlights: [String],
        mustOrder: [String],
        vibe: [String],
        access: [String]
    ) {
        guard let rawNote = normalize(rawNote) else { return ([], [], [], []) }
        let sourceText: String
        if rawNote.hasPrefix("SavvyMemory/") {
            let decoded = Place.decodedWireNote(rawNote)
            var resultHighlights = decoded.highlights.placeHighlights
            var resultMustOrder = decoded.highlights.recommendedItems.map(\.displayText)
            var resultVibe = decoded.highlights.vibeTags
            var resultAccess = decoded.highlights.accessNotes
            if let decodedNote = decoded.note, decodedNote != rawNote {
                let nested = extractLegacyGuideFields(from: decodedNote)
                resultHighlights.append(contentsOf: nested.highlights)
                resultMustOrder.append(contentsOf: nested.mustOrder)
                resultVibe.append(contentsOf: nested.vibe)
                resultAccess.append(contentsOf: nested.access)
            }
            return (resultHighlights, resultMustOrder, resultVibe, resultAccess)
        } else {
            sourceText = rawNote
        }

        let lines = sourceText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        enum GuideField { case highlight, mustOrder, vibe, access }
        var highlights: [String] = []
        var mustOrder: [String] = []
        var vibe: [String] = []
        var access: [String] = []
        var pendingHeader: GuideField?

        func appendValue(_ rawValue: String, to field: GuideField) {
            let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !isInternalDiagnosticOrProviderLine(cleaned) else { return }
            let lowered = cleaned.lowercased().replacingOccurrences(of: "：", with: ":")
            if lowered.hasPrefix("recommended item:") {
                if let colon = cleaned.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                    let dish = String(cleaned[cleaned.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !dish.isEmpty, !isInternalDiagnosticOrProviderLine(dish) {
                        mustOrder.append(dish)
                    }
                }
                return
            }
            switch field {
            case .highlight: highlights.append(cleaned)
            case .mustOrder: mustOrder.append(cleaned)
            case .vibe: vibe.append(cleaned)
            case .access: access.append(cleaned)
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                pendingHeader = nil
                continue
            }
            let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
            let headerKey = lowered.trimmingCharacters(in: CharacterSet(charactersIn: ":")).trimmingCharacters(in: .whitespaces)

            if standaloneGuideHeaders.contains(headerKey) && (lowered == headerKey || lowered == "\(headerKey):") {
                switch headerKey {
                case "highlight", "highlights": pendingHeader = .highlight
                case "recommended item", "recommended items": pendingHeader = .mustOrder
                case "vibe": pendingHeader = .vibe
                case "access": pendingHeader = .access
                default: pendingHeader = nil
                }
                continue
            }

            if let pendingHeader, lowered.hasPrefix(":") {
                let payload = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                appendValue(payload, to: pendingHeader)
                continue
            }

            pendingHeader = nil
            guard let colon = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
            let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if lowered.hasPrefix("highlight:") || lowered.hasPrefix("highlights:") {
                appendValue(value, to: .highlight)
            } else if lowered.hasPrefix("recommended item:") {
                appendValue(value, to: .mustOrder)
            } else if lowered.hasPrefix("vibe:") {
                appendValue(value, to: .vibe)
            } else if lowered.hasPrefix("access:") {
                appendValue(value, to: .access)
            }
        }

        return (highlights, mustOrder, vibe, access)
    }

    /// Recovers a clean opening-hours string (including wrapped time ranges and consecutive
    /// weekday continuation lines) from legacy `Hours:` lines stored in `place.note` so `infoCard`
    /// can display it and edit saves can migrate it into structured `place.openingHours`.
    static func legacyOpeningHours(from rawNote: String?) -> String? {
        guard let rawNote = normalize(rawNote) else { return nil }
        if rawNote.hasPrefix("SavvyMemory/") {
            let decoded = Place.decodedWireNote(rawNote)
            if let decodedNote = decoded.note, decodedNote != rawNote {
                return legacyOpeningHours(from: decodedNote)
            }
            return nil
        }
        let lines = rawNote
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lowered = trimmed.lowercased().replacingOccurrences(of: "：", with: ":")
            guard lowered.hasPrefix("hours:"),
                  let colon = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
            var parts: [String] = []
            let inlineValue = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inlineValue.isEmpty {
                parts.append(inlineValue)
            }
            var cursor = index + 1
            while cursor < lines.count {
                let next = lines[cursor].trimmingCharacters(in: .whitespaces)
                guard !next.isEmpty else { break }
                if isWrappedTimeRangeContinuation(next) {
                    if let last = parts.popLast() {
                        parts.append("\(last) \(next)")
                    } else {
                        parts.append(next)
                    }
                    cursor += 1
                } else if isHoursWeekdayContinuation(next) {
                    parts.append(next)
                    cursor += 1
                } else {
                    break
                }
            }
            if !parts.isEmpty {
                return parts.joined(separator: "\n")
            }
        }
        return nil
    }

    /// Effective opening hours shown on `infoCard`: structured `place.openingHours` first,
    /// falling back to legacy `Hours:` lines stored inside `place.note`.
    static func effectiveOpeningHours(for place: Place) -> String? {
        normalize(place.openingHours) ?? legacyOpeningHours(from: place.note)
    }

    /// True when opening hours currently exist only in legacy `place.note` (`Hours:`) and have
    /// not yet been migrated into structured `place.openingHours`.
    static func needsOpeningHoursMigration(for place: Place) -> Bool {
        normalize(place.openingHours) == nil && legacyOpeningHours(from: place.note) != nil
    }

    /// Computes the persisted `note` for a personal-note edit, stripping raw internal debug dumps
    /// while preserving user-typed URLs, durable legacy guide metadata, and (when structured
    /// `place.openingHours` cannot be written by the caller) any legacy `Hours:` block.
    static func persistedNote(
        personalNote: String?,
        preservedLegacyMetadata: String?,
        place: Place,
        canMigrateOpeningHours: Bool
    ) -> String? {
        let preserveHours = !canMigrateOpeningHours && needsOpeningHoursMigration(for: place)
        let cleanedLegacy = durableLegacyGuideMetadata(
            from: preservedLegacyMetadata,
            preserveLegacyOpeningHours: preserveHours
        )
        return recombine(
            personalNote: personalNote,
            preservingLegacyMetadata: cleanedLegacy
        )
    }

    /// Applies a saved-place edit, migrating any legacy `Hours:` note lines into structured
    /// `place.openingHours` before stripping raw debug metadata from `place.note`.
    static func applyingPersistedEdit(
        to place: Place,
        name: String? = nil,
        address: String? = nil,
        category: PlaceCategory? = nil,
        personalNote: String?,
        preservedLegacyMetadata: String?
    ) -> Place {
        var updated = place
        if let name { updated.name = name }
        if let address { updated.address = address }
        if let category { updated.category = category }
        if normalize(updated.openingHours) == nil {
            updated.openingHours = legacyOpeningHours(from: preservedLegacyMetadata)
                ?? legacyOpeningHours(from: place.note)
        }
        updated.note = persistedNote(
            personalNote: personalNote,
            preservedLegacyMetadata: preservedLegacyMetadata,
            place: updated,
            canMigrateOpeningHours: true
        )
        return updated
    }

    /// Recombines an edited personal note with preserved legacy metadata without destroying
    /// machine-imported fields. Returns `nil` when both are empty.
    static func recombine(
        personalNote: String?,
        preservingLegacyMetadata legacyMetadata: String?
    ) -> String? {
        let cleanPersonal = normalize(personalNote)
        let cleanLegacy = normalize(legacyMetadata)
        switch (cleanPersonal, cleanLegacy) {
        case (let personal?, let legacy?):
            return "\(personal)\n\n\(legacy)"
        case (let personal?, nil):
            return personal
        case (nil, let legacy?):
            return legacy
        case (nil, nil):
            return nil
        }
    }

    private static func trimOuterBlankLines(_ lines: [String]) -> [String] {
        var start = 0
        var end = lines.count
        while start < end && lines[start].trimmingCharacters(in: .whitespaces).isEmpty {
            start += 1
        }
        while end > start && lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            end -= 1
        }
        return Array(lines[start..<end])
    }
}

/// Pure, sanitized guide model for the "攻略 / Guide" card on Place Detail.
/// Pure, testable fulfillment projection for `LivePlaceDetail`:
/// verified booking link + provider, Google Maps walking link, saved dishes, and persisted open status.
struct LivePlaceFulfillmentModel: Equatable, Sendable {
    let bookingURL: URL?
    let bookingProviderName: String?
    let googleMapsURL: URL?
    let recommendedDishes: [String]
    let isOpenNow: Bool?
    let closingLabel: String?

    static func build(
        for place: Place,
        at date: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese
    ) -> Self {
        let bookingURL = place.verifiedBookingURL
        let bookingProviderName = place.bookingProviderDisplayName

        let googleMapsURL: URL? = {
            guard place.isMapKitMappable else { return nil }
            let wgs = place.wgs84Coordinate
            guard wgs.latitude.isFinite, wgs.longitude.isFinite else { return nil }
            var comps = URLComponents(string: "https://www.google.com/maps/dir/")
            comps?.queryItems = [
                URLQueryItem(name: "api", value: "1"),
                URLQueryItem(name: "destination", value: "\(wgs.latitude),\(wgs.longitude)"),
                URLQueryItem(name: "travelmode", value: "walking")
            ]
            return comps?.url
        }()

        var seen = Set<String>()
        var dishes: [String] = []
        for item in place.savedRecommendedItems {
            let trimmed = item.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                dishes.append(trimmed)
                if dishes.count >= 6 { break }
            }
        }

        let isOpenNow = place.isOpenNow(at: date, calendar: calendar)
        let closingLabel = isOpenNow == true
            ? place.nextClosingLabel(at: date, calendar: calendar, language: language)
            : nil

        return Self(
            bookingURL: bookingURL,
            bookingProviderName: bookingProviderName,
            googleMapsURL: googleMapsURL,
            recommendedDishes: dishes,
            isOpenNow: isOpenNow,
            closingLabel: closingLabel
        )
    }
}

/// Aggregates only concise, human-readable tips (must-order items, highlights, vibe/access tips)
/// and guarantees internal pipeline/debug metadata never surfaces.
struct LivePlaceGuideSummary: Equatable, Sendable {
    let mustOrder: [String]
    let highlights: [String]
    let tips: [String]

    var isEmpty: Bool {
        mustOrder.isEmpty && highlights.isEmpty && tips.isEmpty
    }

    static func build(
        place: Place,
        language: AppLanguage = .traditionalChinese
    ) -> Self? {
        _ = language
        let legacyGuide = LivePlaceNotePersistence.extractLegacyGuideFields(from: place.note)
        let nameKey = normalizedComparisonKey(place.name)
        let addressKey = normalizedComparisonKey(place.address)
        var seen = Set<String>()

        func sanitize(_ raw: String) -> String? {
            var value = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "•·-–—"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            if LivePlaceNotePersistence.isInternalDiagnosticOrProviderLine(value) { return nil }
            let lowered = value.lowercased()
            if lowered.contains("http://") || lowered.contains("https://") { return nil }
            let key = normalizedComparisonKey(value)
            guard !key.isEmpty, key != nameKey, key != addressKey else { return nil }
            guard seen.insert(key).inserted else { return nil }
            if value.count > 140 {
                value = String(value.prefix(139)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            }
            return value
        }

        let rawMustOrder = place.savedRecommendedItems.map(\.displayText) + legacyGuide.mustOrder
        let mustOrder = Array(rawMustOrder.compactMap(sanitize).prefix(5))

        let rawHighlights = place.savedPlaceHighlights + legacyGuide.highlights
        let highlights = Array(rawHighlights.compactMap(sanitize).prefix(4))

        let rawTips = place.savedAccessNotes + legacyGuide.access + place.savedVibeTags + legacyGuide.vibe
        let tips = Array(rawTips.compactMap(sanitize).prefix(4))

        let summary = Self(mustOrder: mustOrder, highlights: highlights, tips: tips)
        return summary.isEmpty ? nil : summary
    }

    private static func normalizedComparisonKey(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .joined(separator: " ")
    }
}

/// Pure high-contrast monochrome Taxi Card model for "給司機看 / Show Driver".
struct LivePlaceTaxiCardModel: Equatable, Sendable {
    let name: String
    let address: String
    let cityHint: String?

    var copyableText: String {
        if !name.isEmpty && !address.isEmpty {
            return "\(name) \(address)"
        }
        return address.isEmpty ? name : address
    }

    static func make(name: String, address: String, language: AppLanguage = .traditionalChinese) -> Self? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAddress = LivePlaceAddress.display(address).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty || !cleanAddress.isEmpty else { return nil }
        let cityHint = LiveCityFilter.detect(address: cleanAddress, coordinate: nil)?
            .displayName(language: language)
        return Self(name: cleanName, address: cleanAddress, cityHint: cityHint)
    }
}

/// Full-screen high-contrast monochrome driver card ("給司機看 / Show Driver").
@MainActor
struct LivePlaceTaxiCardSheet: View {
    let model: LivePlaceTaxiCardModel
    let onClose: () -> Void
    let onCopyAddress: ((String) -> Void)?
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false

    init(
        model: LivePlaceTaxiCardModel,
        onClose: @escaping () -> Void,
        onCopyAddress: ((String) -> Void)? = nil
    ) {
        self.model = model
        self.onClose = onClose
        self.onCopyAddress = onCopyAddress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy("Show Driver", "給司機看", "给司机看", "運転手に見せる", "기사님께 보여주기"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy("Please take me here", "麻煩載我到這裡", "麻烦带我到这里", "ここへお願いします", "여기로 가 주세요"))
                        .font(.subheadline)
                        .foregroundStyle(EditsPalette.muted)
                }
                Spacer(minLength: 12)
                Button {
                    SaveHaptics.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 44, height: 44)
                        .background(EditsPalette.searchField, in: Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Close driver card", "關閉給司機看", "关闭给司机看", "運転手向けカードを閉じる", "기사님용 카드 닫기"))
                .accessibilityIdentifier("live.place.taxi.close")
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 18) {
                if let city = model.cityHint, !city.isEmpty {
                    Text(city)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
                }
                if !model.name.isEmpty {
                    Text(verbatim: model.name)
                        .font(.system(size: 38, weight: .heavy))
                        .tracking(-0.5)
                        .foregroundStyle(EditsPalette.ink)
                        .minimumScaleFactor(0.55)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.place.taxi.name")
                }
                if !model.address.isEmpty {
                    Divider()
                    Text(verbatim: model.address)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("live.place.taxi.address")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))

            Spacer(minLength: 0)

            Button {
                SaveHaptics.select()
                let text = model.copyableText
                if let onCopyAddress {
                    onCopyAddress(text)
                } else {
                    UIPasteboard.general.string = text
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    copied = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text(copied
                         ? copy("Copied", "已複製", "已复制", "コピー済み", "복사됨")
                         : copy("Copy address", "複製地址", "复制地址", "住所をコピー", "주소 복사"))
                        .font(.headline.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(EditsPalette.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.place.taxi.copy")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EditsPalette.canvas.ignoresSafeArea())
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.place.taxi.sheet")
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
}

/// Pure social attribution summary for the "社群怎麼說 / From social" card.
/// Never reads or promotes URLs/text from the user's private `place.note`.
struct LivePlaceSocialSummary: Equatable, Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let platformBadge: String
        let platformSymbol: String
        let author: String?
        let excerpt: String?
        let dateText: String?
        let sourceURL: URL?
    }

    let items: [Entry]

    static func build(
        pin: LiveMapPlace,
        publicVenue: LivePublicDiscoveryVenue?,
        language: AppLanguage
    ) -> Self? {
        var entries: [Entry] = []
        var seenURLs = Set<String>()
        let locale = Locale(identifier: language.localeIdentifier)

        if let publicVenue {
            for post in publicVenue.postsByHighlight.prefix(3) {
                let badge = LiveExploreSourceFilter.shortBadge(for: post.platform, language: language)
                let symbol = LiveExploreSourceFilter.symbol(for: post.platform)
                let handle = post.authorHandle?.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = post.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let author: String? = {
                    if let handle, !handle.isEmpty {
                        return handle.hasPrefix("@") ? handle : "@\(handle)"
                    }
                    if let name, !name.isEmpty { return name }
                    return nil
                }()
                let excerpt = post.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let link = post.sourceLink
                if let link { seenURLs.insert(link.absoluteString) }
                entries.append(Entry(
                    id: "post:\(post.id)",
                    platformBadge: badge,
                    platformSymbol: symbol,
                    author: author,
                    excerpt: excerpt.isEmpty ? nil : excerpt,
                    dateText: post.formattedPublicationDate(locale: locale),
                    sourceURL: link
                ))
            }
        }

        if let sourceURL = LivePlaceSourceLink.url(for: pin),
           !seenURLs.contains(sourceURL.absoluteString) {
            let platformKey = inferredPlatformKey(sourcePlatform: pin.place.sourcePlatform, url: sourceURL)
            let badge: String = {
                if let platformKey {
                    return LiveExploreSourceFilter.shortBadge(for: platformKey, language: language)
                }
                if let host = sourceURL.host?.lowercased(), host.contains("google.") || host == "maps.app.goo.gl" {
                    return "Google Maps"
                }
                return language.localized(
                    english: "Web source",
                    traditionalChinese: "網頁來源",
                    simplifiedChinese: "网页来源",
                    japanese: "Web ソース",
                    korean: "웹 출처"
                )
            }()
            let symbol = platformKey.map(LiveExploreSourceFilter.symbol(for:)) ?? "link"
            let rawHandle = pin.place.savedSourceHandle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let author: String? = {
                if let rawHandle, !rawHandle.isEmpty { return rawHandle }
                return sourceURL.host
            }()
            let highlightLines = pin.place.savedPlaceHighlights
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let dishes = pin.place.savedRecommendedItems
                .map(\.displayText)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let excerpt: String? = {
                if !highlightLines.isEmpty {
                    return highlightLines.prefix(2).joined(separator: " · ")
                }
                if !dishes.isEmpty {
                    let prefix = language.localized(
                    english: "Recommended: ",
                    traditionalChinese: "推薦：",
                    simplifiedChinese: "推荐：",
                    japanese: "おすすめ：",
                    korean: "추천: "
                )
                    let separator = language.localized(
                        english: ", ",
                        traditionalChinese: "、",
                        simplifiedChinese: "、",
                        japanese: "・",
                        korean: ", "
                    )
                    return prefix + dishes.prefix(3).joined(separator: separator)
                }
                return nil
            }()
            entries.append(Entry(
                id: "source:\(sourceURL.absoluteString)",
                platformBadge: badge,
                platformSymbol: symbol,
                author: author,
                excerpt: excerpt,
                dateText: nil,
                sourceURL: sourceURL
            ))
        }

        guard !entries.isEmpty else { return nil }
        return Self(items: entries)
    }

    private static func inferredPlatformKey(sourcePlatform: SourcePlatform, url: URL) -> String? {
        switch sourcePlatform {
        case .threads: return "threads"
        case .instagram: return "instagram"
        case .xiaohongshu: return "xiaohongshu"
        case .douyin: return "douyin"
        default: break
        }
        guard let host = url.host?.lowercased() else { return nil }
        if host == "threads.com" || host.hasSuffix(".threads.com") || host == "threads.net" || host.hasSuffix(".threads.net") {
            return "threads"
        }
        if host == "instagram.com" || host.hasSuffix(".instagram.com") {
            return "instagram"
        }
        if host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com") || host == "xhslink.com" || host.hasSuffix(".xhslink.com") {
            return "xiaohongshu"
        }
        if host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be" {
            return "youtube"
        }
        if host == "tiktok.com" || host.hasSuffix(".tiktok.com") {
            return "tiktok"
        }
        if host == "douyin.com" || host.hasSuffix(".douyin.com") || host == "iesdouyin.com" || host.hasSuffix(".iesdouyin.com") {
            return "douyin"
        }
        if host == "x.com" || host.hasSuffix(".x.com") || host == "twitter.com" || host.hasSuffix(".twitter.com") {
            return "x"
        }
        return nil
    }
}

@available(iOS 18.0, *)
@MainActor
private struct LiveNativePlaceCard: UIViewControllerRepresentable {
    let item: MKMapItem
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> MKMapItemDetailViewController {
        let controller = MKMapItemDetailViewController(mapItem: item, displaysMap: true)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MKMapItemDetailViewController, context: Context) {
        context.coordinator.onClose = onClose
        if controller.mapItem !== item { controller.mapItem = item }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    final class Coordinator: NSObject, MKMapItemDetailViewControllerDelegate {
        var onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }
        func mapItemDetailViewControllerDidFinish(_ detailViewController: MKMapItemDetailViewController) { onClose() }
    }
}
/// Presentation and comparison only. Never overwrites provider/user address data.
/// Taiwan's municipality, street, house number and floor remain part of the key.
enum LivePlaceAddress {
    static func display(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let traditional = (trimmed.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? trimmed)
            .precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "臺", with: "台")
        let compact = traditional.components(separatedBy: .whitespacesAndNewlines).joined()
        let country = #"(?:中國)?台灣(?:省)?"#
        let postal = #"(?:[0-9]{3,6})?"#
        let cities = "(?:台北市|新北市|桃園市|台中市|台南市|高雄市|基隆市|新竹市|嘉義市|新竹縣|苗栗縣|彰化縣|南投縣|雲林縣|嘉義縣|屏東縣|宜蘭縣|花蓮縣|台東縣|澎湖縣|金門縣|連江縣)"
        let prefix = "^" + postal + "(?:" + country + ")?" + postal
        guard compact.range(of: prefix + cities, options: .regularExpression) != nil else { return trimmed }
        var result = compact.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        // Collapse only an identical city/district prefix. Different districts
        // remain distinct even if their road and house number happen to match.
        let duplicate = "^(" + cities + "[^市縣區鄉鎮路街巷弄號0-9]{1,5}[區鄉鎮市])" + postal + "(?:" + country + ")?" + postal + #"\1"#
        result = result.replacingOccurrences(of: duplicate, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?<=[區鄉鎮])[^區鄉鎮市路街巷弄號\d]{1,8}里"#, with: "", options: .regularExpression)
        for (index, number) in Array("一二三四五六七八九十").enumerated() {
            result = result.replacingOccurrences(of: "\(number)段", with: "\(index + 1)段")
        }
        result = result.replacingOccurrences(of: #"(\d+)號之(\d+)號?"#, with: "$1之$2號", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(\d+)-(\d+)號"#, with: "$1之$2號", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?i)(b?\d+)f"#, with: "$1樓", options: .regularExpression)
        return result.replacingOccurrences(of: "一樓", with: "1樓")
    }
}

/// A Debug-bundled public creator reference. It never writes Place, user notes, or visits.
struct LiveCreatorCatalog: Decodable {
    struct Alias: Decodable { let provider: String; let id: String }
    struct MatchedPlace: Decodable {
        let name: String; let address: String; let latitude: Double; let longitude: Double
        // An explicitly reviewed provider representation may have different coordinates.
        // Its identity, paired text and observed location must all agree.
        let provider: String?
        let providerPlaceId: String?
        var hasValidProviderIdentity: Bool {
            if provider == nil && providerPlaceId == nil { return true }
            return provider == "apple_maps"
                && providerPlaceId?.range(of: #"^[A-Za-z0-9_-]{1,200}$"#, options: .regularExpression) != nil
                && !address.isEmpty
        }
    }
    struct Original: Decodable, Identifiable {
        var id: String { url }
        let url: String
        let text: String
        let date: String
        let author: String
    }
    struct Entry: Decodable, Identifiable {
        var id: String { cid }
        let cid: String
        let name: String
        let address: String
        let latitude: Double
        let longitude: Double
        let placeId: String
        let lists: [String]
        let aliases: [Alias]
        let matchedPlaces: [MatchedPlace]?
        let posts: [Original]
    }
    let schemaVersion: Int
    let scope: String
    let creator: String
    let entries: [Entry]

    static let shared: Self = {
        guard let file = Bundle.main.url(forResource: "CreatorPlaceSources", withExtension: "json")
                ?? Bundle.main.url(forResource: "CreatorPlaceSources", withExtension: "json", subdirectory: "PocketCity"),
              let data = try? Data(contentsOf: file), data.count <= 2_000_000,
              let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else {
            return Self(schemaVersion: 1, scope: "local_creator_preview", creator: "zeke_6973", entries: [])
        }
        return value
    }()

    var valid: Bool {
        schemaVersion == 1 && scope == "local_creator_preview" && creator == "zeke_6973"
        && entries.count <= 2000 && Set(entries.map(\.cid)).count == entries.count
        && Set(entries.map(\.placeId)).count == entries.count
        && entries.allSatisfy { entry in
            entry.cid.range(of: #"^[1-9][0-9]{0,19}$"#, options: .regularExpression) != nil
            && !entry.name.isEmpty && !entry.address.isEmpty && !entry.placeId.isEmpty
            && entry.latitude.isFinite && entry.longitude.isFinite
            && abs(entry.latitude) <= 90 && abs(entry.longitude) <= 180
            && !entry.lists.isEmpty && entry.lists.allSatisfy { ["visited", "wish"].contains($0) }
            && (entry.matchedPlaces ?? []).allSatisfy {
                !$0.name.isEmpty && $0.latitude.isFinite && $0.longitude.isFinite
                && abs($0.latitude) <= 90 && abs($0.longitude) <= 180
                && $0.hasValidProviderIdentity
            }
            && entry.posts.allSatisfy { post in
                post.author == creator && post.text.count <= 4000
                && post.url.range(of: #"^https://www\.threads\.com/@zeke_6973/post/[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
            }
        }
    }

    func entry(placeId: String?) -> Entry? {
        guard let placeId else { return nil }
        return entries.first { $0.placeId == placeId }
    }

    private static func nameKey(_ value: String) -> String {
        let traditional = value.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? value
        let folded = traditional.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "臺", with: "台").replacingOccurrences(of: "麵", with: "面")
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
    private static func addressKey(_ value: String) -> String {
        LivePlaceAddress.display(value).precomposedStringWithCompatibilityMapping.lowercased()
            .components(separatedBy: .whitespacesAndNewlines).joined()
    }
    func match(_ place: Place) -> Entry? {
        let key = LivePublicDiscoveryVenueKey(savedPlace: place)
        let matches = entries.filter { row in
            // Only paired names/addresses from the approved canonical match.
            // Never combine a brand alias with another branch's address.
            if (row.matchedPlaces ?? []).contains(where: { known in
                known.hasValidProviderIdentity
                && (known.provider == nil || (key?.provider == known.provider && key?.id == known.providerPlaceId))
                && Self.nameKey(known.name) == Self.nameKey(place.name)
                && Self.addressKey(known.address) == Self.addressKey(place.address)
                && hypot((known.latitude - place.latitude) * 110540,
                         (known.longitude - place.longitude) * 111320 * cos(place.latitude * .pi / 180)) <= 65
            }) { return true }
            let distance = hypot((row.latitude - place.latitude) * 110540,
                                 (row.longitude - place.longitude) * 111320 * cos(place.latitude * .pi / 180))
            guard distance.isFinite, distance <= 65 else { return false }
            let identified = key.map { key in row.aliases.contains { $0.provider == key.provider && $0.id == key.id } } ?? false
            return identified || (Self.nameKey(row.name) == Self.nameKey(place.name)
                && Self.addressKey(row.address) == Self.addressKey(place.address))
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

@MainActor
struct LiveCreatorSourceSection: View {
    let entry: LiveCreatorCatalog.Entry
    @Environment(\.appLanguageSettings) private var language
    @State private var otherMentionsExpanded = false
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
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("Lala’s public list", "拉拉熊公開清單", "拉拉熊公开清单", "Lala の公開リスト", "Lala의 공개 리스트")).font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("live.place.creatorSources")
            Text(entry.lists.map { $0 == "visited" ? copy("Creator visited", "作者去過", "作者去过", "作成者が訪問済み", "작성자 방문함") : copy("Creator wants to go", "作者想去", "作者想去", "作成者が行きたい", "작성자 가고 싶음") }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            if let url = URL(string: "https://www.google.com/maps?cid=" + entry.cid) {
                Link(copy("View list place", "查看清單地點", "查看清单地点", "リストの場所を見る", "리스트 장소 보기"), destination: url).frame(minHeight: 44)
            }
            if let first = entry.posts.first {
                sourcePost(first)
            }
            if entry.posts.count > 1 {
                Button {
                    otherMentionsExpanded.toggle()
                } label: {
                    Label(copy("Other mentions (\(entry.posts.count - 1))", "其他提及（\(entry.posts.count - 1)）", "其他提及（\(entry.posts.count - 1)）", "その他の言及（\(entry.posts.count - 1)）", "다른 언급 (\(entry.posts.count - 1))"),
                          systemImage: otherMentionsExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline).frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain).foregroundStyle(EditsPalette.ink)
                .accessibilityIdentifier("live.place.otherMentions")
                .accessibilityValue(otherMentionsExpanded ? copy("Expanded", "已展開", "已展开", "展開済み", "펼쳐짐") : copy("Collapsed", "已收起", "已收起", "折りたたみ済み", "접힘"))
                if otherMentionsExpanded {
                    ForEach(Array(entry.posts.dropFirst())) { sourcePost($0) }
                }
            }
            Text(copy("Transcribed from the public list; originals may change.", "公開清單轉錄 · 原文可能更新", "转录自公开清单 · 原文可能会更新", "公開リストから転記・元投稿は変更される場合があります", "공개 리스트에서 옮겨 적음 · 원본은 변경될 수 있어요"))
                .font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: entry.id) { _, _ in otherMentionsExpanded = false }
    }

    private func sourcePost(_ post: LiveCreatorCatalog.Original) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: post.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if let url = URL(string: post.url) {
                Text("Threads · @\(post.author) · \(post.date)")
                    .font(.caption).foregroundStyle(EditsPalette.muted)
                Link(destination: url) {
                    Label(copy("Open original in Threads", "在 Threads 開啟原文", "在 Threads 中打开原文", "Threads で元の投稿を開く", "Threads에서 원본 열기"), systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .foregroundStyle(EditsPalette.ink)
                        .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("live.place.original." + post.id)
            }
        }
    }
}

/// Multi-photo gallery resolver for the Apple Maps-style Place Detail sheet.
/// Collects all verified business photos (up to 6: bundled, AMap/non-Google HTTPS,
/// verified Google Places / Railway-proxied URLs, and hydrated covers) with strict
/// deduplication and per-item Google attribution tracking.
enum LivePlaceDetailGallery {
    enum PhotoKind: Equatable {
        case bundled(LiveBundledBusinessPhoto)
        case remote(URL)
        case proxied(URL)
    }

    struct PhotoItem: Identifiable, Equatable {
        let id: String
        let kind: PhotoKind
        let requiresGoogleAttribution: Bool
        let isSavedSourceCover: Bool

        init(
            id: String,
            kind: PhotoKind,
            requiresGoogleAttribution: Bool,
            isSavedSourceCover: Bool = false
        ) {
            self.id = id
            self.kind = kind
            self.requiresGoogleAttribution = requiresGoogleAttribution
            self.isSavedSourceCover = isSavedSourceCover
        }
    }

    static let maxGalleryPhotos = 6

    /// Returns `true` when all visible gallery items have failed to load and
    /// fallback hydration (replacement photo / website image) has
    /// not yet been attempted in this detail presentation.
    static func shouldTriggerFallbackHydration(
        items: [PhotoItem],
        failedItemIDs: Set<String>,
        alreadyTriggered: Bool
    ) -> Bool {
        guard !alreadyTriggered, !items.isEmpty else { return false }
        return items.allSatisfy { failedItemIDs.contains($0.id) }
    }

    /// Extracts non-expired, non-Google `$0` cover URLs from a matched public venue.
    static func publicCoverURLs(
        from publicVenue: LivePublicDiscoveryVenue?,
        now: Date = Date(),
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> [URL] {
        guard let publicVenue else { return [] }
        var urls: [URL] = []
        var seen = Set<String>()
        for post in publicVenue.postsByHighlight {
            guard let cover = post.cover else { continue }
            if let expiry = PlaceMetaDateCoder.decode(cover.expiresAt), expiry <= now {
                continue
            }
            let candidate = LivePublicDiscoveryCover.validatedURL(cover.url, platform: post.platform)
                ?? URL(string: cover.url)
            if let url = candidate,
               LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL),
               seen.insert(url.absoluteString).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    static func extraPhotoInputs(
        from urls: [URL],
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> [(url: URL, requiresGoogleAttribution: Bool)] {
        urls.map { url in
            let isGoogle = GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url)
                || LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL)
            return (url: url, requiresGoogleAttribution: isGoogle)
        }
    }

    static func proxyFallbackURL(
        for item: PhotoItem,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> URL? {
        guard item.requiresGoogleAttribution, case .remote(let url) = item.kind else { return nil }
        return LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url, apiBaseURL: apiBaseURL)
    }

    /// Whether Google-attributed / Railway-proxied business photos may be rendered
    /// for `place` in Place Detail.
    ///
    /// When the traveler is in Mainland China (`platformAllowsGoogle == false`),
    /// Mainland China venues stay strictly AMap/non-Google only, whereas saved or
    /// viewed venues outside Mainland China (e.g., Taipei, Tokyo, global) may still
    /// render Railway-proxied Google business photos with required `Google Maps`
    /// attribution.
    static func allowsGoogleBusinessPhotos(
        for place: Place,
        platformAllowsGoogle: Bool = GoogleMapsPlatformAvailability.isAllowed()
    ) -> Bool {
        if platformAllowsGoogle { return true }
        guard place.hasValidCoordinate else { return false }
        let wgs = place.wgs84Coordinate
        return !ChinaCoordinateTransform.isInsideMainlandChina(
            latitude: wgs.latitude,
            longitude: wgs.longitude
        )
    }

    static func resolveItems(
        for place: Place,
        hydrated: LiveSavedPlacePhotoHydrator.HydratedCover?,
        extraPhotoURLs: [(url: URL, requiresGoogleAttribution: Bool)] = [],
        userPhotoURLs: [URL] = [],
        publicCoverURLs: [URL] = [],
        includeSavedSourceCover: Bool = false,
        allowsGooglePhotos: Bool? = nil,
        platformAllowsGoogle: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        hasDirectGoogleKey: Bool? = nil,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        hiddenPhotoKeys: Set<String> = []
    ) -> [PhotoItem] {
        let effectiveAllowsGooglePhotos = allowsGooglePhotos ?? allowsGoogleBusinessPhotos(
            for: place,
            platformAllowsGoogle: platformAllowsGoogle
        )
        let allowDirectGoogle = allowsGooglePhotos ?? platformAllowsGoogle
        var freeItems: [PhotoItem] = []
        var paidGoogleItems: [PhotoItem] = []
        var seen = Set<String>()

        func isHiddenURL(_ url: URL) -> Bool {
            !hiddenPhotoKeys.isEmpty && hiddenPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url))
        }

        func isValidHTTPS(_ url: URL) -> Bool {
            url.scheme?.lowercased() == "https"
                && (url.host?.isEmpty == false)
                && url.user == nil
                && url.password == nil
                && !isHiddenURL(url)
        }

        func appendFree(_ item: PhotoItem) {
            guard seen.insert(item.id).inserted else { return }
            freeItems.append(item)
        }

        func appendPaidGoogle(_ item: PhotoItem) {
            guard seen.insert(item.id).inserted else { return }
            paidGoogleItems.append(item)
        }

        func appendDirectOrProxiedGoogle(_ url: URL) {
            guard effectiveAllowsGooglePhotos, !isHiddenURL(url) else { return }
            let canDirect = allowDirectGoogle && (hasDirectGoogleKey ?? (GooglePlacesService.shared.authorizedPhotoRequest(for: url) != nil))
            if canDirect {
                appendPaidGoogle(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: true))
            } else if let proxied = LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url, apiBaseURL: apiBaseURL) {
                appendPaidGoogle(PhotoItem(id: proxied.absoluteString, kind: .proxied(proxied), requiresGoogleAttribution: true))
            } else if allowDirectGoogle {
                appendPaidGoogle(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: true))
            }
        }

        // Tier 0 ($0): User-captured / check-in uploaded photos always lead the gallery.
        for url in userPhotoURLs {
            guard isValidHTTPS(url),
                  !GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url),
                  !LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL) else { continue }
            appendFree(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: false))
        }

        // Tier 1 ($0): Bundled editorial venue photos.
        if let bundled = LiveBundledBusinessPhoto.resolve(place) {
            appendFree(PhotoItem(id: "bundled:\(bundled.id)", kind: .bundled(bundled), requiresGoogleAttribution: false))
        }
        if case .source(.business(.bundled(let photo))) = hydrated {
            appendFree(PhotoItem(id: "bundled:\(photo.id)", kind: .bundled(photo), requiresGoogleAttribution: false))
        }

        // Tier 2 ($0): Free verified non-Google URLs (businessPhotoUrls, publicCoverURLs, extraPhotoURLs, hydrated).
        let sourceImage = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        for raw in (place.businessPhotoUrls ?? []) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != sourceImage,
                  let url = URL(string: trimmed),
                  isValidHTTPS(url) else { continue }
            if GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url) {
                appendDirectOrProxiedGoogle(url)
            } else if LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL) {
                if effectiveAllowsGooglePhotos {
                    appendPaidGoogle(PhotoItem(id: url.absoluteString, kind: .proxied(url), requiresGoogleAttribution: true))
                }
            } else {
                appendFree(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: false))
            }
        }

        for url in publicCoverURLs {
            guard isValidHTTPS(url),
                  !GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url),
                  !LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL) else { continue }
            appendFree(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: false))
        }

        for extra in extraPhotoURLs {
            let trimmed = extra.url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != sourceImage,
                  isValidHTTPS(extra.url) else { continue }
            let isProxy = LiveRailwayPlacePhotoClient.isProxyPhotoURL(extra.url, apiBaseURL: apiBaseURL)
            let isDirectGoogle = GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(extra.url)
            let needsGoogle = extra.requiresGoogleAttribution || isProxy || isDirectGoogle
            if needsGoogle {
                guard effectiveAllowsGooglePhotos else { continue }
                if isDirectGoogle {
                    appendDirectOrProxiedGoogle(extra.url)
                    continue
                }
                if !isProxy && !allowDirectGoogle { continue }
                appendPaidGoogle(PhotoItem(
                    id: extra.url.absoluteString,
                    kind: isProxy ? .proxied(extra.url) : .remote(extra.url),
                    requiresGoogleAttribution: true
                ))
            } else {
                appendFree(PhotoItem(id: extra.url.absoluteString, kind: .remote(extra.url), requiresGoogleAttribution: false))
            }
        }

        if let hydrated {
            switch hydrated {
            case .source(.business(.available(let url))) where isValidHTTPS(url):
                appendFree(PhotoItem(id: url.absoluteString, kind: .remote(url), requiresGoogleAttribution: false))
            case .source(.googleBusiness(let url)):
                appendDirectOrProxiedGoogle(url)
            case .proxiedGoogle(let url):
                if effectiveAllowsGooglePhotos, !isHiddenURL(url) {
                    appendPaidGoogle(PhotoItem(id: url.absoluteString, kind: .proxied(url), requiresGoogleAttribution: true))
                }
            case .source(.business(.bundled)), .source(.savedSource), .socialImage, .source(.postPreview), .source(.missing), .source(.business), .missing:
                break
            }
        }

        // Tier 3 ($0): Saved social/post cover ordered strictly ahead of any legacy paid Google photo.
        if includeSavedSourceCover,
           let sourceImage, !sourceImage.isEmpty,
           let url = URL(string: sourceImage),
           isValidHTTPS(url),
           !GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url),
           !LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL) {
            appendFree(PhotoItem(
                id: url.absoluteString,
                kind: .remote(url),
                requiresGoogleAttribution: false,
                isSavedSourceCover: true
            ))
        }

        return Array((freeItems + paidGoogleItems).prefix(maxGalleryPhotos))
    }
}

/// Monochrome Edits-styled editor for a confirmed saved place's identity and personal note.
@MainActor
struct LiveSavedPlaceEditorSheet: View {
    let place: Place
    let onSave: (Place) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @State private var nameDraft: String
    @State private var addressDraft: String
    @State private var categoryDraft: PlaceCategory
    @State private var personalNoteDraft: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let preservedLegacyMetadata: String?

    init(place: Place, onSave: @escaping (Place) async throws -> Void) {
        self.place = place
        self.onSave = onSave
        let split = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl)
        _nameDraft = State(initialValue: place.name)
        _addressDraft = State(initialValue: place.address)
        _categoryDraft = State(initialValue: place.category)
        _personalNoteDraft = State(initialValue: split.personalNote)
        self.preservedLegacyMetadata = split.legacyMetadata
    }

    private var trimmedName: String {
        nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    fieldGroup(title: copy("Place name", "地點名稱", "地点名称", "場所名", "장소 이름")) {
                        TextField(copy("Place name", "地點名稱", "地点名称", "場所名", "장소 이름"), text: $nameDraft)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("live.place.editor.name")
                    }

                    fieldGroup(title: copy("Address", "地址", "地址", "住所", "주소")) {
                        TextField(copy("Address", "地址", "地址", "住所", "주소"), text: $addressDraft)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("live.place.editor.address")
                    }

                    fieldGroup(title: copy("Category", "分類", "分类", "カテゴリ", "카테고리")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(PlaceCategory.allCases, id: \.self) { category in
                                    let selected = categoryDraft == category
                                    Button {
                                        SaveHaptics.select()
                                        categoryDraft = category
                                    } label: {
                                        Label(category.displayName(language: language.language), systemImage: category.iconName)
                                            .font(.subheadline.weight(selected ? .bold : .medium))
                                            .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 36)
                                            .background(selected ? EditsPalette.ink : EditsPalette.searchField, in: Capsule())
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .savvyPressFeedback(prominent: selected)
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                                }
                            }
                        }
                    }

                    fieldGroup(title: copy("Personal note", "個人備註", "个人备注", "個人メモ", "개인 메모")) {
                        TextField(copy("What to order, who recommended it…", "必點、誰推薦的、想記下來的細節…", "必点菜、谁推荐的、想记下的细节…", "おすすめのメニュー、紹介してくれた人、覚えておきたいこと…", "추천 메뉴, 누가 추천했는지, 기억할 메모…"),
                                  text: $personalNoteDraft,
                                  axis: .vertical)
                            .lineLimit(3...6)
                            .padding(14)
                            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("live.place.editor.note")
                    }

                    if let errorMessage, !errorMessage.isEmpty {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.saveError)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EditsPalette.canvas.ignoresSafeArea())
            .foregroundStyle(EditsPalette.ink)
            .navigationTitle(copy("Edit place", "編輯地點", "编辑地点", "場所を編集", "장소 편집"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Cancel", "取消", "取消", "キャンセル", "취소")) { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Save", "儲存", "保存", "保存", "저장")) { saveChanges() }
                        .font(.body.weight(.semibold))
                        .disabled(isSaving || trimmedName.isEmpty)
                        .accessibilityIdentifier("live.place.editor.save")
                }
            }
        }
        .preferredColorScheme(.light)
    }

    private func fieldGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(EditsPalette.muted)
            content()
        }
    }

    private func saveChanges() {
        guard !isSaving, !trimmedName.isEmpty else { return }
        let updated = LivePlaceNotePersistence.applyingPersistedEdit(
            to: place,
            name: trimmedName,
            address: addressDraft.trimmingCharacters(in: .whitespacesAndNewlines),
            category: categoryDraft,
            personalNote: personalNoteDraft,
            preservedLegacyMetadata: preservedLegacyMetadata
        )
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await onSave(updated)
                await MainActor.run {
                    isSaving = false
                    SaveHaptics.stamp()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    SaveHaptics.warning()
                    errorMessage = copy(
                        "Couldn’t save your changes right now. Please try again.",
                        "暫時無法儲存變更，請稍後再試。",
                        "暂时无法保存更改，请稍后再试。",
                        "現在変更を保存できませんでした。もう一度お試しください。",
                        "지금은 변경 사항을 저장할 수 없어요. 다시 시도해 주세요."
                    )
                }
            }
        }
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
}

/// Focused monochrome Edits sheet for editing a saved place's personal note ("個人備註")
/// without touching place identity fields, while stripping legacy internal pipeline dumps on save.
@MainActor
struct LivePersonalNoteEditorSheet: View {
    let place: Place
    let canMigrateOpeningHours: Bool
    let onSaveNote: (String?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @State private var personalNoteDraft: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let preservedLegacyMetadata: String?

    init(
        place: Place,
        canMigrateOpeningHours: Bool = false,
        onSaveNote: @escaping (String?) async throws -> Void
    ) {
        self.place = place
        self.canMigrateOpeningHours = canMigrateOpeningHours
        self.onSaveNote = onSaveNote
        let split = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl)
        _personalNoteDraft = State(initialValue: split.personalNote)
        self.preservedLegacyMetadata = split.legacyMetadata
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: place.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField(
                        copy(
                            "Write a personal note…",
                            "寫下你的個人備註…",
                            "写下你的个人备注…",
                            "個人メモを書く…",
                            "개인 메모를 적어보세요…"
                        ),
                        text: $personalNoteDraft,
                        axis: .vertical
                    )
                    .lineLimit(5...12)
                    .padding(14)
                    .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
                    .accessibilityIdentifier("live.place.noteEditor.field")

                    if let errorMessage, !errorMessage.isEmpty {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.saveError)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EditsPalette.canvas.ignoresSafeArea())
            .foregroundStyle(EditsPalette.ink)
            .navigationTitle(copy("Personal note", "個人備註", "个人备注", "個人メモ", "개인 메모"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Cancel", "取消", "取消", "キャンセル", "취소")) { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Save", "儲存", "保存", "保存", "저장")) { saveNote() }
                        .font(.body.weight(.semibold))
                        .disabled(isSaving)
                        .accessibilityIdentifier("live.place.noteEditor.save")
                }
            }
        }
        .preferredColorScheme(.light)
    }

    private func saveNote() {
        guard !isSaving else { return }
        let combined = LivePlaceNotePersistence.persistedNote(
            personalNote: personalNoteDraft,
            preservedLegacyMetadata: preservedLegacyMetadata,
            place: place,
            canMigrateOpeningHours: canMigrateOpeningHours
        )
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await onSaveNote(combined)
                await MainActor.run {
                    isSaving = false
                    SaveHaptics.stamp()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    SaveHaptics.warning()
                    errorMessage = copy(
                        "Couldn’t save your note right now. Please try again.",
                        "暫時無法儲存備註，請稍後再試。",
                        "暂时无法保存备注，请稍后再试。",
                        "現在メモを保存できませんでした。もう一度お試しください。",
                        "지금은 메모를 저장할 수 없어요. 다시 시도해 주세요."
                    )
                }
            }
        }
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
}

/// Monochrome Edits-styled sheet for adding a saved place to a shared list.
@MainActor
struct LiveAddToSharedListSheet: View {
    let place: Place
    let lists: [SaveCollaborativeList]
    let onCreateList: (String) -> SaveCollaborativeList
    let onAddToList: (UUID) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @State private var newListTitle = ""
    @State private var statusMessage: String?
    @State private var isStatusError = false
    @State private var addedListIDs: Set<UUID>

    init(
        place: Place,
        lists: [SaveCollaborativeList],
        onCreateList: @escaping (String) -> SaveCollaborativeList,
        onAddToList: @escaping (UUID) throws -> Void
    ) {
        self.place = place
        self.lists = lists
        self.onCreateList = onCreateList
        self.onAddToList = onAddToList
        let placeIDString = place.id.uuidString
        let preContained = Set(lists.compactMap { list in
            list.items.contains { $0.sourceID == placeIDString } ? list.id : nil
        })
        _addedListIDs = State(initialValue: preContained)
    }

    private var editableLists: [SaveCollaborativeList] {
        lists.filter(\.canEdit)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(place.name)
                        .font(.headline)
                        .foregroundStyle(EditsPalette.ink)

                    HStack(spacing: 8) {
                        TextField(copy("New shared list name", "新共同清單名稱", "新共享清单名称", "新しい共有リスト名", "새 공유 리스트 이름"), text: $newListTitle)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            let title = newListTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !title.isEmpty else { return }
                            SaveHaptics.tap()
                            let created = onCreateList(title)
                            newListTitle = ""
                            add(to: created)
                        } label: {
                            Text(copy("Create & Add", "建立並加入", "创建并加入", "作成して追加", "만들고 추가"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(EditsPalette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(newListTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if editableLists.isEmpty {
                        Text(copy("Create a list above to organize places or share with friends.", "在上方建立一份清單，就能整理地點或與朋友共享。", "在上方创建一份清单，就能整理地点或与朋友共享。", "上でリストを作成すると、場所を整理したり友だちと共有したりできます。", "위에서 리스트를 만들면 장소를 정리하거나 친구와 공유할 수 있어요."))
                            .font(.subheadline)
                            .foregroundStyle(EditsPalette.muted)
                            .padding(.top, 4)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(editableLists) { list in
                                let alreadyAdded = addedListIDs.contains(list.id)
                                Button {
                                    SaveHaptics.tap()
                                    add(to: list)
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(list.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(EditsPalette.ink)
                                            Text(copy("\(list.items.count) \(list.items.count == 1 ? "place" : "places")", "\(list.items.count) 個地點", "\(list.items.count) 个地点", "\(list.items.count) 件", "장소 \(list.items.count)곳"))
                                                .font(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(EditsPalette.muted)
                                        }
                                        Spacer()
                                        Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(alreadyAdded ? EditsPalette.ink : EditsPalette.muted)
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                                    .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .savvyPressFeedback()
                            }
                        }
                    }

                    if let statusMessage, !statusMessage.isEmpty {
                        Label(statusMessage, systemImage: isStatusError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isStatusError ? Color.saveError : EditsPalette.ink)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EditsPalette.canvas.ignoresSafeArea())
            .foregroundStyle(EditsPalette.ink)
            .navigationTitle(copy("Add to shared list", "加入共同清單", "加入共享清单", "共有リストに追加", "공유 리스트에 추가"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成", "完成", "完了", "완료")) { dismiss() }
                        .font(.body.weight(.semibold))
                }
            }
        }
        .preferredColorScheme(.light)
    }

    private func add(to list: SaveCollaborativeList) {
        do {
            try onAddToList(list.id)
            addedListIDs.insert(list.id)
            isStatusError = false
            SaveHaptics.stamp()
            statusMessage = copy("Added to \(list.title).", "已加入「\(list.title)」。", "已加入“\(list.title)”。", "「\(list.title)」に追加しました。", "'\(list.title)'에 추가했어요.")
        } catch {
            isStatusError = true
            SaveHaptics.warning()
            statusMessage = copy(
                "Couldn’t add to this list right now. Please try again.",
                "暫時無法加入這份清單，請稍後再試。",
                "暂时无法加入此清单，请稍后再试。",
                "現在このリストに追加できませんでした。もう一度お試しください。",
                "지금은 이 리스트에 추가할 수 없어요. 다시 시도해 주세요."
            )
        }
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
}

private struct LivePlacePhotoSkeletonView: View {
    let reduceMotion: Bool
    @State private var isPulsing = false

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(EditsPalette.searchField)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(EditsPalette.hairline.opacity(0.75), lineWidth: 0.5)
            )
            .opacity(reduceMotion ? 1.0 : (isPulsing ? 0.58 : 1.0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    isPulsing = true
                }
            }
            .accessibilityHidden(true)
    }
}
#endif
