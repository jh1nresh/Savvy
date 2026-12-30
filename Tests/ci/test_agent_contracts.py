#!/usr/bin/env python3
"""Executable contract lints replacing prose rules from AGENTS.md and DESIGN*.md."""

import plistlib
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_swiftui_api_contracts import strip_swift_comments

ROOT = Path(__file__).resolve().parents[2]

RETIRED_LEGACY_VIEWS = (
    "SaveDoodleHomeView",
    "SaveDoodleMapView",
    "SaveHomeView",
    "SaveOriginView",
    "SavePlanView",
    "SaveKraftStampFaceView",
    "SaveAtlasProductionBridge",
    "LanguageSettingsView",
    "liftedPostcardHeader",
    "reviewPostcardHeader",
    "SavedMapDetailDrawerContent",
    "AtlasPostcardDrawerBackground",
    "PostcardDetailPaper",
    "SavedPostcardPhoto",
    "SaveVisitIntentChooser",
    "CategoryPill",
    "PlaceBasicInfoPanel",
    "PlaceDetailActionLabel",
    "SaveInkType",
    "SaveInkPalette",
    "SaveMemoryDebugView",
    "SharedPostsStore",
    "TripKMLExportService",
    "EvidenceLinkList",
)


def _strip_swift_preview_blocks(text: str) -> str:
    """Remove top-level `#Preview ... { ... }` blocks while preserving all shipping Swift code."""
    out = []
    i = 0
    n = len(text)
    preview_re = re.compile(r"(?m)^[ \t]*#Preview\b")
    while i < n:
        match = preview_re.search(text, i)
        if not match:
            out.append(text[i:])
            break
        out.append(text[i : match.start()])
        brace_idx = text.find("{", match.end())
        if brace_idx == -1:
            out.append(text[match.start() :])
            break
        depth = 0
        j = brace_idx
        in_str = False
        escaped = False
        while j < n:
            ch = text[j]
            if in_str:
                if escaped:
                    escaped = False
                elif ch == "\\":
                    escaped = True
                elif ch == '"':
                    in_str = False
            else:
                if ch == '"':
                    in_str = True
                elif ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        j += 1
                        break
            j += 1
        i = j
    return "".join(out)


def _strip_swift_comments(text: str) -> str:
    """Strip Swift line (`//`) and nested block (`/* ... */`) comments while preserving string literals."""
    return strip_swift_comments(text, blank_string_contents=False)


def _shipping_swift_code(text: str) -> str:
    return _strip_swift_comments(_strip_swift_preview_blocks(text))


ROUNDED_FONT_RE = re.compile(r"\bdesign\s*:\s*\.rounded\b")
ROUNDED_FONT_GRANDFATHERED = frozenset({
    # Legacy fallback glyph symbols in LiveBusinessPhoto (no new rounded fonts permitted anywhere else).
    "Prototypes/DatePlanDemo/Main/LiveBusinessPhoto.swift",
    # UI-test-only legacy paywall harness.
    "SAV-E/Views/Profile/SaveProPaywallView.swift",
})


def find_rounded_font_violations(sources: dict[str, str]) -> list[str]:
    violations: list[str] = []
    for rel, text in sorted(sources.items()):
        if rel in ROUNDED_FONT_GRANDFATHERED:
            continue
        if ROUNDED_FONT_RE.search(_shipping_swift_code(text)):
            violations.append(rel)
    return violations


LEGACY_ATLAS_RE = re.compile(r"\b(?:SaveAtlasPalette|SaveAtlasType)\b")
LEGACY_ATLAS_GRANDFATHERED = frozenset({
    # Legacy Atlas palette/typography definitions and shared modifiers (until full retirement).
    "SAV-E/Extensions/Color+Theme.swift",
    # Remaining legacy/debug/test-harness views — shrink this allowlist over time, never add to it.
    "SAV-E/Testing/GooglePlacesPhotoAttributionEvidenceView.swift",
    "SAV-E/Views/Detail/PlaceDetailComponents.swift",
    "SAV-E/Views/Drawer/Components/SaveSearchResultsComponent.swift",
    "SAV-E/Views/Profile/SaveProPaywallView.swift",
    "SAV-E/Views/Shared/RelatedPlaceSourcesPanel.swift",
    "SAV-E/Views/Shared/SaveDisplayTitle.swift",
    "SAV-E/Views/Shared/SavvyBrandMark.swift",
})


def find_legacy_atlas_violations(sources: dict[str, str]) -> list[str]:
    """Enforce repo-wide Legacy Atlas ratchet: forbid SaveAtlasPalette/SaveAtlasType outside grandfathered files."""
    violations: list[str] = []
    for rel, text in sorted(sources.items()):
        if rel in LEGACY_ATLAS_GRANDFATHERED:
            continue
        hits = sorted(set(LEGACY_ATLAS_RE.findall(_shipping_swift_code(text))))
        if hits:
            violations.append(f"{rel}: {hits}")
    return violations


BANNED_UI_STRING_PATTERNS = (
    ("sparkles emoji", re.compile(r'"[^"\n]*✨[^"\n]*"')),
    ("leaked Source URL: label", re.compile(r'"Source URL:[^"\n]*"')),
    ("leaked Venue name: label", re.compile(r'"Venue name:[^"\n]*"')),
    ("leaked Highlight: label", re.compile(r'"Highlight:[^"\n]*"')),
)


def find_banned_ui_copy_violations(sources: dict[str, str]) -> list[str]:
    violations: list[str] = []
    for rel, text in sorted(sources.items()):
        code = _shipping_swift_code(text)
        hits = [label for label, pat in BANNED_UI_STRING_PATTERNS if pat.search(code)]
        if hits:
            violations.append(f"{rel}: {hits}")
    return violations


CLIP_GOOGLE_URL_RE = re.compile(
    r"https?://(?:maps\.googleapis\.com|lh3\.googleusercontent\.com|places\.googleapis\.com)\b",
    re.IGNORECASE,
)
CLIP_MUTATING_HTTP_RE = re.compile(r'\.httpMethod\s*=\s*"(POST|PUT|PATCH|DELETE)"')
CLIP_FORBIDDEN_WRITE_ENDPOINT_RE = re.compile(
    r'"[^"\n]*(?:/places|/trips|/lists|/auth|clip-apple-session)[^"\n]*"'
)


