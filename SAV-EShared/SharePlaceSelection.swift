import Foundation
import SwiftUI
import UIKit

/// One source, all extracted venues. Analysis never performs a save: the caller
/// invokes addSelected only after the user confirms this selection.
struct SharePlaceSelection {
    enum Destination: Equatable { case saved, review }
    enum Failure: Error { case invalidSource }
    struct Row: Identifiable {
        let id: Int
        let candidate: ShareAnalysisCandidate
        var destination: Destination {
            // Coordinates alone do not prove a unique branch (ambiguous results
            // also carry coordinates). Retain every unresolved constraint.
            let allowed = "User confirmation before saving as Map Stamp"
            let hasUncertainty = candidate.missingInfo.contains { $0 != allowed }
                || candidate.evidence.contains { $0.hasPrefix("Map identity:") && $0 != "Map identity: matched" }
                || candidate.quickFacts?.needsBranchConfirmation == true
            return candidate.isVerified && !hasUncertainty ? .saved : .review
        }
    }
    let sourceURL: String
    let rows: [Row]
    let quickFacts: ShareQuickFacts?
    let suggestedActions: [String]?
    private(set) var selectedIDs: Set<Int>
    private(set) var completed: [Int: Destination] = [:]

    init(
        candidates: [ShareAnalysisCandidate],
        sourceURL: String,
        quickFacts: ShareQuickFacts? = nil,
        suggestedActions: [String]? = nil
    ) {
        self.sourceURL = sourceURL
        self.quickFacts = quickFacts
        self.suggestedActions = suggestedActions
        rows = Self.venues(candidates).enumerated().map { Row(id: $0.offset, candidate: $0.element) }
        selectedIDs = Set(rows.map(\.id))
    }
    /// Ambiguous map results are alternatives for one extracted venue, not
    /// separate places to save. Group only exact source evidence; never names alone.
    private static func venues(_ candidates: [ShareAnalysisCandidate]) -> [ShareAnalysisCandidate] {
        var result: [ShareAnalysisCandidate] = []
        var ambiguousIndices: [[String]: Int] = [:]
        for var candidate in candidates {
            guard candidate.evidence.contains("Map identity: ambiguous"),
                  let extracted = candidate.evidence.first(where: { $0.hasPrefix("Extracted venue: ") }) else {
                result.append(candidate)
                continue
            }
            let quotes = candidate.evidence.filter { $0.hasPrefix("Source ") }.sorted()
            guard !quotes.isEmpty else { result.append(candidate); continue }
            let key = [extracted] + quotes
            let alternative = "Map alternative: \(candidate.name) — \(candidate.address)"
            if let index = ambiguousIndices[key] {
                for evidence in candidate.evidence + [alternative] where !result[index].evidence.contains(evidence) {
                    result[index].evidence.append(evidence)
                }
                let mergedDishes = (result[index].dishes ?? []) + candidate.sanitizedDishes
                if !mergedDishes.isEmpty {
                    var seen: Set<String> = []
                    result[index].dishes = mergedDishes.filter { seen.insert($0.lowercased()).inserted }
                }
            } else {
                candidate.name = String(extracted.dropFirst("Extracted venue: ".count))
                candidate.address = ""
                candidate.latitude = nil
                candidate.longitude = nil
                candidate.placeId = nil
                candidate.quickFacts = nil
                candidate.suggestedActions = nil
                candidate.evidence.append(alternative)
                ambiguousIndices[key] = result.count
                result.append(candidate)
            }
        }
        return result
    }
    var pendingSelection: [Row] { rows.filter { selectedIDs.contains($0.id) && completed[$0.id] == nil } }
    var savedCount: Int { completed.values.filter { $0 == .saved }.count }
    var reviewCount: Int { completed.values.filter { $0 == .review }.count }
    mutating func toggle(_ id: Int) {
        guard rows.contains(where: { $0.id == id }), completed[id] == nil else { return }
        if !selectedIDs.insert(id).inserted { selectedIDs.remove(id) }
    }
    mutating func selectAll(_ selected: Bool) {
        selectedIDs = selected ? Set(rows.filter { completed[$0.id] == nil }.map(\.id)) : []
    }
    /// Record completion only after a durable queue write. On failure the caller
    /// keeps this mutated value, so Retry never re-enqueues completed rows.
    mutating func addSelected(write: (Row, String) throws -> Void) throws {
        guard let url = URL(string: sourceURL), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { throw Failure.invalidSource }
        for row in pendingSelection {
            try write(row, sourceURL)
            completed[row.id] = row.destination
            selectedIDs.remove(row.id)
        }
    }
}

