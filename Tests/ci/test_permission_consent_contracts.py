#!/usr/bin/env python3
"""Deterministic CI contracts for Savvy permission sheets & AI consent invariants.

Runs in the fast `contracts` CI job (<0.1s, Python stdlib only) to prevent:
1. Drift between `SAV-EShared/*.swift` on disk and target `PBXSourcesBuildPhase`
   membership in `SAV-E.xcodeproj/project.pbxproj` for both `SAVE` and
   `SAVEShareExtension` (both targets include `SAV-EShared` in `project.yml`).
2. Permission / AI consent regressions across Main App and Share Extension:
   - Single shared sheet (`SavvyPermissionSheet`) and shared disclosure
     (`SavvyAISharingDisclosure`) across app & extension.
   - No nested `.sheet` for AI consent inside already-presented search, capture,
     grounded-assistant, or share sheets.
   - Share Extension privacy policy link routes through `presentSafariURL`
     (`SFSafariViewController`), never relying on `Link(destination:)` which
     silently no-ops in iOS App Extensions.
   - `SavvyPermissionSheet` clamps geometry height safely and handles
     Accessibility Dynamic Type.
   - Offline UI-test AI consent isolation & assistant echo stay strictly
     `#if DEBUG && targetEnvironment(simulator) && SAVVY_MAIN_APP`, fail closed
     when an authenticated identity exists, and check `aiConsentCheck()`.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def target_swift_sources(pbxproj: str, target_name: str) -> set[str]:
    target_match = re.search(
        rf"/\*\s*{re.escape(target_name)}\s*\*/\s*=\s*\{{.*?isa\s*=\s*PBXNativeTarget;.*?buildPhases\s*=\s*\((.*?)\);",
        pbxproj,
        re.S,
    )
    if not target_match:
        return set()
    phase_ids = re.findall(r"([0-9A-F]{24})\s*/\*\s*Sources\s*\*/", target_match.group(1))
    sources: set[str] = set()
    for phase_id in phase_ids:
        phase_match = re.search(
            rf"{phase_id}\s*/\*\s*Sources\s*\*/\s*=\s*\{{.*?files\s*=\s*\((.*?)\);",
            pbxproj,
            re.S,
        )
        if phase_match:
            sources.update(re.findall(r"/\*\s*([^\s*/]+\.swift)\s+in\s+Sources\s*\*/", phase_match.group(1)))
    return sources


def find_permission_consent_violations(
    *,
    pbxproj: str,
    shared_swift_files: set[str],
    permission_sheet_src: str,
    consent_store_src: str,
    supabase_src: str,
    share_vc_src: str,
    map_root_src: str,
    library_src: str,
    capture_src: str,
) -> list[str]:
    violations: list[str] = []

    # 1. Every SAV-EShared/*.swift file must be compiled by both SAVE and SAVEShareExtension.
    for target in ("SAVE", "SAVEShareExtension"):
        compiled = target_swift_sources(pbxproj, target)
        missing = sorted(shared_swift_files - compiled)
        if missing:
            violations.append(
                f"{target} PBXSourcesBuildPhase missing SAV-EShared Swift file(s): {missing}"
            )

    # 2. SavvyPermissionSheet height clamping & Accessibility Dynamic Type support.
    if "clampedContentHeight(" not in permission_sheet_src:
        violations.append("SavvyPermissionSheet.swift must clamp measured height via clampedContentHeight(_:maxHeight:)")
    if "typeSize.isAccessibilitySize ? [.large]" not in permission_sheet_src:
        violations.append("SavvyPermissionSheet.swift must expand to [.large] detent for Accessibility Dynamic Type")
    if "var open: ((URL) -> Void)? = nil" not in permission_sheet_src:
        violations.append("SavvyPermissionSheet.Privacy must support custom URL opener for App Extensions")

    # 3. Share Extension must open privacy policy via presentSafariURL and guard double-tap actions.
    if "open: presentSafariURL" not in share_vc_src:
        violations.append(
            "ShareViewController.swift must pass `open: presentSafariURL` to SavvyPermissionSheet.Privacy "
            "(bare SwiftUI Link silently fails in iOS Share Extensions)"
        )
    if "SavvyAISharingDisclosure(" not in share_vc_src:
        violations.append("ShareViewController.swift must use shared SavvyAISharingDisclosure copy")
    if "maxCardHeight:" not in share_vc_src:
        violations.append("ShareViewController.swift must bound consent card maxCardHeight to viewport geometry")

    # 4. In-sheet AI consent hosts must swap content in place, never stack nested `.sheet`s.
    if ".replacingWithAIConsent(" not in map_root_src:
        violations.append("LivePlanningMapRoot.swift must use .replacingWithAIConsent for open search sheet consent")
    if ".replacingWithAIConsent(" not in library_src:
        violations.append("LivePlanningLibrary.swift must use .replacingWithAIConsent inside LiveGroundedAssistantSheet")
    if ".replacingWithAIConsent(" not in capture_src:
        violations.append("SaveCaptureFlowView.swift must use .replacingWithAIConsent inside capture sheet")
    if ".sheet(isPresented: $showAIConsentSheet)" in capture_src or ".sheet(isPresented: $showAIConsentSheet)" in library_src:
        violations.append("Capture/Assistant sheets must not stack a nested .sheet(isPresented: $showAIConsentSheet)")

    # 5. Isolated UI-test consent & assistant echo guards must fail closed.
    if "hasNoActiveIdentity" not in consent_store_src:
        violations.append("SaveAIConsentStore.swift usesIsolatedUITestConsent must fail closed on active identity")
    echo_block = re.search(
        r"#if DEBUG && targetEnvironment\(simulator\) && SAVVY_MAIN_APP.*?/v0/assistant/query.*?#endif",
        supabase_src,
        re.S,
    )
    if not echo_block:
        violations.append("SupabaseService.swift /v0/assistant/query offline test echo must remain DEBUG+simulator+SAVVY_MAIN_APP guarded")
    else:
        snippet = echo_block.group(0)
        if "self === SupabaseService.shared" not in snippet or "aiConsentCheck()" not in snippet:
            violations.append(
                "SupabaseService.swift offline test echo must require `self === SupabaseService.shared` and `aiConsentCheck()`"
            )

    return violations


class PermissionConsentContractTests(unittest.TestCase):
    def test_permission_and_consent_contracts_hold(self):
        shared_files = {p.name for p in (ROOT / "SAV-EShared").glob("*.swift")}
        self.assertIn("SavvyPermissionSheet.swift", shared_files)
        violations = find_permission_consent_violations(
            pbxproj=(ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8"),
            shared_swift_files=shared_files,
            permission_sheet_src=(ROOT / "SAV-EShared/SavvyPermissionSheet.swift").read_text(encoding="utf-8"),
            consent_store_src=(ROOT / "SAV-E/Services/SaveAIConsentStore.swift").read_text(encoding="utf-8"),
            supabase_src=(ROOT / "SAV-E/Services/SupabaseService.swift").read_text(encoding="utf-8"),
            share_vc_src=(ROOT / "SAV-EShareExtension/ShareViewController.swift").read_text(encoding="utf-8"),
            map_root_src=(ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift").read_text(encoding="utf-8"),
            library_src=(ROOT / "Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift").read_text(encoding="utf-8"),
            capture_src=(ROOT / "SAV-E/Views/Capture/SaveCaptureFlowView.swift").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_negative_probe_catches_missing_extension_target_and_bare_link(self):
        pbxproj = (ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        # Simulate forgetting to add SavvyPermissionSheet.swift to SAVEShareExtension target
        broken_pbx = pbxproj.replace("SavvyPermissionSheet.swift in Sources", "Other.swift in Sources")
        hits = find_permission_consent_violations(
            pbxproj=broken_pbx,
            shared_swift_files={"SavvyPermissionSheet.swift"},
            permission_sheet_src="struct SavvyPermissionSheet {}",
            consent_store_src="static var usesIsolatedUITestConsent = true",
            supabase_src='if path == "/v0/assistant/query" {}',
            share_vc_src="SavvyPermissionSheet(privacy: .init(title: t, url: u, id: id))",
            map_root_src=".sheet(isPresented: $showAIConsentSheet) {}",
            library_src=".sheet(isPresented: $showAIConsentSheet) {}",
            capture_src=".sheet(isPresented: $showAIConsentSheet) {}",
        )
        self.assertTrue(any("SAVEShareExtension PBXSourcesBuildPhase missing" in h for h in hits), hits)
        self.assertTrue(any("open: presentSafariURL" in h for h in hits), hits)
        self.assertTrue(any("clampedContentHeight" in h for h in hits), hits)
        self.assertTrue(any("nested .sheet" in h for h in hits), hits)
        self.assertTrue(any("fail closed on active identity" in h for h in hits), hits)


if __name__ == "__main__":
    unittest.main()
