import SwiftUI
import UniformTypeIdentifiers

private enum TakeoutEditsPalette {
    static let canvas = Color.white
    static let surface = Color(hex: "F2F2F5")
    static let activePill = Color(hex: "EBEBEF")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "66666B")
    static let hairline = Color(hex: "E5E5EA")
}

struct GoogleTakeoutImportView: View {
    let existingPlaces: [Place]
    let onSave: ([ImportedPlaceDraft]) async throws -> GoogleTakeoutSaveSummary
    var onClose: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var languageSettings
    @State private var isFileImporterPresented = false
    @State private var isParsing = false
    @State private var isResolvingLocations = false
    @State private var resolutionProgress: (completed: Int, total: Int)?
    @State private var resolutionSummary: GoogleTakeoutLocationResolutionSummary?
    @State private var resolveTask: Task<Void, Never>?
    @State private var isSaving = false
    @State private var parseError: String?
    @State private var saveError: String?
    @State private var result: GoogleTakeoutImportResult?
    @State private var selectedDraftIds: Set<UUID> = []
    @State private var saveSummary: GoogleTakeoutSaveSummary?

    private let importService = GoogleTakeoutImportService.shared

    private var chooseFileTitle: String {
        localized("Choose export file", "選擇匯出檔案", "选择导出文件", "エクスポートファイルを選択", "내보내기 파일 선택")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    if let result {
                        preview(result)
                    } else {
                        emptyState
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, result == nil ? 32 : 20)
            }
            .scrollIndicators(.hidden)

