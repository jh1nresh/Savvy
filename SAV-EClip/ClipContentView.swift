import CoreLocation
import ImageIO
import MapKit
import StoreKit
import SwiftUI
import UIKit

enum ClipPreviewFailure: String {
    case expired
    case offline
    case server
    case malformed
    case empty

    var titleKey: String.LocalizationValue {
        switch self {
        case .expired: return "clip.error.expired.title"
        case .offline: return "clip.error.offline.title"
        case .server: return "clip.error.server.title"
        case .malformed: return "clip.error.malformed.title"
        case .empty: return "clip.empty.title"
        }
    }

    var bodyKey: String.LocalizationValue {
        switch self {
        case .expired: return "clip.error.expired.body"
        case .offline: return "clip.error.offline.body"
        case .server: return "clip.error.server.body"
        case .malformed: return "clip.error.malformed.body"
        case .empty: return "clip.empty.body"
        }
    }

    var sticker: ClipStickerKind {
        switch self {
        case .expired, .malformed: return .lantern
        case .server: return .coffee
        case .offline, .empty: return .place
        }
    }

    var badge: String {
        switch self {
        case .expired: return "✕"
        case .offline: return "!"
        case .server: return "…"
        case .malformed: return "?"
        case .empty: return ""
        }
    }

    var showsRetry: Bool {
        self == .offline || self == .server
    }
}

enum ClipSurface: Equatable {
    case preview
    case pending(Int)
    case saveFailed
}

private struct ClipExpandedNote: Identifiable {
    let id = UUID()
    let placeName: String
    let bodyText: String
    let author: String?
}

struct ClipContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var placeReceipt: SharedPlaceReceipt?
    @State private var tripData: SharedTripData?
    @State private var listData: SharedListData?
    @State private var referralData: SharedReferralProfile?
    @State private var mySavesData: SharedMySavesData?
    @State private var mySavesSourceURL: URL?
    @State private var isLoading = true
    @State private var incomingURLTask: Task<Void, Never>?
    @State private var saveTask: Task<Void, Never>?
    @State private var activeIncomingURLRequestID: UUID?
    @State private var activeSaveRequestID: UUID?
    @State private var lastIncomingURL: URL?
    @State private var failure: ClipPreviewFailure?
    @State private var surface: ClipSurface = .preview
    @State private var isSaving = false
    @State private var lastSaveWasList = false
    @State private var pendingSaveDraft: ClipPlaceDraft?
    @State private var pendingListDrafts: [ClipPlaceDraft]?
    @State private var pendingSaveListTitle: String?
    @State private var listPage = 0
    @State private var showListSwipeHint = !ClipListSwipeHint.isDismissed()
    @State private var presentsAppClipOverlay = false
    @State private var safeInsets = ClipContentView.initialSafeAreaInsets()
    @State private var expandedNote: ClipExpandedNote?
#if DEBUG
    @State private var debugPhotoScreen: String?
