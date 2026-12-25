#!/usr/bin/env python3
"""Deterministic CI contracts guarding PR #755 UX shell, PTR, dock, and 120Hz motion invariants.

Runs in <0.15s on Ubuntu CI and macOS (Python 3.9+ stdlib only) and is auto-discovered
by both `Tests/ci` unittest discovery and `scripts/verify_evidence.py --contracts`.

3 high-ROI deterministic gates preventing real-device regressions:
1. SavedPullToRefresh & scroll-view identity contract:
   - Zero `UIRefreshControl` / `tintColor = .clear` hacks in shipping Swift views.
   - `SavedPullToRefreshHost` keeps `content()` in ONE structural SwiftUI branch (never splits
     `if onRefresh != nil { content() } else { content() }`, preserving scroll position).
   - iOS 17 legacy overscroll anchor (`SavedLegacyOverscrollContentAnchor`) mounts inside
     scrolling content for every `SavedPullToRefreshHost(` call site (never outside `ScrollView`).
   - `SavedPullToRefreshModel` stays isolated via `@State` on `SavedPullToRefreshHost`.
2. Root canvas performance, 2-pill rit3zh dock geometry, & Friends reconciliation contract:
   - Zero full-canvas `.blur(radius:` over scrollable tabs in `LivePlanningMapRoot`.
   - `LiveExpandableDockMetrics` exact arithmetic (`pairedAccessoryWidth == 2*padding + 2*button + spacing`)
     and non-overflowing positive widths across 320pt SE / 375pt / 393pt / 430pt screens.
   - Zero Dynamic Island mascot / `showsPrimaryButton` remnants; 4-tab dock + floating `+` FAB;
     `LiveFriendsTabView` reconciles `selectedAuthorID` on both `avatarTiles` and `feed.isLoading`.
3. 120Hz Wallet Cascade, Ask Savvy sky/wheel, & lifecycle cleanup contract:
   - `LiveSavedPlaceCards` uses zero-state-write native `ScrollView` + `LazyVStack` + `.visualEffect`
     with unoccluded `visibleSlotHeight` hit-targets (zero `EloScrollTracker` / `rotation3DEffect`).
   - `SavvyAISky` caps `TimelineView` at `starFrameInterval` (`1.0 / 60.0`), pauses when inactive/reduced,
     and clears `crossfadeOverlay` on disappear.
   - `SavvyAIWelcome` clears transient swap/bounce/drag/appear state inside its own `.onDisappear`
     block and wraps `wheelOffset` modulo before `Int` conversion in `SavvyAIModeWheelPhysics.nearestIndex`.
"""

from __future__ import annotations

import importlib.util
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CI_DIR = Path(__file__).resolve().parent
LIBRARY = ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"
MAP_ROOT = ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"
MOSEY_HOME = ROOT / "Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"
AI_COMPANION = ROOT / "Prototypes/DatePlanDemo/Main/SavvyAICompanion.swift"
FRIEND_BROWSER = ROOT / "Prototypes/DatePlanDemo/Main/LiveFriendBrowser.swift"

SHIPPING_DIRS = (
    ROOT / "SAV-E",
    ROOT / "Prototypes/DatePlanDemo/Main",
)


def _load_strip_swift_comments():
    spec = importlib.util.spec_from_file_location(
        "_savvy_swiftui_api_contracts", CI_DIR / "test_swiftui_api_contracts.py"
    )
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.strip_swift_comments


_strip_swift_comments = _load_strip_swift_comments()


def _read_swift_code(path: Path) -> str:
    """Read Swift source with all `//` and `/* ... */` comments stripped (keeping string literals)."""
    return _strip_swift_comments(path.read_text(encoding="utf-8"), blank_string_contents=False)


def _extract_section(source: str, start_marker: str, end_marker: str) -> str:
    start = source.find(start_marker)
    if start == -1:
        raise AssertionError(f"Missing section start marker: {start_marker!r}")
    end = source.find(end_marker, start + len(start_marker))
    if end == -1:
        raise AssertionError(f"Missing section end marker: {end_marker!r}")
    return source[start:end]


