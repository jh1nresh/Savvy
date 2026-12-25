import SwiftUI
import UIKit
import PhotosUI
import Vision
import ImageIO

struct SavedAddDismissLock: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// Modern Edits Monochrome Light + Liquid Glass capture sheet (`存一個地方`).
/// Preserves the exact import / analyze / single-place confirmation pipeline and all
/// `capture.*` / `ai.quotaExhausted` accessibility identifiers.
struct SaveCaptureFlowView: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let tripName: String?
    let initialText: String
    let existingPlaces: [Place]
    let onDraftChange: (String) -> Void
    let onImport: (String) async throws -> [UUID]
    let onSaveGoogleTakeoutImport: ([ImportedPlaceDraft]) async throws -> GoogleTakeoutSaveSummary
    let onComplete: ([UUID]) -> Void
    let onCancel: () -> Void
    let onSearchNearby: () -> Void
    var resolveSingleCandidate: (([UUID]) -> PlaceReviewCandidate?)? = nil
    var resolveBatchCandidates: (([UUID]) -> [PlaceReviewCandidate])? = nil
    var onConfirmSingleCandidate: ((PlaceReviewCandidate) async throws -> Place)? = nil
    var onSavedSinglePlace: ((Place) -> Void)? = nil
    var onSavedBatchPlaces: (([Place]) -> Void)? = nil
    var onDeferSingleCandidate: (([UUID]) -> Void)? = nil
    var onDeferBatchCandidates: (([UUID]) -> Void)? = nil
    var initialMode: SaveCaptureInitialMode = .standard
    var savedAddDrafts: Binding<SaveCaptureDraftState>? = nil
    var photoLoadTimeoutNanoseconds: UInt64 = SaveCaptureFlowView.defaultPhotoLoadTimeoutNanoseconds
    @State private var sharedText = ""
    @State private var isAnalyzing = false
    @State private var analyzeTask: Task<Void, Never>?
    @State private var activeAnalyzeToken: UUID?
    @State private var pendingSingleCandidate: PlaceReviewCandidate?
    @State private var pendingSingleCandidateIDs: [UUID] = []
    @State private var isConfirmingSinglePlace = false
    @State private var singlePlaceHandled = false
    @State private var pendingBatchPlan: SaveCaptureBatchConfirmPolicy.BatchPlan?
    @State private var batchSelectedIDs: Set<UUID> = []
    @State private var isConfirmingBatch = false
    @State private var batchHandled = false
    @State private var batchResultSummary: String?
    @State private var hasProbableClipboardURL = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isPhotoPickerPresented = false
    @State private var initialModeGate = SaveCaptureInitialModeGate()
    @State private var isReadingPhoto = false
    @State private var photoReadTask: Task<Void, Never>?
    @State private var activePhotoReadToken: UUID?
    @State private var errorMessage: String?
    @State private var isGoogleMapsListHelperExpanded = false
    @State private var isGoogleTakeoutPresented = false
    @FocusState private var isInputFocused: Bool
    @State private var detent: PresentationDetent = Self.raisedMediumDetent
    @State private var entitlements = SaveEntitlementStore.shared
    @State private var aiConsentStore = SaveAIConsentStore.shared
    @State private var showAIConsentSheet = false

    private enum Appearance {
        static let paper = Color.white
        static let contentBackground = Color.white
        static let surface = Color(hex: "F2F2F5")
        static let card = Color(hex: "F2F2F5")
        static let pill = Color(hex: "E5E5EA")
        static let border = Color(hex: "E5E5EA")
        static let ink = Color(hex: "111111")
        static let muted = Color(hex: "6E6E73")
        static let disabledInk = Color(hex: "8E8E93")
        static let disabledButtonInk = Color(hex: "55555A")
        static let action = Color(hex: "111111")
        static let actionInk = Color.white
        static let errorInk = Color.saveError
        static let inputRadius: CGFloat = 18
        static let cardRadius: CGFloat = 20
        static let ctaHeight: CGFloat = 50
        static func body(_ size: CGFloat) -> Font { .system(size: size) }
        static func strong(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
    }

    @ScaledMetric(relativeTo: .body) private var scaledControlHeight = Appearance.ctaHeight
    private var controlHeight: CGFloat {
        max(Appearance.ctaHeight, scaledControlHeight)
    }

    /// Medium + 40pt so the Home peek matches the locked capture mock.
    private static var raisedMediumDetent: PresentationDetent {
        .height((UIScreen.main.bounds.height * 0.5) + 40)
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var source: SaveCaptureAddSource = .link
    @State private var draftState = SaveCaptureDraftState()
    @State private var hasHydratedInitialDraft = false

    private var isAddInput: Bool {
        initialMode == .savedAdd && pendingSingleCandidate == nil && pendingBatchPlan == nil &&
            !isGoogleTakeoutPresented && !showAIConsentSheet
    }

    private var dockInputHeight: CGFloat {
        guard isAddInput && !dynamicTypeSize.isAccessibilitySize else { return .infinity }
        if errorMessage != nil || isReadingPhoto || isAIQuotaExhausted || (source == .photo && !trimmedText.isEmpty) {
            return 368
        }
        return sharedText.isEmpty ? 240 : 290
    }

    private var captureTitle: String {
        if initialMode == .savedAdd {
            if pendingSingleCandidate != nil {
                return localized("Confirm place", "確認地點", "确认地点", "場所を確認", "장소 확인")
            }
            if pendingBatchPlan != nil {
                return localized("Choose places", "選擇要收藏的地點", "选择要收藏的地点", "保存する場所を選択", "저장할 장소 선택")
            }
            return localized("Add to Saved", "新增收藏", "新增收藏", "保存先に追加", "저장 목록에 추가")
        }
        return localized("Save a place", "存一個地方", "存一个地方", "場所を保存", "장소 저장하기")
    }

    private func sourceTitle(_ value: SaveCaptureAddSource) -> String {
        switch value {
        case .link: localized("Link or name", "連結或店名", "链接或店名", "リンク・店名", "링크 또는 이름")
        case .photo: localized("Screenshot", "截圖", "截图", "スクショ", "스크린샷")
        case .list: localized("Import list", "匯入清單", "导入清单", "リスト取込", "목록 가져오기")
        }
    }

    private func mutateDraftState(
        _ mutate: (inout SaveCaptureDraftState) -> Void,
        linkFallback: (() -> Void)? = nil
    ) {
        mutate(&draftState)
        if let savedAddDrafts {
            var updated = savedAddDrafts.wrappedValue
            mutate(&updated)
            savedAddDrafts.wrappedValue = updated
        } else {
            linkFallback?()
        }
    }

    private func persistDraft(_ draft: String, for targetSource: SaveCaptureAddSource) {
        mutateDraftState(
            { $0.update(draft, for: targetSource) },
            linkFallback: targetSource == .link ? { onDraftChange(draft) } : nil
        )
    }

    private func selectAddSource(_ tab: SaveCaptureAddSource) {
        guard tab != source, !isBusy else { return }
        isInputFocused = false
        if sharedText != draftState.text(for: source) {
            persistDraft(sharedText, for: source)
        }
        mutateDraftState { $0.selectSource(tab) }
        source = tab
        sharedText = draftState.text(for: tab)
        errorMessage = nil
        SaveHaptics.select()
    }

    private func clearSubmittedDraft(for submittedSource: SaveCaptureAddSource) {
        if source == submittedSource {
            sharedText = ""
        }
        mutateDraftState(
            { $0.clear(submittedSource) },
            linkFallback: submittedSource == .link ? { onDraftChange("") } : nil
        )
    }

    private var addPanel: some View {
        VStack(spacing: 12) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 1))
            layout {
                ForEach(SaveCaptureAddSource.allCases, id: \.self) { tab in
                    Button {
                        selectAddSource(tab)
                    } label: {
                        Text(sourceTitle(tab))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2).minimumScaleFactor(0.82)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(source == tab ? Color.white : Appearance.ink)
                            .background(source == tab ? Appearance.ink : Color.clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == source ? .isSelected : [])
                    .accessibilityIdentifier("capture.mode.\(tab.rawValue)")
                }
            }
            .disabled(isBusy)
            .padding(4)
            .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 26))

            if source == .photo {
                let row = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                row {
                    HStack(spacing: 8) {
                        Image(systemName: "photo").accessibilityHidden(true)
                        Text(localized("Find a place in a photo", "從照片找店", "从照片找店", "写真から探す", "사진으로 찾기"))
                            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        isInputFocused = false
                        selectedPhoto = nil
                        isPhotoPickerPresented = true
                    } label: {
                        Text(localized("Choose photo", "選擇照片", "选择照片", "写真を選択", "사진 선택"))
                            .modifier(AddActionStyle())
                    }
                    .accessibilityIdentifier("capture.fromPhoto")
                    .disabled(isBusy)
                }
                .padding(8).padding(.leading, 6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
            }
            if source != .photo || (!sharedText.isEmpty && !isAnalyzing) {
                inputField
                if dynamicTypeSize.isAccessibilitySize && !isBusy { inlineAction }
            }

            if isAnalyzing {
                HStack {
                    ProgressView()
                    Text(localized("Analyzing…", "分析中…", "分析中…", "分析中…", "분석 중…"))
                    Spacer()
                    Button(localized("Cancel", "取消", "取消", "キャンセル", "취소")) { cancelAnalysis() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("capture.cancelAnalysis")
                }
            } else if source == .list {
                takeoutSecondaryLink
            } else if !isReadingPhoto {
                Text(source == .photo
                     ? localized("Choose a screenshot or food photo.", "選一張截圖或美食照，辨識店家。", "选一张截图或美食照，识别店家。", "スクショや料理の写真を選択。", "스크린샷이나 음식 사진을 선택하세요.")
                     : localized("IG, Threads, RedNote, Google Maps", "支援 IG、Threads、小紅書、Google Maps", "支持 IG、Threads、小红书、Google Maps", "IG・Threads・小紅書・Google Maps", "IG · Threads · 샤오홍슈 · Google Maps"))
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            if isAIQuotaExhausted { quotaMessage }
        }
        .foregroundStyle(Appearance.ink)
    }

    private struct AddActionStyle: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(Color.white).background(Appearance.ink, in: Capsule())
        }
    }

    private var submitTitle: String {
        if source == .list { return localized("Preview", "預覽", "预览", "プレビュー", "미리보기") }
        if source == .photo || SaveSourceHandle.containsHTTPURL(trimmedText) {
            return localized("Analyze", "分析", "分析", "分析", "분석")
        }
        return localized("Search", "搜尋", "搜索", "検索", "검색")
    }

    private func submitPanelDraft() {
        guard !isBusy else { return }
        isInputFocused = false
        if source == .list && !Self.isListLink(trimmedText) {
            errorMessage = localized("Paste a public Google Maps list link.", "請貼上 Google Maps 公開清單連結。", "请粘贴 Google Maps 公开清单链接。", "Google マップの公開リストのリンクを貼り付けてください。", "Google 지도 공개 목록 링크를 붙여넣으세요.")
            return
        }
        analyze()
    }

    static func isListLink(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), url.user == nil, url.password == nil, url.port == nil else { return false }
        // Short shares resolve through the same import service as full list URLs.
        if host == "maps.app.goo.gl" { return url.path.count > 1 }
        return GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: text, title: nil, text: nil, metadataTitle: nil, metadataDescription: nil
        )
    }

    @ViewBuilder private var inlineAction: some View {
        if trimmedText.isEmpty {
            if hasProbableClipboardURL && !isBusy {
                PasteButton(payloadType: String.self) { @Sendable [requested = source] strings in
                    Task { @MainActor in
                        guard isAddInput, source == requested, !isBusy, trimmedText.isEmpty else { return }
                        handleZeroPromptPaste(strings)
                        if !trimmedText.isEmpty { submitPanelDraft() }
                    }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleOnly)
                .accessibilityIdentifier("capture.clipboardURLPasteButton")
            } else {
                Button {
                    pasteFromClipboard()
                    if !trimmedText.isEmpty { submitPanelDraft() }
                } label: {
                    Text(localized("Paste", "貼上", "粘贴", "ペースト", "붙여넣기")).modifier(AddActionStyle())
                }
                .accessibilityIdentifier("capture.paste")
            }
        } else {
            Button { submitPanelDraft() } label: { Text(submitTitle).modifier(AddActionStyle()) }
                .disabled(!canSubmitDraft)
                .accessibilityIdentifier("capture.analyze")
        }
    }


    @ViewBuilder private var captureSurface: some View {
        if isGoogleTakeoutPresented {
            NavigationStack {
                GoogleTakeoutImportView(
                    existingPlaces: existingPlaces,
                    onSave: onSaveGoogleTakeoutImport,
                    onClose: { isGoogleTakeoutPresented = false }
                )
            }
        } else {
            captureStack
                .photosPicker(isPresented: $isPhotoPickerPresented, selection: $selectedPhoto, matching: .images)
        }
    }

    var body: some View {
        Group {
            if initialMode == .savedAdd {
                captureSurface
                    .frame(maxHeight: dockInputHeight, alignment: .bottom)
                    .preference(key: SavedAddDismissLock.self, value: isConfirmingSinglePlace || isConfirmingBatch)
            } else {
                captureSurface
                    .interactiveDismissDisabled(isConfirmingSinglePlace || isConfirmingBatch)
                    .presentationDetents([Self.raisedMediumDetent, .large], selection: $detent)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Appearance.paper)
            }
        }
        .preferredColorScheme(.light)
        .tint(Appearance.ink)
        .replacingWithAIConsent(when: showAIConsentSheet) {
            SaveAIConsentSheet(
                consentStore: aiConsentStore,
                onAgree: {
                    guard showAIConsentSheet else { return }
                    showAIConsentSheet = false
                    analyze()
                },
                onDecline: {
                    showAIConsentSheet = false
                }
            )
        }
        // Keep capture.flow on the cover root. Without `.contain`, the
        // identifier collapses this Group and hides takeout.import.root
        // after the in-sheet swap. Do not remount Postal Import.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture.flow")
        .onAppear {
            guard !hasHydratedInitialDraft else { return }
            hasHydratedInitialDraft = true
            if initialMode == .savedAdd, let savedAddDrafts {
                let hydrated = savedAddDrafts.wrappedValue
                let restoredSource = hydrated.initialSavedAddSource
                draftState = hydrated
                source = restoredSource
                sharedText = hydrated.text(for: restoredSource)
            } else {
                draftState = SaveCaptureDraftState(link: initialText)
                source = .link
                if sharedText.isEmpty {
                    sharedText = initialText
                }
            }
        }
        .onDisappear {
            if hasHydratedInitialDraft,
               pendingSingleCandidate == nil,
               pendingBatchPlan == nil,
               sharedText != draftState.text(for: source) {
                persistDraft(sharedText, for: source)
            }
            cancelAnalysis()
            cancelPhotoRead()
        }
        .task {
            await entitlements.refresh()
        }
        .task {
            await refreshClipboardURLHint()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshClipboardURLHint() }
        }
        .task {
            let effect = initialModeGate.consume(
                mode: initialMode,
                isGoogleTakeoutPresented: isGoogleTakeoutPresented,
                isBusy: isBusy,
                hasPendingSingleCandidate: pendingSingleCandidate != nil || pendingBatchPlan != nil,
                hasInitialText: !initialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            switch effect {
            case .none:
                break
            case .openPhotoPicker:
                isInputFocused = false
                selectedPhoto = nil
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled,
                      !isGoogleTakeoutPresented,
                      !isBusy,
                      pendingSingleCandidate == nil,
                      pendingBatchPlan == nil else { return }
                isPhotoPickerPresented = true
            case .showEmptyClipboardFeedback:
                SaveHaptics.warning()
                errorMessage = SaveCaptureClipboardAction.emptyClipboardMessage(language: languageSettings.language)
                isInputFocused = true
            }
        }
        .onChange(of: selectedPhoto) { _, newPhoto in
            guard let newPhoto else { return }
            startReadingSelectedPhoto(newPhoto)
        }
        .onChange(of: sharedText) { _, draft in
            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               errorMessage == SaveCaptureClipboardAction.emptyClipboardMessage(language: languageSettings.language) {
                errorMessage = nil
            }
            guard hasHydratedInitialDraft, draft != draftState.text(for: source) else { return }
            persistDraft(draft, for: source)
        }
    }

    @ViewBuilder private var captureStack: some View {
        if initialMode == .savedAdd {
            captureContents
        } else {
            NavigationStack { captureContents }
        }
    }

    private var captureContents: some View {
        Group {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.top, initialMode == .savedAdd ? 0 : 18)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let candidate = pendingSingleCandidate {
                            singlePlaceConfirmCard(candidate)
                        } else if let batchPlan = pendingBatchPlan {
                            batchPlaceConfirmCard(batchPlan)
                        } else if isAddInput {
                            addPanel
                        } else {
                            inputField

                            if hasProbableClipboardURL && trimmedText.isEmpty && !isBusy {
                                clipboardURLPasteHintBar
                            }

                            optionRows

                            if isGoogleMapsListHelperExpanded {
                                googleMapsListHelperCard
                            }

                            if let recentSavedPlace {
                                recentSaveCard(recentSavedPlace)
                            }

                            takeoutSecondaryLink
                        }

                        if isReadingPhoto {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(Appearance.ink)
                                Text(localized(
                                    "Reading photo…",
                                    "讀取照片中…",
                                    "正在读取照片…",
                                    "写真を読み取り中…",
                                    "사진 읽는 중…"
                                ))
                                    .font(Appearance.body(13))
                                    .foregroundStyle(Appearance.muted)
                                Spacer(minLength: 8)
                                Button {
                                    SaveHaptics.tap()
                                    cancelPhotoRead()
                                } label: {
                                    Text(localized("Cancel", "取消", "取消", "キャンセル", "취소"))
                                        .font(Appearance.strong(13))
                                        .foregroundStyle(Appearance.ink)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(Appearance.pill, in: Capsule())
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("capture.cancelPhotoRead")
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Appearance.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Appearance.border, lineWidth: 0.5)
                            )
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("capture.readingPhoto")
                        }

                        if let errorMessage {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Appearance.errorInk)
                                    .padding(.top, 1)
                                    .accessibilityHidden(true)
                                Text(errorMessage)
                                    .font(Appearance.body(13))
                                    .foregroundStyle(Appearance.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Appearance.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Appearance.border, lineWidth: 0.5)
                            )
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("capture.error")
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, SaveSpace.lg)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)

                if !isAddInput && pendingSingleCandidate == nil && pendingBatchPlan == nil {
                    // Keep Save as a real sibling. A bottom `safeAreaInset`
                    // painted over Import file so the in-sheet Postal swap
                    // never ran (run 40041793245 hierarchy: both frames
                    // at y≈746 on the half-screen detent).
                    captureSaveBar
                }
            }
            .padding(.horizontal, initialMode == .savedAdd ? 0 : 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(initialMode == .savedAdd ? Color.clear : Appearance.contentBackground)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var quotaMessage: some View {
        Text(localized(
            "AI assist is unavailable right now. You can still save a link or import a file.",
            "目前無法使用 AI 協助。仍可從連結或檔案存地點。",
            "目前无法使用 AI 协助。仍可通过链接或文件保存地点。",
            "現在 AI アシストは利用できません。リンクの保存やファイルのインポートは引き続き行えます。",
            "지금은 AI 지원을 사용할 수 없어요. 링크 저장이나 파일 가져오기는 계속할 수 있습니다."
        ))
        .font(Appearance.body(12.5))
        .foregroundStyle(Appearance.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("ai.quotaExhausted")
    }

    private var captureSaveBar: some View {
        VStack(spacing: 10) {
            if isAIQuotaExhausted {
                quotaMessage
            }

            Button {
                SaveHaptics.tap()
                analyze()
            } label: {
                HStack(spacing: 8) {
                    if isAnalyzing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Appearance.disabledButtonInk)
                    } else if canSubmitDraft {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    Text(isAnalyzing
                         ? localized(
                             "Analyzing…",
                             "分析中…",
                             "分析中…",
                             "分析中…",
                             "분석 중…"
                         )
                         : localized(
                             "Analyze & save",
                             "開始分析並儲存",
                             "开始分析并保存",
                             "解析して保存",
                             "분석하고 저장"
                         ))
                }
                .font(Appearance.strong(15.5))
                .foregroundStyle(canSubmitDraft ? Appearance.actionInk : Appearance.disabledButtonInk)
                .frame(maxWidth: .infinity)
                .frame(height: controlHeight)
                .background(
                    canSubmitDraft ? Appearance.action : Appearance.pill,
                    in: Capsule()
                )
            }
            .disabled(!canSubmitDraft)
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("capture.analyze")

            if isAnalyzing {
                Button {
                    SaveHaptics.tap()
                    cancelAnalysis()
                } label: {
                    Text(localized(
                        "Cancel analysis",
                        "取消分析",
                        "取消分析",
                        "解析をキャンセル",
                        "분석 취소"
                    ))
                    .font(Appearance.strong(14))
                    .foregroundStyle(Appearance.muted)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("capture.cancelAnalyze")
            }

            Text(savedCountText)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Appearance.muted)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Appearance.surface, in: Capsule())
                .accessibilityIdentifier("capture.savedCount")
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Appearance.contentBackground)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(captureTitle)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(Appearance.ink)
                if initialMode != .savedAdd {
                    Text(headerSubtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Appearance.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("capture.header")

            Button {
                SaveHaptics.tap()
                if isAnalyzing {
                    cancelAnalysis()
                    onCancel()
                } else if pendingSingleCandidate != nil {
                    deferSinglePlaceConfirmation()
                } else if pendingBatchPlan != nil {
                    deferBatchPlaceConfirmation()
                } else {
                    onCancel()
                }
            } label: {
                closeButtonBadge
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .savvyPressFeedback()
            .disabled(isConfirmingSinglePlace || isConfirmingBatch)
            .accessibilityLabel(localized(
                "Close capture",
                "關閉新增線索",
                "关闭新增线索",
                "取り込みを閉じる",
                "단서 추가 닫기"
            ))
            .accessibilityIdentifier("capture.close")
            .offset(x: 4, y: -4)
        }
    }

    private var headerSubtitle: String {
        if let tripName {
            return localized(
                "Adding to \(tripName) · IG, Threads, Xiaohongshu or Maps",
                "加入「\(tripName)」・IG · Threads · 小紅書 · 地圖連結或店名",
                "添加到“\(tripName)”· IG · Threads · 小红书 · 地图链接或店名",
                "「\(tripName)」に追加 · IG・Threads・小紅書・マップのリンクや店名",
                "‘\(tripName)’에 추가 · IG·Threads·샤오홍슈·지도 링크 또는 장소명"
            )
        }
        return localized(
            "IG · Threads · Xiaohongshu · Google Maps link or name",
            "IG · Threads · 小紅書 · Google Maps 連結或店名",
            "IG · Threads · 小红书 · Google Maps 链接或店名",
            "IG・Threads・小紅書・Google マップのリンクや店名",
            "IG · Threads · 샤오홍슈 · Google Maps 링크 또는 장소명"
        )
    }

    @ViewBuilder
    private var closeButtonBadge: some View {
        let icon = Image(systemName: "xmark")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Appearance.ink)
            .frame(width: 34, height: 34)
        if #available(iOS 26.0, *) {
            icon
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            icon
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Appearance.border, lineWidth: 0.75))
        }
    }

    private var inputField: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: source == .list ? "list.bullet" : "link")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(sharedText.isEmpty ? Appearance.muted : Appearance.ink)
                .frame(width: 22)
                .accessibilityHidden(true)

            ZStack(alignment: .topLeading) {
                // Hidden sizing text gives TextEditor clean intrinsic height for 1..3 lines
                // without clipping wrapped URLs while preserving UITextView for UI tests.
                Text(sharedText.isEmpty ? " " : sharedText + " ")
                    .font(Appearance.body(15))
                    .lineLimit(3)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(0)
                    .accessibilityHidden(true)

                if sharedText.isEmpty {
                    Text(source == .list ? localized("Google Maps list link", "Google Maps 清單連結", "Google Maps 清单链接", "Google マップのリスト", "Google 지도 목록 링크") : localized(
                        "Paste a link or type a place name…",
                        "貼上連結或輸入店名…",
                        "粘贴链接或输入店名…",
                        "リンクを貼り付けるか店名を入力…",
                        "링크를 붙여넣거나 장소 이름을 입력하세요…"
                    ))
                        .font(Appearance.body(15))
                        .foregroundStyle(Appearance.muted)
                        .lineLimit(1)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $sharedText)
                    .font(Appearance.body(15))
                    .foregroundStyle(Appearance.ink)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, -5)
                    .focused($isInputFocused)
                    .disabled(isBusy)
                    .accessibilityLabel(localized(
                        "Link or note",
                        "連結或筆記",
                        "链接或笔记",
                        "リンクまたはメモ",
                        "링크 또는 메모"
                    ))
                    .accessibilityIdentifier("capture.input")
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button(localized(
                                "Done",
                                "完成",
                                "完成",
                                "完了",
                                "완료"
                            )) { isInputFocused = false }
                                .savvyPressFeedback(plain: false)
                                .accessibilityIdentifier("capture.keyboardDone")
                        }
                    }
            }
            .frame(minHeight: 36)

            if !sharedText.isEmpty && !isBusy {
                Button {
                    SaveHaptics.tap()
                    sharedText = ""
                    errorMessage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Appearance.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(localized(
                    "Clear input",
                    "清除輸入",
                    "清除输入",
                    "入力をクリア",
                    "입력 지우기"
                ))
                .accessibilityIdentifier("capture.clear")
            }
            if isAddInput && !dynamicTypeSize.isAccessibilitySize && !isBusy { inlineAction }
        }
        .padding(.leading, 14)
        .padding(.trailing, sharedText.isEmpty && !isAddInput ? 14 : 8)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .background(isAddInput ? Color.white : Appearance.surface, in: RoundedRectangle(cornerRadius: Appearance.inputRadius, style: .continuous))
        .savvyInputFeedback()
        .overlay {
            RoundedRectangle(cornerRadius: Appearance.inputRadius, style: .continuous)
                .stroke(isInputFocused ? Appearance.ink.opacity(0.28) : Appearance.border, lineWidth: isInputFocused ? 1 : 0.5)
        }
    }

    private var optionRows: some View {
        VStack(spacing: 0) {
            optionRow(
                systemImage: "doc.on.clipboard",
                title: localized(
                    "Paste link",
                    "貼上連結",
                    "粘贴链接",
                    "リンクを貼り付け",
                    "링크 붙여넣기"
                ),
                subtitle: localized(
                    "Quick import from clipboard",
                    "從剪貼簿快速匯入",
                    "从剪贴板快速导入",
                    "クリップボードからすぐに取り込む",
                    "클립보드에서 빠르게 가져오기"
                ),
                identifier: "capture.paste"
            ) {
                pasteFromClipboard()
            }

            rowHairline

            optionRow(
                systemImage: "photo.on.rectangle.angled",
                title: localized(
                    "From photo",
                    "從照片找店",
                    "从照片找店",
                    "写真から探す",
                    "사진에서 찾기"
                ),
                subtitle: localized(
                    "Auto-detect from screenshot or food photo",
                    "截圖或美食照片自動辨識",
                    "截图或美食照片自动识别",
                    "スクショや料理写真から自動判定",
                    "스크린샷이나 음식 사진에서 자동 인식"
                ),
                identifier: "capture.fromPhoto"
            ) {
                isInputFocused = false
                selectedPhoto = nil
                isPhotoPickerPresented = true
            }

            rowHairline

            optionRow(
                systemImage: "map",
                title: localized(
                    "Import Google Maps List",
                    "匯入 Google Maps 清單",
                    "导入 Google Maps 列表",
                    "Google マップのリストをインポート",
                    "Google Maps 리스트 가져오기"
                ),
                subtitle: localized(
                    "Paste a public list link to batch import",
                    "貼上公開清單連結，一鍵批量匯入",
                    "粘贴公开列表链接，一键批量导入",
                    "公開リストのリンクを貼って一括インポート",
                    "공개 리스트 링크를 붙여넣어 한 번에 가져오기"
                ),
                identifier: "capture.importGoogleMapsList"
            ) {
                isInputFocused = false
                errorMessage = nil
                SaveHaptics.select()
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    isGoogleMapsListHelperExpanded.toggle()
                }
                if isGoogleMapsListHelperExpanded {
                    detent = .large
                }
            }
            .disabled(isAnalyzing)
            .accessibilityLabel(localized(
                "Import Google Maps List",
                "匯入 Google Maps 清單",
                "导入 Google Maps 列表",
                "Google マップのリストをインポート",
                "Google Maps 리스트 가져오기"
            ))
        }
        .background(Appearance.card, in: RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.5)
        }
        .disabled(isBusy)
    }

    private var googleMapsListHelperCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "map.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Appearance.ink)
                    .frame(width: 28, height: 28)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(Appearance.border, lineWidth: 0.5))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(localized(
                        "How to import a Google Maps list",
                        "一鍵匯入 Google Maps 公開清單",
                        "一键导入 Google Maps 公开列表",
                        "Google マップの公開リストを取り込む方法",
                        "Google Maps 공개 리스트 가져오는 방법"
                    ))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Appearance.ink)
                    Text(
                        localized(
                            "In Google Maps or Google Saved, tap Share on a list and set it to Public → copy the link and paste below to extract all places.",
                            "在 Google Maps 或 Google Saved 清單按「分享」設為公開 → 複製連結貼上，自動批量抽出所有店家。",
                            "在 Google Maps 或 Google Saved 列表中点击“分享”设为公开 → 复制链接粘贴到下方，自动批量提取所有店铺。",
                            "Google マップまたは Google Saved のリストで「共有」をタップして公開に設定 → リンクをコピーして下に貼り付けると、すべての場所を一括抽出します。",
                            "Google Maps 또는 Google Saved 리스트에서 ‘공유’를 눌러 공개로 설정한 뒤 링크를 복사해 아래에 붙여넣으면 모든 장소를 한 번에 추출합니다."
                        )
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(Appearance.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                SaveHaptics.tap()
                pasteAndAnalyzeGoogleMapsList()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.footnote.weight(.semibold))
                    Text(localized(
                        "Paste list link & import",
                        "貼上清單連結並解析",
                        "粘贴列表链接并解析",
                        "リストリンクを貼って読み込む",
                        "리스트 링크 붙여넣고 가져오기"
                    ))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Appearance.actionInk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Appearance.action, in: Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .disabled(isBusy)
            .accessibilityIdentifier("capture.gmapsListPasteAndImport")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Appearance.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.75)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture.gmapsListHelper")
    }

    private var takeoutSecondaryLink: some View {
        Button {
            isInputFocused = false
            detent = .large
            isPhotoPickerPresented = false
            isGoogleTakeoutPresented = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isAddInput ? "folder" : "square.and.arrow.down")
                    .font(.system(size: isAddInput ? 15 : 11.5, weight: .medium))
                Text(isAddInput ? localized(
                    "Import Google Takeout file", "匯入 Google Takeout 檔案", "导入 Google Takeout 文件",
                    "Google Takeout ファイルを読み込む", "Google Takeout 파일 가져오기"
                ) : localized(
                    "Or import Google Takeout file",
                    "或匯入 Google Takeout 檔案",
                    "或导入 Google Takeout 文件",
                    "または Google Takeout ファイルをインポート",
                    "또는 Google Takeout 파일 가져오기"
                ))
                    .font(.footnote.weight(.medium))
                if isAddInput {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote)
                }
            }
            .foregroundStyle(isAddInput ? Appearance.ink : Appearance.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .disabled(isBusy)
        .accessibilityLabel(localized(
            "Import Google Takeout",
            "匯入 Google Takeout",
            "导入 Google Takeout",
            "Google Takeout をインポート",
            "Google Takeout 가져오기"
        ))
        .accessibilityIdentifier("capture.importGoogleTakeout")
    }

    private var clipboardURLPasteHintBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Appearance.ink)
                .accessibilityHidden(true)

            Text(localized(
                "Link detected on clipboard",
                "偵測到剪貼簿連結",
                "检测到剪贴板链接",
                "クリップボードにリンクがあります",
                "클립보드에 링크가 있어요"
            ))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Appearance.muted)
            .lineLimit(1)

            Spacer(minLength: 6)

            // Guarded by non-prompting `detectPatterns(for: [.probableWebURL])` so
            // PasteButton only appears when a URL is present (zero iOS "Allow Paste"
            // alert, and never rendered as a disabled ghost on an empty pasteboard).
            // SwiftUI may deliver the payload off-main. Keep callback entry nonisolated.
            PasteButton(payloadType: String.self) { @Sendable strings in
                Task { @MainActor in
                    handleZeroPromptPaste(strings)
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .tint(Appearance.ink)
            .accessibilityIdentifier("capture.clipboardURLPasteButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(Appearance.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture.clipboardURLHint")
    }

    private func refreshClipboardURLHint() async {
        let detected = await SaveCaptureClipboardAction.detectProbableWebURL()
        guard !Task.isCancelled else { return }
        hasProbableClipboardURL = detected
    }

    private func handleZeroPromptPaste(_ strings: [String]) {
        guard let pasted = SaveCaptureClipboardAction.firstValidPastedText(from: strings) else {
            SaveHaptics.warning()
            errorMessage = SaveCaptureClipboardAction.emptyClipboardMessage(language: languageSettings.language)
            return
        }
        SaveHaptics.tap()
        sharedText = pasted
        if hasHydratedInitialDraft { persistDraft(pasted, for: source) }
        errorMessage = nil
        hasProbableClipboardURL = false
    }

    private func pasteFromClipboard() {
        switch SaveCaptureClipboardAction.readTrimmedText() {
        case .pasted(let value):
            SaveHaptics.tap()
            sharedText = value
            if hasHydratedInitialDraft { persistDraft(value, for: source) }
            errorMessage = nil
        case .emptyClipboard:
            SaveHaptics.warning()
            errorMessage = SaveCaptureClipboardAction.emptyClipboardMessage(language: languageSettings.language)
            isInputFocused = true
        }
    }

    private func pasteAndAnalyzeGoogleMapsList() {
        switch SaveCaptureClipboardAction.readTrimmedText() {
        case .emptyClipboard:
            SaveHaptics.warning()
            errorMessage = SaveCaptureClipboardAction.emptyClipboardMessage(
                language: languageSettings.language,
                forGoogleMapsList: true
            )
            isInputFocused = true
            return
        case .pasted(let clipboard):
            sharedText = clipboard
            errorMessage = nil
            if canSubmitDraft {
                analyze()
            } else {
                isInputFocused = true
            }
        }
    }

    private var rowHairline: some View {
        Rectangle()
            .fill(Appearance.border)
            .frame(height: 0.5)
            .padding(.leading, 58)
            .padding(.trailing, 14)
    }

    private func optionRow(
        systemImage: String,
        title: String,
        subtitle: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Appearance.ink)
                    .frame(width: 32, height: 32)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(Appearance.border, lineWidth: 0.5))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Appearance.ink)
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Appearance.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Appearance.disabledInk)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier(identifier)
    }

    private var savedCountText: String {
        let count = existingPlaces.count
        let limit = SAVEProAccessPolicy.freeSavedPlaceLimit
        return localized(
            "\(count) / \(limit) places saved",
            "已收藏 \(count) / \(limit) 個地點",
            "已收藏 \(count) / \(limit) 个地点",
            "\(count) / \(limit) 件を保存済み",
            "\(count) / \(limit)곳 저장됨"
        )
    }

    /// Newest confirmed save for the mock's "recent saves" sticker card.
    /// Not a suggestion and not analyzed until the user taps Save.
    private var recentSavedPlace: Place? {
        existingPlaces.max(by: { $0.createdAt < $1.createdAt })
    }

    private func recentSaveCard(_ place: Place) -> some View {
        let eatGo = eatGoLabel(for: place.category)
        let city = SaveAddressLocality.resolve(place.address)?.label ?? ""
        let meta = city.isEmpty ? eatGo : "\(eatGo) · \(city)"
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Appearance.ink)
                .frame(width: 32, height: 32)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(Appearance.border, lineWidth: 0.5))

            VStack(alignment: .leading, spacing: 2) {
                Text(localized(
                    "Recently saved",
                    "最近收藏",
                    "最近收藏",
                    "最近の保存",
                    "최근 저장"
                ))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Appearance.muted)
                Text(place.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Appearance.ink)
                    .lineLimit(1)
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(Appearance.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Appearance.card,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("capture.recentSave")
        .accessibilityLabel("\(place.name), \(meta)")
    }

    private func eatGoLabel(for category: PlaceCategory) -> String {
        switch category {
        case .food, .cafe, .bar:
            return localized(
                "Eat",
                "吃",
                "吃",
                "食べる",
                "먹거리"
            )
        case .attraction, .stay, .shopping:
            return localized(
                "Go",
                "去",
                "去",
                "行く",
                "갈 곳"
            )
        }
    }

    private var isBusy: Bool { isAnalyzing || isReadingPhoto || isConfirmingSinglePlace || isConfirmingBatch }