def find_app_clip_boundary_violations(sources: dict[str, str]) -> list[str]:
    """Enforce SAV-EClip hard boundaries: no Privy auth, no place-mutation HTTP writes, no Google photo URLs."""
    violations: list[str] = []
    for rel, text in sorted(sources.items()):
        code = _shipping_swift_code(text)
        if re.search(r"\bPrivyAuthService\b", code):
            violations.append(f"{rel}: references PrivyAuthService")
        if CLIP_GOOGLE_URL_RE.search(code):
            violations.append(f"{rel}: contains hardcoded Google photo/API URL")
        for match in CLIP_MUTATING_HTTP_RE.finditer(code):
            method = match.group(1)
            # Only read-only App Clip telemetry POST to /v0/shared-place-links/<id>/events in SharedTripData is allowed.
            if method != "POST":
                violations.append(f"{rel}: forbidden HTTP {method}")
                continue
            window_start = max(0, match.start() - 600)
            window_end = min(len(code), match.end() + 200)
            context = code[window_start:window_end]
            is_allowed_telemetry = (
                rel == "SAV-EClip/SharedTripData.swift"
                and "/v0/shared-place-links/" in context
                and "/events" in context
                and not CLIP_FORBIDDEN_WRITE_ENDPOINT_RE.search(context)
            )
            if not is_allowed_telemetry:
                violations.append(f"{rel}: forbidden HTTP POST outside App Clip event telemetry")
    return violations


PRO_TIER_GRANT_RE = re.compile(
    r"(?:\bSaveProTier\.pro\b|(?<![=!<>])=\s*\.pro\b|\breturn\s+\.pro\b)"
)
AUTHORIZED_PRO_TIER_FILES = frozenset({
    "SAV-E/Services/SaveEntitlementStore.swift",
    "SAV-E/Services/SaveStoreKitService.swift",
    "SAV-E/Views/Paywall/SavvyPaywallModels.swift",
    "SAV-EShared/SAVEProAccessPolicy.swift",
})


def find_client_pro_grant_violations(sources: dict[str, str]) -> list[str]:
    """Ensure SaveProTier.pro is never granted client-side outside authorized entitlement/StoreKit sync files."""
    violations: list[str] = []
    for rel, text in sorted(sources.items()):
        if rel in AUTHORIZED_PRO_TIER_FILES:
            continue
        if PRO_TIER_GRANT_RE.search(_shipping_swift_code(text)):
            violations.append(rel)
    return violations


APP_CLIP_UNCOMPRESSED_BUDGET_BYTES = 15 * 1024 * 1024


def check_app_clip_budget_bytes(
    shipped_bytes: int,
    threshold_bytes: int = APP_CLIP_UNCOMPRESSED_BUDGET_BYTES,
) -> list[str]:
    if shipped_bytes >= threshold_bytes:
        return [
            f"App Clip shipped source assets ({shipped_bytes:,} B) exceed/meet 15 MB budget ({threshold_bytes:,} B)"
        ]
    return []


