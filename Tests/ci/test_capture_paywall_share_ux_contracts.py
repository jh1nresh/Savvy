#!/usr/bin/env python3
"""Deterministic CI contracts for Capture, Paste, Paywall, and Place Detail Share UX.

Locks the 4 real Simulator QA UX fixes against silent regressions in <0.05s
(Python stdlib only; runs on both Ubuntu CI and macOS):
1. Screenshot shortcut (`截圖`) auto-opens PhotosPicker in 1 tap via dedicated
   `onCapturePhoto` -> `.photoPicker` -> single-fire `SaveCaptureInitialModeGate`.
2. Paste Link (`貼上連結`) guards clipboard reads with `hasStrings`, gives explicit
   empty-clipboard feedback + warning haptic, and never reintroduces ghost `PasteButton`.
3. Mixed social share text (`"這家超好吃 https://..."`) stays submittable when AI
   quota is exhausted via `SaveSourceHandle.containsHTTPURL` (explicit scheme + dotted host).
4. `SavvyPaywallView` maintains comfortable bottom legal safe-area clearance and
   `LivePlaceDetail` falls back to plain-text `ShareLink` when coordinates are invalid.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CAPTURE_VIEW = ROOT / "SAV-E/Views/Capture/SaveCaptureFlowView.swift"
PENDING_IMPORT = ROOT / "SAV-E/Services/PendingPlaceImportService.swift"
CONTENT_VIEW = ROOT / "SAV-E/App/ContentView.swift"
LIBRARY_VIEW = ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"
MAP_ROOT_VIEW = ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"
PAYWALL_VIEW = ROOT / "SAV-E/Views/Paywall/SavvyPaywallView.swift"
PLACE_DETAIL_VIEW = ROOT / "Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift"


class CapturePaywallShareUXContractTests(unittest.TestCase):
    longMessage = False

    def test_native_paste_callbacks_hop_to_main_before_processing(self) -> None:
        # SwiftUI can call onPaste off-main. A Task alone is too late when
        # Swift 6 checks isolation on entry to an implicitly MainActor closure.
        total_callbacks = 0
        for view in (CAPTURE_VIEW, LIBRARY_VIEW):
            with self.subTest(view=view.name):
                source = view.read_text(encoding="utf-8")
                callbacks = re.split(r"\bPasteButton\(payloadType: String\.self\)\s*\{", source)[1:]
                total_callbacks += len(callbacks)
                if view == CAPTURE_VIEW:
                    self.assertTrue(callbacks, "Expected a native paste action in SaveCaptureFlowView")
                for callback in callbacks:
                    self.assertRegex(
                        callback[:160],
                        r"^\s*@Sendable\s+(?:\[[^\]]+\]\s+)?\w+\s+in\s+Task\s*\{\s*@MainActor\s+in\b",
                        "Accept background delivery and hop to MainActor before touching UI",
                    )
                    self.assertNotIn(
                        "submitPanelDraft()",
                        callback[:320],
                        "Native PasteButton must populate the editable draft rather than auto-submitting AI analysis",
                    )
        self.assertGreaterEqual(total_callbacks, 1, "Expected at least one native paste action")

    def test_01_screenshot_shortcut_distinct_from_manual_and_single_fire(self) -> None:
        library = LIBRARY_VIEW.read_text(encoding="utf-8")
        map_root = MAP_ROOT_VIEW.read_text(encoding="utf-8")
        content = CONTENT_VIEW.read_text(encoding="utf-8")
        capture = CAPTURE_VIEW.read_text(encoding="utf-8")

        # Every photo shortcut occurrence must route through `onCapturePhoto ?? onCapturePhotoOrManual`,
        # never collapsing directly onto `onCapturePhotoOrManual`.
        self.assertNotRegex(
            library,
            r'id:\s*"live\.(saved\.glass\.capture|map\.glass\.add)\.photo",\s*action:\s*onCapturePhotoOrManual\b',
            "Photo shortcut must never collapse directly onto onCapturePhotoOrManual",
        )
        saved_photo_matches = re.findall(
            r'id:\s*"live\.saved\.glass\.capture\.photo",\s*action:\s*onCapturePhoto\s*\?\?\s*onCapturePhotoOrManual',
            library,
        )
        self.assertEqual(len(saved_photo_matches), 1, "The legacy Saved photo shortcut must still open Photos")
        tools = library.split("struct LiveSavedV2ToolsUpwardSheet: View {")[1].split("struct LiveJourneyV2ToolsUpwardSheet")[0]
        self.assertNotIn("live.saved.glass.capture", tools)
        self.assertNotIn("onCapture", tools)
        self.assertNotIn("live.saved.glass.tools.review", tools, "Pending clues belong directly in Saved, never tucked inside Organize saves")
        self.assertNotIn("onOpenReviewInbox", tools)
        for token in ("savedViewModePicker", "onSelectCity", "onSelectStatus", "onSelectCategory", "includePending: true"):
            self.assertIn(token, tools)
        self.assertIn("captureMode: .savedAdd", content)
        self.assertIn("onSavedAdd()", map_root)
        self.assertIn('LiveUpwardGlassSheet(identifier: "live.saved.glass.add")', map_root)
        self.assertIn('bottomDockMode = .secondary', map_root)
        self.assertIn('live.saved.dock.add.expanded', map_root)
        for name in ("capturePresentation", "detailPresentation"):
            getter = content.split(f"private var {name}:")[1].split("set:")[0]
            self.assertIn("savedDockRoute == nil", getter)
        self.assertIn("savedDockRoute != nil", content)
        self.assertNotIn("addDetent", capture)
        self.assertIn("case .savedAdd", capture)
        self.assertIn("savedAddDrafts: initialMode == .savedAdd ? savedAddDraftBinding : nil", content)
        self.assertIn("savedAddDrafts.clearAll()", content)
        self.assertIn("struct SaveCaptureDraftState", capture)
        self.assertIn("case link, manual, photo, list", capture)
        self.assertIn('accessibilityIdentifier("capture.mode.', capture)
        self.assertIn('accessibilityIdentifier("capture.fromPhoto")', capture)
        self.assertIn("isPhotoPickerPresented = true", capture)

        # P0 stack-overflow prevention: the 4 mutually exclusive capture branches must live
        # in distinct nominal View structs (opaque metadata boundaries) rather than giant
        # inline computed properties on SaveCaptureFlowView, and ContentView.openDrawer must
        # skip drawerVM.returnToCommands() when launching inline .savedAdd.
        for struct_name in (
            "SaveCaptureSinglePlaceConfirmView",
            "SaveCaptureBatchPlaceConfirmView",
            "SaveCaptureSavedAddPanelView",
            "SaveCaptureStandardBodyView",
        ):
            self.assertIn(f"private struct {struct_name}: View", capture)
        self.assertNotIn("private var addPanel: some View", capture)
        self.assertNotIn("private func singlePlaceConfirmCard(", capture)
        self.assertNotIn("private func batchPlaceConfirmCard(", capture)
        self.assertIn("static func shouldResetMapDrawerOnOpen(", content)
        self.assertIn("if Self.shouldResetMapDrawerOnOpen(target: target, captureMode: captureMode)", content)
        self.assertRegex(
            library,
            r'id:\s*"live\.map\.glass\.add\.photo",\s*action:\s*onCapturePhoto\s*\?\?\s*onCapturePhotoOrManual',
            "LiveMapUpwardGlassSheet photo row must wire to onCapturePhoto",
        )

        # LivePlanningMapRoot -> ContentView -> SaveCaptureFlowView must pass photoPicker mode.
        self.assertIn("let onCapturePhoto: (() -> Void)?", map_root)
        map_sheet = map_root.split("LiveMapUpwardGlassSheet(")[1]
        self.assertIn("onCapturePhoto: {", map_sheet)
        self.assertIn("captureMode: .photoPicker", content)
        self.assertIn("initialMode: initialMode", content)

        # SaveCaptureFlowView must use single-fire SaveCaptureInitialModeGate.
        self.assertIn("var initialMode: SaveCaptureInitialMode = .standard", capture)
        self.assertIn("initialModeGate.consume(", capture)
        self.assertIn("case .openPhotoPicker:", capture)
        self.assertIn("hasConsumed = true", capture)

    def test_02_paste_link_guards_has_strings_and_reports_empty_clipboard(self) -> None:
        capture = CAPTURE_VIEW.read_text(encoding="utf-8")
        library = LIBRARY_VIEW.read_text(encoding="utf-8")
        map_root = MAP_ROOT_VIEW.read_text(encoding="utf-8")
        content = CONTENT_VIEW.read_text(encoding="utf-8")

        # SaveCaptureFlowView uses zero-prompt PasteButton ONLY when guarded by
        # non-prompting `detectPatterns(for: [.probableWebURL])` (never a disabled
        # ghost button on an empty pasteboard), while keeping `capture.paste`
        # delegating to `pasteFromClipboard()` with explicit empty-clipboard feedback.
        self.assertIn("UIPasteboard.general.detectPatterns(for: [.probableWebURL]", capture)
        self.assertIn("if hasProbableClipboardURL && trimmedText.isEmpty && !isBusy {", capture)
        self.assertIn("PasteButton(payloadType: String.self)", capture)
        self.assertRegex(
            capture,
            r'identifier:\s*"capture\.paste"\s*\)\s*\{\s*pasteFromClipboard\(\)\s*\}',
            "capture.paste must delegate to pasteFromClipboard()",
        )
        self.assertIn("UIPasteboard.general.hasStrings", capture)
        self.assertIn("case .emptyClipboard:", capture)
        self.assertIn("SaveCaptureClipboardAction.emptyClipboardMessage(", capture)

        # LivePlanningMapRoot paste shortcut must guard hasStrings, offer non-prompting
        # URL detection, and route empty clipboard feedback.
        self.assertIn("UIPasteboard.general.hasStrings", library)
        self.assertIn("UIPasteboard.general.detectPatterns(for: [.probableWebURL]", library)
        self.assertIn("LiveSavedCaptureClipboard.resolvePasteAction()", map_root)
        self.assertIn("case .emptyClipboard:", map_root)
        self.assertIn("captureMode: .emptyClipboardFeedback", content)

    def test_03_mixed_social_share_text_uses_contains_http_url_under_ai_quota(self) -> None:
        capture = CAPTURE_VIEW.read_text(encoding="utf-8")
        pending = PENDING_IMPORT.read_text(encoding="utf-8")

        # Must NOT regress to prefix-only SaveSourceHandle.looksLikeURL anywhere in SaveCaptureFlowView.
        self.assertNotIn(
            "SaveSourceHandle.looksLikeURL(",
            capture,
            "SaveCaptureFlowView must not use prefix-only looksLikeURL for mixed social share text",
        )
        self.assertIn("SaveSourceHandle.containsHTTPURL(", capture)

        # Extractor must require explicit http(s):// on matched range + dotted host labels
        # so NSDataDetector bare-domain matches (e.g. 'Mr.Li', 'best.bar') cannot bypass quota.
        self.assertIn("static func firstHTTPURL(in raw: String) -> String?", pending)
        self.assertIn('matchedText.hasPrefix("http://") || matchedText.hasPrefix("https://")', pending)
        self.assertIn("hostLabels.count >= 2", pending)

    def test_04_paywall_bottom_clearance_and_place_detail_share_fallback(self) -> None:
        paywall = PAYWALL_VIEW.read_text(encoding="utf-8")
        detail = PLACE_DETAIL_VIEW.read_text(encoding="utf-8")

        # Paywall must compute bottom clearance via SavvyPaywallLayoutMetrics (never flush max(safeBottom, md)).
        self.assertNotIn(
            ".padding(.bottom, max(safeBottom, SaveSpace.md))",
            paywall,
            "SavvyPaywallView must not sit flush at max(safeBottom, SaveSpace.md)",
        )
        self.assertIn("SavvyPaywallLayoutMetrics.bottomContentPadding(safeBottom: safeBottom)", paywall)
        self.assertIn("max(inset + SaveSpace.md, SaveSpace.lg)", paywall)

        # LivePlaceDetail top-bar live.place.share must never disappear when shareURL is nil.
        self.assertNotRegex(
            detail,
            r"if\s+let\s+shareURL\s*\{\s*ShareLink\(",
            "LivePlaceDetail must not conditionally hide live.place.share when shareURL is nil",
        )
        self.assertIn("LivePlaceShortLinkResolver.shareTarget(", detail)
        self.assertIn("case .plainText(", detail)
        self.assertGreaterEqual(
            detail.count('.accessibilityIdentifier("live.place.share")'),
            2,
            "Both URL and plain-text ShareLink branches must preserve live.place.share",
        )
        self.assertIn("payload.lat != 0 || payload.lng != 0", detail)

    def test_05_unified_saved_pending_boundaries_and_bulk_mutual_exclusion(self) -> None:
        library = LIBRARY_VIEW.read_text(encoding="utf-8")
        map_root = MAP_ROOT_VIEW.read_text(encoding="utf-8")

        # 1. No separate review inbox modal or Organize Saves review row regression,
        # and batch-import notifications land directly in Saved pending view with bulk actions.
        self.assertNotIn("private var reviewInboxSheet", map_root)
        self.assertNotIn("private var savedUtilityMenu", map_root)
        self.assertIn("openPendingInSaved(", map_root)
        did_receive = map_root.split("SaveReviewJobNotification.didReceiveCandidates")[1][:240]
        self.assertIn("openPendingInSaved(filterPendingOnly: true)", did_receive)

        # 2. Default Saved (`savedStatus == nil`) shows ONLY confirmed places; pending appears ONLY under `.pending`,
        # confirmed Map Stamps always take precedence over stale pending candidates, and Saved Tools shows pending count.
        feed = library.split("struct LiveSavedLibraryFeed {")[1].split("private struct LiveSavedPlaceCards")[0]
        self.assertIn("let includesPending = savedStatus == .pending", feed)
        self.assertNotIn("savedStatus == nil || savedStatus == .pending", feed)
        self.assertIn("var confirmedPlaceIDs = Set<UUIDKey>(minimumCapacity: places.count)", feed)
        self.assertIn("confirmedPlaceIDs.insert(UUIDKey(base.advanced(by: i).pointee.id))", feed)
        self.assertIn("!confirmedPlaceIDs.contains(key)", feed)
        tools = library.split("struct LiveSavedV2ToolsUpwardSheet: View {")[1].split("struct LiveJourneyV2ToolsUpwardSheet")[0]
        self.assertIn("var pendingReviewCount: Int = 0", tools)
        self.assertIn("if option == .pending && pendingReviewCount > 0", tools)
        saved_tools_call = map_root.split("LiveSavedV2ToolsUpwardSheet(")[1].split("LiveMapUpwardGlassSheet(")[0]
        self.assertIn("pendingReviewCount: pendingReviewCount", saved_tools_call)

        # 2b. Saved Pull-to-Refresh detent prepares early, uses hysteresis, fires via SaveHaptics (zero raw UI*FeedbackGenerator),
        # and applies the wordmark detent micro-pop.
        ptr_block = library.split("struct SavedPullToRefreshState:")[1].split("private struct SavedLegacyOverscrollCallbacks")[0]
        self.assertIn("static let disarmThreshold: CGFloat = threshold * 0.72", ptr_block)
        self.assertIn("static let detentPrepareProgress: CGFloat = 0.35", ptr_block)
        self.assertIn("SaveHaptics.prepareDetent()", ptr_block)
        self.assertIn("SaveHaptics.detent()", ptr_block)
        self.assertIn("detentPopScale = 1.06", ptr_block)
        self.assertNotRegex(library, r"\bUI(?:Impact|Notification|Selection)FeedbackGenerator\b")

        # 3. Source Clues remain visually and semantically distinct from located Review Candidates.
        state_enum = library.split("enum LiveLibraryReviewState: Equatable {")[1].split("private struct LiveLibraryReviewRow")[0]
        self.assertIn('case .sourceClue: "link"', state_enum)
        self.assertIn('case .unplaced: "tray.full.fill"', state_enum)
        self.assertIn('case .analysisPending, .possiblePlace: "clock.fill"', state_enum)
        self.assertIn("func shortLabel(in language: AppLanguage)", state_enum)
        self.assertIn("func coverSymbol(category: PlaceCategory?)", state_enum)

        # 4. Bulk review operations and single-card removal are mutually exclusive across Gallery and Cards,
        # with immediate Task + defer cleanup so view unmount can never leak deletingReviewIDs.
        self.assertIn("LiveSavedReviewActionGate.isBulkBusy(", library)
        self.assertIn("LiveSavedReviewActionGate.isIndividualPendingDisabled(", library)
        self.assertGreaterEqual(library.count("defer { deletingReviewIDs.remove(candidate.id) }"), 2)
        self.assertIn("guard activeBulkOperation == nil, deletingReviewIDs.isEmpty, removal.removingID == nil,", library)

    def test_06_live_search_ai_ui_test_identifiers_and_prompts_drawer_gate(self) -> None:
        ui_test_path = ROOT / "Tests/SAVEUITests/LivePlanningReviewUITests.swift"
        ui_source = ui_test_path.read_text(encoding="utf-8")
        main_dir = ROOT / "Prototypes/DatePlanDemo/Main"
        app_sources = "\n".join(p.read_text(encoding="utf-8") for p in sorted(main_dir.glob("*.swift")))

        # 1. Every concrete "live.searchAI.<id>" literal in LivePlanningReviewUITests must exist in app source
        # (prevents phantom IDs like "live.searchAI.tools" from burning 40m UI test retries).
        referenced_ids = {
            m.group(1)
            for m in re.finditer(r'"(live\.searchAI\.[A-Za-z0-9_.]+)"', ui_source)
            if not m.group(1).endswith(".")
        }
        self.assertTrue(referenced_ids)
        for ident in sorted(referenced_ids):
            self.assertIn(
                f'"{ident}"',
                app_sources,
                f"UI test references phantom accessibilityIdentifier {ident!r} absent from Prototypes/DatePlanDemo/Main",
            )

        # 2. Because SavvyAIWelcome opens with welcome == true, any UI test inspecting
        # live.searchAI.quick.openNearby or live.searchAI.quick.microRoute must toggle live.searchAI.prompts first.
        fn_blocks = re.split(r"\n\s*(?:@MainActor\s+)?func\s+(test\w+)\s*\(", ui_source)
        for idx in range(1, len(fn_blocks), 2):
            fn_name, fn_body = fn_blocks[idx], fn_blocks[idx + 1]
            for quick_id in ("live.searchAI.quick.openNearby", "live.searchAI.quick.microRoute"):
                if quick_id in fn_body:
                    prompts_pos = fn_body.find('"live.searchAI.prompts"')
                    quick_pos = fn_body.find(f'"{quick_id}"')
                    self.assertNotEqual(
                        prompts_pos,
                        -1,
                        f"{fn_name} checks {quick_id} without opening live.searchAI.prompts drawer first",
                    )
                    self.assertLess(
                        prompts_pos,
                        quick_pos,
                        f"{fn_name} must tap live.searchAI.prompts before asserting {quick_id}",
                    )

    def test_07_collapsed_dock_saved_tab_hit_target_and_ci_ios_timeout_gate(self) -> None:
        mosey_source = (ROOT / "Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift").read_text(encoding="utf-8")
        tabs_segment = mosey_source.split("let tabsSegment = ZStack(alignment: .leading) {")[1].split(
            '.modifier(DockMorphID(id: "dock.tabs", namespace: dockMorphNS))'
        )[0]
        # Inside iOS 26 GlassEffectContainer, an unguarded 62x62 "\(dockID).collapse" Button aligned .leading
        # sits directly over demo.tab.saved (x = 8..64pt) and swallows tab-switch taps after Map navigation.
        self.assertRegex(
            tabs_segment,
            r"if\s+isExpanded\s*\{\s*Button\s*\{[\s\S]*?\\\(dockID\)\.collapse",
            "tabsSegment must guard \\(dockID).collapse behind `if isExpanded` so collapsed demo.tab.saved stays tappable",
        )

        ci_yaml = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        ios_job_block = ci_yaml.split("\n  ios:\n")[1].split("\n    steps:\n")[0]
        timeout_match = re.search(r"timeout-minutes:\s*(\d+)", ios_job_block)
        self.assertIsNotNone(timeout_match, "CI ios job must declare an explicit timeout-minutes budget")
        self.assertGreaterEqual(
            int(timeout_match.group(1)),  # type: ignore[union-attr]
            60,
            "CI ios job timeout-minutes must be >= 60 to cover Build + SAVETests + FULL Build 253 UI suite",
        )


if __name__ == "__main__":
    unittest.main()