#if DEBUG
    private var forcesQuotaExhausted: Bool {
        ProcessInfo.processInfo.arguments.contains("--uitest-ai-quota-exhausted")
    }
#else
    private var forcesQuotaExhausted: Bool { false }
#endif

    /// Exhausted AI assist is a neutral hint on this surface. It never
    /// opens `paywall.root` — Pro is sold for unlimited saved places only.
    private var isAIQuotaExhausted: Bool {
        if forcesQuotaExhausted { return true }
        return entitlements.decideAIAssist().isRefusal
    }

    /// Links stay capturable after AI quota exhaustion, including mixed social share
    /// text (`"這家超好吃 https://..."`). Pure non-URL text still respects the quota gate.
    private var canSubmitDraft: Bool {
        Self.canSubmit(
            draft: sharedText,
            isBusy: isBusy,
            isAIQuotaExhausted: isAIQuotaExhausted
        )
    }

    static func canSubmit(
        draft: String,
        isBusy: Bool,
        isAIQuotaExhausted: Bool
    ) -> Bool {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return false }
        if isAIQuotaExhausted { return SaveSourceHandle.containsHTTPURL(trimmed) }
        return true
    }

    nonisolated static let defaultPhotoLoadTimeoutNanoseconds: UInt64 = 15_000_000_000

    static func loadAndRecognizePhotoData(
        timeoutNanoseconds: UInt64 = defaultPhotoLoadTimeoutNanoseconds,
        loadData: @escaping @MainActor () async throws -> Data?,
        recognize: @escaping @Sendable (Data) throws -> String = { try SaveCapturePhotoText.recognize($0) }
    ) async throws -> String {
        let data = try await SavvyAsyncTimeout.run(
            nanoseconds: timeoutNanoseconds,
            operation: loadData
        )
        guard let data else {
            throw SaveCapturePhotoText.Failure.invalidImage
        }
        try Task.checkCancellation()
        return try await SavvyAsyncTimeout.runDetached(
            nanoseconds: timeoutNanoseconds,
            priority: .userInitiated
        ) {
            try recognize(data)
        }
    }

    private func cancelPhotoRead() {
        activePhotoReadToken = nil
        photoReadTask?.cancel()
        photoReadTask = nil
        isReadingPhoto = false
        selectedPhoto = nil
    }

    private func startReadingSelectedPhoto(_ photo: PhotosPickerItem) {
        photoReadTask?.cancel()
        let token = UUID()
        activePhotoReadToken = token
        isReadingPhoto = true
        isInputFocused = false
        errorMessage = nil
        let timeoutNanoseconds = photoLoadTimeoutNanoseconds
        photoReadTask = Task {
            defer {
                if activePhotoReadToken == token {
                    isReadingPhoto = false
                    photoReadTask = nil
                    activePhotoReadToken = nil
                    selectedPhoto = nil
                }
            }
            do {
                let text = try await Self.loadAndRecognizePhotoData(
                    timeoutNanoseconds: timeoutNanoseconds,
                    loadData: { try await photo.loadTransferable(type: Data.self) }
                )
                guard activePhotoReadToken == token, !Task.isCancelled else { return }
                if initialMode == .savedAdd {
                    sharedText = text
                    persistDraft(text, for: source)
                    isReadingPhoto = false
                    submitPanelDraft()
                } else {
                    sharedText = trimmedText.isEmpty ? text : sharedText + "\n" + text
                    detent = .large
                    isInputFocused = true
                }
            } catch is CancellationError {
                // Cancelling or dismissing Capture must never write late OCR results into the draft.
            } catch SavvyAsyncTimeoutError.timedOut {
                guard activePhotoReadToken == token, !Task.isCancelled else { return }
                SaveHaptics.warning()
                errorMessage = localized(
                    "Loading this photo timed out. Try again, choose a downloaded photo, or type the place name.",
                    "讀取照片逾時。請再試一次、選擇已下載的照片，或直接輸入地點名稱。",
                    "读取照片超时。请重试、选择已下载的照片，或直接输入地点名称。",
                    "写真の読み込みがタイムアウトしました。もう一度お試しいただくか、ダウンロード済みの写真を選ぶか、場所名を入力してください。",
                    "사진을 불러오는 시간이 초과되었어요. 다시 시도하거나 기기에 저장된 사진을 선택하거나 장소 이름을 직접 입력해 주세요."
                )
            } catch {
                guard activePhotoReadToken == token, !Task.isCancelled else { return }
                SaveHaptics.warning()
                errorMessage = localized(
                    "Could not read place text in this photo. Choose a clear sign or screenshot, or type the place name.",
                    "無法辨識照片中的地點文字。請選擇清晰的招牌或截圖，或輸入地點名稱。",
                    "无法识别照片中的地点文字。请选择清晰的招牌或截图，或输入地点名称。",
                    "この写真から場所のテキストを読み取れませんでした。はっきり写った看板やスクリーンショットを選ぶか、場所名を入力してください。",
                    "이 사진에서 장소 텍스트를 읽을 수 없어요. 선명한 간판이나 스크린샷을 선택하거나 장소 이름을 직접 입력해 주세요."
                )
            }
        }
    }

    private var trimmedText: String {
        sharedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strict timeout nesting invariant:
    /// backend inner (<=45s) < client HTTP (50s / 55s) < UI outer analyzeTimeoutNanoseconds (65s).
    nonisolated static let analyzeTimeoutNanoseconds: UInt64 = 65_000_000_000

    private func runImportWithTimeout(_ draft: String) async throws -> [UUID] {
        try await SavvyAsyncTimeout.run(nanoseconds: Self.analyzeTimeoutNanoseconds) {
            try await onImport(draft)
        }
    }

    private func cancelAnalysis() {
        activeAnalyzeToken = nil
        analyzeTask?.cancel()
        analyzeTask = nil
        isAnalyzing = false
    }

    private func analyze() {
        guard canSubmitDraft else { return }
        guard aiConsentStore.hasConsented else {
            isInputFocused = false
            showAIConsentSheet = true
            return
        }
        analyzeTask?.cancel()
        let draft = trimmedText
        let submittedSource = source
        let token = UUID()
        activeAnalyzeToken = token
        isAnalyzing = true
        errorMessage = nil
        analyzeTask = Task {
            defer {
                if activeAnalyzeToken == token {
                    isAnalyzing = false
                    analyzeTask = nil
                    activeAnalyzeToken = nil
                }
            }
            do {
                let candidateIDs = try await runImportWithTimeout(draft)
                guard activeAnalyzeToken == token, !Task.isCancelled else { return }
                guard !candidateIDs.isEmpty else {
                    SaveHaptics.warning()
                    errorMessage = localized(
                        "No place clue was found. Add the post caption, city, or a map link and try again.",
                        "沒有找到地點線索。請補上貼文文字、城市或地圖連結後再試。",
                        "没有找到地点线索。请补充帖子文案、城市或地图链接后再试。",
                        "場所の手がかりが見つかりませんでした。投稿の本文、都市名、または地図リンクを追加してもう一度お試しください。",
                        "장소 단서를 찾지 못했어요. 게시물 내용, 도시 이름 또는 지도 링크를 추가해 다시 시도해 주세요."
                    )
                    return
                }
                clearSubmittedDraft(for: submittedSource)
                if let resolveSingleCandidate,
                   onConfirmSingleCandidate != nil,
                   let exactCandidate = resolveSingleCandidate(candidateIDs) {
                    isInputFocused = false
                    singlePlaceHandled = false
                    SaveHaptics.select()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        pendingSingleCandidate = exactCandidate
                        pendingSingleCandidateIDs = candidateIDs
                    }
                    return
                }
                if let resolveBatchCandidates,
                   onConfirmSingleCandidate != nil {
                    let candidates = resolveBatchCandidates(candidateIDs)
                    if let plan = SaveCaptureBatchConfirmPolicy.batchPlan(
                        importedIDs: candidateIDs,
                        candidates: candidates,
                        existingPlaces: existingPlaces
                    ) {
                        isInputFocused = false
                        batchHandled = false
                        batchResultSummary = nil
                        let defaultSelected = SaveCaptureBatchConfirmPolicy.defaultSelectedIDs(
                            for: plan,
                            existingSavedCount: existingPlaces.count,
                            isPro: entitlements.tier.allowsUnlimitedSavedPlaces
                        )
                        SaveHaptics.select()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                            pendingBatchPlan = plan
                            batchSelectedIDs = defaultSelected
                            if plan.eligibleCandidates.count > 3 {
                                detent = .large
                            }
                        }
                        return
                    }
                }
                SaveHaptics.select()
                onComplete(candidateIDs)
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch SavvyAsyncTimeoutError.timedOut {
                guard activeAnalyzeToken == token else { return }
                SaveHaptics.warning()
                errorMessage = localized(
                    "Analysis timed out. Please try again, or paste the post text directly.",
                    "分析逾時，請再試一次，或直接貼上貼文文字。",
                    "分析超时，请重试，或直接粘贴帖子文案。",
                    "解析がタイムアウトしました。もう一度お試しいただくか、投稿本文を直接貼り付けてください。",
                    "분석 시간이 초과되었어요. 다시 시도하거나 게시물 내용을 직접 붙여넣어 주세요."
                )
            } catch ReviewCandidateError.sourceAlreadyReviewed {
                guard activeAnalyzeToken == token else { return }
                SaveHaptics.warning()
                errorMessage = localized(
                    "This source was already saved or reviewed. No new review was added.",
                    "這個來源已收藏或處理過，沒有新增待確認項目。",
                    "这个来源已收藏或处理过，未新增待确认项目。",
                    "この出典はすでに保存または確認済みです。新しい確認待ちの場所は追加されませんでした。",
                    "이 출처는 이미 저장되었거나 확인 완료되었어요. 새로운 확인 대기 장소가 추가되지 않았습니다."
                )
            } catch {
                guard activeAnalyzeToken == token, !Task.isCancelled else { return }
                SaveHaptics.warning()
                errorMessage = localized(
                    "Analysis could not finish. Please try again later.",
                    "分析暫時無法完成，請稍後再試。",
                    "分析暂时无法完成，请稍后再试。",
                    "分析を完了できませんでした。しばらくしてからもう一度お試しください。",
                    "분석을 완료할 수 없습니다. 잠시 후 다시 시도해 주세요."
                )
            }
        }
    }

    private func confirmSinglePlace(_ candidate: PlaceReviewCandidate) {
        guard !isConfirmingSinglePlace, let onConfirmSingleCandidate else { return }
        isConfirmingSinglePlace = true
        errorMessage = nil
        Task {
            defer { isConfirmingSinglePlace = false }
            do {
                let savedPlace = try await onConfirmSingleCandidate(candidate)
                SaveHaptics.stamp()
                pendingSingleCandidate = nil
                pendingSingleCandidateIDs = []
                if let onSavedSinglePlace {
                    onSavedSinglePlace(savedPlace)
                } else {
                    onCancel()
                }
            } catch ReviewCandidateError.alreadySavedMapStamp(let existingName) {
                SaveHaptics.warning()
                singlePlaceHandled = true
                errorMessage = localized(
                    "\(existingName) is already in your Saved places.",
                    "「\(existingName)」已在你的收藏中。",
                    "“\(existingName)”已在你的收藏中。",
                    "「\(existingName)」はすでに保存済みです。",
                    "‘\(existingName)’은(는) 이미 저장한 장소에 있어요."
                )
            } catch SavePlaceLimitError.parkedInUnplacedInbox {
                SaveHaptics.warning()
                singlePlaceHandled = true
                errorMessage = localized(
                    "Saved places limit reached. Kept in To review so nothing is lost.",
                    "已達免費收藏上限，已先保留在待確認清單中。",
                    "已达免费收藏上限，已先保留在待确认列表中。",
                    "無料保存の上限に達しました。失われないよう確認待ちに残しています。",
                    "무료 저장 한도에 도달했어요. 놓치지 않도록 확인 대기 목록에 보관해 두었습니다."
                )
            } catch {
                SaveHaptics.warning()
                errorMessage = localized(
                    "Could not save right now. Try again or review later.",
                    "暫時無法存進收藏，請再試一次或稍後確認。",
                    "暂时无法存进收藏，请再试一次或稍后确认。",
                    "今は保存できませんでした。もう一度試すか、あとで確認してください。",
                    "지금은 저장할 수 없어요. 다시 시도하거나 나중에 확인해 주세요."
                )
            }
        }
    }

    private func deferSinglePlaceConfirmation() {
        let ids = pendingSingleCandidateIDs
        pendingSingleCandidate = nil
        pendingSingleCandidateIDs = []
        singlePlaceHandled = false
        if let onDeferSingleCandidate {
            onDeferSingleCandidate(ids)
        } else {
            onCancel()
        }
    }

    private func deferBatchPlaceConfirmation() {
        let ids = pendingBatchPlan?.allImportedIDs ?? []
        pendingBatchPlan = nil
        batchSelectedIDs = []
        batchHandled = false
        batchResultSummary = nil
        if let onDeferBatchCandidates {
            onDeferBatchCandidates(ids)
        } else if let onDeferSingleCandidate {
            onDeferSingleCandidate(ids)
        } else {
            onCancel()
        }
    }

    private func confirmBatchPlaces(_ plan: SaveCaptureBatchConfirmPolicy.BatchPlan) {
        guard !isConfirmingBatch, let onConfirmSingleCandidate else { return }
        let selected = plan.eligibleCandidates.filter { batchSelectedIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        isConfirmingBatch = true
        errorMessage = nil
        batchResultSummary = nil
        Task {
            defer { isConfirmingBatch = false }
            var savedPlaces: [Place] = []
            var parkedCount = 0
            var alreadySavedCount = 0
            var failedCount = 0

            for candidate in selected {
                do {
                    let saved = try await onConfirmSingleCandidate(candidate)
                    savedPlaces.append(saved)
                } catch ReviewCandidateError.alreadySavedMapStamp {
                    alreadySavedCount += 1
                } catch SavePlaceLimitError.parkedInUnplacedInbox {
                    parkedCount += 1
                } catch {
                    failedCount += 1
                }
            }

            if !savedPlaces.isEmpty && parkedCount == 0 && failedCount == 0 {
                SaveHaptics.stamp()
                pendingBatchPlan = nil
                batchSelectedIDs = []
                if let onSavedBatchPlaces {
                    onSavedBatchPlaces(savedPlaces)
                } else if let first = savedPlaces.first, let onSavedSinglePlace {
                    onSavedSinglePlace(first)
                } else {
                    onCancel()
                }
                return
            }

            batchHandled = true
            if parkedCount > 0 {
                SaveHaptics.warning()
                let limit = SAVEProAccessPolicy.freeSavedPlaceLimit
                let pinned = savedPlaces.count
                batchResultSummary = pinned > 0
                    ? localized(
                        "Pinned \(pinned) places. Free \(limit)-place limit reached; \(parkedCount) kept safely in To review.",
                        "已釘上 \(pinned) 個地點。已達免費 \(limit) 個上限，其餘 \(parkedCount) 家已保留在待確認清單。",
                        "已钉上 \(pinned) 个地点。已达免费 \(limit) 个上限，其余 \(parkedCount) 家已保留在待确认列表。",
                        "\(pinned)件を保存しました。無料上限（\(limit)件）に達したため、\(parkedCount)件を確認待ちに残しました。",
                        "\(pinned)곳을 저장했어요. 무료 \(limit)곳 한도에 도달해 \(parkedCount)곳은 확인 대기에 보관했어요."
                    )
                    : localized(
                        "Free \(limit)-place limit reached. \(parkedCount) places kept safely in To review.",
                        "已達免費 \(limit) 個收藏上限，\(parkedCount) 家店已保留在待確認清單中。",
                        "已达免费 \(limit) 个收藏上限，\(parkedCount) 家店已保留在待确认列表中。",
                        "無料保存の上限（\(limit)件）に達しました。\(parkedCount)件を確認待ちに残しています。",
                        "무료 저장 한도(\(limit)곳)에 도달했어요. \(parkedCount)곳을 확인 대기에 보관했어요."
                    )
            } else if failedCount > 0 {
                SaveHaptics.warning()
                errorMessage = localized(
                    "Pinned \(savedPlaces.count) places; \(failedCount) could not be saved right now and remain in To review.",
                    "已釘上 \(savedPlaces.count) 個地點，另有 \(failedCount) 筆暫時無法儲存，已保留在待確認清單。",
                    "已钉上 \(savedPlaces.count) 个地点，另有 \(failedCount) 条暂时无法保存，已保留在待确认列表。",
                    "\(savedPlaces.count)件を保存しました。\(failedCount)件は保存できず確認待ちに残っています。",
                    "\(savedPlaces.count)곳을 저장했고, \(failedCount)곳은 저장하지 못해 확인 대기에 남겼어요."
                )
            } else if alreadySavedCount > 0 {
                SaveHaptics.select()
                batchResultSummary = localized(
                    "All selected places were already in your Saved map.",
                    "勾選的地點都已在你的收藏地圖中。",
                    "勾选的地点都已在你的收藏地图中。",
                    "選択した場所はすでにすべて保存済みです。",
                    "선택한 장소가 모두 이미 저장되어 있어요."
                )
            }
        }
    }

    private func batchPlaceConfirmCard(_ plan: SaveCaptureBatchConfirmPolicy.BatchPlan) -> some View {
        let budget = SaveCaptureBatchConfirmPolicy.budget(
            selectedIDs: batchSelectedIDs,
            plan: plan,
            existingSavedCount: existingPlaces.count,
            isPro: entitlements.tier.allowsUnlimitedSavedPlaces
        )
        let allSelected = batchSelectedIDs.count == plan.eligibleCandidates.count

        return VStack(alignment: .leading, spacing: SaveSpace.md) {
            HStack(spacing: 8) {
                Text(localized(
                    "Found \(plan.eligibleCandidates.count) places",
                    "找到 \(plan.eligibleCandidates.count) 家店",
                    "找到 \(plan.eligibleCandidates.count) 家店",
                    "\(plan.eligibleCandidates.count) 件のお店が見つかりました",
                    "\(plan.eligibleCandidates.count)곳의 장소를 찾았어요"
                ))
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Appearance.ink)
                .accessibilityIdentifier("capture.batchConfirm.title")

                Spacer(minLength: 6)

                if !batchHandled {
                    Button {
                        SaveHaptics.select()
                        if allSelected {
                            batchSelectedIDs = []
                        } else {
                            batchSelectedIDs = Set(plan.eligibleCandidates.map(\.id))
                        }
                    } label: {
                        Text(allSelected
                             ? localized("Clear all", "取消全選", "取消全选", "すべて解除", "전체 해제")
                             : localized("Select all", "全選", "全选", "すべて選択", "전체 선택"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(Appearance.ink)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Appearance.border, lineWidth: 0.5))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isConfirmingBatch)
                    .accessibilityIdentifier("capture.batchConfirm.toggleAll")
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(plan.eligibleCandidates.enumerated()), id: \.element.id) { idx, candidate in
                    let isSelected = batchSelectedIDs.contains(candidate.id)
                    let isExisting = plan.alreadySavedIDs.contains(candidate.id)
                    let category = SaveCaptureQuickConfirmPolicy.displayCategory(for: candidate)
                    let cleanAddress = candidate.address.trimmingCharacters(in: .whitespacesAndNewlines)
                    let subtitle = cleanAddress.isEmpty ? (candidate.city ?? "") : cleanAddress

                    Button {
                        guard !isConfirmingBatch, !batchHandled else { return }
                        SaveHaptics.select()
                        if isSelected {
                            batchSelectedIDs.remove(candidate.id)
                        } else {
                            batchSelectedIDs.insert(candidate.id)
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(isSelected ? Appearance.ink : Appearance.disabledInk)
                                .frame(width: 24, height: 24)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(candidate.name.trimmingCharacters(in: .whitespacesAndNewlines))
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(Appearance.ink)
                                        .lineLimit(1)
                                    if isExisting {
                                        Text(localized(
                                            "Merge source",
                                            "已收藏・合併來源",
                                            "已收藏·合并来源",
                                            "保存済み・出典統合",
                                            "저장됨 · 출처 통합"
                                        ))
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(Appearance.muted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.white, in: Capsule())
                                        .overlay(Capsule().stroke(Appearance.border, lineWidth: 0.5))
                                    }
                                }
                                if !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundStyle(Appearance.muted)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: category.iconName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Appearance.muted)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(minHeight: 52, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isConfirmingBatch || batchHandled)
                    .accessibilityIdentifier("capture.batchConfirm.row.\(idx)")

                    if idx < plan.eligibleCandidates.count - 1 {
                        Rectangle()
                            .fill(Appearance.border)
                            .frame(height: 0.5)
                            .padding(.leading, 48)
                    }
                }
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Appearance.border, lineWidth: 0.5)
            )

            if budget.exceedsFreeCap && !batchHandled {
                Text(localized(
                    "Free \(budget.freeLimit)-place limit: \(budget.willConfirmDirectlyCount) will pin to map, and \(budget.willParkInReviewCount) will stay safely in To review.",
                    "免費上限 \(budget.freeLimit) 個地點：前 \(budget.willConfirmDirectlyCount) 家將釘上地圖，其餘 \(budget.willParkInReviewCount) 家保留在待確認清單。",
                    "免费上限 \(budget.freeLimit) 个地点：前 \(budget.willConfirmDirectlyCount) 家将钉上地图，其余 \(budget.willParkInReviewCount) 家保留在待确认列表。",
                    "無料枠（\(budget.freeLimit)件）のため、\(budget.willConfirmDirectlyCount)件を地図に保存し、\(budget.willParkInReviewCount)件は確認待ちに残します。",
                    "무료 한도(\(budget.freeLimit)곳)에 따라 \(budget.willConfirmDirectlyCount)곳은 지도에 저장하고 \(budget.willParkInReviewCount)곳은 확인 대기에 보관해요."
                ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Appearance.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("capture.batchConfirm.capNotice")
            }

            if !plan.needsReviewCandidates.isEmpty && !batchHandled {
                Text(localized(
                    "\(plan.needsReviewCandidates.count) more mention(s) still need an exact address and are kept in To review.",
                    "另有 \(plan.needsReviewCandidates.count) 筆地點仍需確認地址，已先保留在待確認清單。",
                    "另有 \(plan.needsReviewCandidates.count) 条地点仍需确认地址，已先保留在待确认列表。",
                    "ほか \(plan.needsReviewCandidates.count) 件は住所の確認が必要なため確認待ちに残しています。",
                    "나머지 \(plan.needsReviewCandidates.count)곳은 주소 확인이 필요해 확인 대기에 보관했어요."
                ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Appearance.muted)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let batchResultSummary {
                Text(batchResultSummary)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Appearance.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("capture.batchConfirm.summary")
            }

            VStack(spacing: SaveSpace.sm) {
                if batchHandled {
                    Button {
                        SaveHaptics.tap()
                        deferBatchPlaceConfirmation()
                    } label: {
                        Text(localized("Done", "完成", "完成", "完了", "완료"))
                            .font(Appearance.strong(15.5))
                            .foregroundStyle(Appearance.actionInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: controlHeight)
                            .background(Appearance.action, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("capture.batchConfirm.done")
                } else {
                    let count = budget.selectedCount
                    Button {
                        SaveHaptics.tap()
                        confirmBatchPlaces(plan)
                    } label: {
                        HStack(spacing: SaveSpace.xs) {
                            if isConfirmingBatch {
                                ProgressView().tint(Appearance.actionInk)
                            } else {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(isConfirmingBatch
                                 ? localized("Pinning…", "釘上地圖中…", "钉上地图中…", "保存中…", "저장 중…")
                                 : localized(
                                     "Pin to map (\(count))",
                                     "釘上地圖 (\(count))",
                                     "钉上地图 (\(count))",
                                     "地図に保存 (\(count))",
                                     "지도에 저장 (\(count))"
                                 ))
                            .monospacedDigit()
                        }
                        .font(Appearance.strong(15.5))
                        .foregroundStyle(count > 0 ? Appearance.actionInk : Appearance.disabledButtonInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: controlHeight)
                        .background(count > 0 ? Appearance.action : Appearance.pill, in: Capsule())
                    }
                    .disabled(count == 0 || isConfirmingBatch)
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("capture.batchConfirm.save")

                    Button {
                        SaveHaptics.tap()
                        deferBatchPlaceConfirmation()
                    } label: {
                        Text(localized(
                            "Cancel · Review later",
                            "取消・稍後確認",
                            "取消·稍后确认",
                            "キャンセル・あとで確認",
                            "취소 · 나중에 확인"
                        ))
                        .font(Appearance.strong(15))
                        .foregroundStyle(Appearance.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: controlHeight)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Appearance.border, lineWidth: 0.5))
                    }
                    .disabled(isConfirmingBatch)
                    .savvyPressFeedback()
                    .accessibilityIdentifier("capture.batchConfirm.defer")
                }
            }
        }
        .padding(SaveSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Appearance.card,
            in: RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture.batchConfirm.card")
    }

    private func singlePlaceConfirmCard(_ candidate: PlaceReviewCandidate) -> some View {
        let category = SaveCaptureQuickConfirmPolicy.displayCategory(for: candidate)
        let cleanAddress = candidate.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackCity = candidate.city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subtitle = cleanAddress.isEmpty ? fallbackCity : cleanAddress

        return VStack(alignment: .leading, spacing: SaveSpace.md) {
            HStack(spacing: 8) {
                Label(category.displayName(language: languageSettings.language), systemImage: category.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Appearance.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white, in: Capsule())
                    .overlay(Capsule().stroke(Appearance.border, lineWidth: 0.5))
                Text(localized(
                    "Exact match",
                    "已找到精確地點",
                    "已找到精确地点",
                    "正確な一致が見つかりました",
                    "정확한 장소를 찾았어요"
                ))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Appearance.muted)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(candidate.name.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Appearance.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("capture.quickConfirm.name")

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Appearance.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("capture.quickConfirm.address")
                }
            }

            VStack(spacing: SaveSpace.sm) {
                if singlePlaceHandled {
                    Button {
                        SaveHaptics.tap()
                        deferSinglePlaceConfirmation()
                    } label: {
                        Text(localized(
                            "Done",
                            "完成",
                            "完成",
                            "完了",
                            "완료"
                        ))
                            .font(Appearance.strong(15.5))
                            .foregroundStyle(Appearance.actionInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: controlHeight)
                            .background(Appearance.action, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("capture.quickConfirm.done")
                } else {
                    Button {
                        SaveHaptics.tap()
                        confirmSinglePlace(candidate)
                    } label: {
                        HStack(spacing: SaveSpace.xs) {
                            if isConfirmingSinglePlace {
                                ProgressView().tint(Appearance.actionInk)
                            } else {
                                Image(systemName: "bookmark.fill")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(isConfirmingSinglePlace
                                 ? localized(
                                     "Saving…",
                                     "儲存中…",
                                     "保存中…",
                                     "保存中…",
                                     "저장 중…"
                                 )
                                 : localized(
                                     "Save to Saved",
                                     "存進收藏",
                                     "存进收藏",
                                     "保存リストに追加",
                                     "저장 목록에 추가"
                                 ))
                        }
                        .font(Appearance.strong(15.5))
                        .foregroundStyle(Appearance.actionInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: controlHeight)
                        .background(Appearance.action, in: Capsule())
                    }
                    .disabled(isConfirmingSinglePlace)
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("capture.quickConfirm.save")

                    Button {
                        SaveHaptics.tap()
                        deferSinglePlaceConfirmation()
                    } label: {
                        Text(localized(
                            "Cancel · Review later",
                            "取消・稍後確認",
                            "取消·稍后确认",
                            "キャンセル・あとで確認",
                            "취소 · 나중에 확인"
                        ))
                            .font(Appearance.strong(15))
                            .foregroundStyle(Appearance.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: controlHeight)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Appearance.border, lineWidth: 0.5))
                    }
                    .disabled(isConfirmingSinglePlace)
                    .savvyPressFeedback()
                    .accessibilityIdentifier("capture.quickConfirm.defer")
                }
            }
        }
        .padding(SaveSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Appearance.card,
            in: RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Appearance.cardRadius, style: .continuous)
                .stroke(Appearance.border, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture.quickConfirm.card")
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

/// Explicit entry mode for `SaveCaptureFlowView` so Screenshot (`截圖`), Manual (`手動新增`),
/// and empty-clipboard Paste Link never collide or leak across dismissals.
enum SaveCaptureInitialMode: Equatable {
    case standard
    case savedAdd
    case photoPicker
    case emptyClipboardFeedback
}

/// Source tabs inside Saved Add (`SaveCaptureInitialMode.savedAdd`).
enum SaveCaptureAddSource: String, CaseIterable, Hashable {
    case link, photo, list
}

/// Source-isolated capture drafts persisted outside `SaveCaptureFlowView` so dismissing
/// and reopening Saved Add preserves unfinished link, screenshot, and list drafts without
/// clobbering or leaking across sources.
struct SaveCaptureDraftState: Equatable {
    private(set) var drafts: [SaveCaptureAddSource: String]
    private(set) var selectedSource: SaveCaptureAddSource

    init(
        link: String = "",
        photo: String = "",
        list: String = "",
        selectedSource: SaveCaptureAddSource = .link
    ) {
        var initial: [SaveCaptureAddSource: String] = [:]
        if !link.isEmpty { initial[.link] = link }
        if !photo.isEmpty { initial[.photo] = photo }
        if !list.isEmpty { initial[.list] = list }
        self.drafts = initial
        self.selectedSource = selectedSource
    }

    func text(for source: SaveCaptureAddSource) -> String {
        drafts[source] ?? ""
    }

    /// Reopen Saved Add on the last source that still holds an unfinished draft;
    /// otherwise default to `.link`.
    var initialSavedAddSource: SaveCaptureAddSource {
        text(for: selectedSource).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .link
            : selectedSource
    }

    func withLinkDraft(_ linkDraft: String) -> SaveCaptureDraftState {
        var copy = self
        if linkDraft.isEmpty {
            copy.drafts.removeValue(forKey: .link)
        } else {
            copy.drafts[.link] = linkDraft
        }
        return copy
    }

    mutating func update(_ text: String, for source: SaveCaptureAddSource) {
        if text.isEmpty {
            drafts.removeValue(forKey: source)
        } else {
            drafts[source] = text
        }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedSource = source
        } else if selectedSource == source {
            selectedSource = .link
        }
    }

    mutating func selectSource(_ source: SaveCaptureAddSource) {
        selectedSource = source
    }

    mutating func clear(_ source: SaveCaptureAddSource) {
        drafts.removeValue(forKey: source)
        if selectedSource == source {
            selectedSource = .link
        }
    }

    mutating func clearAll() {
        drafts.removeAll()
        selectedSource = .link
    }

    /// Syncs external link-draft storage (`assistantCaptureLink` / `pendingOnboardingClue`)
    /// only when the `.link` draft itself changed, preventing `.list` or `.photo` edits from
    /// clobbering link clues.
    static func syncExternalLinkDraft(
        previousLink: String,
        nextLink: String,
        assistantCaptureLink: inout String?,
        pendingOnboardingClue: inout String
    ) {
        guard nextLink != previousLink else { return }
        if assistantCaptureLink != nil {
            assistantCaptureLink = nextLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : nextLink
        } else {
            pendingOnboardingClue = nextLink
        }
    }
}

/// Pure single-fire gate for `SaveCaptureInitialMode` side effects on sheet mount.
/// Dismissing `PhotosPicker` without picking a photo leaves the sheet usable without re-triggering.
struct SaveCaptureInitialModeGate: Equatable {
    enum Effect: Equatable {
        case none
        case openPhotoPicker
        case showEmptyClipboardFeedback
    }

    private(set) var hasConsumed = false

    mutating func consume(
        mode: SaveCaptureInitialMode,
        isGoogleTakeoutPresented: Bool,
        isBusy: Bool,
        hasPendingSingleCandidate: Bool,
        hasInitialText: Bool
    ) -> Effect {
        guard !hasConsumed,
              !isGoogleTakeoutPresented,
              !isBusy,
              !hasPendingSingleCandidate else {
            return .none
        }
        hasConsumed = true
        switch mode {
        case .savedAdd, .standard:
            return .none
        case .photoPicker:
            return .openPhotoPicker
        case .emptyClipboardFeedback:
            return hasInitialText ? .none : .showEmptyClipboardFeedback
        }
    }
}

/// Pure clipboard helper for `SaveCaptureFlowView` paste actions.
/// Keeps custom Monochrome Ink styling + `capture.paste` UI-test compatibility (the system
/// paste control disables itself on empty pasteboards, preventing empty-clipboard feedback
/// and custom pill styling), while checking `hasStrings` first to avoid needless iOS paste prompts.
enum SaveCaptureClipboardAction {
    enum Outcome: Equatable {
        case pasted(String)
        case emptyClipboard
    }

    static func readTrimmedText(
        hasStrings: () -> Bool = { UIPasteboard.general.hasStrings },
        readString: () -> String? = { UIPasteboard.general.string }
    ) -> Outcome {
        guard hasStrings() else { return .emptyClipboard }
        let trimmed = readString()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return .emptyClipboard }
        return .pasted(trimmed)
    }

    /// Non-prompting clipboard URL check via `UIPasteboard.general.detectPatterns(for: [.probableWebURL])`.
    /// Never reads `.string` on foreground or appear, so iOS 16+ never shows an unsolicited "Allow Paste" alert.
    static func detectProbableWebURL(
        detect: (@escaping @Sendable (Result<Set<UIPasteboard.DetectionPattern>, Error>) -> Void) -> Void = { completion in
            UIPasteboard.general.detectPatterns(for: [.probableWebURL], completionHandler: completion)
        }
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            detect { result in
                switch result {
                case .success(let patterns):
                    continuation.resume(returning: patterns.contains(.probableWebURL))
                case .failure:
                    continuation.resume(returning: false)
                }
            }
        }
    }

    static func firstValidPastedText(from strings: [String]) -> String? {
        for raw in strings {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    static func emptyClipboardMessage(language: AppLanguage, forGoogleMapsList: Bool = false) -> String {
        if forGoogleMapsList {
            return language.localized(
                english: "Clipboard is empty. Copy a public Google Maps list link first, or paste it into the field above.",
                traditionalChinese: "剪貼簿目前沒有連結。請先在 Google Maps 複製公開清單連結，或直接貼到上方輸入欄。",
                simplifiedChinese: "剪贴板目前没有链接。请先在 Google Maps 复制公开列表链接，或直接粘贴到上方输入框。",
                japanese: "クリップボードが空です。先に Google マップで公開リストのリンクをコピーするか、上の入力欄に貼り付けてください。",
                korean: "클립보드가 비어 있어요. 먼저 Google Maps에서 공개 리스트 링크를 복사하거나 위 입력란에 직접 붙여넣어 주세요."
            )
        }
        return language.localized(
            english: "Clipboard is empty. Copy a link or place text first, or type into the field above.",
            traditionalChinese: "剪貼簿目前沒有文字或連結。請先複製連結或貼文，或直接在上方輸入欄貼上。",
            simplifiedChinese: "剪贴板目前没有文字或链接。请先复制链接或帖子，或直接在上方输入框粘贴。",
            japanese: "クリップボードが空です。先にリンクやテキストをコピーするか、上の入力欄に入力してください。",
            korean: "클립보드가 비어 있어요. 먼저 링크나 텍스트를 복사하거나 위 입력란에 직접 입력해 주세요."
        )
    }
}

/// Pure eligibility gate for immediate 1-tap confirmation inside `SaveCaptureFlowView`.
/// Preserves DESIGN.md's explicit-user-confirmation boundary: never auto-saves,
/// and only surfaces 1-tap save when capture resolves cleanly to ONE verified place.
enum SaveCaptureQuickConfirmPolicy {
    static let minimumConfidence: Double = 0.65

    private static let blockingMissingInfoKeywords: [String] = [
        "exact place",
        "location",
        "address",
        "coordinate",
        "ambiguous",
        "multiple",
        "analysis pending"
    ]

    static func eligibleCandidate(
        importedIDs: [UUID],
        candidates: [PlaceReviewCandidate]
    ) -> PlaceReviewCandidate? {
        var uniqueIDs: [UUID] = []
        var seen = Set<UUID>()
        for id in importedIDs where seen.insert(id).inserted {
            uniqueIDs.append(id)
        }
        guard uniqueIDs.count == 1,
              let candidate = candidates.first(where: { $0.id == uniqueIDs[0] }) else {
            return nil
        }
        return isEligibleSinglePlace(candidate) ? candidate : nil
    }

    static func isEligibleSinglePlace(_ candidate: PlaceReviewCandidate) -> Bool {
        guard candidate.status == "review",
              candidate.replacementCandidateIDs.isEmpty,
              !candidate.isAnalysisPending,
              !candidate.isUnplacedInbox else {
            return false
        }

        let cleanName = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              cleanName.caseInsensitiveCompare("Source clue") != .orderedSame else {
            return false
        }

        guard let lat = candidate.latitude, let lon = candidate.longitude,
              lat.isFinite, lon.isFinite,
              (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon),
              !(abs(lat) < 0.0001 && abs(lon) < 0.0001) else {
            return false
        }

        let hasBlockingMissingInfo = candidate.missingInfo.contains { raw in
            let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lowered.isEmpty else { return false }
            return blockingMissingInfoKeywords.contains { lowered.contains($0) }
        }
        guard !hasBlockingMissingInfo else { return false }

        if let confidence = candidate.confidence,
           (!confidence.isFinite || confidence < minimumConfidence) {
            return false
        }

        return true
    }

    static func displayCategory(for candidate: PlaceReviewCandidate) -> PlaceCategory {
        if let category = candidate.category { return category }
        return PlaceCategory.inferred(from: "\(candidate.name) \(candidate.address)")
    }
}

/// Pure eligibility & free-cap budget policy for multi-place batch confirmation
/// inside `SaveCaptureFlowView` (e.g. Threads / XHS / IG list posts with 2–10 venues).
/// Respects explicit user confirmation (`AGENTS.md`) and `SAVEProAccessPolicy.freeSavedPlaceLimit`:
/// merging onto an existing stamp never burns a free slot, and over-cap selections park safely in Review.
enum SaveCaptureBatchConfirmPolicy {
    struct BatchPlan: Equatable {
        let eligibleCandidates: [PlaceReviewCandidate]
        let needsReviewCandidates: [PlaceReviewCandidate]
        let alreadySavedIDs: Set<UUID>
        let allImportedIDs: [UUID]

        var totalImportedCount: Int {
            eligibleCandidates.count + needsReviewCandidates.count
        }
    }

    struct SelectionBudget: Equatable {
        let selectedCount: Int
        let existingSavedCount: Int
        let freeLimit: Int
        let isPro: Bool
        let newSlotsNeeded: Int
        let remainingFreeSlots: Int?
        let willConfirmDirectlyCount: Int
        let willParkInReviewCount: Int

        var exceedsFreeCap: Bool {
            willParkInReviewCount > 0
        }
    }

    static func batchPlan(
        importedIDs: [UUID],
        candidates: [PlaceReviewCandidate],
        existingPlaces: [Place]
    ) -> BatchPlan? {
        var uniqueIDs: [UUID] = []
        var seen = Set<UUID>()
        for id in importedIDs where seen.insert(id).inserted {
            uniqueIDs.append(id)
        }
        let orderedCandidates = uniqueIDs.compactMap { id in
            candidates.first(where: { $0.id == id })
        }
        var eligible: [PlaceReviewCandidate] = []
        var needsReview: [PlaceReviewCandidate] = []
        for candidate in orderedCandidates {
            if SaveCaptureQuickConfirmPolicy.isEligibleSinglePlace(candidate) {
                eligible.append(candidate)
            } else {
                needsReview.append(candidate)
            }
        }
        guard eligible.count >= 2 else { return nil }

        var alreadySavedIDs = Set<UUID>()
        for candidate in eligible {
            let projected = Place.from(candidate)
            if existingPlaces.contains(where: { $0.matches(projected) }) {
                alreadySavedIDs.insert(candidate.id)
            }
        }
        return BatchPlan(
            eligibleCandidates: eligible,
            needsReviewCandidates: needsReview,
            alreadySavedIDs: alreadySavedIDs,
            allImportedIDs: uniqueIDs
        )
    }

    static func defaultSelectedIDs(
        for plan: BatchPlan,
        existingSavedCount: Int,
        isPro: Bool,
        freeLimit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    ) -> Set<UUID> {
        if isPro {
            return Set(plan.eligibleCandidates.map(\.id))
        }
        var selected = Set<UUID>()
        var remainingNewSlots = max(0, freeLimit - existingSavedCount)
        for candidate in plan.eligibleCandidates {
            if plan.alreadySavedIDs.contains(candidate.id) {
                selected.insert(candidate.id)
            } else if remainingNewSlots > 0 {
                selected.insert(candidate.id)
                remainingNewSlots -= 1
            }
        }
        return selected
    }

    static func budget(
        selectedIDs: Set<UUID>,
        plan: BatchPlan,
        existingSavedCount: Int,
        isPro: Bool,
        freeLimit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    ) -> SelectionBudget {
        let validSelected = plan.eligibleCandidates.filter { selectedIDs.contains($0.id) }
        let mergeCount = validSelected.filter { plan.alreadySavedIDs.contains($0.id) }.count
        let newSlotsNeeded = validSelected.count - mergeCount
        if isPro {
            return SelectionBudget(
                selectedCount: validSelected.count,
                existingSavedCount: existingSavedCount,
                freeLimit: freeLimit,
                isPro: true,
                newSlotsNeeded: newSlotsNeeded,
                remainingFreeSlots: nil,
                willConfirmDirectlyCount: validSelected.count,
                willParkInReviewCount: 0
            )
        }
        let remaining = max(0, freeLimit - existingSavedCount)
        let directNew = min(newSlotsNeeded, remaining)
        let parked = max(0, newSlotsNeeded - directNew)
        return SelectionBudget(
            selectedCount: validSelected.count,
            existingSavedCount: existingSavedCount,
            freeLimit: freeLimit,
            isPro: false,
            newSlotsNeeded: newSlotsNeeded,
            remainingFreeSlots: remaining,
            willConfirmDirectlyCount: mergeCount + directNew,
            willParkInReviewCount: parked
        )
    }
}

/// Reads only the user-selected image on device. The caller presents editable
/// text; only the explicit Save action invokes the existing candidate pipeline.
enum SaveCapturePhotoText {
    enum Failure: Error { case invalidImage, noText }

    nonisolated static func recognize(_ data: Data) throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else {
            throw Failure.invalidImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.noText }
        return text
    }
}

#Preview("Capture light") {
    SaveCaptureFlowView(
        tripName: nil,
        initialText: "",
        existingPlaces: [],
        onDraftChange: { _ in },
        onImport: { _ in [] },
        onSaveGoogleTakeoutImport: { _ in
            GoogleTakeoutSaveSummary(saved: 0, skippedDuplicates: 0, reviewDrafts: 0)
        },
        onComplete: { _ in },
        onCancel: {},
        onSearchNearby: {}
    )
    .preferredColorScheme(.light)
}

#Preview("Capture dark") {
    SaveCaptureFlowView(
        tripName: nil,
        initialText: "",
        existingPlaces: [],
        onDraftChange: { _ in },
        onImport: { _ in [] },
        onSaveGoogleTakeoutImport: { _ in
            GoogleTakeoutSaveSummary(saved: 0, skippedDuplicates: 0, reviewDrafts: 0)
        },
        onComplete: { _ in },
        onCancel: {},
        onSearchNearby: {}
    )
    .preferredColorScheme(.dark)
}