#endif

    private var isPendingOverlayActive: Bool {
        if case .pending = surface { return true }
        return false
    }

    /// Clears Dynamic Island (59pt -> 63pt) while keeping the 34pt sharer chip inside y=44...100.
    private var topChromePadding: CGFloat {
        min(max(safeInsets.top + 4, 54), 64)
    }

    private var bottomDockPadding: CGFloat {
        max(safeInsets.bottom, 16) + 8
    }

    var body: some View {
        ZStack {
            GeometryReader { screenProxy in
                let fullSize = screenProxy.size
                ZStack(alignment: .bottom) {
                    primaryContent(size: fullSize)
                        .frame(width: fullSize.width, height: fullSize.height)
                        .blur(radius: (isPendingOverlayActive && !reduceMotion) ? 10 : 0)
                        .allowsHitTesting(!isPendingOverlayActive)
                        .accessibilityHidden(isPendingOverlayActive)

                    if case .pending(let count) = surface {
                        ZStack {
                            ClipEditsPalette.canvas.opacity(0.32)
                            ClipEditsPalette.ink.opacity(0.10)
                        }
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissPendingSheet()
                        }
                        .transition(.opacity)
                        .accessibilityHidden(true)

                        pendingHalfSheet(count: count, fullHeight: fullSize.height)
                            .frame(width: fullSize.width)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .bottom).combined(with: .opacity)
                            )
                            .zIndex(2)
                    }
                }
                .frame(width: fullSize.width, height: fullSize.height)
            }
            .ignoresSafeArea()
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isLoading)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: surface)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClipDottedBackground().ignoresSafeArea())
        .background {
            GeometryReader { safeProxy in
                Color.clear
                    .onAppear { safeInsets = safeProxy.safeAreaInsets }
                    .onChange(of: safeProxy.safeAreaInsets) { _, updated in
                        safeInsets = updated
                    }
            }
        }
        .preferredColorScheme(.light)
        .background {
            ClipSKOverlayHost(isPresented: $presentsAppClipOverlay)
        }
        .overlay(alignment: .top) {
            if presentsAppClipOverlay {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("clip.skoverlay")
            }
        }
        .sheet(item: $expandedNote) { item in
            noteDetailSheet(item)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.light)
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            handleIncomingURL(activity.webpageURL)
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .task {
#if DEBUG
            if applyLaunchFixtureIfNeeded() {
                return
            }
            if activeIncomingURLRequestID == nil,
               let rawURL = ProcessInfo.processInfo.environment["_XCAppClipURL"],
               let localInvocationURL = URL(string: rawURL) {
                handleIncomingURL(localInvocationURL)
                return
            }
#endif
            try? await Task.sleep(for: .seconds(1))
            if activeIncomingURLRequestID == nil,
               placeReceipt == nil && tripData == nil && listData == nil && referralData == nil && mySavesData == nil {
                failure = .empty
                isLoading = false
            }
        }
        .onDisappear {
            incomingURLTask?.cancel()
            incomingURLTask = nil
            activeIncomingURLRequestID = nil
        }
    }

    @ViewBuilder
    private func primaryContent(size: CGSize) -> some View {
        if isLoading {
            loadingScreen(size: size)
        } else if surface == .saveFailed {
            outcomeScreen(
                title: ClipCopy.string("clip.saveFailed.title"),
                bodyText: ClipCopy.string("clip.saveFailed.body"),
                sticker: .place,
                badge: "!",
                retry: { Task { await retryLastSave() } },
                back: nil,
                identifier: "clip.saveFailed"
            )
        } else if let mySaves = mySavesData {
            leftoverContent(title: "My Savvy", rows: mySaves.places.map(\.name))
        } else if let referral = referralData {
            leftoverContent(
                title: referral.displayName,
                rows: [ClipCopy.format("clip.referral.invite", referral.handle)]
            )
        } else if let list = listData {
            listMapAndSheet(list, size: size)
        } else if let receipt = placeReceipt {
            placeMapAndSheet(receipt, size: size)
        } else if let trip = tripData {
            leftoverContent(title: trip.name, rows: trip.stops.map(\.name))
        } else if isPendingOverlayActive {
            ClipEditsPalette.card
                .ignoresSafeArea()
        } else {
            let reason = failure ?? .empty
            outcomeScreen(
                title: ClipCopy.string(reason.titleKey),
                bodyText: ClipCopy.string(reason.bodyKey),
                sticker: reason.sticker,
                badge: reason.badge,
                retry: reason.showsRetry ? { handleIncomingURL(lastIncomingURL) } : nil,
                back: nil,
                identifier: "clip.error.\(reason.rawValue)"
            )
        }
    }

    // MARK: - Loading Surface

    private func loadingScreen(size: CGSize) -> some View {
        VStack(spacing: 0) {
            topFloatingChrome(sender: nil)
                .padding(.top, topChromePadding)

            Spacer(minLength: 0)

            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ClipEditsPalette.hairline)
                    .frame(width: 168, height: 16)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ClipEditsPalette.hairline.opacity(0.7))
                    .frame(width: 112, height: 12)
                ClipLoadingDots(reduceMotion: reduceMotion)
            }

            Spacer(minLength: 0)
        }
        .frame(width: size.width, height: size.height)
        .background(ClipEditsPalette.canvas)
        .accessibilityIdentifier("clip.loading")
        .accessibilityLabel(ClipCopy.string("clip.loading.title"))
    }

    // MARK: - Shared List: Native Muted MapKit Top Stage + Floating Savvy Bottom Sheet

    private func listMapAndSheet(_ list: SharedListData, size: CGSize) -> some View {
        let drafts = list.items.map(ClipPlaceDraft.from(item:))
        let sender = ClipPreviewPolicy.senderLabel(list.ownerDisplayName)
        let selectedIndex = drafts.indices.contains(listPage) ? listPage : 0
        let selectedDraft = drafts[selectedIndex]
        let stops = mapStops(from: list)
        let routeDistance = Self.straightLineDistanceMeters(stops: stops)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityListView(
                    list: list,
                    drafts: drafts,
                    sender: sender,
                    selectedIndex: selectedIndex,
                    selectedDraft: selectedDraft,
                    stops: stops,
                    routeDistance: routeDistance,
                    size: size
                )
            } else {
                adaptiveMapSheetLayout(
                    size: size,
                    mapRatio: 0.48,
                    minPortraitMap: 240,
                    minPortraitSheet: 320,
                    hugSheetContent: false,
                    map: {
                        mapOrFallbackStage(
                            stops: stops,
                            selectedIndex: selectedIndex,
                            fallbackCategory: selectedDraft.category,
                            topInset: topChromePadding,
                            onSelect: { index in
                                selectListStop(index)
                            }
                        )
                    },
                    chrome: {
                        topFloatingChrome(sender: sender)
                            .padding(.top, topChromePadding)
                    },
                    sheet: { isCompactLandscape in
                        VStack(alignment: .leading, spacing: 0) {
                            if !isCompactLandscape {
                                // Native grabber handle
                                sheetGrabber
                            }

                            // Header: eyebrow + distance + bold list title
                            VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(ClipCopy.listSheetEyebrow(sender: sender, count: list.items.count))
                                            .font(ClipJournalType.system(13, weight: .medium, relativeTo: .footnote))
                                            .monospacedDigit()
                                            .foregroundStyle(ClipEditsPalette.muted)
                                            .lineLimit(1)

                                        if let routeDistance {
                                            Text("·")
                                                .font(ClipJournalType.system(13, weight: .bold, relativeTo: .footnote))
                                                .foregroundStyle(ClipEditsPalette.muted)
                                                .accessibilityHidden(true)
                                            Text(ClipCopy.straightLineDistance(meters: routeDistance))
                                                .font(ClipJournalType.system(13, weight: .medium, relativeTo: .footnote))
                                                .monospacedDigit()
                                                .foregroundStyle(ClipEditsPalette.muted)
                                                .lineLimit(1)
                                        }
                                    }

                                    Text(list.title)
                                        .font(ClipDisplayType.title(ClipJournalLayout.listTitlePoint, relativeTo: .title2))
                                        .tracking(-0.4)
                                        .foregroundStyle(ClipEditsPalette.ink)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.85)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                .padding(.horizontal, ClipJournalLayout.screenMargin)
                                .padding(.top, 8)
                                .padding(.bottom, 10)

                                // Compact interactive stop rows directly on #FFFFFF with inset hairlines (Image 2)
                                ScrollViewReader { scrollProxy in
                                    ScrollView(.vertical) {
                                        LazyVStack(spacing: 0) {
                                            ForEach(Array(list.items.enumerated()), id: \.element.id) { index, item in
                                                let draft = drafts[index]
                                                let photoURL = ClipOwnedPhotoPolicy.url(from: item.photoURLs)
                                                let debugAsset = resolvedDebugPhotoAsset(pageIndex: index)
                                                VStack(spacing: 0) {
                                                    listStopRow(
                                                        index: index,
                                                        draft: draft,
                                                        sender: sender,
                                                        photoURL: photoURL,
                                                        debugAssetName: debugAsset,
                                                        isSelected: index == selectedIndex
                                                    )
                                                    if index < list.items.count - 1 {
                                                        Rectangle()
                                                            .fill(ClipEditsPalette.hairline)
                                                            .frame(height: 0.5)
                                                            .padding(.leading, 78)
                                                            .padding(.trailing, ClipJournalLayout.screenMargin)
                                                            .accessibilityHidden(true)
                                                    }
                                                }
                                                .id(index)
                                            }
                                        }
                                        .padding(.vertical, 2)
                                    }
                                    .scrollIndicators(.hidden)
                                    .onChange(of: selectedIndex) { _, target in
                                        if reduceMotion {
                                            scrollProxy.scrollTo(target, anchor: .center)
                                        } else {
                                            withAnimation(.easeOut(duration: 0.22)) {
                                                scrollProxy.scrollTo(target, anchor: .center)
                                            }
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                                // Context-accurate list scroll hint (item 0 only, dismissed on interaction)
                                if ClipListSwipeHint.shouldShow(
                                    pageIndex: selectedIndex,
                                    pageCount: list.items.count,
                                    dismissed: !showListSwipeHint
                                ) {
                                    listScrollHintCue(count: list.items.count)
                                        .padding(.top, 4)
                                        .padding(.bottom, 6)
                                }

                                // Grounded bottom action dock (EXACT Image 2 rhythm)
                                Rectangle()
                                    .fill(ClipEditsPalette.hairline)
                                    .frame(height: 0.5)
                                    .accessibilityHidden(true)

                                VStack(spacing: 4) {
                                    HStack(spacing: 10) {
                                        ClipJournalPrimaryButton(
                                            title: ClipCopy.saveAllTitle(count: list.items.count),
                                            enabled: !isSaving
                                        ) {
                                            SavvyClipHaptics.tap()
                                            beginSaveWholeList()
                                        }
                                        .accessibilityIdentifier("clip.list.saveAll")

                                        if let maps = selectedDraft.mapsURL() {
                                            ClipDirectionsPillButton(
                                                title: ClipCopy.directionsLabel,
                                                accessibilityLabel: ClipCopy.string("clip.openMaps")
                                            ) {
                                                SavvyClipHaptics.tap()
                                                UIApplication.shared.open(maps)
                                            }
                                            .accessibilityIdentifier("clip.place.maps")
                                        }
                                    }

                                    if list.items.count > ClipListSaveCounts.freeLimit {
                                        Text(ClipCopy.freeCapNotice(limit: ClipListSaveCounts.freeLimit))
                                            .font(ClipJournalType.system(12, weight: .medium, relativeTo: .caption))
                                            .monospacedDigit()
                                            .foregroundStyle(ClipEditsPalette.muted)
                                            .multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity)
                                            .padding(.top, 2)
                                            .accessibilityIdentifier("clip.list.freeCapNotice")
                                    }

                                    // Quiet inline "Save just <selected stop>" action
                                    Button {
                                        SavvyClipHaptics.tap()
                                        beginSave(draft: selectedDraft, listTitle: list.title)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "bookmark")
                                                .font(.system(size: 12, weight: .semibold))
                                            Text(ClipCopy.saveOnlyStopLabel(selectedDraft.name))
                                                .font(ClipJournalType.system(13, weight: .semibold, relativeTo: .footnote))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        .foregroundStyle(ClipEditsPalette.muted)
                                        .frame(maxWidth: .infinity, minHeight: ClipJournalLayout.minTap)
                                        .contentShape(Rectangle())
                                    }
                                    .disabled(isSaving)
                                    .opacity(isSaving ? 0.48 : 1)
                                    .accessibilityIdentifier("clip.list.open")
                                    .accessibilityHint(ClipCopy.format("clip.signin.reason", selectedDraft.name))
                                }
                                .padding(.horizontal, ClipJournalLayout.screenMargin)
                                .padding(.top, 12)
                                .padding(.bottom, max(safeInsets.bottom, 10) + 2)
                            }
                        }
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("clip.list.preview")
            }
        }
    }

    private func listStopRow(
        index: Int,
        draft: ClipPlaceDraft,
        sender: String?,
        photoURL: URL?,
        debugAssetName: String?,
        isSelected: Bool,
        allowTitleWrap: Bool = false
    ) -> some View {
        let hasSelectedNote = isSelected && !(draft.note?.isEmpty ?? true)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                selectListStop(index)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    // 46x46 rounded thumbnail + numbered stop badge
                    ZStack(alignment: .topTrailing) {
                        stopThumbnail(
                            photoURL: photoURL,
                            debugAssetName: debugAssetName,
                            category: draft.category,
                            size: 46,
                            emitPhotoID: true
                        )

                        Text("\(index + 1)")
                            .font(ClipJournalType.system(10, weight: .bold, relativeTo: .caption2))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? ClipEditsPalette.canvas : ClipEditsPalette.ink)
                            .frame(width: 18, height: 18)
                            .background(
                                isSelected ? ClipEditsPalette.ink : ClipEditsPalette.canvas,
                                in: Circle()
                            )
                            .overlay {
                                Circle()
                                    .stroke(
                                        isSelected ? ClipEditsPalette.canvas : ClipEditsPalette.hairline,
                                        lineWidth: 1.5
                                    )
                            }
                            .offset(x: 4, y: -4)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        if let meta = areaCategoryLine(draft) {
                            Text(meta)
                                .font(ClipJournalType.system(12, weight: .medium, relativeTo: .caption))
                                .foregroundStyle(ClipEditsPalette.muted)
                                .lineLimit(allowTitleWrap ? nil : 1)
                                .fixedSize(horizontal: false, vertical: allowTitleWrap)
                        }

                        Text(draft.name)
                            .font(ClipJournalType.system(16, weight: .semibold, relativeTo: .headline))
                            .foregroundStyle(ClipEditsPalette.ink)
                            .lineLimit(allowTitleWrap ? nil : 1)
                            .fixedSize(horizontal: false, vertical: allowTitleWrap)

                        if draft.isOverlapping || draft.overlapCount >= 2 || draft.voteCount > 0 {
                            clipCollaborativeSignalsRow(draft: draft)
                                .padding(.top, 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Trailing selection / chevron circle
                    ZStack {
                        Circle()
                            .fill(isSelected ? ClipEditsPalette.ink : ClipEditsPalette.card)
                        Image(systemName: isSelected ? "checkmark" : "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(isSelected ? ClipEditsPalette.canvas : ClipEditsPalette.muted)
                    }
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, ClipJournalLayout.screenMargin)
                .padding(.top, 11)
                .padding(.bottom, hasSelectedNote ? 4 : 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected, let text = draft.note, !text.isEmpty {
                let isLongNote = !allowTitleWrap && (text.count > 70 || text.contains("\n"))
                ClipWashiNote(
                    text: text,
                    attribution: sender,
                    compact: true,
                    borderless: true,
                    maxLines: isLongNote ? 2 : nil,
                    onExpand: isLongNote ? {
                        SavvyClipHaptics.tap()
                        expandedNote = ClipExpandedNote(
                            placeName: draft.name,
                            bodyText: text,
                            author: sender
                        )
                    } : nil
                )
                .padding(.leading, ClipJournalLayout.screenMargin + 46 + 12)
                .padding(.trailing, ClipJournalLayout.screenMargin)
                .padding(.bottom, 11)
            }
        }
        .background(ClipEditsPalette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clip.list.item.\(index)")
    }

    private func selectListStop(_ index: Int) {
        let next = ClipListSavePlanner.visiblePage(current: listPage, incoming: index)
        if next != listPage {
            SavvyClipHaptics.select()
        }
        if next > 0 {
            ClipListSwipeHint.dismiss()
            showListSwipeHint = false
        }
        listPage = next
    }

    // MARK: - Single Place: Native Muted MapKit Top Stage + Floating Savvy Bottom Sheet

    private func placeMapAndSheet(_ receipt: SharedPlaceReceipt, size: CGSize) -> some View {
        let draft = ClipPlaceDraft.from(place: receipt.payload, shareCode: receipt.code)
        let sender = receipt.verifiedSenderLabel
        let photoURL = ClipOwnedPhotoPolicy.url(from: receipt.payload.photoURLs)
        let debugAsset = resolvedDebugPhotoAsset(pageIndex: 0)
        let stops = mapStops(from: draft, photoURL: photoURL, debugAssetName: debugAsset)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityPlaceView(
                    draft: draft,
                    sender: sender,
                    photoURL: photoURL,
                    debugAssetName: debugAsset,
                    stops: stops,
                    size: size
                )
            } else {
                adaptiveMapSheetLayout(
                    size: size,
                    mapRatio: 0.58,
                    minPortraitMap: 280,
                    minPortraitSheet: 300,
                    hugSheetContent: true,
                    map: {
                        mapOrFallbackStage(
                            stops: stops,
                            selectedIndex: 0,
                            fallbackCategory: draft.category,
                            topInset: topChromePadding,
                            onSelect: { _ in }
                        )
                    },
                    chrome: {
                        topFloatingChrome(sender: sender)
                            .padding(.top, topChromePadding)
                    },
                    sheet: { isCompactLandscape in
                        VStack(alignment: .leading, spacing: 0) {
                            if !isCompactLandscape {
                                sheetGrabber
                            }

                            let detailContent = VStack(alignment: .leading, spacing: 14) {
                                    // Crisp category eyebrow (avoids repeating sharer name already shown in top pill + note)
                                    let trimmedCategory = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmedCategory.isEmpty {
                                        HStack(spacing: 6) {
                                            Image(systemName: ClipStickerKind.forHero(draft.category).systemImage)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(ClipEditsPalette.ink)
                                            Text(trimmedCategory)
                                                .font(ClipJournalType.system(12, weight: .semibold, relativeTo: .caption))
                                                .foregroundStyle(ClipEditsPalette.ink)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(ClipEditsPalette.card, in: Capsule())
                                        .overlay {
                                            Capsule()
                                                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                                        }
                                    }

                                    // Place identity row (with real owner thumbnail when available)
                                    HStack(alignment: .top, spacing: 14) {
                                        if photoURL != nil || debugAsset != nil {
                                            stopThumbnail(
                                                photoURL: photoURL,
                                                debugAssetName: debugAsset,
                                                category: draft.category,
                                                size: 56,
                                                emitPhotoID: true
                                            )
                                        }

                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(draft.name)
                                                .font(ClipDisplayType.placeName)
                                                .tracking(-0.5)
                                                .foregroundStyle(ClipEditsPalette.ink)
                                                .lineLimit(2)
                                                .minimumScaleFactor(0.82)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .accessibilityAddTraits(.isHeader)

                                            if let meta = areaCategoryLine(draft) {
                                                Text(meta)
                                                    .font(ClipJournalType.system(15, weight: .regular, relativeTo: .subheadline))
                                                    .foregroundStyle(ClipEditsPalette.muted)
                                                    .lineLimit(2)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }

                                    // Friend note card (always visible inline; tap to expand if > 100 chars)
                                    if let text = draft.note, !text.isEmpty {
                                        let isLongNote = text.count > 100
                                        ClipWashiNote(
                                            text: text,
                                            attribution: sender,
                                            compact: false,
                                            maxLines: isLongNote ? 3 : nil,
                                            onExpand: isLongNote ? {
                                                SavvyClipHaptics.tap()
                                                expandedNote = ClipExpandedNote(
                                                    placeName: draft.name,
                                                    bodyText: text,
                                                    author: sender
                                                )
                                            } : nil
                                        )
                                    }
                                }
                                .padding(.horizontal, ClipJournalLayout.screenMargin)
                                .padding(.top, isCompactLandscape ? max(safeInsets.top, 12) : 10)
                                .padding(.bottom, 20)

                            if isCompactLandscape {
                                ScrollView(.vertical, showsIndicators: false) {
                                    detailContent
                                }
                                .frame(maxHeight: .infinity)
                            } else {
                                detailContent
                            }

                            // Exact Image 2 single-row CTA dock: obsidian primary CTA + Directions pill
                                HStack(spacing: 10) {
                                    ClipJournalPrimaryButton(
                                        title: ClipCopy.string("clip.save"),
                                        enabled: !isSaving
                                    ) {
                                        SavvyClipHaptics.tap()
                                        beginSave(draft: draft, listTitle: nil)
                                    }
                                    .accessibilityIdentifier("clip.place.open")
                                    .accessibilityHint(ClipCopy.format("clip.signin.reason", draft.name))

                                    if let maps = draft.mapsURL() {
                                        ClipDirectionsPillButton(
                                            title: ClipCopy.directionsLabel,
                                            accessibilityLabel: ClipCopy.string("clip.openMaps")
                                        ) {
                                            SavvyClipHaptics.tap()
                                            UIApplication.shared.open(maps)
                                        }
                                        .accessibilityIdentifier("clip.place.maps")
                                    }
                                }
                                .padding(.horizontal, ClipJournalLayout.screenMargin)
                                .padding(.bottom, bottomDockPadding)
                        }
                    }
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("clip.place.preview")
            }
        }
    }

    /// Portrait keeps the full-bleed top map + overlapping bottom sheet; compact-height
    /// landscape iPhones (~390pt tall) switch to a side-by-side split so the map stage
    /// and top chrome remain unobstructed.
    @ViewBuilder
    private func adaptiveMapSheetLayout<MapContent: View, ChromeContent: View, SheetContent: View>(
        size: CGSize,
        mapRatio: CGFloat,
        minPortraitMap: CGFloat,
        minPortraitSheet: CGFloat,
        hugSheetContent: Bool,
        @ViewBuilder map: () -> MapContent,
        @ViewBuilder chrome: () -> ChromeContent,
        @ViewBuilder sheet: (Bool) -> SheetContent
    ) -> some View {
        let isCompactLandscape = size.width > size.height && size.height < 520

        if isCompactLandscape {
            let mapWidth = floor(size.width * 0.46)
            let sheetWidth = max(0, size.width - mapWidth)

            HStack(spacing: 0) {
                ZStack(alignment: .top) {
                    map()
                        .frame(width: mapWidth, height: size.height)
                    chrome()
                        .frame(width: mapWidth)
                }
                .frame(width: mapWidth, height: size.height)

                sheet(true)
                    .padding(.top, max(safeInsets.top, 8))
                    .frame(width: sheetWidth, height: size.height, alignment: .top)
                    .background(ClipEditsPalette.canvas)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(ClipEditsPalette.hairline)
                            .frame(width: 1)
                    }
            }
            .frame(width: size.width, height: size.height)
        } else {
            let sheetOverlap: CGFloat = 26
            let minVisibleMap = min(minPortraitMap, size.height * 0.42)
            let mapHeight = max(minVisibleMap, size.height * mapRatio)
            let maxSheetHeight = max(0, size.height - minVisibleMap + sheetOverlap)
            let targetSheetHeight = max(minPortraitSheet, size.height - mapHeight + sheetOverlap)
            let clampedSheetHeight = min(maxSheetHeight, targetSheetHeight)

            ZStack(alignment: .top) {
                map()
                    .frame(width: size.width, height: mapHeight)

                chrome()
                    .frame(width: size.width)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if hugSheetContent {
                        floatingSheetContainer(hugContent: true, minHeight: min(maxSheetHeight, max(minPortraitSheet, size.height * 0.44))) {
                            sheet(false)
                        }
                        .frame(width: size.width)
                        .frame(maxHeight: maxSheetHeight)
                    } else {
                        floatingSheetContainer {
                            sheet(false)
                        }
                        .frame(width: size.width, height: clampedSheetHeight)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Map Stage or Coordinate-less Editorial Fallback

    @ViewBuilder
    private func mapOrFallbackStage(
        stops: [ClipMapStop],
        selectedIndex: Int,
        fallbackCategory: String,
        topInset: CGFloat,
        onSelect: @escaping (Int) -> Void
    ) -> some View {
        if !stops.isEmpty {
            ClipMapStageView(
                stops: stops,
                selectedIndex: selectedIndex,
                topChromeInset: topInset,
                reduceMotion: reduceMotion,
                onSelectStop: onSelect
            )
            .accessibilityHidden(true)
        } else {
            // Coordinate-less graceful fallback (never renders an empty ocean at 0,0)
            ZStack {
                ClipEditsPalette.card
                Image(systemName: ClipStickerKind.forHero(fallbackCategory).systemImage)
                    .font(.system(size: 136, weight: .ultraLight))
                    .foregroundStyle(ClipEditsPalette.ink.opacity(0.05))
                    .offset(x: 96, y: -12)
                ClipHeroSticker(kind: .forHero(fallbackCategory), size: 78)
                    .padding(.top, 28)
            }
            .accessibilityHidden(true)
        }
    }

    private func floatingSheetContainer<Content: View>(
        hugContent: Bool = false,
        minHeight: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let sheetShape = UnevenRoundedRectangle(
            topLeadingRadius: ClipJournalLayout.sheetCornerRadius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: ClipJournalLayout.sheetCornerRadius,
            style: .continuous
        )
        return content()
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: hugContent ? nil : .infinity, alignment: .top)
            .background {
                sheetShape
                    .fill(ClipEditsPalette.canvas)
                    .ignoresSafeArea(edges: .bottom)
            }
            .overlay(alignment: .top) {
                sheetShape
                    .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                    .ignoresSafeArea(edges: .bottom)
            }
            .shadow(color: ClipEditsPalette.ink.opacity(0.10), radius: 20, y: -4)
    }

    private var sheetGrabber: some View {
        Capsule()
            .fill(ClipEditsPalette.ink.opacity(0.14))
            .frame(width: 36, height: 4)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }

    private func stopThumbnail(
        photoURL: URL?,
        debugAssetName: String?,
        category: String,
        size: CGFloat,
        emitPhotoID: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            if let photoURL {
                ClipOwnedPhoto(url: photoURL, category: category, isThumbnail: true)
                    .modifier(ClipConditionalID(emitPhotoID ? "clip.place.photo" : nil))
            } else if let debugAssetName {
                Image(debugAssetName)
                    .resizable()
                    .scaledToFill()
                    .accessibilityHidden(true)
                    .modifier(ClipConditionalID(emitPhotoID ? "clip.place.photo" : nil))
            } else {
                ClipEditsPalette.card
                Image(systemName: ClipStickerKind.forHero(category).systemImage)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(ClipEditsPalette.ink)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay {
            shape
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
        }
    }

    // MARK: - Top Floating Chrome (Over Map)

    private func topFloatingChrome(sender: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let sender {
                ClipSharerChip(name: sender)
            }
            Spacer(minLength: 8)
            ClipWordmarkPlate()
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Accessibility XXXL Fallbacks (Compact Map + Full Vertical Scroll)

    private func accessibilityPlaceView(
        draft: ClipPlaceDraft,
        sender: String?,
        photoURL: URL?,
        debugAssetName: String?,
        stops: [ClipMapStop],
        size: CGSize
    ) -> some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                topFloatingChrome(sender: sender)
                    .padding(.top, topChromePadding)

                if !stops.isEmpty {
                    ClipMapStageView(
                        stops: stops,
                        selectedIndex: 0,
                        topChromeInset: 16,
                        reduceMotion: reduceMotion,
                        onSelectStop: { _ in }
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                    }
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 14) {
                    if photoURL != nil || debugAssetName != nil {
                        stopThumbnail(
                            photoURL: photoURL,
                            debugAssetName: debugAssetName,
                            category: draft.category,
                            size: 64,
                            emitPhotoID: true
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(draft.name)
                            .font(ClipDisplayType.placeName)
                            .tracking(-0.5)
                            .foregroundStyle(ClipEditsPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)

                        if let meta = areaCategoryLine(draft) {
                            Text(meta)
                                .font(ClipJournalType.system(15, weight: .medium, relativeTo: .subheadline))
                                .foregroundStyle(ClipEditsPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if let text = draft.note, !text.isEmpty {
                        ClipWashiNote(text: text, attribution: sender, compact: false)
                    }

                    VStack(spacing: ClipJournalLayout.buttonGap) {
                        ClipJournalPrimaryButton(
                            title: ClipCopy.string("clip.save"),
                            enabled: !isSaving
                        ) {
                            SavvyClipHaptics.tap()
                            beginSave(draft: draft, listTitle: nil)
                        }
                        .accessibilityIdentifier("clip.place.open")
                        .accessibilityHint(ClipCopy.format("clip.signin.reason", draft.name))

                        if let maps = draft.mapsURL() {
                            ClipMapsTextLink(title: ClipCopy.string("clip.openMaps")) {
                                SavvyClipHaptics.tap()
                                UIApplication.shared.open(maps)
                            }
                            .accessibilityIdentifier("clip.place.maps")
                        }
                    }
                }
                .padding(.horizontal, ClipJournalLayout.screenMargin)
                .padding(.bottom, bottomDockPadding + 8)
            }
            .frame(width: size.width, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .background(ClipEditsPalette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clip.place.preview")
    }

    private func accessibilityListView(
        list: SharedListData,
        drafts: [ClipPlaceDraft],
        sender: String?,
        selectedIndex: Int,
        selectedDraft: ClipPlaceDraft,
        stops: [ClipMapStop],
        routeDistance: CLLocationDistance?,
        size: CGSize
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                topFloatingChrome(sender: sender)
                    .padding(.top, topChromePadding)

                if !stops.isEmpty {
                    ClipMapStageView(
                        stops: stops,
                        selectedIndex: selectedIndex,
                        topChromeInset: 16,
                        reduceMotion: reduceMotion,
                        onSelectStop: { index in
                            selectListStop(index)
                        }
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                    }
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ClipCopy.listSheetEyebrow(sender: sender, count: list.items.count))
                            .font(ClipJournalType.system(13, weight: .medium, relativeTo: .footnote))
                            .monospacedDigit()
                            .foregroundStyle(ClipEditsPalette.muted)
                        if let routeDistance {
                            Text(ClipCopy.straightLineDistance(meters: routeDistance))
                                .font(ClipJournalType.system(13, weight: .medium, relativeTo: .footnote))
                                .monospacedDigit()
                                .foregroundStyle(ClipEditsPalette.muted)
                        }
                        Text(list.title)
                            .font(ClipDisplayType.title(ClipJournalLayout.listTitlePoint, relativeTo: .title2))
                            .foregroundStyle(ClipEditsPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }

                    ForEach(Array(list.items.enumerated()), id: \.element.id) { index, item in
                        listStopRow(
                            index: index,
                            draft: drafts[index],
                            sender: sender,
                            photoURL: ClipOwnedPhotoPolicy.url(from: item.photoURLs),
                            debugAssetName: resolvedDebugPhotoAsset(pageIndex: index),
                            isSelected: index == selectedIndex,
                            allowTitleWrap: true
                        )
                        .id(index)
                    }

                    if ClipListSwipeHint.shouldShow(
                        pageIndex: selectedIndex,
                        pageCount: list.items.count,
                        dismissed: !showListSwipeHint
                    ) {
                        listScrollHintCue(count: list.items.count)
                    }

                    VStack(spacing: ClipJournalLayout.buttonGap) {
                        ClipJournalPrimaryButton(
                            title: ClipCopy.saveAllTitle(count: list.items.count),
                            enabled: !isSaving
                        ) {
                            SavvyClipHaptics.tap()
                            beginSaveWholeList()
                        }
                        .accessibilityIdentifier("clip.list.saveAll")

                        ClipJournalSecondaryButton(
                            title: ClipCopy.saveOnlyStopLabel(selectedDraft.name),
                            enabled: !isSaving
                        ) {
                            SavvyClipHaptics.tap()
                            beginSave(draft: selectedDraft, listTitle: list.title)
                        }
                        .accessibilityIdentifier("clip.list.open")
                        .accessibilityHint(ClipCopy.format("clip.signin.reason", selectedDraft.name))

                        if list.items.count > ClipListSaveCounts.freeLimit {
                            Text(ClipCopy.freeCapNotice(limit: ClipListSaveCounts.freeLimit))
                                .font(ClipJournalType.system(12, weight: .medium, relativeTo: .caption))
                                .monospacedDigit()
                                .foregroundStyle(ClipEditsPalette.muted)
                                .accessibilityIdentifier("clip.list.freeCapNotice")
                        }

                        if let maps = selectedDraft.mapsURL() {
                            ClipMapsTextLink(title: ClipCopy.string("clip.openMaps")) {
                                SavvyClipHaptics.tap()
                                UIApplication.shared.open(maps)
                            }
                            .accessibilityIdentifier("clip.place.maps")
                        }
                    }
                }
                .padding(.horizontal, ClipJournalLayout.screenMargin)
                .padding(.bottom, bottomDockPadding + 8)
            }
            .frame(width: size.width, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedIndex) { _, newIndex in
                if reduceMotion {
                    proxy.scrollTo(newIndex, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }
        }
        .background(ClipEditsPalette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clip.list.preview")
    }

    private func listScrollHintCue(count: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(ClipCopy.listScrollHint(count: count))
                .font(ClipJournalType.system(12, weight: .medium, relativeTo: .footnote))
                .monospacedDigit()
        }
        .foregroundStyle(ClipEditsPalette.muted)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .accessibilityIdentifier("clip.list.swipe")
    }

    private func noteDetailSheet(_ item: ClipExpandedNote) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.placeName)
                        .font(ClipDisplayType.title(22, relativeTo: .title2))
                        .foregroundStyle(ClipEditsPalette.ink)
                    ClipWashiNote(text: item.bodyText, attribution: item.author, compact: false)
                }
                .padding(.horizontal, ClipJournalLayout.screenMargin)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(ClipEditsPalette.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(ClipCopy.noteDoneLabel) {
                        expandedNote = nil
                    }
                    .font(ClipJournalType.system(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(ClipEditsPalette.ink)
                }
            }
        }
    }

    // MARK: - Official Apple Half-Height Handoff Sheet (.pending)

    private func pendingHalfSheet(count: Int, fullHeight: CGFloat) -> some View {
        let sheetShape = UnevenRoundedRectangle(
            topLeadingRadius: 32,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 32,
            style: .continuous
        )
        let summary = pendingSummary(count: count)
        let sheetContent = VStack(alignment: .leading, spacing: 16) {
            Capsule()
                .fill(ClipEditsPalette.ink.opacity(0.16))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .accessibilityHidden(true)

            HStack(alignment: .center, spacing: 8) {
                ClipWordmarkPlate()
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 11, weight: .medium))
                    Text(ClipCopy.pendingTagLabel)
                        .font(ClipJournalType.system(12, weight: .medium, relativeTo: .caption))
                }
                .foregroundStyle(ClipEditsPalette.muted)
                .accessibilityHidden(true)
            }

            if let title = summary.title, !title.isEmpty {
                HStack(spacing: 12) {
                    pendingThumbnail(
                        photoURL: summary.photoURL,
                        debugAssetName: summary.debugAssetName,
                        category: summary.category
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(ClipJournalType.system(16, weight: .semibold, relativeTo: .headline))
                            .foregroundStyle(ClipEditsPalette.ink)
                            .lineLimit(1)
                        if let subtitle = summary.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(ClipJournalType.system(13, weight: .regular, relativeTo: .subheadline))
                                .monospacedDigit()
                                .foregroundStyle(ClipEditsPalette.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    ClipEditsPalette.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                }
                .accessibilityElement(children: .combine)
            }

            VStack(alignment: .leading, spacing: 8) {
                ClipDisplayTitle(
                    text: ClipCopy.string("clip.pending.title"),
                    pointSize: 24,
                    relativeTo: .title2,
                    alignment: .leading,
                    maxWidth: .infinity
                )
                .accessibilityAddTraits(.isHeader)

                Text(ClipCopy.format("clip.pending.body", count))
                    .accessibilityIdentifier("clip.pending.body")
                    .font(ClipJournalType.system(15, weight: .regular, relativeTo: .body))
                    .foregroundStyle(ClipEditsPalette.muted)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 6) {
                ClipJournalPrimaryButton(
                    title: ClipCopy.string(ClipFullApp.isInstalled ? "clip.pending.open" : "clip.pending.install"),
                    enabled: !isSaving
                ) {
                    SavvyClipHaptics.tap()
                    if ClipFullApp.isInstalled {
                        Task { await retryLastSave() }
                    } else {
                        presentsAppClipOverlay = true
                    }
                }
                .accessibilityIdentifier("clip.pending.continue")

                Button(ClipCopy.string("clip.cap50.back")) {
                    dismissPendingSheet()
                }
                .font(ClipJournalType.system(15, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(ClipEditsPalette.muted)
                .frame(maxWidth: .infinity, minHeight: ClipJournalLayout.minTap)
                .contentShape(Rectangle())
                .accessibilityIdentifier("clip.pending.back")
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, ClipJournalLayout.screenMargin)
        .padding(.top, 12)
        .padding(.bottom, max(safeInsets.bottom, 12) + 8)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView {
                    sheetContent
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: fullHeight * 0.84)
            } else {
                sheetContent
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: max(390, fullHeight * 0.50), alignment: .top)
        .background {
            sheetShape
                .fill(ClipEditsPalette.canvas)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            sheetShape
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                .ignoresSafeArea(edges: .bottom)
        }
        .shadow(color: ClipEditsPalette.ink.opacity(0.14), radius: 24, y: -6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clip.pending")
        .accessibilityAddTraits(.isModal)
    }

    private func pendingThumbnail(
        photoURL: URL?,
        debugAssetName: String?,
        category: String?
    ) -> some View {
        ZStack {
            if let photoURL {
                ClipOwnedPhoto(url: photoURL, category: category, isThumbnail: true)
            } else if let debugAssetName {
                Image(debugAssetName)
                    .resizable()
                    .scaledToFill()
            } else {
                ClipEditsPalette.canvas
                Image(systemName: ClipStickerKind.forHero(category).systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(ClipEditsPalette.ink)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
        }
        .accessibilityHidden(true)
    }

    private struct PendingSummary {
        let title: String?
        let subtitle: String?
        let category: String?
        let photoURL: URL?
        let debugAssetName: String?
    }

    private func pendingSummary(count: Int) -> PendingSummary {
        let isListSummary = lastSaveWasList || (listData != nil && pendingSaveDraft == nil && count > 1)
        if isListSummary, let list = listData {
            let first = list.items.first
            return PendingSummary(
                title: list.title,
                subtitle: ClipCopy.pendingCountLabel(count),
                category: first?.category,
                photoURL: first.flatMap { ClipOwnedPhotoPolicy.url(from: $0.photoURLs) },
                debugAssetName: resolvedDebugPhotoAsset(pageIndex: 0)
            )
        }
        if let draft = pendingSaveDraft {
            let matched = listData.flatMap { list in
                list.items.enumerated().first {
                    ClipPlaceDraft.from(item: $0.element).listSaveItem == draft.listSaveItem
                }
            }
            let matchedIndex = matched?.offset ?? listPage
            let matchedItem = matched?.element ?? listData.flatMap { list in
                list.items.indices.contains(listPage) ? list.items[listPage] : nil
            }
            let photo = placeReceipt.flatMap { ClipOwnedPhotoPolicy.url(from: $0.payload.photoURLs) }
                ?? matchedItem.flatMap { ClipOwnedPhotoPolicy.url(from: $0.photoURLs) }
            return PendingSummary(
                title: draft.name,
                subtitle: areaCategoryLine(draft) ?? ClipCopy.pendingCountLabel(count),
                category: draft.category,
                photoURL: photo,
                debugAssetName: resolvedDebugPhotoAsset(pageIndex: matchedIndex)
            )
        }
        if let receipt = placeReceipt {
            let draft = ClipPlaceDraft.from(place: receipt.payload, shareCode: receipt.code)
            return PendingSummary(
                title: draft.name,
                subtitle: areaCategoryLine(draft) ?? ClipCopy.pendingCountLabel(count),
                category: draft.category,
                photoURL: ClipOwnedPhotoPolicy.url(from: receipt.payload.photoURLs),
                debugAssetName: resolvedDebugPhotoAsset(pageIndex: 0)
            )
        }
        if let list = listData {
            return PendingSummary(
                title: list.title,
                subtitle: ClipCopy.pendingCountLabel(count),
                category: list.items.first?.category,
                photoURL: list.items.first.flatMap { ClipOwnedPhotoPolicy.url(from: $0.photoURLs) },
                debugAssetName: resolvedDebugPhotoAsset(pageIndex: 0)
            )
        }
        return PendingSummary(
            title: nil,
            subtitle: ClipCopy.pendingCountLabel(count),
            category: nil,
            photoURL: nil,
            debugAssetName: nil
        )
    }

    private func dismissPendingSheet() {
        SavvyClipHaptics.tap()
        surface = .preview
        presentsAppClipOverlay = false
    }

    // MARK: - Secondary Surfaces (Leftover & Outcome States)

    private func leftoverContent(title: String, rows: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ClipDisplayTitle(
                text: title,
                pointSize: 28,
                relativeTo: .title,
                alignment: .leading,
                maxWidth: .infinity
            )
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Text(row)
                    .font(ClipJournalType.system(17, weight: .regular, relativeTo: .body))
                    .foregroundStyle(ClipJournalPalette.ink)
            }
            Spacer()
            ClipJournalPrimaryButton(title: ClipCopy.string("clip.trip.open"), action: openLeftover)
                .accessibilityIdentifier("clip.trip.open")
        }
        .padding(.top, topChromePadding + 16)
        .padding(.horizontal, ClipJournalLayout.screenMargin)
        .padding(.bottom, bottomDockPadding)
    }

    private func outcomeScreen(
        title: String,
        bodyText: String,
        sticker: ClipStickerKind,
        badge: String,
        retry: (() -> Void)?,
        back: String?,
        identifier: String,
        savedLine: String? = nil
    ) -> some View {
        ScrollView {
            VStack(spacing: ClipJournalLayout.stateTitleGap) {
                ClipWordmarkPlate()
                    .accessibilityIdentifier("clip.wordmark")
                ClipStateIllustration(sticker: sticker, badge: badge)
                VStack(spacing: ClipJournalLayout.stateBodyGap) {
                    ClipDisplayTitle(
                        text: title,
                        pointSize: 24,
                        relativeTo: .title2,
                        accessibilityID: identifier == "clip.cap50" ? "clip.cap50.title" : nil
                    )
                    if let savedLine {
                        Text(savedLine)
                            .font(ClipJournalType.system(17, weight: .semibold, relativeTo: .headline))
                            .foregroundStyle(ClipJournalPalette.ink)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("clip.cap50.saved")
                    }
                    Text(bodyText)
                        .font(ClipJournalType.system(15, weight: .regular, relativeTo: .body))
                        .foregroundStyle(ClipJournalPalette.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: ClipJournalLayout.stateBodyMaxWidth)
                }
                if let retry {
                    ClipJournalPrimaryButton(title: ClipCopy.string("clip.retry"), action: retry)
                        .accessibilityIdentifier("clip.error.retry")
                        .padding(.horizontal, ClipJournalLayout.screenMargin)
                }
                if let back {
                    Button(back) {
                        SavvyClipHaptics.tap()
                        surface = .preview
                        presentsAppClipOverlay = false
                    }
                    .font(ClipJournalType.system(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(ClipEditsPalette.ink)
                    .frame(minHeight: ClipJournalLayout.minTap)
                    .accessibilityIdentifier("clip.cap50.back")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, topChromePadding + 28)
            .padding(.horizontal, ClipJournalLayout.screenMargin)
            .padding(.bottom, bottomDockPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClipEditsPalette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Map Stop & Distance Helpers (100% Real Coordinate Data)

    private func mapStops(from list: SharedListData) -> [ClipMapStop] {
        list.items.enumerated().compactMap { index, item in
            let draft = ClipPlaceDraft.from(item: item)
            guard draft.hasValidCoordinate else { return nil }
            let projected = ChinaCoordinateTransform.mapKitCoordinate(
                latitude: draft.latitude,
                longitude: draft.longitude,
                coordinateSystem: draft.coordinateSystem
            )
            return ClipMapStop(
                index: index,
                name: draft.name,
                category: draft.category,
                coordinate: CLLocationCoordinate2D(latitude: projected.latitude, longitude: projected.longitude),
                photoURL: ClipOwnedPhotoPolicy.url(from: item.photoURLs),
                debugAssetName: resolvedDebugPhotoAsset(pageIndex: index),
                showsNumberBadge: list.items.count > 1
            )
        }
    }

    private func mapStops(
        from draft: ClipPlaceDraft,
        photoURL: URL?,
        debugAssetName: String?
    ) -> [ClipMapStop] {
        guard draft.hasValidCoordinate else { return [] }
        let projected = ChinaCoordinateTransform.mapKitCoordinate(
            latitude: draft.latitude,
            longitude: draft.longitude,
            coordinateSystem: draft.coordinateSystem
        )
        return [
            ClipMapStop(
                index: 0,
                name: draft.name,
                category: draft.category,
                coordinate: CLLocationCoordinate2D(latitude: projected.latitude, longitude: projected.longitude),
                photoURL: photoURL,
                debugAssetName: debugAssetName,
                showsNumberBadge: false
            )
        ]
    }

    private static func straightLineDistanceMeters(stops: [ClipMapStop]) -> CLLocationDistance? {
        guard stops.count >= 2 else { return nil }
        var total: CLLocationDistance = 0
        for idx in 0..<(stops.count - 1) {
            let a = CLLocation(latitude: stops[idx].coordinate.latitude, longitude: stops[idx].coordinate.longitude)
            let b = CLLocation(latitude: stops[idx + 1].coordinate.latitude, longitude: stops[idx + 1].coordinate.longitude)
            let segment = a.distance(from: b)
            if segment.isFinite && segment >= 0 {
                total += segment
            }
        }
        return total >= 10 && total.isFinite ? total : nil
    }

    // MARK: - Collaborative Badges & Copy Helpers

    private func clipCollaborativeSignalsRow(draft: ClipPlaceDraft) -> some View {
        HStack(spacing: 6) {
            if draft.isOverlapping || draft.overlapCount >= 2 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(ClipEditsPalette.roseAccent)
                        .frame(width: 5, height: 5)
                    Text(ClipCopy.overlapLabel(count: draft.overlapCount))
                        .font(ClipJournalType.system(11, weight: .semibold, relativeTo: .caption2))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(ClipEditsPalette.ink)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(ClipEditsPalette.card, in: Capsule())
                .overlay(Capsule().stroke(ClipEditsPalette.hairline, lineWidth: 0.5))
                .accessibilityIdentifier("clip.list.overlapBadge")
            }
            if draft.voteCount > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ClipEditsPalette.roseAccent)
                    Text("\(draft.voteCount)")
                        .font(ClipJournalType.system(11, weight: .semibold, relativeTo: .caption2))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(ClipEditsPalette.ink)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(ClipEditsPalette.card, in: Capsule())
                .overlay(Capsule().stroke(ClipEditsPalette.hairline, lineWidth: 0.5))
                .accessibilityIdentifier("clip.list.voteBadge")
            }
        }
    }

    private func areaCategoryLine(_ draft: ClipPlaceDraft) -> String? {
        let area = draft.address.split(separator: ",").first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let category = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        if area.isEmpty && category.isEmpty { return nil }
        if area.isEmpty { return category }
        if category.isEmpty { return area }
        return ClipCopy.format("clip.meta.areaCategory", area, category)
    }

    private func resolvedDebugPhotoAsset(pageIndex: Int) -> String? {
#if DEBUG
        return ClipPreviewFixtures.debugPhotoAssetName(for: debugPhotoScreen, pageIndex: pageIndex)
#else
        return nil
#endif
    }

    private static func initialSafeAreaInsets() -> EdgeInsets {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let insets = scene?.keyWindow?.safeAreaInsets ?? scene?.windows.first?.safeAreaInsets ?? .zero
        return EdgeInsets(
            top: insets.top,
            leading: insets.left,
            bottom: insets.bottom,
            trailing: insets.right
        )
    }

    // MARK: - Save & Handoff Pipeline (Preserved Unchanged)

    private func saveCurrentPlace() async {
        if let draft = pendingOnePlaceDraft() {
            await save(draft: draft.draft, listTitle: draft.listTitle)
        }
    }

    /// Pending handoff / retry keep the tapped draft. `listPage` can drift while
    /// off-screen PreferenceKey children reduce last-writer-wins.
    private func pendingOnePlaceDraft() -> (draft: ClipPlaceDraft, listTitle: String?)? {
        if let draft = pendingSaveDraft {
            return (draft, pendingSaveListTitle)
        }
        if let receipt = placeReceipt {
            return (.from(place: receipt.payload, shareCode: receipt.code), nil)
        }
        guard let list = listData else { return nil }
        let pageItem = list.items.indices.contains(listPage)
            ? ClipPlaceDraft.from(item: list.items[listPage]).listSaveItem
            : nil
        guard let chosen = ClipListSavePlanner.onePlaceItem(pending: nil, pageItem: pageItem) else {
            return nil
        }
        if let match = list.items.first(where: {
            ClipPlaceDraft.from(item: $0).listSaveItem == chosen
        }) {
            return (.from(item: match), list.title)
        }
        return nil
    }

    private func retryLastSave() async {
        guard !isSaving else { return }
        if lastSaveWasList {
            beginSaveWholeList()
        } else if let draft = pendingSaveDraft {
            beginSave(draft: draft, listTitle: pendingSaveListTitle)
        } else {
            await saveCurrentPlace()
        }
    }

    private func beginSave(draft: ClipPlaceDraft, listTitle: String?) {
        guard !isSaving else { return }
        lastSaveWasList = false
        pendingSaveDraft = draft
        pendingSaveListTitle = listTitle
        enqueueSave { await save(draft: draft, listTitle: listTitle) }
    }

    private func beginSaveWholeList() {
        guard !isSaving, let list = listData else { return }
        lastSaveWasList = true
        if pendingListDrafts == nil {
            pendingListDrafts = list.items.map(ClipPlaceDraft.from(item:))
        }
        enqueueSave { await saveWholeList() }
    }

    private func enqueueSave(_ work: @escaping () async -> Void) {
        saveTask?.cancel()
        isSaving = true
        let saveID = UUID()
        activeSaveRequestID = saveID
        saveTask = Task { @MainActor in
            defer { if activeSaveRequestID == saveID { isSaving = false } }
            await work()
        }
    }

    private func saveWholeList() async {
        guard let drafts = pendingListDrafts, !drafts.isEmpty else { return }
        lastSaveWasList = true
        let saveID = activeSaveRequestID ?? UUID()
        activeSaveRequestID = saveID
        isSaving = true
        defer { if activeSaveRequestID == saveID { isSaving = false } }
        let url = lastIncomingURL ?? URL(string: "https://savvy.jeezlabs.io/list")!
        let shareCode = lastIncomingURL.flatMap(SharedListPayload.shareCode(from:))
        let outcome = await ClipSaveService.saveList(
            drafts: drafts,
            listId: listData?.id.uuidString,
            shareCode: shareCode,
            handoffURL: url,
            sender: listData?.ownerDisplayName.isEmpty == false ? listData?.ownerDisplayName : nil
        )
        guard !Task.isCancelled, activeSaveRequestID == saveID else { return }
        switch outcome {
        case .pending(let count):
            SavvyClipHaptics.stamp()
            surface = .pending(count)
            presentsAppClipOverlay = false
        case .handedOff:
            SavvyClipHaptics.stamp()
            surface = .pending(lastSaveWasList ? pendingListDrafts?.count ?? 1 : 1)
            presentsAppClipOverlay = false
        case .failed:
            SavvyClipHaptics.warning()
            surface = .saveFailed
            presentsAppClipOverlay = false
        }
    }

    private func save(draft: ClipPlaceDraft, listTitle: String?) async {
        lastSaveWasList = false
        let saveID = activeSaveRequestID ?? UUID()
        activeSaveRequestID = saveID
        isSaving = true
        defer { if activeSaveRequestID == saveID { isSaving = false } }
        let url = handoffURL(for: draft, listTitle: listTitle)
        let sender = placeReceipt?.verifiedSenderLabel
            ?? (listData?.ownerDisplayName.isEmpty == false ? listData?.ownerDisplayName : nil)
        let outcome = await ClipSaveService.save(draft: draft, handoffURL: url, sender: sender)
        guard !Task.isCancelled, activeSaveRequestID == saveID else { return }
        switch outcome {
        case .pending(let count):
            SavvyClipHaptics.stamp()
            surface = .pending(count)
            presentsAppClipOverlay = false
        case .handedOff:
            SavvyClipHaptics.stamp()
            surface = .pending(lastSaveWasList ? pendingListDrafts?.count ?? 1 : 1)
            presentsAppClipOverlay = false
        case .failed:
            SavvyClipHaptics.warning()
            surface = .saveFailed
            presentsAppClipOverlay = false
        }
    }

    private func handoffURL(for draft: ClipPlaceDraft, listTitle: String?) -> URL {
        _ = listTitle
        if let code = draft.friendShareCode {
            // Invalid receipt identities fail closed as a malformed /p route.
            return ClipSaveService.shortCodeHandoffURL(code: code, incomingURL: lastIncomingURL)
                ?? URL(string: "https://savvy.jeezlabs.io/p")!
        }
        // Actual embedded/list-item shares still strip sender note/rating.
        if let encoded = SharedPlaceData(
            id: draft.placeId ?? "",
            name: draft.name,
            address: draft.address,
            lat: draft.latitude,
            lng: draft.longitude,
            category: draft.category,
            rating: nil,
            reviewCount: nil,
            priceRange: nil,
            hours: nil,
            sourceLabel: "Savvy",
            sourceURL: draft.sourceURL,
            photoURLs: [],
            note: nil,
            coordinateSystem: draft.coordinateSystem,
            locationProvider: draft.locationProvider,
            providerMapUrl: draft.providerMapURL
        ).strippingSenderMemory().toURL() {
            return encoded
        }
        return URL(string: "https://savvy.jeezlabs.io/p")!
    }

    private func openLeftover() {
        let url = mySavesSourceURL
            ?? referralData?.fullAppURL()
            ?? tripData?.toURL(baseURL: "savvy://trip")
            ?? URL(string: "savvy://trip")
        if let url {
            UIApplication.shared.open(url)
        }
    }

    private func handleIncomingURL(_ url: URL?) {
        guard let url else { return }
        incomingURLTask?.cancel()
        incomingURLTask = nil
        saveTask?.cancel()
        saveTask = nil
        activeSaveRequestID = nil
        isSaving = false
        lastIncomingURL = url
        failure = nil
        surface = .preview
        lastSaveWasList = false
        presentsAppClipOverlay = false
        expandedNote = nil
#if DEBUG
        debugPhotoScreen = nil
#endif
        let requestID = UUID()
        activeIncomingURLRequestID = requestID

        if let referral = SharedReferralProfile.from(url: url) {
            apply(referral: referral)
            isLoading = false
            return
        }

        if SharedListPayload.isListLink(url) {
            if let payload = SharedListPayload.from(url: url) {
                apply(list: payload.list)
                isLoading = false
                return
            }
            guard SharedListPayload.shareCode(from: url) != nil else {
                presentFailure(.malformed)
                return
            }
            isLoading = true
            incomingURLTask = Task { @MainActor in
                do {
                    let payload = try await SharedListPayload.resolve(from: url)
                    guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                    apply(list: payload.list)
                    isLoading = false
                    incomingURLTask = nil
                } catch is CancellationError {
                    return
                } catch let error as SharedListPreviewError {
                    guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                    presentFailure(Self.failure(from: error))
                    incomingURLTask = nil
                } catch {
                    guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                    presentFailure(.server)
                    incomingURLTask = nil
                }
            }
            return
        }

        if SharedMySavesData.isMySavesLink(url) {
            isLoading = true
            incomingURLTask = Task { @MainActor in
                let resolved = await SharedMySavesData.resolve(from: url)
                guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                if let resolved {
                    apply(mySaves: resolved, url: url)
                } else {
                    presentFailure(.server)
                    return
                }
                isLoading = false
                incomingURLTask = nil
            }
            return
        }

        if isPlaceLink(url) {
            guard url.absoluteString.utf8.count <= ShareRoutePayloadLimits.pendingPlaceURLMaxBytes else {
                presentFailure(.malformed)
                return
            }
            clearContent()
            if let data = SharedPlaceData.from(url: url) {
                placeReceipt = .embedded(data)
                isLoading = false
                return
            } else if SharedPlaceData.shortCode(from: url) != nil {
                isLoading = true
                incomingURLTask = Task { @MainActor in
                    do {
                        let receipt = try await SharedPlaceReceipt.resolve(from: url)
                        guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                        placeReceipt = receipt
                        isLoading = false
                        if let code = receipt.code {
                            await SharedPlaceReceipt.recordPublicEvent(
                                code: code,
                                eventType: "friend_share_receipt_opened"
                            )
                        }
                        incomingURLTask = nil
                    } catch is CancellationError {
                        return
                    } catch let error as SharedPlaceReceiptError {
                        guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                        presentFailure(Self.failure(from: error))
                        if let code = SharedPlaceData.shortCode(from: url) {
                            await SharedPlaceReceipt.recordPublicEvent(
                                code: code,
                                eventType: "friend_share_open_failed",
                                reasonCode: error.eventFailureReason
                            )
                        }
                        incomingURLTask = nil
                    } catch {
                        guard !Task.isCancelled, activeIncomingURLRequestID == requestID else { return }
                        presentFailure(.server)
                        if let code = SharedPlaceData.shortCode(from: url) {
                            await SharedPlaceReceipt.recordPublicEvent(
                                code: code,
                                eventType: "friend_share_open_failed",
                                reasonCode: "unknown"
                            )
                        }
                        incomingURLTask = nil
                    }
                }
                return
            }
            presentFailure(.malformed)
            return
        }

        guard isTripLink(url) else {
            presentFailure(.malformed)
            return
        }

        if let data = SharedTripData.from(url: url) {
            apply(trip: data)
        } else {
            presentFailure(.malformed)
        }
        isLoading = false
    }

    private func presentFailure(_ reason: ClipPreviewFailure) {
        clearContent()
        failure = reason
        isLoading = false
    }

    private func clearContent() {
        placeReceipt = nil
        tripData = nil
        listData = nil
        referralData = nil
        mySavesData = nil
        mySavesSourceURL = nil
        listPage = 0
        pendingSaveDraft = nil
        pendingSaveListTitle = nil
        if !lastSaveWasList {
            pendingListDrafts = nil
        }
    }

    private func apply(list: SharedListData) {
        clearContent()
        guard !list.items.isEmpty else {
            presentFailure(.empty)
            return
        }
        listData = list
        showListSwipeHint = !ClipListSwipeHint.isDismissed()
        listPage = 0
    }

    private func apply(referral: SharedReferralProfile) {
        clearContent()
        referralData = referral
    }

    private func apply(trip: SharedTripData) {
        clearContent()
        tripData = trip
    }

    private func apply(mySaves: SharedMySavesData, url: URL) {
        clearContent()
        mySavesData = mySaves
        mySavesSourceURL = url
    }

    private static func failure(from error: SharedPlaceReceiptError) -> ClipPreviewFailure {
        switch error {
        case .missingOrExpired: return .expired
        case .networkUnavailable: return .offline
        case .serverUnavailable: return .server
        case .malformedOrUnconfigured, .invalidResponse: return .malformed
        }
    }

    private static func failure(from error: SharedListPreviewError) -> ClipPreviewFailure {
        switch error {
        case .notFound, .expired: return .expired
        case .network: return .offline
        case .invalidLink: return .malformed
        case .invalidResponse: return .server
        }
    }

    private func isPlaceLink(_ url: URL) -> Bool {
        if SAVEProductionConfig.supportsCustomURLScheme(url), url.host == "p" {
            return true
        }
        guard url.scheme == "https",
              SAVEProductionConfig.isAcceptedWebShareHost(url.host) else {
            return false
        }
        return url.path.split(separator: "/").first.map(String.init) == "p"
    }

    private func isTripLink(_ url: URL) -> Bool {
        if SAVEProductionConfig.supportsCustomURLScheme(url), url.host == "trip" {
            return true
        }
        guard url.scheme == "https",
              SAVEProductionConfig.isAcceptedWebShareHost(url.host) else {
            return false
        }

        let pathParts = url.path.split(separator: "/")
        if pathParts.first.map(String.init) == "trip", pathParts.count >= 2 {
            return true
        }

        guard url.path == "/trip",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        return components.queryItems?.contains { item in
            item.name == "d" && item.value?.isEmpty == false
        } == true
    }
}

private struct ClipConditionalID: ViewModifier {
    let identifier: String?
    init(_ identifier: String?) { self.identifier = identifier }

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

// MARK: - Native Apple MapKit Muted Map Stage (Zero Google Photos, Pure Edits Pins + Dashed Route)

private struct ClipMapStop: Equatable {
    let index: Int
    let name: String
    let category: String
    let coordinate: CLLocationCoordinate2D
    let photoURL: URL?
    let debugAssetName: String?
    let showsNumberBadge: Bool

    static func == (lhs: ClipMapStop, rhs: ClipMapStop) -> Bool {
        lhs.index == rhs.index
            && lhs.name == rhs.name
            && lhs.category == rhs.category
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.photoURL == rhs.photoURL
            && lhs.debugAssetName == rhs.debugAssetName
            && lhs.showsNumberBadge == rhs.showsNumberBadge
    }
}

private final class ClipMapPinAnnotation: NSObject, MKAnnotation {
    let stop: ClipMapStop
    var coordinate: CLLocationCoordinate2D { stop.coordinate }
    var title: String? { stop.name }

    init(stop: ClipMapStop) {
        self.stop = stop
        super.init()
    }
}

private final class ClipMapView: MKMapView {
    var onBoundsReady: ((MKMapView, CGSize) -> Void)?
    private var lastBoundsSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 10, size.height > 10, size != lastBoundsSize else { return }
        lastBoundsSize = size
        onBoundsReady?(self, size)
    }
}

private struct ClipMapStageView: UIViewRepresentable {
    let stops: [ClipMapStop]
    let selectedIndex: Int
    let topChromeInset: CGFloat
    let reduceMotion: Bool
    let onSelectStop: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectStop: onSelectStop)
    }

    func makeUIView(context: Context) -> ClipMapView {
        let mapView = ClipMapView(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        mapView.preferredConfiguration = config
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.isPitchEnabled = false
        mapView.isRotateEnabled = false
        mapView.overrideUserInterfaceStyle = .light
        mapView.delegate = context.coordinator
        mapView.onBoundsReady = { [weak coordinator = context.coordinator] mv, size in
            coordinator?.refitIfNeeded(on: mv, boundsSize: size)
        }
        return mapView
    }

    func updateUIView(_ mapView: ClipMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectStop = onSelectStop
        coordinator.selectedIndex = selectedIndex
        coordinator.topChromeInset = topChromeInset
        coordinator.isUpdatingFromSwiftUI = true
        defer { coordinator.isUpdatingFromSwiftUI = false }

        let stopsChanged = coordinator.renderedStops != stops
        if stopsChanged {
            coordinator.renderedStops = stops
            coordinator.lastFittedSize = .zero
            mapView.removeAnnotations(mapView.annotations)
            mapView.removeOverlays(mapView.overlays)

            let annotations = stops.map(ClipMapPinAnnotation.init)
            mapView.addAnnotations(annotations)

            if stops.count >= 2 {
                let coords = stops.map(\.coordinate)
                let polyline = MKPolyline(coordinates: coords, count: coords.count)
                mapView.addOverlay(polyline)
            }

            if mapView.bounds.width > 10, mapView.bounds.height > 10 {
                coordinator.refitIfNeeded(on: mapView, boundsSize: mapView.bounds.size)
            }
        } else if mapView.bounds.width > 10, mapView.bounds.height > 10, coordinator.lastFittedSize != mapView.bounds.size {
            coordinator.refitIfNeeded(on: mapView, boundsSize: mapView.bounds.size)
        }

        // Refresh pin visual state in place without recreating annotations
        for annotation in mapView.annotations {
            guard let pinAnnotation = annotation as? ClipMapPinAnnotation,
                  let view = mapView.view(for: pinAnnotation) as? ClipMapPinAnnotationView else {
                continue
            }
            let isSelected = pinAnnotation.stop.index == selectedIndex
            view.configure(
                stop: pinAnnotation.stop,
                isSelected: isSelected,
                allowsRemotePhotoFetch: coordinator.shouldLoadRemotePhoto(for: pinAnnotation.stop),
                imageCache: coordinator.imageCache,
                photoLoader: coordinator.pinPhotoLoader
            )
        }

        // Gently focus the newly selected stop if the user changed selection
        if !stopsChanged, coordinator.lastFocusedIndex != selectedIndex {
            coordinator.lastFocusedIndex = selectedIndex
            if let target = stops.first(where: { $0.index == selectedIndex }) {
                let point = MKMapPoint(target.coordinate)
                if !mapView.visibleMapRect.insetBy(dx: mapView.visibleMapRect.width * 0.14, dy: mapView.visibleMapRect.height * 0.18).contains(point) {
                    mapView.setCenter(target.coordinate, animated: !reduceMotion)
                }
            }
        } else if stopsChanged {
            coordinator.lastFocusedIndex = selectedIndex
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelectStop: (Int) -> Void
        var renderedStops: [ClipMapStop] = []
        var selectedIndex: Int = 0
        var lastFocusedIndex: Int = 0
        var topChromeInset: CGFloat = 56
        var lastFittedSize: CGSize = .zero
        var isUpdatingFromSwiftUI = false
        static let maxRemotePhotoRadius = 3
        let imageCache: NSCache<NSURL, UIImage> = {
            let cache = NSCache<NSURL, UIImage>()
            cache.countLimit = 16
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
        let pinPhotoLoader = ClipBoundedPhotoLoader(maxBytes: 8 * 1024 * 1024)

        func shouldLoadRemotePhoto(for stop: ClipMapStop) -> Bool {
            abs(stop.index - selectedIndex) <= Self.maxRemotePhotoRadius
        }

        init(onSelectStop: @escaping (Int) -> Void) {
            self.onSelectStop = onSelectStop
        }

        deinit {
            pinPhotoLoader.invalidateAndCancel()
        }

        func refitIfNeeded(on mapView: MKMapView, boundsSize: CGSize) {
            guard !renderedStops.isEmpty,
                  boundsSize.width > 10,
                  boundsSize.height > 10,
                  lastFittedSize != boundsSize else { return }
            lastFittedSize = boundsSize
            let edgePadding: UIEdgeInsets = {
                if boundsSize.height < 240 {
                    let hPad = min(44, boundsSize.width * 0.22)
                    return UIEdgeInsets(top: 32, left: hPad, bottom: 24, right: hPad)
                }
                let maxVertical = max(0, boundsSize.height - 80)
                let rawTop = topChromeInset + 96
                let rawBottom: CGFloat = 92
                let totalVertical = rawTop + rawBottom
                let scale = totalVertical > maxVertical && totalVertical > 0
                    ? maxVertical / totalVertical
                    : 1.0
                let hPad = min(62, boundsSize.width * 0.25)
                return UIEdgeInsets(
                    top: rawTop * scale,
                    left: hPad,
                    bottom: rawBottom * scale,
                    right: hPad
                )
            }()
            if renderedStops.count == 1, let only = renderedStops.first {
                let centerPoint = MKMapPoint(only.coordinate)
                let pointsPerMeter = MKMapPointsPerMeterAtLatitude(only.coordinate.latitude)
                let spanPoints = 380.0 * pointsPerMeter
                let rect = MKMapRect(
                    x: centerPoint.x - spanPoints * 0.5,
                    y: centerPoint.y - spanPoints * 0.5,
                    width: spanPoints,
                    height: spanPoints
                )
                mapView.setVisibleMapRect(rect, edgePadding: edgePadding, animated: false)
                return
            }

            var unionRect = MKMapRect.null
            for stop in renderedStops {
                let point = MKMapPoint(stop.coordinate)
                let rect = MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
                unionRect = unionRect.isNull ? rect : unionRect.union(rect)
            }
            let firstLat = renderedStops[0].coordinate.latitude
            let minSpan = 350.0 * MKMapPointsPerMeterAtLatitude(firstLat)
            if unionRect.size.width < minSpan {
                let delta = (minSpan - unionRect.size.width) * 0.5
                unionRect = unionRect.insetBy(dx: -delta, dy: 0)
            }
            if unionRect.size.height < minSpan {
                let delta = (minSpan - unionRect.size.height) * 0.5
                unionRect = unionRect.insetBy(dx: 0, dy: -delta)
            }
            mapView.setVisibleMapRect(unionRect, edgePadding: edgePadding, animated: false)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pinAnnotation = annotation as? ClipMapPinAnnotation else { return nil }
            let identifier = ClipMapPinAnnotationView.reuseIdentifier
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? ClipMapPinAnnotationView)
                ?? ClipMapPinAnnotationView(annotation: pinAnnotation, reuseIdentifier: identifier)
            view.annotation = pinAnnotation
            view.configure(
                stop: pinAnnotation.stop,
                isSelected: pinAnnotation.stop.index == selectedIndex,
                allowsRemotePhotoFetch: shouldLoadRemotePhoto(for: pinAnnotation.stop),
                imageCache: imageCache,
                photoLoader: pinPhotoLoader
            )
            return view
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 0.72)
            renderer.lineWidth = 1.6
            renderer.lineCap = .round
            renderer.lineDashPattern = [2, 6]
            return renderer
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard !isUpdatingFromSwiftUI,
                  let pinAnnotation = view.annotation as? ClipMapPinAnnotation else {
                return
            }
            mapView.deselectAnnotation(pinAnnotation, animated: false)
            let tappedIndex = pinAnnotation.stop.index
            DispatchQueue.main.async { [weak self] in
                self?.onSelectStop(tappedIndex)
            }
        }
    }
}

/// Streams map-pin images with a strict pre-buffering byte cap so oversized responses
/// are cancelled in flight before exhausting the memory-constrained App Clip.
private final class ClipBoundedPhotoLoader: @unchecked Sendable {
    nonisolated private let session: URLSession
    nonisolated private let delegate: StreamDelegate

    nonisolated init(maxBytes: Int) {
        let queue = OperationQueue()
        queue.name = "com.wanderly.app.clip.pinPhotoLoader"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let streamDelegate = StreamDelegate(maxBytes: maxBytes, queue: queue)
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.urlCache = nil
        self.delegate = streamDelegate
        self.session = URLSession(configuration: config, delegate: streamDelegate, delegateQueue: queue)
    }

    nonisolated func fetch(url: URL, completion: @escaping @Sendable (Data?) -> Void) -> URLSessionDataTask {
        let task = session.dataTask(with: url)
        delegate.register(task: task, completion: completion)
        return task
    }

    nonisolated func invalidateAndCancel() {
        session.invalidateAndCancel()
    }

    private final class StreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        nonisolated private let maxBytes: Int
        nonisolated private let queue: OperationQueue
        // Accessed exclusively on the single-threaded serial `queue`.
        nonisolated(unsafe) private var buffers: [Int: Data] = [:]
        nonisolated(unsafe) private var completions: [Int: @Sendable (Data?) -> Void] = [:]

        nonisolated init(maxBytes: Int, queue: OperationQueue) {
            self.maxBytes = maxBytes
            self.queue = queue
            super.init()
        }

        nonisolated func register(task: URLSessionDataTask, completion: @escaping @Sendable (Data?) -> Void) {
            let taskID = task.taskIdentifier
            queue.addOperation { [weak self] in
                guard let self, task.state == .suspended else { return }
                self.buffers[taskID] = Data()
                self.completions[taskID] = completion
                task.resume()
            }
        }

        nonisolated func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                buffers.removeValue(forKey: dataTask.taskIdentifier)
                completionHandler(.cancel)
                return
            }
            if response.expectedContentLength > Int64(maxBytes) {
                buffers.removeValue(forKey: dataTask.taskIdentifier)
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let taskID = dataTask.taskIdentifier
            guard var buffer = buffers[taskID] else {
                dataTask.cancel()
                return
            }
            if buffer.count + data.count > maxBytes {
                buffers.removeValue(forKey: taskID)
                dataTask.cancel()
                return
            }
            buffer.append(data)
            buffers[taskID] = buffer
        }

        nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let taskID = task.taskIdentifier
            let completion = completions.removeValue(forKey: taskID)
            let data = buffers.removeValue(forKey: taskID)
            guard error == nil, let data, !data.isEmpty else {
                completion?(nil)
                return
            }
            completion?(data)
        }
    }
}

/// Iconic Savvy rounded-square map pin with numbered badge + compact bottom pill label.
private final class ClipMapPinAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "ClipMapPinAnnotationView"

    private let outerFrame = UIView()
    private let innerMat = UIView()
    private let imageView = UIImageView()
    private let symbolView = UIImageView()
    private let badgeLabel = UILabel()
    private let pillContainer = UIView()
    private let pillLabel = UILabel()
    private var loadTask: URLSessionDataTask?
    private var loadedURL: URL?
    private weak var photoCache: NSCache<NSURL, UIImage>?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .none
        displayPriority = .required
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        loadedURL = nil
        imageView.image = nil
    }

    private func setupViews() {
        outerFrame.layer.cornerCurve = .continuous
        outerFrame.layer.shadowColor = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0).cgColor
        outerFrame.layer.shadowOpacity = 0.20
        outerFrame.layer.shadowRadius = 8
        outerFrame.layer.shadowOffset = CGSize(width: 0, height: 3)
        addSubview(outerFrame)

        innerMat.layer.cornerCurve = .continuous
        innerMat.clipsToBounds = true
        outerFrame.addSubview(innerMat)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        innerMat.addSubview(imageView)

        symbolView.contentMode = .scaleAspectFit
        symbolView.tintColor = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
        innerMat.addSubview(symbolView)

        badgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        badgeLabel.textAlignment = .center
        badgeLabel.clipsToBounds = true
        badgeLabel.layer.borderWidth = 1.5
        addSubview(badgeLabel)

        pillContainer.layer.cornerCurve = .continuous
        pillContainer.layer.shadowColor = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0).cgColor
        pillContainer.layer.shadowOpacity = 0.14
        pillContainer.layer.shadowRadius = 6
        pillContainer.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(pillContainer)

        pillLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        pillLabel.textAlignment = .center
        pillLabel.lineBreakMode = .byTruncatingTail
        pillContainer.addSubview(pillLabel)
    }

    nonisolated private static let maxRemotePhotoBytes = 8 * 1024 * 1024

    nonisolated private static func downsampleThumbnail(data: Data, maxPixelSize: Int) -> (UIImage, Int)? {
        guard data.count <= maxRemotePhotoBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
        return (UIImage(cgImage: cgImage), cost)
    }

    func configure(
        stop: ClipMapStop,
        isSelected: Bool,
        allowsRemotePhotoFetch: Bool,
        imageCache: NSCache<NSURL, UIImage>,
        photoLoader: ClipBoundedPhotoLoader
    ) {
        let ink = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
        let card = UIColor(red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 245.0 / 255.0, alpha: 1.0)
        let hairline = UIColor(red: 229.0 / 255.0, green: 229.0 / 255.0, blue: 234.0 / 255.0, alpha: 1.0)
        let white = UIColor.white

        zPriority = isSelected ? .max : .defaultUnselected

        let boxSize: CGFloat = isSelected ? 50 : 42
        let pillHeight: CGFloat = 22
        let showsPill = isSelected || !stop.showsNumberBadge
        let maxPillWidth: CGFloat = stop.showsNumberBadge ? 200 : 240

        pillLabel.text = stop.name
        let measured = pillLabel.sizeThatFits(CGSize(width: maxPillWidth - 18, height: pillHeight))
        let pillWidth = showsPill ? min(maxPillWidth, max(44, ceil(measured.width) + 18)) : 0

        let totalWidth: CGFloat = showsPill ? max(boxSize + 20, pillWidth + 8) : (boxSize + 18)
        let totalHeight: CGFloat = showsPill ? (boxSize + 5 + pillHeight + 8) : (boxSize + 14)
        bounds = CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight)
        centerOffset = CGPoint(x: 0, y: showsPill ? -totalHeight * 0.22 : -totalHeight * 0.35)

        outerFrame.frame = CGRect(
            x: (totalWidth - boxSize) * 0.5,
            y: 6,
            width: boxSize,
            height: boxSize
        )
        outerFrame.layer.cornerRadius = 14
        outerFrame.backgroundColor = white
        outerFrame.layer.borderWidth = isSelected ? 2.5 : 1.5
        outerFrame.layer.borderColor = isSelected ? ink.cgColor : white.cgColor

        let matInset: CGFloat = isSelected ? 3.5 : 2.0
        innerMat.frame = outerFrame.bounds.insetBy(dx: matInset, dy: matInset)
        innerMat.layer.cornerRadius = max(8, 14 - matInset)
        innerMat.backgroundColor = card

        imageView.frame = innerMat.bounds
        let iconSide: CGFloat = isSelected ? 20 : 18
        symbolView.frame = CGRect(
            x: (innerMat.bounds.width - iconSide) * 0.5,
            y: (innerMat.bounds.height - iconSide) * 0.5,
            width: iconSide,
            height: iconSide
        )
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: iconSide, weight: .semibold)
        symbolView.image = UIImage(
            systemName: ClipStickerKind.forHero(stop.category).systemImage,
            withConfiguration: symbolConfig
        )

        // Load bundled DEBUG asset or ClipOwnedPhotoPolicy-validated remote photo
        if let assetName = stop.debugAssetName, let bundled = UIImage(named: assetName) {
            loadTask?.cancel()
            loadTask = nil
            loadedURL = nil
            imageView.image = bundled
            imageView.isHidden = false
            symbolView.isHidden = true
        } else if let url = stop.photoURL {
            if let cached = imageCache.object(forKey: url as NSURL) {
                loadTask?.cancel()
                loadTask = nil
                loadedURL = url
                imageView.image = cached
                imageView.isHidden = false
                symbolView.isHidden = true
            } else if allowsRemotePhotoFetch {
                photoCache = imageCache
                imageView.isHidden = true
                symbolView.isHidden = false
                if loadedURL != url {
                    loadTask?.cancel()
                    loadedURL = url
                    let scale = max(traitCollection.displayScale, 2.0)
                    let maxPixelSize = Int(ceil(50.0 * scale))
                    let task = photoLoader.fetch(url: url) { [weak self] data in
                        guard let data,
                              let (thumbnail, cost) = Self.downsampleThumbnail(data: data, maxPixelSize: maxPixelSize) else {
                            return
                        }
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.photoCache?.setObject(thumbnail, forKey: url as NSURL, cost: cost)
                            guard self.loadedURL == url else { return }
                            self.imageView.image = thumbnail
                            self.imageView.isHidden = false
                            self.symbolView.isHidden = true
                        }
                    }
                    loadTask = task
                }
            } else {
                loadTask?.cancel()
                loadTask = nil
                loadedURL = nil
                imageView.image = nil
                imageView.isHidden = true
                symbolView.isHidden = false
            }
        } else {
            loadTask?.cancel()
            loadTask = nil
            loadedURL = nil
            imageView.image = nil
            imageView.isHidden = true
            symbolView.isHidden = false
        }

        // Numbered top-right badge (list mode)
        badgeLabel.isHidden = !stop.showsNumberBadge
        if stop.showsNumberBadge {
            let badgeSize: CGFloat = 20
            badgeLabel.text = "\(stop.index + 1)"
            badgeLabel.frame = CGRect(
                x: outerFrame.frame.maxX - badgeSize * 0.62,
                y: outerFrame.frame.minY - badgeSize * 0.32,
                width: badgeSize,
                height: badgeSize
            )
            badgeLabel.layer.cornerRadius = badgeSize * 0.5
            badgeLabel.backgroundColor = ink
            badgeLabel.textColor = white
            badgeLabel.layer.borderColor = white.cgColor
        }

        // Compact capsule label pill directly below selected (or single-place) pin only
        pillContainer.isHidden = !showsPill
        if showsPill {
            pillContainer.frame = CGRect(
                x: (totalWidth - pillWidth) * 0.5,
                y: outerFrame.frame.maxY + 5,
                width: pillWidth,
                height: pillHeight
            )
            pillContainer.layer.cornerRadius = pillHeight * 0.5
            pillContainer.backgroundColor = ink
            pillContainer.layer.borderWidth = 0
            pillContainer.layer.borderColor = hairline.cgColor
            pillLabel.textColor = white
            pillLabel.frame = pillContainer.bounds.insetBy(dx: 9, dy: 0)
        }
    }
}

enum ClipOwnedPhotoPolicy {
    static func url(from values: [String]) -> URL? {
        for value in values {
            guard let url = URL(string: value),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil,
                  url.password == nil,
                  !ShareRoutePhotoPolicy.isGooglePlacesPhotoURL(url),
                  !ShareRoutePhotoPolicy.looksLikeGooglePlacesPhotoReference(value)
            else { continue }
            return url
        }
        return nil
    }
}

/// System App Clip overlay. Unstyled — SKOverlay owns the chrome.
/// Present only after a successful backend save.
private struct ClipSKOverlayHost: UIViewControllerRepresentable {
    @Binding var isPresented: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let scene = activeScene()
        switch context.coordinator.presentation.update(requested: isPresented, hasScene: scene != nil) {
        case .none:
            break
        case .present:
            guard let scene else { return }
            context.coordinator.scene = scene
            let overlay = SKOverlay(configuration: SKOverlay.AppClipConfiguration(position: .bottom))
            overlay.present(in: scene)
        case .dismiss:
            if let presentedScene = context.coordinator.scene { SKOverlay.dismiss(in: presentedScene) }
            context.coordinator.scene = nil
        }
    }

    private func activeScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        if let scene = coordinator.scene { SKOverlay.dismiss(in: scene) }
        coordinator.scene = nil
        _ = coordinator.presentation.update(requested: false, hasScene: false)
    }

    final class Coordinator {
        var presentation = ClipOverlayPresentationState()
        weak var scene: UIWindowScene?
    }
}