class AgentContractLintTests(unittest.TestCase):
    def test_share_extension_owns_a_single_consent_surface(self):
        directory = ROOT / "SAV-EShareExtension"
        extension = plistlib.loads((directory / "Info.plist").read_bytes())["NSExtension"]
        self.assertEqual(extension["NSExtensionPointIdentifier"], "com.apple.share-services")
        self.assertIs(extension["NSExtensionAttributes"].get("NSExtensionShareWantsFullScreenPresentation"), True)
        source = (directory / "ShareViewController.swift").read_text()
        self.assertNotIn("hostViewController?.preferredContentSize", source)
        self.assertNotIn(".sheet(isPresented: $requiresAIConsent)", source)

    def test_no_hardcoded_pro_price_in_production_swift(self):
        scan_roots = [
            ROOT / "SAV-E",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShared",
            ROOT / "Prototypes/DatePlanDemo/Main",
        ]
        violations = []
        for base in scan_roots:
            if not base.exists():
                continue
            for path in base.rglob("*.swift"):
                if "Legacy" in path.parts:
                    continue
                text = path.read_text(encoding="utf-8", errors="ignore")
                if re.search(r'\$6\.99|\b6\.99\b', text):
                    violations.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(
            violations,
            [],
            f"Hardcoded $6.99 price violates StoreKit localization rule: {violations}",
        )

    def test_no_wrong_app_group_identifier(self):
        scan_roots = [
            ROOT / "SAV-E",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
            ROOT / "SAV-EShared",
            ROOT / "project.yml",
        ]
        violations = []
        for item in scan_roots:
            files = [item] if item.is_file() else list(item.rglob("*"))
            for path in files:
                if not path.is_file() or path.suffix not in (".swift", ".plist", ".entitlements", ".yml"):
                    continue
                if "group.com.wanderly.app.shared" in path.read_text(encoding="utf-8", errors="ignore"):
                    violations.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(
            violations,
            [],
            f"Forbidden App Group group.com.wanderly.app.shared found in: {violations}",
        )

    def test_app_clip_mapkit_uses_muted_emphasis_and_owned_photos(self):
        clip_dir = ROOT / "SAV-EClip"
        mapkit_files: dict[str, str] = {}
        for path in sorted(clip_dir.rglob("*.swift")):
            text = path.read_text(encoding="utf-8", errors="ignore")
            code = _shipping_swift_code(text)
            if re.search(r"^\s*import\s+MapKit\b", code, re.MULTILINE):
                mapkit_files[path.relative_to(ROOT).as_posix()] = code

        def check_clip_mapkit_contracts(files: dict[str, str]) -> list[str]:
            errors: list[str] = []
            for rel, code in sorted(files.items()):
                if "emphasisStyle: .muted" not in code or "MKStandardMapConfiguration" not in code:
                    errors.append(f"{rel}: MapKit surface must use MKStandardMapConfiguration(..., emphasisStyle: .muted)")
                if "mapStyle(.standard)" in code:
                    errors.append(f"{rel}: must not use unmuted mapStyle(.standard)")
                if "ClipOwnedPhotoPolicy" not in code:
                    errors.append(f"{rel}: MapKit surface must route remote photos strictly through ClipOwnedPhotoPolicy")
                if re.search(r"(?:maps|places)\.googleapis\.com|GooglePlacesService", code):
                    errors.append(f"{rel}: must never render Google Places photos on MapKit pins")
            return errors

        self.assertTrue(mapkit_files, "Expected SAV-EClip MapKit stage in SAV-EClip")
        self.assertEqual(
            check_clip_mapkit_contracts(mapkit_files),
            [],
            "SAV-EClip MapKit stage violated muted emphasis or owned-photo boundaries",
        )
        # Negative proof: removing emphasisStyle: .muted or referencing GooglePlacesService fails.
        sample_rel, sample_code = next(iter(mapkit_files.items()))
        self.assertTrue(
            check_clip_mapkit_contracts({sample_rel: sample_code.replace("emphasisStyle: .muted", "emphasisStyle: .default")})
        )
        self.assertTrue(
            check_clip_mapkit_contracts({sample_rel: sample_code + "\n// Google\nlet g = GooglePlacesService.self"})
        )

    def test_app_clip_does_not_bundle_full_iansui_subset(self):
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        clip_idx = project_yml.find("  SAVEClip:")
        self.assertGreater(clip_idx, -1, "SAVEClip target not found in project.yml")
        next_target = re.search(r"\n  [A-Za-z0-9_-]+:\n", project_yml[clip_idx + 12 :])
        clip_section = (
            project_yml[clip_idx : clip_idx + 12 + next_target.start()]
            if next_target
            else project_yml[clip_idx:]
        )
        self.assertNotIn(
            "Iansui-SavvySubset.ttf",
            clip_section,
            "SAVEClip must ship Iansui-ClipTitles.ttf only, never Iansui-SavvySubset.ttf",
        )
        self.assertIn("Iansui-ClipTitles.ttf", clip_section)

    def test_ink_notebook_does_not_instantiate_retired_legacy_views(self):
        scan_roots = [
            ROOT / "SAV-E/Services/SaveInkLegacyStorage.swift",
            ROOT / "SAV-E/Views/Drawer",
            ROOT / "Prototypes/DatePlanDemo/Main",
            ROOT / "SAV-E/Views/Profile",
            ROOT / "SAV-E/App/SaveApp.swift",
            ROOT / "SAV-E/App/ContentView.swift",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
        ]
        violations = []
        pattern = re.compile(r"\b(" + "|".join(RETIRED_LEGACY_VIEWS) + r")\b")
        for item in scan_roots:
            if not item.exists():
                continue
            files = [item] if item.is_file() else list(item.rglob("*.swift"))
            for path in files:
                if "Legacy" in path.parts:
                    continue
                text = path.read_text(encoding="utf-8", errors="ignore")
                hits = sorted(set(pattern.findall(text)))
                if hits:
                    violations.append(f"{path.relative_to(ROOT).as_posix()}: {hits}")
        self.assertEqual(
            violations,
            [],
            f"Shipping surfaces reference retired legacy views: {violations}",
        )

    def test_no_legacy_doodle_paywall_in_user_surfaces(self):
        scan_roots = [
            ROOT / "SAV-E/Views/Profile",
            ROOT / "Prototypes/DatePlanDemo/Main",
            ROOT / "SAV-E/App/SaveApp.swift",
        ]
        violations = []
        pattern = re.compile(r"\bSaveProPaywallView\b")
        for item in scan_roots:
            if not item.exists():
                continue
            files = [item] if item.is_file() else list(item.rglob("*.swift"))
            for path in files:
                # SaveProPaywallView.swift defines the UI-test-only paywall harness
                # exercised by ContentView.swift's #if DEBUG --uitest-show-paywall rail.
                if path.name == "SaveProPaywallView.swift" or "Legacy" in path.parts:
                    continue
                text = path.read_text(encoding="utf-8", errors="ignore")
                if pattern.search(text):
                    violations.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(
            violations,
            [],
            f"Legacy SaveProPaywallView must not be used in user-facing surfaces: {violations}",
        )

    def test_no_legacy_cream_coral_tokens_in_edits_surfaces(self):
        scan_roots = [
            ROOT / "Prototypes/DatePlanDemo/Main",
            ROOT / "SAV-E/Views/Profile",
            ROOT / "SAV-E/Views/Paywall",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
        ]
        token_re = re.compile(r"(?:\bColor)?\.save(?:Cream|Coral|Honey|Paper)\b")
        violations = []
        for base in scan_roots:
            if not base.exists():
                continue
            for path in base.rglob("*.swift"):
                if "Legacy" in path.parts:
                    continue
                text = path.read_text(encoding="utf-8", errors="ignore")
                hits = sorted(set(token_re.findall(text)))
                if hits:
                    violations.append(f"{path.relative_to(ROOT).as_posix()}: {hits}")

        content_view = ROOT / "SAV-E/App/ContentView.swift"
        if content_view.exists():
            cv_text = content_view.read_text(encoding="utf-8", errors="ignore")
            fsr_match = re.search(
                r"struct FriendShareReceiptView\b[\s\S]*?(?=\n(?:struct|enum|extension|private struct|fileprivate struct|// MARK:)|\Z)",
                cv_text,
            )
            self.assertIsNotNone(fsr_match, "FriendShareReceiptView must exist in SAV-E/App/ContentView.swift")
            fsr_hits = sorted(set(token_re.findall(fsr_match.group(0))))
            if fsr_hits:
                violations.append(f"SAV-E/App/ContentView.swift (FriendShareReceiptView): {fsr_hits}")

        self.assertEqual(
            violations,
            [],
            f"Legacy cream/coral/honey/paper tokens found in Edits surfaces: {violations}",
        )

    def test_no_purple_brand_tint_in_launch_share_or_paywall(self):
        targets = [
            ROOT / "SAV-E/App/SaveApp.swift",
            ROOT / "SAV-EShareExtension/ShareViewController.swift",
            ROOT / "SAV-EActionExtension/ActionViewController.swift",
            ROOT / "SAV-E/Views/Paywall/SavvyPaywallComponents.swift",
        ]
        violations = []
        pattern = re.compile(r"\bSaveBrandUI\.brand\b")
        for path in targets:
            self.assertTrue(path.exists(), f"Expected target missing: {path.relative_to(ROOT).as_posix()}")
            if pattern.search(path.read_text(encoding="utf-8", errors="ignore")):
                violations.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(
            violations,
            [],
            f"Legacy purple SaveBrandUI.brand found in monochrome launch/share/paywall surfaces: {violations}",
        )

    def test_no_dark_color_scheme_lock_in_shipping_views(self):
        scan_roots = [
            ROOT / "SAV-E",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
            ROOT / "Prototypes/DatePlanDemo/Main",
        ]
        dark_re = re.compile(r"\.preferredColorScheme\(\s*\.dark\s*\)")
        violations = []
        for base in scan_roots:
            if not base.exists():
                continue
            for path in base.rglob("*.swift"):
                if "Legacy" in path.parts or "Tests" in path.parts:
                    continue
                stripped = _strip_swift_preview_blocks(path.read_text(encoding="utf-8", errors="ignore"))
                if dark_re.search(stripped):
                    violations.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(
            violations,
            [],
            f"Shipping Swift views must not lock .preferredColorScheme(.dark): {violations}",
        )

    def test_no_wrong_stack_react_native_skills(self):
        forbidden_tokens = ("react-native-reanimated", "@shopify/flash-list", "expo-router")
        violations = []
        for skill_root in (ROOT / ".agents/skills", ROOT / ".cursor/skills"):
            if not skill_root.exists():
                continue
            for path in skill_root.rglob("*.md"):
                text = path.read_text(encoding="utf-8", errors="ignore")
                hits = [tok for tok in forbidden_tokens if tok in text]
                if hits:
                    violations.append(f"{path.relative_to(ROOT).as_posix()}: {hits}")
        self.assertEqual(
            violations,
            [],
            f"Wrong-stack React Native/Expo skill found in native iOS repo: {violations}",
        )

    def test_agents_docs_have_no_personal_paths_or_broken_file_links(self):
        personal_path_re = re.compile(r"(?:~/|/Users/)")
        file_ref_re = re.compile(r"`((?:SAV-E|SAV-EClip|SAV-EShareExtension|SAV-EShared|Prototypes|backend|scripts|Tests|DESIGN|docs|src)/[A-Za-z0-9_./-]+\.[A-Za-z0-9]+)`")
        violations = []
        for path in sorted(ROOT.rglob("AGENTS.md")):
            if any(x in path.parts for x in (".git", "node_modules", ".build")):
                continue
            rel = path.relative_to(ROOT).as_posix()
            text = path.read_text(encoding="utf-8")
            if personal_path_re.search(text):
                violations.append(f"{rel}: contains personal machine path (~/ or /Users/)")
            base_dir = path.parent
            for match in file_ref_re.finditer(text):
                target = match.group(1)
                if not (base_dir / target).exists() and not (ROOT / target).exists():
                    violations.append(f"{rel}: broken path reference `{target}`")
        self.assertEqual(violations, [], f"AGENTS.md hygiene violations: {violations}")

    def test_settings_ear_has_no_duplicate_account_rows(self):
        path = ROOT / "Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"
        text = path.read_text(encoding="utf-8")
        match = re.search(
            r"struct LiveTopRightSettingsEar\b[\s\S]*?(?=\n(?:struct|private struct|fileprivate struct|extension)\b|\Z)",
            text,
        )
        self.assertIsNotNone(match, "LiveTopRightSettingsEar not found")
        ear = match.group(0)
        self.assertEqual(
            ear.count("collapseAndRun(onOpenAccount)"),
            1,
            "LiveTopRightSettingsEar must only map one row to onOpenAccount (no duplicate Profile/Vault/Account rows)",
        )
        self.assertIn("live.settingsEar.signOut", ear)
        self.assertNotIn("live.settingsEar.vault", ear)
        self.assertNotIn("live.settingsEar.account", ear)

    def test_saved_detail_and_signout_overlay_invariants(self):
        root = (ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift").read_text(encoding="utf-8")
        self.assertIn("guard pin.origin != .publicPost, let owned else { return pin }", root)
        self.assertIn("var current = LiveMapPlace.savedDetail(owned)", root)
        self.assertGreaterEqual(
            root.count("showSignOutConfirmation = false"),
            4,
            "showSignOutConfirmation must be cleared on cancel, confirm, tab switch, settings-ear open, and suspend",
        )

    def test_readme_matches_non_trip_planning_product_boundary(self):
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertNotRegex(
            readme,
            re.compile(r"trip planning|→\s*Plan\b", re.IGNORECASE),
            "README.md contradicts non-trip-planning product boundary",
        )

    def test_backend_agents_has_no_stale_node18_workaround(self):
        backend_agents = ROOT / "backend/AGENTS.md"
        if backend_agents.exists():
            text = backend_agents.read_text(encoding="utf-8")
            self.assertNotIn(
                "Node 18",
                text,
                "backend/AGENTS.md contains stale Node 18 note conflicting with package.json engines >= 20",
            )

    def test_location_starter_bundle_and_checkins_contracts(self):
        library = (ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift").read_text(encoding="utf-8")
        self.assertNotIn(
            "Import Taipei & Shanghai starter pack",
            library,
            "Empty-state starter pack CTA must be location-aware, not hardcoded to Taipei & Shanghai",
        )
        sheet_start = library.find("struct LiveStarterBundleSheet")
        self.assertGreater(sheet_start, -1, "LiveStarterBundleSheet must exist in LivePlanningLibrary.swift")
        sheet_body = library[sheet_start : sheet_start + 14_000]
        self.assertNotIn(
            "design: .rounded",
            sheet_body,
            "LiveStarterBundleSheet must obey DESIGN.md SF Pro Everywhere rule (no SF Rounded)",
        )
        self.assertNotIn(
            "SaveBrandUI",
            sheet_body,
            "LiveStarterBundleSheet must use monochrome EditsPalette, never legacy SaveBrandUI",
        )

        mosey = (ROOT / "Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift").read_text(encoding="utf-8")
        self.assertNotIn('"Your walk"', mosey, "Confusing 'Your walk' header must stay replaced by 'Check-ins'")
        self.assertNotIn('"Start your walk"', mosey, "Confusing 'Start your walk' CTA must stay replaced")

    def test_design_md_does_not_hardcode_drifted_free_limit(self):
        design_path = ROOT / "DESIGN.md"
        if not design_path.exists():
            return
        design = design_path.read_text(encoding="utf-8")
        self.assertIn("SAVEProAccessPolicy.freeSavedPlaceLimit", design)
        self.assertNotIn(
            "**500** confirmed places",
            design,
            "DESIGN.md must not hardcode a drifted free place limit; SAVEProAccessPolicy.freeSavedPlaceLimit is the single source of truth",
        )

    def test_no_retired_notebook_term_in_edits_surfaces(self):
        edits_dir = ROOT / "Prototypes/DatePlanDemo/Main"
        for swift_file in sorted(edits_dir.glob("*.swift")):
            text = swift_file.read_text(encoding="utf-8")
            self.assertNotIn(
                "手帳",
                text,
                f"Retired term '手帳' leaked into active Build 253 surface {swift_file.name}",
            )

    def test_ci_workflow_has_no_dead_branches_and_builds_ios_once(self):
        workflows = sorted(p.name for p in (ROOT / ".github/workflows").glob("*.yml"))
        self.assertEqual(workflows, ["ci.yml"], "CI must stay consolidated in a single ci.yml workflow")
        ci_text = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        for dead_branch in (
            "cursor/tile-town-product-lock-4894",
            "cursor/doodle-v1-home-eef3",
            "codex/share-analysis-recovery",
            "codex/p0-provider-status",
            "codex/p1-share-keep-working",
            "codex/p1-analysis-cost-efficiency",
        ):
            self.assertNotIn(dead_branch, ci_text, f"Stale branch trigger {dead_branch} must stay removed")
        self.assertIn("types: [opened, synchronize, reopened, ready_for_review]", ci_text)
        self.assertEqual(ci_text.count("build-for-testing"), 1, "CI must compile iOS exactly once per run")
        self.assertIn("test-without-building", ci_text)
        self.assertIn("LivePlanningReviewUITests", (ROOT / "scripts/select-ios-tests.py").read_text(encoding="utf-8"))
        self.assertIn("SAVEOnboardingCarouselTests", (ROOT / "scripts/select-ios-tests.py").read_text(encoding="utf-8"))
        live_ui_first_line = (
            ROOT / "Tests/SAVEUITests/LivePlanningReviewUITests.swift"
        ).read_text(encoding="utf-8").splitlines()[0]
        self.assertNotIn(
            "SAVVY_MAIN_APP",
            live_ui_first_line,
            "SAVEUITests does not define SAVVY_MAIN_APP; guarding LivePlanningReviewUITests behind it compiles zero tests",
        )
        self.assertNotIn(
            "SAVVY_DATE_PLAN_PHONE_PREVIEW",
            live_ui_first_line,
            "SAVEUITests does not define SAVVY_DATE_PLAN_PHONE_PREVIEW; guarding LivePlanningReviewUITests behind it compiles zero tests",
        )

    def test_ui_test_execution_time_allowances_have_ci_headroom(self):
        ci_text = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        default_match = re.search(r"-default-test-execution-time-allowance\s+(\d+)", ci_text)
        max_match = re.search(r"-maximum-test-execution-time-allowance\s+(\d+)", ci_text)
        self.assertIsNotNone(default_match, "ci.yml must configure -default-test-execution-time-allowance")
        self.assertIsNotNone(max_match, "ci.yml must configure -maximum-test-execution-time-allowance")
        default_allowance = int(default_match.group(1))
        max_allowance = int(max_match.group(1))
        self.assertGreaterEqual(
            default_allowance,
            180,
            "UI test default executionTimeAllowance must exceed SAVEUITestCase.launchTimeout (120s) for throttled macOS CI runners",
        )
        self.assertGreaterEqual(max_allowance, 300)
        self.assertLessEqual(default_allowance, max_allowance)
        self.assertIn("-retry-tests-on-failure", ci_text, "UI test step must retry single-test simulator quiescence flakes once")
        self.assertIn("-test-iterations 2", ci_text, "UI test retry must stay bounded to 2 total iterations")
        self.assertIn("-test-repetition-relaunch-enabled YES", ci_text)

        violations = []
        for swift_file in sorted((ROOT / "Tests/SAVEUITests").rglob("*.swift")):
            code = strip_swift_comments(swift_file.read_text(encoding="utf-8"))
            for match in re.finditer(r"\bexecutionTimeAllowance\s*=\s*(\d+(?:\.\d+)?)", code):
                value = float(match.group(1))
                if value < default_allowance or value > max_allowance:
                    violations.append(f"{swift_file.relative_to(ROOT)}: executionTimeAllowance = {match.group(1)}")
        self.assertEqual(
            violations,
            [],
            f"SAVEUITests executionTimeAllowance overrides must stay within CI [{default_allowance}s, {max_allowance}s]: {violations}",
        )

    def test_look_around_scene_request_uses_sendable_cancel_wrapper(self):
        photo = (ROOT / "Prototypes/DatePlanDemo/Main/LiveBusinessPhoto.swift").read_text(encoding="utf-8")
        self.assertIn("CancellableSceneRequest", photo)
        self.assertNotIn(
            "let request = MKLookAroundSceneRequest(coordinate: coordinate)",
            photo,
            "Raw MKLookAroundSceneRequest captured in @Sendable onCancel fails Swift 6 compilation on Xcode 26.6",
        )

    def test_privacy_manifests_and_legal_links_contracts(self):
        official_data_types = {
            "NSPrivacyCollectedDataTypeEmailAddress",
            "NSPrivacyCollectedDataTypeUserID",
            "NSPrivacyCollectedDataTypePreciseLocation",
            "NSPrivacyCollectedDataTypeOtherUserContent",
            "NSPrivacyCollectedDataTypeProductInteraction",
            "NSPrivacyCollectedDataTypePhotosorVideos",
            "NSPrivacyCollectedDataTypeAudioData",
        }
        official_purposes = {
            "NSPrivacyCollectedDataTypePurposeAppFunctionality",
            "NSPrivacyCollectedDataTypePurposeAnalytics",
        }
        manifest_paths = (
            ROOT / "SAV-E/Resources/PrivacyInfo.xcprivacy",
            ROOT / "SAV-EShareExtension/PrivacyInfo.xcprivacy",
            ROOT / "SAV-EActionExtension/PrivacyInfo.xcprivacy",
            ROOT / "SAV-EClip/PrivacyInfo.xcprivacy",
        )
        loaded = {}
        for path in manifest_paths:
            plist = plistlib.loads(path.read_bytes())
            self.assertIs(plist.get("NSPrivacyTracking"), False, f"{path} must keep NSPrivacyTracking = false")
            self.assertEqual(plist.get("NSPrivacyTrackingDomains"), [], f"{path} must keep empty tracking domains")
            entries = plist.get("NSPrivacyCollectedDataTypes", [])
            for item in entries:
                dtype = item["NSPrivacyCollectedDataType"]
                self.assertIn(dtype, official_data_types, f"{path} uses unknown/misspelled Apple key: {dtype}")
                self.assertIs(item["NSPrivacyCollectedDataTypeTracking"], False, f"{path}:{dtype} must never track")
                purposes = item.get("NSPrivacyCollectedDataTypePurposes", [])
                self.assertTrue(purposes, f"{path}:{dtype} must declare at least one purpose")
                for purpose in purposes:
                    self.assertIn(purpose, official_purposes, f"{path}:{dtype} unknown purpose: {purpose}")
            loaded[path.relative_to(ROOT).as_posix()] = {
                item["NSPrivacyCollectedDataType"]: item for item in entries
            }

        main_by_type = loaded["SAV-E/Resources/PrivacyInfo.xcprivacy"]
        self.assertIn("NSPrivacyCollectedDataTypeProductInteraction", main_by_type)
        self.assertIs(main_by_type["NSPrivacyCollectedDataTypeProductInteraction"]["NSPrivacyCollectedDataTypeLinked"], False)
        self.assertEqual(
            main_by_type["NSPrivacyCollectedDataTypeProductInteraction"]["NSPrivacyCollectedDataTypePurposes"],
            ["NSPrivacyCollectedDataTypePurposeAnalytics"],
        )
        self.assertIn("NSPrivacyCollectedDataTypePhotosorVideos", main_by_type)
        self.assertIs(
            main_by_type["NSPrivacyCollectedDataTypePhotosorVideos"]["NSPrivacyCollectedDataTypeLinked"],
            True,
            "Uploaded place photos are stored alongside user_id and must be declared as linked",
        )
        self.assertIn("NSPrivacyCollectedDataTypeAudioData", main_by_type)

        share_by_type = loaded["SAV-EShareExtension/PrivacyInfo.xcprivacy"]
        self.assertIn("NSPrivacyCollectedDataTypePhotosorVideos", share_by_type)

        policy = (ROOT / "SAV-EShared/SAVEProAccessPolicy.swift").read_text(encoding="utf-8")
        self.assertIn('termsURL = "https://savvy.jeezlabs.io/terms"', policy)
        self.assertIn('privacyURL = "https://savvy.jeezlabs.io/privacy"', policy)
        self.assertIn('supportURL = "https://savvy.jeezlabs.io/support"', policy)

        profile = (ROOT / "SAV-E/Views/Profile/ProfileView.swift").read_text(encoding="utf-8")
        for ident in (
            "profile.manageSubscription",
            "profile.support",
            "profile.privacyPolicy",
            "profile.termsOfUse",
            "profile.switchAccount",
        ):
            self.assertIn(f'"{ident}"', profile)

        save_app = (ROOT / "SAV-E/App/SaveApp.swift").read_text(encoding="utf-8")
        self.assertNotIn("SavvyCutoutPhotoSticker", save_app, "Retired circular sticker must stay removed")
        self.assertIn("if isLoading {", save_app, "SignInView loading row must stay conditional to prevent idle gap")
        self.assertIn("SavvyGoogleGMark", save_app)
        self.assertIn("SignInLayoutPolicy.collapsesHeroStage", save_app)
        self.assertNotIn("使用電子信箱登入", save_app, "Inline email entry must not pop out into a separate modal title")
        self.assertIn('.accessibilityIdentifier("signin.legal")', save_app)
        self.assertIn('.accessibilityIdentifier("signin.loading")', save_app)

        stale_privacy = (ROOT / "save-rn/public/privacy/index.html").read_text(encoding="utf-8")
        self.assertIn("https://savvy.jeezlabs.io/privacy", stale_privacy)
        self.assertNotIn("June 25, 2026", stale_privacy)

    def _collect_swift_sources(self, roots: tuple[Path, ...]) -> dict[str, str]:
        sources: dict[str, str] = {}
        for item in roots:
            if not item.exists():
                continue
            files = [item] if item.is_file() else sorted(item.rglob("*.swift"))
            for path in files:
                if "Legacy" in path.parts or "Tests" in path.parts:
                    continue
                sources[path.relative_to(ROOT).as_posix()] = path.read_text(encoding="utf-8", errors="ignore")
        return sources

    def test_sf_pro_everywhere_no_rounded_font_in_active_edits_surfaces(self):
        sources = self._collect_swift_sources((
            ROOT / "SAV-E/App",
            ROOT / "SAV-E/Views/Drawer/SaveMapSearchContent.swift",
            ROOT / "SAV-E/Views/Import/GoogleTakeoutImportView.swift",
            ROOT / "SAV-E/Views/Profile",
            ROOT / "SAV-E/Views/Paywall",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
            ROOT / "SAV-EClip/ClipContentView.swift",
            ROOT / "SAV-EClip/ClipDoodleTheme.swift",
            ROOT / "Prototypes/DatePlanDemo/Main",
        ))
        self.assertEqual(
            find_rounded_font_violations(sources),
            [],
            "Active shipping Edits surfaces must obey SF Pro Everywhere (no design: .rounded)",
        )
        # Negative proof: synthetic violation is caught; comment/#Preview is ignored.
        self.assertEqual(
            find_rounded_font_violations({
                "SAV-E/App/Synthetic.swift": 'Text("Hi").font(.system(size: 16, weight: .bold, design: .rounded))',
                "SAV-E/App/CommentOnly.swift": '// .font(.system(.body, design: .rounded))\n#Preview { Text("x").font(.system(.body, design: .rounded)) }',
            }),
            ["SAV-E/App/Synthetic.swift"],
        )

    def test_no_sparkles_or_leaked_machine_metadata_in_shipping_ui(self):
        sources = self._collect_swift_sources((
            ROOT / "SAV-E/App",
            ROOT / "SAV-E/Views/Paywall",
            ROOT / "SAV-E/Views/Profile",
            ROOT / "SAV-EActionExtension",
            ROOT / "SAV-EClip/ClipContentView.swift",
            ROOT / "Prototypes/DatePlanDemo/Main",
        ))
        self.assertEqual(
            find_banned_ui_copy_violations(sources),
            [],
            "Shipping UI must not contain sparkles emoji (✨) or leaked machine metadata labels",
        )
        # Negative proof: catches real UI string literals while ignoring comments.
        synthetic = find_banned_ui_copy_violations({
            "SAV-E/App/Sparkles.swift": 'Text("✨ Ask Savvy")',
            "SAV-E/App/Leaked.swift": 'Text("Source URL: https://example.com")',
            "SAV-E/App/DocComment.swift": '/// ✨ Source URL: ignored in comment\nText("Clean")',
        })
        self.assertEqual(len(synthetic), 2)
        self.assertTrue(any("SAV-E/App/Sparkles.swift" in v for v in synthetic))
        self.assertTrue(any("SAV-E/App/Leaked.swift" in v for v in synthetic))

    def test_app_clip_hard_boundaries_no_privy_writes_or_google_photo_urls(self):
        sources = self._collect_swift_sources((ROOT / "SAV-EClip",))
        self.assertEqual(
            find_app_clip_boundary_violations(sources),
            [],
            "SAV-EClip violated App Clip privacy/write/auth boundaries",
        )
        # Negative proof: catches Privy reference, mutating HTTP, and hardcoded Google photo URL.
        synthetic = find_app_clip_boundary_violations({
            "SAV-EClip/BadPrivy.swift": "let auth = PrivyAuthService.shared",
            "SAV-EClip/BadWrite.swift": 'var req = URLRequest(url: URL(string: "https://api.example/places")!)\nreq.httpMethod = "POST"',
            "SAV-EClip/BadDelete.swift": 'req.httpMethod = "DELETE"',
            "SAV-EClip/BadPhoto.swift": 'let url = "https://maps.googleapis.com/maps/api/place/photo?photoreference=abc"',
        })
        self.assertEqual(len(synthetic), 4, f"Expected 4 synthetic App Clip violations, got: {synthetic}")

    def test_no_client_side_pro_tier_grant_outside_entitlement_sync(self):
        sources = self._collect_swift_sources((
            ROOT / "SAV-E",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
            ROOT / "Prototypes/DatePlanDemo/Main",
        ))
        self.assertEqual(
            find_client_pro_grant_violations(sources),
            [],
            "SaveProTier.pro must only be granted via server-authoritative entitlement / StoreKit sync",
        )
        # Negative proof: catches unauthorized Pro assignment and ignores authorized file / equality check.
        self.assertEqual(
            find_client_pro_grant_violations({
                "SAV-E/Views/Profile/ProfileView.swift": "var tier: SaveProTier = .pro",
                "SAV-E/ViewModels/MapViewModel.swift": "func unlocked() -> SaveProTier { return .pro }",
                "SAV-E/Views/Profile/SafeCheck.swift": "if currentTier == .pro { print(1) }",
                "SAV-E/Services/SaveEntitlementStore.swift": "confirmedTier = .pro",
            }),
            [
                "SAV-E/ViewModels/MapViewModel.swift",
                "SAV-E/Views/Profile/ProfileView.swift",
            ],
        )

    def test_app_clip_size_inventory_enforces_15mb_budget(self):
        script_path = ROOT / "scripts/appclip-size-inventory.py"
        self.assertTrue(script_path.exists(), "scripts/appclip-size-inventory.py must exist")
        script_text = script_path.read_text(encoding="utf-8")
        self.assertIn("THRESHOLD = 15 * 1024 * 1024", script_text)
        self.assertIn("Iansui-ClipTitles.ttf", script_text)
        self.assertIn("SAV-EClip", script_text)

        def _dir_bytes(path: Path) -> int:
            if path.is_file():
                return path.stat().st_size
            return sum(p.stat().st_size for p in path.rglob("*") if p.is_file())

        shipped = (
            _dir_bytes(ROOT / "SAV-EClip/Assets.xcassets")
            + _dir_bytes(ROOT / "SAV-E/Resources/DisplayFont/Caveat-SemiBold.ttf")
            + _dir_bytes(ROOT / "SAV-E/Resources/DisplayFont/Iansui-ClipTitles.ttf")
        )
        self.assertEqual(check_app_clip_budget_bytes(shipped), [])
        # Negative proof: synthetic 16 MB payload fails the 15 MB ceiling.
        self.assertTrue(check_app_clip_budget_bytes(16 * 1024 * 1024))

    def test_repo_wide_legacy_atlas_ratchet(self):
        sources = self._collect_swift_sources((
            ROOT / "SAV-E",
            ROOT / "Prototypes/DatePlanDemo/Main",
            ROOT / "SAV-EClip",
            ROOT / "SAV-EShareExtension",
            ROOT / "SAV-EActionExtension",
        ))
        for locked in (
            "SAV-E/Views/Drawer/SaveMapSearchContent.swift",
            "SAV-E/App/ContentView.swift",
            "SAV-E/Views/Import/GoogleTakeoutImportView.swift",
        ):
            self.assertNotIn(
                locked,
                LEGACY_ATLAS_GRANDFATHERED,
                f"{locked} is permanently locked off legacy Atlas and must never be grandfathered",
            )
            self.assertIn(locked, sources, f"Expected locked shipping Swift file missing: {locked}")

        self.assertEqual(
            find_legacy_atlas_violations(sources),
            [],
            "New or migrated shipping Swift surfaces must use Pure Edits Monochrome Light + SF Pro, not legacy SaveAtlasPalette/SaveAtlasType",
        )
        stale_grandfathered = sorted(
            rel
            for rel in LEGACY_ATLAS_GRANDFATHERED
            if rel not in sources or not LEGACY_ATLAS_RE.search(_shipping_swift_code(sources[rel]))
        )
        self.assertEqual(
            stale_grandfathered,
            [],
            f"Remove already-clean or deleted files from LEGACY_ATLAS_GRANDFATHERED to tighten the ratchet: {stale_grandfathered}",
        )
        # Negative proof: synthetic SaveAtlasPalette and SaveAtlasType violations are caught;
        # comments and #Preview blocks are ignored.
        self.assertEqual(
            find_legacy_atlas_violations({
                "SAV-E/Views/Drawer/SyntheticPalette.swift": "let bg = SaveAtlasPalette.paper",
                "SAV-E/Views/Import/SyntheticType.swift": "let font = SaveAtlasType.body(14)",
                "SAV-E/App/CommentAndPreviewOnly.swift": (
                    "// SaveAtlasPalette.ink\n"
                    "/* SaveAtlasType.strong(12) */\n"
                    '#Preview { Text("x").foregroundStyle(SaveAtlasPalette.ink).font(SaveAtlasType.body(12)) }\n'
                ),
            }),
            [
                "SAV-E/Views/Drawer/SyntheticPalette.swift: ['SaveAtlasPalette']",
                "SAV-E/Views/Import/SyntheticType.swift: ['SaveAtlasType']",
            ],
        )

    def test_map_editorial_visual_and_heat_zone_default_contracts(self):
        map_surface = (ROOT / "Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift").read_text(encoding="utf-8")
        map_place = (ROOT / "Prototypes/DatePlanDemo/Main/LiveMapPlace.swift").read_text(encoding="utf-8")
        map_root = (ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift").read_text(encoding="utf-8")
        map_library = (ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift").read_text(encoding="utf-8")

        def check_map_visual_contracts(surface_src: str, place_src: str, root_src: str, library_src: str) -> list[str]:
            errors: list[str] = []
            if "preferredEmphasisStyle: MKStandardMapConfiguration.EmphasisStyle = .muted" not in surface_src:
                errors.append("LiveLoupeMapRepresentable must lock preferredEmphasisStyle = .muted")
            if "emphasisStyle: Self.preferredEmphasisStyle" not in surface_src:
                errors.append("LiveLoupeMapRepresentable.makeUIView must pass emphasisStyle: Self.preferredEmphasisStyle")
            if "static let defaultEnabled = false" not in place_src:
                errors.append("LiveMapHeatZoneEngine.defaultEnabled must be false (opt-in heat zones)")
            if "showsHeatZones = LiveMapHeatZoneEngine.defaultEnabled" not in root_src:
                errors.append("LivePlanningMapRoot must initialize & reset showsHeatZones via LiveMapHeatZoneEngine.defaultEnabled")
            if "showsHeatZones != LiveMapHeatZoneEngine.defaultEnabled" not in root_src:
                errors.append("LivePlanningMapRoot.activeMapFilterCount must compare against LiveMapHeatZoneEngine.defaultEnabled")
            if "showsHeatZones != LiveMapHeatZoneEngine.defaultEnabled" not in library_src:
                errors.append("LiveMapUpwardGlassSheet.hasActiveFilters must compare against LiveMapHeatZoneEngine.defaultEnabled")
            if re.search(r"(?:maps|places)\.googleapis\.com|GooglePlacesService", surface_src):
                errors.append("LiveInteractiveMapSurface must never bypass Google G6 map-safe photo sources")
            return errors

        self.assertEqual(
            check_map_visual_contracts(map_surface, map_place, map_root, map_library),
            [],
            "Map editorial visual (.muted basemap), opt-in heat-zone default, or Google G6 contract violated",
        )
        # Negative proofs: synthetic regressions to .default basemap or default-on heat zones must fail.
        self.assertTrue(
            check_map_visual_contracts(
                map_surface.replace("= .muted", "= .default"),
                map_place,
                map_root,
                map_library,
            )
        )
        self.assertTrue(
            check_map_visual_contracts(
                map_surface,
                map_place.replace("defaultEnabled = false", "defaultEnabled = true"),
                map_root,
                map_library,
            )
        )

    def test_weekly_trending_refresh_workflow_and_budget_contracts(self):
        workflow_path = ROOT / ".github/workflows/ci.yml"
        script_path = ROOT / "backend/scripts/refreshWeeklyTrendingCities.ts"
        self.assertTrue(workflow_path.exists(), "Consolidated ci.yml workflow must exist")
        self.assertTrue(script_path.exists(), "Weekly trending refresh runner script must exist")
        workflow_text = workflow_path.read_text(encoding="utf-8")
        script_text = script_path.read_text(encoding="utf-8")
        self.assertIn("weekly-trending-refresh:", workflow_text)
        self.assertIn("cron:", workflow_text)
        self.assertIn("TREG_TOKEN: ${{ secrets.TREG_TOKEN }}", workflow_text)
        self.assertIn('TREG_USE_FREE: "true"', workflow_text)
        self.assertIn('[ -z "${TREG_TOKEN}" ] && [ -z "${MONID_API_KEY}" ]', workflow_text)
        self.assertIn("GOOGLE_PLACES_API_KEY", workflow_text)
        self.assertIn("MONTHLY_TRENDING_BUDGET_USD", workflow_text)
        self.assertIn("--mode auto", workflow_text)
        self.assertIn("refreshWeeklyTrendingCities.ts", workflow_text)
        self.assertIn("--dry-run", workflow_text)
        self.assertIn("MAX_TOTAL_BUDGET_USD", script_text)
        self.assertIn("HARD_MAX_MONTHLY_TRENDING_BUDGET_USD", script_text)
        self.assertIn("GOOGLE_PLACES_API_KEY", script_text)
        self.assertIn("parseCanonicalSocialPlacePack", script_text)
        organic_sql = (ROOT / "backend/sql/organic-crowd-trending.sql").read_text(encoding="utf-8")
        organic_ts = (ROOT / "backend/src/organicCrowdTrending.ts").read_text(encoding="utf-8")
        self.assertIn("check (distinct_savers_14d >= 3)", organic_sql)
        self.assertIn("HARD_MIN_K_ANONYMITY_SAVERS = 3", organic_ts)
        map_surface = (ROOT / "Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift").read_text(encoding="utf-8")
        self.assertIn("guard pin.origin == .publicPost else { return true }", map_surface)
        business_photo = (ROOT / "Prototypes/DatePlanDemo/Main/LiveBusinessPhoto.swift").read_text(encoding="utf-8")
        self.assertIn("static let usesLookAroundByDefault = false", business_photo)
        # Repo-harness gate 1: Apple Look Around must NEVER render in Place Detail or any UI surface.
        place_detail = (ROOT / "Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift").read_text(encoding="utf-8")
        for forbidden in ("LiveMapLookAroundCache", "loadLookAroundFallbackIfNeeded", "lookAroundFallbackImage", "Apple Look Around", "MKLookAroundSnapshotter"):
            self.assertNotIn(forbidden, place_detail, f"Look Around UI fallback must stay removed from LivePlaceDetail.swift: {forbidden}")
        for scan_dir in ("SAV-E", "Prototypes", "SAV-EClip", "SAV-EShared"):
            base = ROOT / scan_dir
            if not base.exists():
                continue
            for swift_file in base.rglob("*.swift"):
                if swift_file.name == "LiveBusinessPhoto.swift":
                    continue
                content = swift_file.read_text(encoding="utf-8")
                self.assertNotIn("MKLookAroundSnapshotter", content, f"Forbidden Look Around snapshotter in {swift_file}")
                self.assertNotIn("LiveMapLookAroundCache", content, f"Forbidden Look Around cache usage in {swift_file}")
        # Repo-harness gate 2: On-device Vision evaluator must remain strictly ephemeral in-memory (no disk/UserDefaults caching of Google photos).
        evaluator_start = business_photo.find("final class LivePlacePhotoRelevanceEvaluator")
        self.assertNotEqual(evaluator_start, -1, "Missing LivePlacePhotoRelevanceEvaluator")
        evaluator_section = business_photo[evaluator_start:]
        for forbidden_persist in ("UserDefaults", "FileManager", "write(to:"):
            self.assertNotIn(forbidden_persist, evaluator_section, f"LivePlacePhotoRelevanceEvaluator must stay strictly in-memory: {forbidden_persist}")


if __name__ == "__main__":
    unittest.main()