            if let result {
                saveBar(result)
            } else {
                chooseFileBar
            }
        }
        .background(TakeoutEditsPalette.canvas.ignoresSafeArea())
        .foregroundStyle(TakeoutEditsPalette.ink)
        .tint(TakeoutEditsPalette.ink)
        .preferredColorScheme(.light)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    SaveHaptics.tap()
                    if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                } label: {
                    Text(localized("Close", "關閉", "关闭", "閉じる", "닫기"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TakeoutEditsPalette.ink)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openFileImporter) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isParsing || isSaving || isResolvingLocations ? TakeoutEditsPalette.muted : TakeoutEditsPalette.ink)
                        .frame(width: 36, height: 36)
                        .background(TakeoutEditsPalette.surface, in: Circle())
                        .overlay {
                            Circle()
                                .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.75)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .disabled(isParsing || isSaving || isResolvingLocations)
                .accessibilityLabel(chooseFileTitle)
                .accessibilityIdentifier("takeout.import.folder")
            }
        }
        .toolbarBackground(TakeoutEditsPalette.canvas, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: false
        ) { response in
            Task { await handleFileImporter(response) }
        }
        .onDisappear {
            resolveTask?.cancel()
            resolveTask = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("takeout.import.root")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localized(
                "Import Google Takeout",
                "匯入 Google Takeout",
                "导入 Google Takeout",
                "Google Takeout をインポート",
                "Google Takeout 가져오기"
            ))
            .font(.title2.weight(.bold))
            .foregroundStyle(TakeoutEditsPalette.ink)

            Text(localized(
                "Bring saved places into Savvy using only coordinates included in your export.",
                "從匯出檔案將收藏地點帶入 Savvy，僅保留檔案內原有的座標。",
                "从导出文件将收藏地点带入 Savvy，仅保留文件内原有的坐标。",
                "エクスポートに含まれる座標のみを使って、保存済みの場所を Savvy に取り込みます。",
                "내보내기 파일에 포함된 좌표만 사용하여 저장된 장소를 Savvy로 가져옵니다."
            ))
            .font(.subheadline)
            .foregroundStyle(TakeoutEditsPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TakeoutEditsPalette.ink)
                    .frame(width: 44, height: 44)
                    .background(
                        TakeoutEditsPalette.canvas,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.75)
                    }
                    .accessibilityHidden(true)

                Text(localized(
                    "Select a Takeout export",
                    "選擇 Takeout 匯出檔案",
                    "选择 Takeout 导出文件",
                    "Takeout エクスポートを選択",
                    "Takeout 내보내기 파일 선택"
                ))
                .font(.headline)
                .foregroundStyle(TakeoutEditsPalette.ink)

                Text(localized(
                    "Choose a .zip, .csv (Google Saved), .json, .geojson, or .kml file. Public Google Maps and Google Saved list links can also be pasted directly.",
                    "選擇 .zip、.csv（Google Saved）、.json、.geojson 或 .kml 檔案。公開的 Google Maps 與 Google Saved 清單連結也可直接貼上匯入。",
                    "选择 .zip、.csv（Google Saved）、.json、.geojson 或 .kml 文件。公开的 Google Maps 与 Google Saved 列表链接也可直接粘贴导入。",
                    ".zip、.csv（Google Saved）、.json、.geojson、または .kml ファイルを選択してください。公開されている Google マップ・Google Saved のリストリンクは貼り付けでも取り込めます。",
                    ".zip, .csv(Google Saved), .json, .geojson 또는 .kml 파일을 선택하세요. 공개 Google Maps 및 Google Saved 리스트 링크는 붙여넣기로도 가져올 수 있어요."
                ))
                .font(.subheadline)
                .foregroundStyle(TakeoutEditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(
                TakeoutEditsPalette.surface,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.5)
            }

            Text(localized(
                "Supported formats: ZIP, CSV (Google Saved), JSON, GeoJSON, KML. Places without coordinates stay in review until you choose to match locations.",
                "支援格式：ZIP、CSV（Google Saved）、JSON、GeoJSON、KML。缺少座標的地點會留在待確認清單，你可以手動一鍵比對地點座標。",
                "支持格式：ZIP、CSV（Google Saved）、JSON、GeoJSON、KML。缺少坐标的地点会留在待确认列表，你可以手动一键匹配地点坐标。",
                "対応形式：ZIP・CSV（Google Saved）・JSON・GeoJSON・KML。座標のない場所は確認待ちとして残り、手動で位置を照合できます。",
                "지원 형식: ZIP, CSV(Google Saved), JSON, GeoJSON, KML. 좌표가 없는 장소는 확인 목록에 남으며 원할 때 위치를 일괄 매칭할 수 있어요."
            ))
            .font(.footnote)
            .foregroundStyle(TakeoutEditsPalette.muted)
            .fixedSize(horizontal: false, vertical: true)

            if let parseError {
                Text(parseError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.saveError)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func preview(_ result: GoogleTakeoutImportResult) -> some View {
        let ready = readyDrafts(result)
        let review = result.reviewDrafts

        return VStack(alignment: .leading, spacing: 20) {
            importSummary(result, ready: ready, reviewCount: review.count)

            if !ready.isEmpty {
                draftSection(
                    title: localized("Ready to save", "可立即儲存", "可立即保存", "保存可能", "저장 가능"),
                    subtitle: localized(
                        "Coordinates came from the export.",
                        "匯出檔案已包含座標。",
                        "导出文件已包含坐标。",
                        "エクスポートに座標が含まれています。",
                        "내보내기 파일에 좌표가 포함되어 있어요."
                    ),
                    count: ready.count
                ) {
                    ForEach(ready) { draft in
                        draftRow(draft, selectable: true)
                    }
                }
            }

            if !review.isEmpty {
                let resolvableCount = review.filter(\.canResolveLocation).count
                draftSection(
                    title: localized("Needs review", "需要確認", "需要确认", "要確認", "확인 필요"),
                    subtitle: localized(
                        "Missing coordinates — match locations below or skip.",
                        "缺少座標，可點擊下方比對地點座標或略過。",
                        "缺少坐标，可点击下方匹配地点坐标或跳过。",
                        "座標がありません。下で位置を照合するかスキップできます。",
                        "좌표가 없어요. 아래에서 위치를 매칭하거나 건너뛸 수 있어요."
                    ),
                    count: review.count
                ) {
                    if resolvableCount > 0 {
                        matchLocationsButton(resolvableCount: resolvableCount)
                    }
                    ForEach(review) { draft in
                        draftRow(draft, selectable: false)
                    }
                }
            }
        }
    }

    private func importSummary(
        _ result: GoogleTakeoutImportResult,
        ready: [ImportedPlaceDraft],
        reviewCount: Int
    ) -> some View {
        let readyIDs = Set(ready.map(\.id))
        let allSelected = !ready.isEmpty && readyIDs.isSubset(of: selectedDraftIds)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.fileName)
                        .font(.headline)
                        .foregroundStyle(TakeoutEditsPalette.ink)
                        .lineLimit(1)

                    Text(localized(
                        "\(ready.count) ready · \(reviewCount) need review",
                        "\(ready.count) 個可儲存 · \(reviewCount) 個待確認",
                        "\(ready.count) 个可保存 · \(reviewCount) 个待确认",
                        "\(ready.count) 件保存可能 · \(reviewCount) 件要確認",
                        "\(ready.count)개 저장 가능 · \(reviewCount)개 확인 필요"
                    ))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(TakeoutEditsPalette.muted)
                }

                Spacer(minLength: 8)

                if !ready.isEmpty {
                    Button {
                        guard !isSaving else { return }
                        SaveHaptics.select()
                        selectedDraftIds = allSelected ? [] : readyIDs
                    } label: {
                        Text(allSelected
                            ? localized("Clear", "取消全選", "取消全选", "解除", "해제")
                            : localized("Select all", "全選", "全选", "すべて選択", "전체 선택"))
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(TakeoutEditsPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(TakeoutEditsPalette.canvas, in: Capsule())
                            .overlay {
                                Capsule()
                                    .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.75)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .disabled(isSaving)
                }
            }

            if let resolutionSummary {
                Text(localized(
                    "Matched \(resolutionSummary.matched) of \(resolutionSummary.attempted) locations.",
                    "已比對成功 \(resolutionSummary.matched) / \(resolutionSummary.attempted) 個地點。",
                    "已匹配成功 \(resolutionSummary.matched) / \(resolutionSummary.attempted) 个地点。",
                    "\(resolutionSummary.attempted) 件中 \(resolutionSummary.matched) 件の位置を照合しました。",
                    "\(resolutionSummary.attempted)개 중 \(resolutionSummary.matched)개 위치를 매칭했어요."
                ))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(TakeoutEditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let saveSummary {
                Text(localized(
                    "Saved \(saveSummary.saved). Skipped \(saveSummary.skippedDuplicates) duplicates. \(saveSummary.reviewDrafts) left for review.",
                    "已儲存 \(saveSummary.saved) 個，略過 \(saveSummary.skippedDuplicates) 個重複項目，\(saveSummary.reviewDrafts) 個待確認。",
                    "已保存 \(saveSummary.saved) 个，跳过 \(saveSummary.skippedDuplicates) 个重复项，\(saveSummary.reviewDrafts) 个待确认。",
                    "\(saveSummary.saved) 件を保存、重複 \(saveSummary.skippedDuplicates) 件をスキップ、\(saveSummary.reviewDrafts) 件が要確認です。",
                    "\(saveSummary.saved)개 저장됨, 중복 \(saveSummary.skippedDuplicates)개 건너뜀, \(saveSummary.reviewDrafts)개 확인 필요."
                ))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(TakeoutEditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let activeError = saveError ?? parseError {
                Text(activeError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.saveError)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            TakeoutEditsPalette.surface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("takeout.import.summary")
    }

    private func draftSection<Content: View>(
        title: String,
        subtitle: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TakeoutEditsPalette.ink)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(TakeoutEditsPalette.muted)
                }
                Spacer(minLength: 8)
                Text("\(count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(TakeoutEditsPalette.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TakeoutEditsPalette.activePill, in: Capsule())
            }

            VStack(spacing: 10) {
                content()
            }
        }
    }

    @ViewBuilder
    private func draftRow(_ draft: ImportedPlaceDraft, selectable: Bool) -> some View {
        let isSelected = selectable && selectedDraftIds.contains(draft.id)

        if selectable {
            Button {
                guard !isSaving else { return }
                SaveHaptics.select()
                if selectedDraftIds.contains(draft.id) {
                    selectedDraftIds.remove(draft.id)
                } else {
                    selectedDraftIds.insert(draft.id)
                }
            } label: {
                draftRowContent(draft, selectable: true, isSelected: isSelected)
            }
            .savvyPressFeedback()
            .disabled(isSaving)
            .accessibilityIdentifier("takeout.import.draft.\(draft.id.uuidString)")
        } else {
            draftRowContent(draft, selectable: false, isSelected: false)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("takeout.import.draft.\(draft.id.uuidString)")
        }
    }

    private func draftRowContent(
        _ draft: ImportedPlaceDraft,
        selectable: Bool,
        isSelected: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: selectable ? (isSelected ? "checkmark" : "mappin") : "questionmark")
                .font(.system(size: isSelected ? 13 : 14, weight: .semibold))
                .foregroundStyle(
                    isSelected
                        ? Color.white
                        : (selectable ? TakeoutEditsPalette.ink : TakeoutEditsPalette.muted)
                )
                .frame(width: 36, height: 36)
                .background(
                    isSelected
                        ? TakeoutEditsPalette.ink
                        : (selectable ? TakeoutEditsPalette.canvas : TakeoutEditsPalette.activePill),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            isSelected ? TakeoutEditsPalette.ink : TakeoutEditsPalette.hairline,
                            lineWidth: 0.75
                        )
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(draft.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TakeoutEditsPalette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !draft.address.isEmpty {
                    Text(draft.address)
                        .font(.footnote)
                        .foregroundStyle(TakeoutEditsPalette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: 6) {
                    Text(draft.sourceFormat.uppercased())
                        .font(.caption2.weight(.medium))
                    if let listName = draft.listName, !listName.isEmpty {
                        Text("· \(listName)")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    if let latitude = draft.latitude, let longitude = draft.longitude {
                        Text(String(format: "%.4f, %.4f", latitude, longitude))
                            .font(.caption2)
                            .monospacedDigit()
                    } else if case .needsReview(let reason) = draft.reviewState {
                        Text(reason)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(TakeoutEditsPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if selectable {
                Text(isSelected
                    ? localized("Selected", "已選", "已选", "選択中", "선택됨")
                    : localized("Select", "選取", "选择", "選択", "선택"))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? Color.white : TakeoutEditsPalette.ink)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(
                        isSelected ? TakeoutEditsPalette.ink : TakeoutEditsPalette.activePill,
                        in: Capsule()
                    )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(
            TakeoutEditsPalette.surface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isSelected ? TakeoutEditsPalette.ink : TakeoutEditsPalette.hairline,
                    lineWidth: isSelected ? 0.75 : 0.5
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Pinned empty-state chrome so the file-picker CTA stays above the sheet fold.
    private var chooseFileBar: some View {
        bottomBarContainer {
            Button(action: openFileImporter) {
                HStack(spacing: 8) {
                    if isParsing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text(isParsing
                        ? localized("Reading export…", "正在讀取檔案…", "正在读取文件…", "読み込み中…", "파일 읽는 중…")
                        : chooseFileTitle)
                        .font(.body.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .background(
                    TakeoutEditsPalette.ink,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .savvyPressFeedback(prominent: true)
            .disabled(isParsing || isSaving)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(chooseFileTitle)
            .accessibilityIdentifier("takeout.import.chooseFile")
        }
    }

    private func saveBar(_ result: GoogleTakeoutImportResult) -> some View {
        let count = selectedDraftIds.count
        let isEmptySelection = count == 0 && !isSaving
        let isDisabled = count == 0 || isSaving || isParsing || isResolvingLocations

        return bottomBarContainer {
            Button {
                guard !isSaving, !isParsing, !isResolvingLocations, !selectedDraftIds.isEmpty else { return }
                SaveHaptics.stamp()
                Task { await saveSelected(result) }
            } label: {
                HStack(spacing: 8) {
                    if isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                    }
                    Text(saveButtonTitle(count: count))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(isEmptySelection ? TakeoutEditsPalette.muted : Color.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .background(
                    isEmptySelection ? TakeoutEditsPalette.activePill : TakeoutEditsPalette.ink,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .savvyPressFeedback(prominent: !isDisabled)
            .disabled(isDisabled)
            .accessibilityIdentifier("takeout.import.save")
        }
    }

    private func bottomBarContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(TakeoutEditsPalette.canvas)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(TakeoutEditsPalette.hairline)
                .frame(height: 0.5)
        }
    }

    private func saveButtonTitle(count: Int) -> String {
        if isSaving {
            return localized("Saving…", "正在儲存…", "正在保存…", "保存中…", "저장 중…")
        }
        if count == 0 {
            return localized("Save places", "儲存地點", "保存地点", "場所を保存", "장소 저장")
        }
        return localized(
            count == 1 ? "Save 1 place" : "Save \(count) places",
            "儲存 \(count) 個地點",
            "保存 \(count) 个地点",
            "\(count) 件を保存",
            "\(count)개 장소 저장"
        )
    }

    private func openFileImporter() {
        guard !isParsing, !isSaving, !isResolvingLocations else { return }
        SaveHaptics.tap()
        isFileImporterPresented = true
    }

    private func matchLocationsButton(resolvableCount: Int) -> some View {
        let batchCount = min(resolvableCount, GoogleTakeoutLocationResolver.maxBatchSize)
        let title: String = {
            if isResolvingLocations, let progress = resolutionProgress {
                return localized(
                    "Matching \(progress.completed)/\(progress.total)…",
                    "正在比對 \(progress.completed)/\(progress.total)…",
                    "正在匹配 \(progress.completed)/\(progress.total)…",
                    "照合中 \(progress.completed)/\(progress.total)…",
                    "매칭 중 \(progress.completed)/\(progress.total)…"
                )
            }
            return localized(
                "Match \(batchCount) locations",
                "比對 \(batchCount) 個地點座標",
                "匹配 \(batchCount) 个地点坐标",
                "\(batchCount) 件の位置を照合",
                "\(batchCount)개 위치 매칭"
            )
        }()

        return Button {
            startLocationMatching()
        } label: {
            HStack(spacing: 8) {
                if isResolvingLocations {
                    ProgressView()
                        .tint(TakeoutEditsPalette.ink)
                } else {
                    Image(systemName: "location.magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(TakeoutEditsPalette.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(TakeoutEditsPalette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(TakeoutEditsPalette.hairline, lineWidth: 0.75)
            }
        }
        .savvyPressFeedback()
        .disabled(isResolvingLocations || isSaving || isParsing)
        .accessibilityIdentifier("takeout.import.matchLocations")
    }

    private func startLocationMatching() {
        guard !isResolvingLocations, !isSaving, let current = result else { return }
        SaveHaptics.tap()
        isResolvingLocations = true
        resolutionSummary = nil
        let totalToResolve = min(
            current.drafts.filter(\.canResolveLocation).count,
            GoogleTakeoutLocationResolver.maxBatchSize
        )
        resolutionProgress = (0, totalToResolve)

        resolveTask?.cancel()
        resolveTask = Task { @MainActor in
            defer {
                isResolvingLocations = false
                resolutionProgress = nil
                resolveTask = nil
            }
            let previouslyReadyIDs = Set(current.readyDrafts.map(\.id))
            let (updatedDrafts, summary) = await GoogleTakeoutLocationResolver.resolve(
                drafts: current.drafts
            ) { completed, total in
                resolutionProgress = (completed, total)
            }
            guard !Task.isCancelled else { return }
            var nextResult = current
            nextResult.drafts = updatedDrafts
            result = nextResult
            resolutionSummary = summary
            let existingKeys = Set(existingPlaces.map(\.importDeduplicationKey))
            let newlyReadyIDs = nextResult.readyDrafts
                .filter { !previouslyReadyIDs.contains($0.id) && !existingKeys.contains($0.deduplicationKey) }
                .map(\.id)
            selectedDraftIds.formUnion(newlyReadyIDs)
        }
    }

    private var allowedContentTypes: [UTType] {
        [
            .zip,
            .commaSeparatedText,
            .json,
            UTType(filenameExtension: "geojson") ?? .json,
            UTType(filenameExtension: "kml") ?? .xml,
        ]
    }

    private func readyDrafts(_ result: GoogleTakeoutImportResult) -> [ImportedPlaceDraft] {
        let existingKeys = Set(existingPlaces.map(\.importDeduplicationKey))
        return result.readyDrafts.filter { !existingKeys.contains($0.deduplicationKey) }
    }

    private func handleFileImporter(_ response: Result<[URL], Error>) async {
        guard !isParsing, !isResolvingLocations else { return }
        parseError = nil
        saveError = nil
        saveSummary = nil
        resolutionSummary = nil

        do {
            guard let url = try response.get().first else { return }
            isParsing = true
            defer { isParsing = false }

            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }

            let parsed = try await importService.parse(fileAt: url)
            result = parsed
            selectedDraftIds = Set(readyDrafts(parsed).map(\.id))
        } catch {
            print("Google Takeout parse failed: \(error.localizedDescription)")
            parseError = localized(
                "Couldn’t read that file. Choose a Google Takeout ZIP, CSV, JSON, GeoJSON, or KML export and try again.",
                "無法讀取這個檔案，請選擇 Google Takeout 匯出的 ZIP、CSV、JSON、GeoJSON 或 KML 檔案後再試。",
                "无法读取此文件，请选择 Google Takeout 导出的 ZIP、CSV、JSON、GeoJSON 或 KML 文件后重试。",
                "このファイルを読み込めませんでした。Google Takeout の ZIP・CSV・JSON・GeoJSON・KML ファイルを選んでお試しください。",
                "이 파일을 읽을 수 없어요. Google Takeout의 ZIP, CSV, JSON, GeoJSON 또는 KML 파일을 선택해 다시 시도해 주세요."
            )
        }
    }

    private func saveSelected(_ result: GoogleTakeoutImportResult) async {
        guard !isSaving else { return }
        saveError = nil
        isSaving = true
        defer { isSaving = false }

        let selected = result.readyDrafts.filter { selectedDraftIds.contains($0.id) }
        do {
            let summary = try await onSave(selected)
            saveSummary = summary
            selectedDraftIds.removeAll()
        } catch {
            print("Google Takeout save failed: \(error.localizedDescription)")
            saveError = localized(
                "Couldn’t import the selected places right now. Check your connection and try again.",
                "目前無法匯入選取的地點，請檢查網路後再試一次。",
                "目前无法导入选中的地点，请检查网络后再试一次。",
                "選択した場所を現在インポートできませんでした。通信環境を確認してもう一度お試しください。",
                "선택한 장소를 지금 가져올 수 없어요. 연결을 확인한 뒤 다시 시도해 주세요."
            )
        }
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