#if DEBUG
extension ClipContentView {
    @discardableResult
    fileprivate func applyLaunchFixtureIfNeeded() -> Bool {
        guard let screen = ClipPreviewFixtures.requestedScreen() else { return false }
        isLoading = false
        failure = nil
        surface = .preview
        lastSaveWasList = false
        presentsAppClipOverlay = false
        debugPhotoScreen = nil
        expandedNote = nil
        clearContent()
        switch screen {
        case "place-sender":
            let place = ClipPreviewFixtures.samplePlace()
            placeReceipt = SharedPlaceReceipt(
                code: "AbC123_x",
                payload: place,
                sourcePlaceID: nil,
                expiresAt: nil,
                sender: SharedPlaceSender(displayName: "Mina", handle: "mina")
            )
        case "place-inline":
            placeReceipt = .embedded(ClipPreviewFixtures.samplePlace())
        case "place-photo":
            let place = ClipPreviewFixtures.samplePlace()
            placeReceipt = SharedPlaceReceipt(
                code: "AbC123_x",
                payload: place,
                sourcePlaceID: nil,
                expiresAt: nil,
                sender: SharedPlaceSender(displayName: "Mina", handle: "mina")
            )
            debugPhotoScreen = "place-photo"
        case "place-photo-pending":
            let place = ClipPreviewFixtures.samplePlace()
            placeReceipt = SharedPlaceReceipt(
                code: "AbC123_x",
                payload: place,
                sourcePlaceID: nil,
                expiresAt: nil,
                sender: SharedPlaceSender(displayName: "Mina", handle: "mina")
            )
            debugPhotoScreen = "place-photo-pending"
            surface = .pending(1)
        case "list-photo":
            ClipListSwipeHint.reset()
            apply(list: ClipPreviewFixtures.samplePhotoList())
            showListSwipeHint = true
            debugPhotoScreen = "list-photo"
        case "pending", "skoverlay", "saved", "cap50", "duplicate", "signin-fail", "signin":
            placeReceipt = .embedded(ClipPreviewFixtures.samplePlace())
            surface = .pending(1)
            presentsAppClipOverlay = screen == "skoverlay"
        case "signin-list":
            apply(list: ClipPreviewFixtures.sampleList())
            surface = .pending(ClipPreviewFixtures.sampleList().items.count)
        case "save-fail":
            placeReceipt = .embedded(ClipPreviewFixtures.samplePlace())
            surface = .saveFailed
        case "list":
            ClipListSwipeHint.reset()
            apply(list: ClipPreviewFixtures.sampleList())
            showListSwipeHint = true
        case "list-empty", "list-placeholder-owner":
            let list = ClipPreviewFixtures.sampleList()
            apply(list: SharedListData(
                id: list.id, title: list.title, note: list.note,
                ownerDisplayName: screen == "list-placeholder-owner" ? "Shared list" : list.ownerDisplayName,
                viewerRole: list.viewerRole, items: screen == "list-empty" ? [] : list.items,
                createdAt: list.createdAt, updatedAt: list.updatedAt
            ))
        case "list-swiped":
            ClipListSwipeHint.dismiss()
            apply(list: ClipPreviewFixtures.sampleList())
            showListSwipeHint = false
        case "list-saved", "list-partial":
            apply(list: ClipPreviewFixtures.sampleList())
            surface = .pending(ClipPreviewFixtures.sampleList().items.count)
        case "loading":
            isLoading = true
        case "expired":
            failure = .expired
        case "offline":
            lastIncomingURL = URL(string: "https://savvy.jeezlabs.io/p/AbC123_x")
            failure = .offline
        case "server":
            lastIncomingURL = URL(string: "https://savvy.jeezlabs.io/p/AbC123_x")
            failure = .server
        case "malformed":
            failure = .malformed
        default:
            failure = .empty
        }
        return true
    }
}
#endif