/// Shared by the actual extension and the isolated simulator interaction rail.
/// Palette mirrors SaveBrandUI because the extension cannot import SAVE.
struct SharePlaceSelectionView: View {
    @Binding var selection: SharePlaceSelection
    var error: String?
    var isSaving: Bool = false
    var onConfirm: () -> Void
    var onOpenSafariURL: ((URL) -> Void)? = nil
    var onCallPhone: ((URL, String) -> Void)? = nil
    @State private var pendingDeliveryLinks: [ShareDeliveryLink] = []
    @State private var showingDeliveryPicker = false
    private var language: ShareExtensionLanguage { .current() }
    private func text(
        english: String,
        traditionalChinese: String,
        simplifiedChinese: String,
        japanese: String,
        korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
    private var ink: Color { Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255) }
    private var muted: Color { Color(red: 110 / 255, green: 110 / 255, blue: 115 / 255) }
    private var surface: Color { Color(red: 242 / 255, green: 242 / 255, blue: 245 / 255) }
    private var hairline: Color { Color(red: 229 / 255, green: 229 / 255, blue: 234 / 255) }
    private var brand: Color { Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255) }
    static var canvas: Color { Color.white }

    private var singleRowHandoffActions: [ShareHandoffAction] {
        guard selection.rows.count == 1, let row = selection.rows.first else { return [] }
        let facts = row.candidate.quickFacts ?? selection.quickFacts
        let actions = row.candidate.suggestedActions ?? selection.suggestedActions
        return ShareHandoffResolver.secondaryHandoffActions(
            suggestedActions: actions,
            quickFacts: facts,
            isSourceOnly: false,
            language: language
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(text(
                        english: "Found \(selection.rows.count) places",
                        traditionalChinese: "找到 \(selection.rows.count) 家店",
                        simplifiedChinese: "找到 \(selection.rows.count) 家店",
                        japanese: "\(selection.rows.count) 件の場所が見つかりました",
                        korean: "\(selection.rows.count)곳의 장소를 찾았어요"
                    ))
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(text(
                        english: "Select places to add together. Matched places go to Saved; the others stay in To review.",
                        traditionalChinese: "勾選後一次加入。已核對的店加入收藏，其他留在待確認。",
                        simplifiedChinese: "勾选后一并加入。已核对的店加入收藏，其余留在待确认。",
                        japanese: "追加する場所を選んでまとめて保存。確認済みの場所は保存済みへ、その他は確認待ちに入ります。",
                        korean: "추가할 장소를 선택해 한 번에 저장하세요. 확인된 장소는 저장됨으로, 나머지는 확인 대기에 남아요."
                    ))
                        .font(.subheadline).foregroundStyle(muted)
                    Button {
                        let all = selection.rows.filter { selection.completed[$0.id] == nil }
                            .allSatisfy { selection.selectedIDs.contains($0.id) }
                        selection.selectAll(!all)
                    } label: {
                        Text(text(
                            english: "Select / deselect all",
                            traditionalChinese: "全選／取消全選",
                            simplifiedChinese: "全选 / 取消全选",
                            japanese: "すべて選択 / 解除",
                            korean: "전체 선택 / 해제"
                        )).frame(minHeight: 44)
                    }.accessibilityIdentifier("share.selection.all")
                    ForEach(selection.rows) { row in
                        rowButton(row)
                    }
                    if let url = ShareHandoffResolver.sanitizedHTTPSURL(selection.sourceURL) {
                        if let onOpenSafariURL {
                            Button {
                                onOpenSafariURL(url)
                            } label: {
                                Label(text(
                                    english: "View original post",
                                    traditionalChinese: "查看原文",
                                    simplifiedChinese: "查看原文",
                                    japanese: "元の投稿を見る",
                                    korean: "원본 게시물 보기"
                                ), systemImage: "arrow.up.right.square")
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("share.selection.source")
                        } else {
                            Link(destination: url) {
                                Label(text(
                                    english: "View original post",
                                    traditionalChinese: "查看原文",
                                    simplifiedChinese: "查看原文",
                                    japanese: "元の投稿を見る",
                                    korean: "원본 게시물 보기"
                                ), systemImage: "arrow.up.right.square")
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("share.selection.source")
                        }
                    }
                }.padding(20)
            }
            VStack(alignment: .leading, spacing: 10) {
                if !selection.completed.isEmpty {
                    Text(text(
                        english: "Added: \(selection.savedCount) saved, \(selection.reviewCount) to review",
                        traditionalChinese: "已加入：\(selection.savedCount) 家收藏、\(selection.reviewCount) 家待確認",
                        simplifiedChinese: "已加入：\(selection.savedCount) 家收藏、\(selection.reviewCount) 家待确认",
                        japanese: "追加済み：保存済み \(selection.savedCount) 件、確認待ち \(selection.reviewCount) 件",
                        korean: "추가됨: 저장됨 \(selection.savedCount)곳, 확인 대기 \(selection.reviewCount)곳"
                    ))
                        .font(.subheadline).accessibilityIdentifier("share.selection.completed")
                }
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(muted)
                        .accessibilityIdentifier("share.selection.error")
                }
                let ready = selection.pendingSelection.filter { $0.destination == .saved }.count
                let pending = selection.pendingSelection.count - ready
                Text(text(
                    english: "Selection: \(ready) saved · \(pending) to review",
                    traditionalChinese: "本次：\(ready) 家收藏 · \(pending) 家待確認",
                    simplifiedChinese: "本次：\(ready) 家收藏 · \(pending) 家待确认",
                    japanese: "選択中：保存済み \(ready) 件 · 確認待ち \(pending) 件",
                    korean: "선택: 저장됨 \(ready)곳 · 확인 대기 \(pending)곳"
                ))
                    .font(.caption).monospacedDigit().foregroundStyle(muted)
                let confirmDisabled = isSaving || selection.pendingSelection.isEmpty
                Button(action: onConfirm) {
                    Text(isSaving
                         ? text(
                             english: "Adding…",
                             traditionalChinese: "正在加入…",
                             simplifiedChinese: "正在加入…",
                             japanese: "追加中…",
                             korean: "추가 중…"
                         )
                         : text(
                             english: "Confirm adding \(selection.pendingSelection.count) places",
                             traditionalChinese: "確認加入 \(selection.pendingSelection.count) 家",
                             simplifiedChinese: "确认加入 \(selection.pendingSelection.count) 家",
                             japanese: "\(selection.pendingSelection.count) 件を追加確定",
                             korean: "\(selection.pendingSelection.count)곳 추가 확정"
                         ))
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(brand.opacity(confirmDisabled ? 0.35 : 1), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(confirmDisabled)
                .accessibilityIdentifier("share.selection.confirm")

                if !singleRowHandoffActions.isEmpty, onOpenSafariURL != nil || onCallPhone != nil {
                    HStack(spacing: 8) {
                        ForEach(singleRowHandoffActions) { handoff in
                            Button {
                                triggerHandoff(handoff)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: handoff.systemImage)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(handoff.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(ink)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 10)
                                .background(Self.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(hairline, lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("share.selection.handoff.\(handoff.action.rawValue)")
                        }
                    }
                }
            }.padding(20).background(surface)
        }
        .foregroundStyle(ink).tint(brand).background(Self.canvas)
        .preferredColorScheme(.light)
        .confirmationDialog(
            text(
                english: "Choose delivery app",
                traditionalChinese: "選擇外送平台",
                simplifiedChinese: "选择外卖平台",
                japanese: "デリバリーアプリを選択",
                korean: "배달 앱 선택"
            ),
            isPresented: $showingDeliveryPicker,
            titleVisibility: .visible
        ) {
            ForEach(pendingDeliveryLinks, id: \.provider) { link in
                if let url = ShareHandoffResolver.sanitizedHTTPSURL(link.url) {
                    Button(ShareHandoffResolver.deliveryProviderDisplayName(link.provider)) {
                        onOpenSafariURL?(url)
                    }
                }
            }
            Button(text(
                english: "Cancel",
                traditionalChinese: "取消",
                simplifiedChinese: "取消",
                japanese: "キャンセル",
                korean: "취소"
            ), role: .cancel) {}
        }
    }

    private func triggerHandoff(_ handoff: ShareHandoffAction) {
        switch handoff.payload {
        case .openSafari(let url):
            onOpenSafariURL?(url)
        case .callPhone(let url, let displayNumber):
            onCallPhone?(url, displayNumber)
        case .openDelivery(let links):
            if links.count == 1, let first = links.first,
               let url = ShareHandoffResolver.sanitizedHTTPSURL(first.url) {
                onOpenSafariURL?(url)
            } else if !links.isEmpty {
                pendingDeliveryLinks = links
                showingDeliveryPicker = true
            }
        }
    }

    private func rowButton(_ row: SharePlaceSelection.Row) -> some View {
        let done = selection.completed[row.id] != nil
        let facts = row.candidate.quickFacts ?? (selection.rows.count == 1 ? selection.quickFacts : nil)
        let chips = ShareQuickFactsPresenter.chips(for: facts, language: language)
        let hoursSubtitle = ShareQuickFactsPresenter.hoursSubtitle(for: facts)
        return Button { selection.toggle(row.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: done ? "checkmark.circle.fill" : selection.selectedIDs.contains(row.id) ? "checkmark.square.fill" : "square")
                    .foregroundStyle(brand).font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.candidate.name).font(.headline).foregroundStyle(ink)
                    if !row.candidate.address.isEmpty {
                        Text(row.candidate.address).font(.subheadline).foregroundStyle(muted)
                    }
                    if !chips.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(chips) { chip in
                                    HStack(spacing: 4) {
                                        Image(systemName: chip.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(chip.displayText)
                                            .font(.system(size: 12, weight: .semibold))
                                            .monospacedDigit()
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(chip.isProminent ? Self.canvas : ink)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(chip.isProminent ? ink : Self.canvas, in: Capsule())
                                    .overlay(Capsule().stroke(chip.isProminent ? Color.clear : hairline, lineWidth: 0.5))
                                }
                            }
                        }
                    }
                    if let hoursSubtitle {
                        Text(hoursSubtitle)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(muted)
                            .lineLimit(1)
                    }
                    let isAmbiguousBranch = row.candidate.evidence.contains("Map identity: ambiguous")
                        || row.candidate.missingInfo.contains("Choose the correct map candidate")
                    Text(done
                         ? text(
                             english: "Added",
                             traditionalChinese: "已加入",
                             simplifiedChinese: "已加入",
                             japanese: "追加済み",
                             korean: "추가됨"
                         )
                         : row.destination == .saved
                             ? text(
                                 english: "Matched · add to Saved",
                                 traditionalChinese: "已找到 · 加入收藏",
                                 simplifiedChinese: "已匹配 · 加入收藏",
                                 japanese: "一致 · 保存済みに追加",
                                 korean: "확인됨 · 저장됨에 추가"
                             )
                             : isAmbiguousBranch
                                 ? text(
                                     english: "Multiple branches · choose branch",
                                     traditionalChinese: "有多家分店 · 選擇分店",
                                     simplifiedChinese: "有多家分店 · 选择分店",
                                     japanese: "複数店舗あり · 店舗を選択",
                                     korean: "여러 지점 있음 · 지점 선택"
                                 )
                                 : text(
                                     english: "Location unclear · keep clue",
                                     traditionalChinese: "未找到確切地址 · 先存線索",
                                     simplifiedChinese: "未找到确切地址 · 先存线索",
                                     japanese: "場所が不明 · 手がかりを保存",
                                     korean: "위치 불명확 · 단서 보관"
                                 ))
                        .font(.caption).foregroundStyle(muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(16).frame(minHeight: 60).background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(hairline, lineWidth: 0.5))
        }.buttonStyle(.plain).disabled(done || isSaving)
            .accessibilityIdentifier("share.selection.row.\(row.id)")
            .accessibilityValue(done ? "added" : selection.selectedIDs.contains(row.id) ? "selected" : "not selected")
    }
}