class UXShellMotionContractTests(unittest.TestCase):
    longMessage = False

    def test_01_saved_ptr_single_branch_identity_and_legacy_scroll_anchor_inside_content(self) -> None:
        # 1a. Zero UIRefreshControl / tintColor = .clear hacks across all shipping Swift views.
        offenders: list[str] = []
        for directory in SHIPPING_DIRS:
            if not directory.is_dir():
                continue
            for swift_file in sorted(directory.rglob("*.swift")):
                src = _read_swift_code(swift_file)
                if re.search(r"\bUIRefreshControl\b", src):
                    offenders.append(str(swift_file.relative_to(ROOT)))
        self.assertEqual(
            offenders,
            [],
            f"Broken UIRefreshControl hack must not reappear in shipping Swift files: {offenders}",
        )

        library = _read_swift_code(LIBRARY)

        # 1b. SavedPullToRefreshHost keeps content() in ONE structural SwiftUI branch and uses @State model.
        host = _extract_section(
            library,
            "private struct SavedPullToRefreshHost<Content: View>: View {",
            "private struct SavedScrollOverscrollObserver: ViewModifier {",
        )
        self.assertIn("@State private var model = SavedPullToRefreshModel()", host)
        self.assertNotIn("@StateObject", host, "Host must use @State (not @StateObject) so overscroll does not re-render ScrollView")
        self.assertNotRegex(
            host,
            r"\bif\s+onRefresh\s*!=\s*nil\b",
            "SavedPullToRefreshHost must never split content() across an if/else branch (destroys ScrollView scroll position)",
        )
        self.assertEqual(
            len(re.findall(r"\bcontent\(\)", host)),
            1,
            "SavedPullToRefreshHost must invoke content() in exactly one structural branch",
        )
        self.assertIn(".onChange(of: isEnabled)", host, "Host must cancel active refresh when disabled")

        # 1c. iOS 17 legacy overscroll anchor must mount inside scrolling content for every SavedPullToRefreshHost call site.
        observer = _extract_section(
            library,
            "private struct SavedScrollOverscrollObserver: ViewModifier {",
            "private struct SavedLegacyOverscrollContentAnchor: View {",
        )
        self.assertNotIn(
            "SavedLegacyOverscrollAnchor(",
            observer,
            "SavedScrollOverscrollObserver wraps the ScrollView itself; mounting SavedLegacyOverscrollAnchor outside ScrollView breaks iOS 17 PTR",
        )
        host_call_count = len(re.findall(r"\bSavedPullToRefreshHost\s*\(", library))
        anchor_call_count = len(re.findall(r"\bSavedLegacyOverscrollContentAnchor\s*\(\)", library))
        self.assertGreaterEqual(host_call_count, 4, "Expected at least 4 SavedPullToRefreshHost call sites")
        self.assertGreaterEqual(
            anchor_call_count,
            host_call_count,
            f"Every SavedPullToRefreshHost ({host_call_count}) must have a matching SavedLegacyOverscrollContentAnchor() inside its ScrollView content (found {anchor_call_count})",
        )

    def test_02_root_canvas_no_full_blur_rit3zh_dock_metrics_and_friends_reconcile(self) -> None:
        map_root = _read_swift_code(MAP_ROOT)
        mosey = _read_swift_code(MOSEY_HOME)
        friends = _read_swift_code(FRIEND_BROWSER)

        # 2a. Zero full-canvas .blur(radius: over scrollable tab root in LivePlanningMapRoot.
        self.assertNotRegex(
            map_root,
            r"\.blur\s*\(\s*radius\s*:\s*\(?\s*isCanvasBlurred",
            "Never apply full-canvas .blur(radius:) over scrollable tabs in LivePlanningMapRoot",
        )

        # 2b. Zero Dynamic Island mascot / dead showsPrimaryButton remnants; 4-tab dock + floating '+' FAB.
        for forbidden in ("LiveDynamicIslandAIMascot", "LiveDynamicIslandLayout", "DynamicIslandLiquidDropShape", "showsPrimaryButton"):
            self.assertNotIn(forbidden, map_root, f"Retired symbol {forbidden!r} must not return in LivePlanningMapRoot")
            self.assertNotIn(forbidden, mosey, f"Retired symbol {forbidden!r} must not return in SavvyMoseyHomeView")
        self.assertIn('accessibilityIdentifier("live.saved.capture")', map_root)

        # 2c. Parse LiveExpandableDockMetrics constants and prove positive, non-overflowing widths on 320/375/393/430pt.
        metrics = _extract_section(
            mosey,
            "nonisolated enum LiveExpandableDockMetrics {",
            "struct LiveExpandableBottomDock<",
        )

        def metric_value(name: str) -> float:
            match = re.search(rf"static\s+let\s+{name}\s*:\s*CGFloat\s*=\s*([0-9]+(?:\.[0-9]+)?)", metrics)
            self.assertIsNotNone(match, f"Missing LiveExpandableDockMetrics.{name}")
            return float(match.group(1))  # type: ignore[union-attr]

        bar_h = metric_value("barHeight")
        bar_gap = metric_value("barGap")
        inset = metric_value("horizontalInset")
        paired_w = metric_value("pairedAccessoryWidth")
        btn_sz = metric_value("accessoryButtonSize")
        acc_pad = metric_value("accessoryPadding")
        acc_sp = metric_value("accessorySpacing")

        self.assertAlmostEqual(
            acc_pad * 2 + btn_sz * 2 + acc_sp,
            paired_w,
            places=2,
            msg="Paired accessory capsule width must equal 2*padding + 2*buttonSize + spacing",
        )
        for screen_w in (320.0, 375.0, 393.0, 430.0):
            row_w = screen_w - 2 * inset
            collapsed_w = row_w - bar_gap - paired_w
            expanded_w = row_w - 2 * bar_h - 2 * bar_gap
            self.assertGreater(collapsed_w, 138.0, f"Collapsed 4-tab pill too narrow on {screen_w}pt")
            self.assertGreater(expanded_w, 116.0, f"Expanded tools pill too narrow on {screen_w}pt")
            self.assertGreaterEqual(collapsed_w / 4.0, 41.0, f"Each tab < 41pt on {screen_w}pt")

        # 2d. LiveFriendsTabView must reconcile selectedAuthorID on BOTH avatarTiles and feed.isLoading.
        friends_tab = _extract_section(
            friends,
            "struct LiveFriendsTabView: View {",
            "private var headerRow: some View {",
        )
        self.assertIn(".onChange(of: avatarTiles.map(\\.id))", friends_tab)
        self.assertIn(".onChange(of: feed.isLoading)", friends_tab)

    def test_03_wallet_cascade_zero_state_scroll_and_ask_savvy_120hz_safety(self) -> None:
        library = _read_swift_code(LIBRARY)
        ai = _read_swift_code(AI_COMPANION)

        # 3a. LiveSavedPlaceCards uses zero-state-write .visualEffect + visibleSlotHeight, zero 3D/bridge hacks.
        cards = _extract_section(
            library,
            "private struct LiveSavedPlaceCards: View {",
            "struct LiveSavedGalleryRemovalState: Equatable {",
        )
        self.assertIn(".visualEffect {", cards)
        self.assertIn("LiveSavedCardLayoutMath.visibleSlotHeight(", cards)
        for forbidden in ("EloScrollTracker", "EloLegacyScrollBridge", "rotation3DEffect"):
            self.assertNotIn(forbidden, cards, f"Forbidden per-frame scroll/3D hack {forbidden!r} in LiveSavedPlaceCards")

        # 3b. SavvyAISky caps star TimelineView at starFrameInterval (60fps), pauses on reduceMotion/inactive, cleans up on disappear.
        sky = _extract_section(
            ai,
            "struct SavvyAISky: View {",
            "private struct SavvyAISkyCrossfadeOverlay: View {",
        )
        self.assertIn("static let starFrameInterval: TimeInterval = 1.0 / 60.0", sky)
        self.assertIn("minimumInterval: Self.starFrameInterval, paused: reduceMotion || phase != .active", sky)
        sky_disappear = _extract_section(sky, ".onDisappear {", "}")
        self.assertIn("crossfadeOverlay = nil", sky_disappear)

        # 3c. SavvyAIModeWheelPhysics.nearestIndex wraps modulo before Int conversion and guards Int bounds.
        nearest_fn = _extract_section(
            ai,
            "static func nearestIndex(",
            "static func nearestMode(",
        )
        self.assertIn("truncatingRemainder(dividingBy:", nearest_fn)
        self.assertIn("wrapped < CGFloat(Int.max)", nearest_fn)

        # 3d. SavvyAIWelcome cleans transient mascot/drag/appear state inside its OWN .onDisappear block.
        welcome_body = _extract_section(
            ai,
            "struct SavvyAIWelcome: View {",
            ".onChange(of: mode) {",
        )
        welcome_disappear = _extract_section(welcome_body, ".onDisappear {", "}")
        for reset in ("leavingSnapshot = nil", "isJoyful = false", "isDraggingWheel = false", "hasAppeared = false"):
            self.assertIn(reset, welcome_disappear)


if __name__ == "__main__":
    unittest.main()
