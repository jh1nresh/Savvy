#!/usr/bin/env python3
"""Deterministic Xcode project, INFOPLIST_KEY_*, and plist/entitlements contracts.

Runs in CI / contracts (<0.1s, zero macOS/Xcode required) to prevent:
1. Silent Info.plist drop/corruption caused by dictionary or array values in
   INFOPLIST_KEY_* build settings (e.g., INFOPLIST_KEY_NSAppClip,
   INFOPLIST_KEY_UIAppFonts, INFOPLIST_KEY_LSApplicationQueriesSchemes — PR #661).
2. Drift between project.yml and committed SAV-E.xcodeproj/project.pbxproj
   (targets, CURRENT_PROJECT_VERSION, MARKETING_VERSION, INFOPLIST_FILE,
   CODE_SIGN_ENTITLEMENTS) — mechanically enforcing the prose warning at
   project.yml:1-3.
3. Invalid XML or missing critical keys across shipping Info.plist,
   *.entitlements, and PrivacyInfo.xcprivacy files.
"""

from __future__ import annotations

import plistlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# Xcode's GENERATE_INFOPLIST_FILE only reliably supports a narrow scalar subset
# of INFOPLIST_KEY_* build settings. Dictionaries (NSAppClip, CFBundleURLTypes,
# UIApplicationSceneManifest, NSLocationTemporaryUsageDescriptionDictionary) and
# arrays (UIAppFonts, LSApplicationQueriesSchemes, CFBundleLocalizations) MUST
# live in an explicit XML Info.plist file.
ALLOWED_SCALAR_INFOPLIST_KEYS = frozenset({
    "INFOPLIST_KEY_CFBundleDisplayName",
    "INFOPLIST_KEY_CFBundleIconName",
    "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption",
    "INFOPLIST_KEY_LSApplicationCategoryType",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation",
    "INFOPLIST_KEY_UILaunchScreen_Generation",
    "INFOPLIST_KEY_UIStatusBarStyle",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone",
})
ALLOWED_PRIVACY_USAGE_KEY_RE = re.compile(r"^INFOPLIST_KEY_NS[A-Za-z0-9]+UsageDescription$")

PBX_INFOPLIST_SETTING_RE = re.compile(r"(?m)^\s*(INFOPLIST_KEY_[A-Za-z0-9_]+)\s*=\s*([^;]+);")
YML_INFOPLIST_SETTING_RE = re.compile(r"(?m)^\s*(INFOPLIST_KEY_[A-Za-z0-9_]+)\s*:\s*(.*)$")


def _is_allowed_infoplist_key(key: str) -> bool:
    return key in ALLOWED_SCALAR_INFOPLIST_KEYS or bool(ALLOWED_PRIVACY_USAGE_KEY_RE.match(key))


def find_unsafe_infoplist_key_settings(project_yml: str, pbxproj: str) -> list[str]:
    """Catch unsupported, dictionary, or array INFOPLIST_KEY_* settings in project.yml / pbxproj."""
    violations: list[str] = []

    for match in YML_INFOPLIST_SETTING_RE.finditer(project_yml):
        key = match.group(1)
        val = match.group(2).strip()
        if not _is_allowed_infoplist_key(key):
            violations.append(f"project.yml: unsupported/non-scalar `{key}` must live in explicit XML Info.plist")
        elif val == "" or val.startswith(("[", "{")):
            violations.append(f"project.yml: `{key}` uses non-scalar value `{val}` — move to explicit XML Info.plist")

    for match in PBX_INFOPLIST_SETTING_RE.finditer(pbxproj):
        key = match.group(1)
        val = match.group(2).strip()
        if not _is_allowed_infoplist_key(key):
            violations.append(
                f"SAV-E.xcodeproj/project.pbxproj: unsupported/non-scalar `{key}` must live in explicit XML Info.plist"
            )
        elif val.startswith("(") or '["' in val or val.startswith("{"):
            violations.append(
                f"SAV-E.xcodeproj/project.pbxproj: `{key}` uses collection value — move to explicit XML Info.plist"
            )

    return sorted(set(violations))


def extract_project_yml_targets(project_yml: str) -> set[str]:
    return set(re.findall(r"(?m)^  ([A-Za-z0-9_-]+):\n    type:", project_yml))


def extract_pbxproj_targets(pbxproj: str) -> set[str]:
    return set(re.findall(r"/\*\s*([A-Za-z0-9_-]+)\s*\*/\s*=\s*\{\s*isa\s*=\s*PBXNativeTarget;", pbxproj))


def extract_project_yml_plist_and_entitlement_paths(project_yml: str) -> tuple[set[str], set[str]]:
    plists = set(re.findall(r"(?m)^\s*INFOPLIST_FILE:\s*\"?([^\s\"#]+\.plist)\"?", project_yml))
    plists |= set(re.findall(r"(?m)^\s*info:\n\s*path:\s*\"?([^\s\"#]+\.plist)\"?", project_yml))
    entitlements = set(
        re.findall(r"(?m)^\s*CODE_SIGN_ENTITLEMENTS:\s*\"?([^\s\"#]+\.entitlements)\"?", project_yml)
    )
    return plists, entitlements


def extract_pbxproj_plist_and_entitlement_paths(pbxproj: str) -> tuple[set[str], set[str]]:
    plists = set(re.findall(r"\bINFOPLIST_FILE\s*=\s*\"?([^;\"]+\.plist)\"?;", pbxproj))
    entitlements = set(re.findall(r"\bCODE_SIGN_ENTITLEMENTS\s*=\s*\"?([^;\"]+\.entitlements)\"?;", pbxproj))
    return plists, entitlements


def find_project_sync_violations(project_yml: str, pbxproj: str, repo_root: Path) -> list[str]:
    """Verify project.yml and committed SAV-E.xcodeproj/project.pbxproj stay in lockstep."""
    violations: list[str] = []

    yml_targets = extract_project_yml_targets(project_yml)
    pbx_targets = extract_pbxproj_targets(pbxproj)
    if yml_targets != pbx_targets:
        violations.append(
            f"Target mismatch between project.yml and project.pbxproj: "
            f"only_in_yml={sorted(yml_targets - pbx_targets)}, only_in_pbx={sorted(pbx_targets - yml_targets)}"
        )

    yml_builds = {v.strip() for v in re.findall(r'(?m)^\s*CURRENT_PROJECT_VERSION:\s*"?([^"\n#]+)"?', project_yml)}
    pbx_builds = {v.strip().strip('"') for v in re.findall(r"\bCURRENT_PROJECT_VERSION\s*=\s*([^;\n]+);", pbxproj)}
    if len(yml_builds) != 1 or len(pbx_builds) != 1 or yml_builds != pbx_builds:
        violations.append(
            f"CURRENT_PROJECT_VERSION drift (project.yml={sorted(yml_builds)} vs project.pbxproj={sorted(pbx_builds)}); "
            "raise build number in both project.yml and SAV-E.xcodeproj/project.pbxproj together"
        )

    yml_marketing = {v.strip() for v in re.findall(r'(?m)^\s*MARKETING_VERSION:\s*"?([^"\n#]+)"?', project_yml)}
    pbx_marketing = {v.strip().strip('"') for v in re.findall(r"\bMARKETING_VERSION\s*=\s*([^;\n]+);", pbxproj)}
    if len(yml_marketing) != 1 or len(pbx_marketing) != 1 or yml_marketing != pbx_marketing:
        violations.append(
            f"MARKETING_VERSION drift (project.yml={sorted(yml_marketing)} vs project.pbxproj={sorted(pbx_marketing)})"
        )

    yml_plists, yml_ents = extract_project_yml_plist_and_entitlement_paths(project_yml)
    pbx_plists, pbx_ents = extract_pbxproj_plist_and_entitlement_paths(pbxproj)
    if yml_plists != pbx_plists:
        violations.append(
            f"INFOPLIST_FILE mismatch: project.yml={sorted(yml_plists)} vs project.pbxproj={sorted(pbx_plists)}"
        )
    if yml_ents != pbx_ents:
        violations.append(
            f"CODE_SIGN_ENTITLEMENTS mismatch: project.yml={sorted(yml_ents)} vs project.pbxproj={sorted(pbx_ents)}"
        )

    for rel in sorted(yml_plists | pbx_plists | yml_ents | pbx_ents):
        if not (repo_root / rel).is_file():
            violations.append(f"Referenced plist/entitlements file does not exist on disk: {rel}")

    return violations


def extract_project_yml_swift_source_specs(project_yml: str) -> list[tuple[str, list[str]]]:
    """Extract `(source_path, [exclude_rel_paths])` for directory entries under `targets:`."""
    specs: list[tuple[str, list[str]]] = []
    in_targets = False
    in_sources = False
    in_excludes = False
    current_path: str | None = None
    current_excludes: list[str] = []

    def flush() -> None:
        nonlocal current_path, current_excludes
        if current_path is not None:
            specs.append((current_path, list(current_excludes)))
            current_path = None
            current_excludes = []

    for raw in project_yml.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip(" "))
        if indent == 0:
            flush()
            in_targets = stripped == "targets:"
            in_sources = False
            in_excludes = False
            continue
        if not in_targets:
            continue
        if indent == 2 and stripped.endswith(":"):
            flush()
            in_sources = False
            in_excludes = False
            continue
        if indent == 4:
            flush()
            in_sources = stripped == "sources:"
            in_excludes = False
            continue
        if not in_sources:
            continue
        if indent == 6 and stripped.startswith("- path:"):
            flush()
            current_path = stripped.split(":", 1)[1].strip().strip("'\"")
            in_excludes = False
            continue
        if indent == 8 and stripped == "excludes:":
            in_excludes = True
            continue
        if indent == 8 and not stripped.startswith("- "):
            in_excludes = False
            continue
        if in_excludes and indent == 10 and stripped.startswith("- "):
            current_excludes.append(stripped[2:].strip().strip("'\""))

    flush()
    return specs


def find_unregistered_swift_files(project_yml: str, pbxproj: str, repo_root: Path) -> list[str]:
    """Catch `.swift` files under `project.yml` source directories missing from `project.pbxproj`."""
    pbx_swift_refs = {
        Path(ref).name
        for ref in re.findall(r'\bpath\s*=\s*"?([^";\n]+\.swift)"?;', pbxproj)
    }
    violations: list[str] = []
    seen_files: set[Path] = set()
    for rel_dir, excludes in extract_project_yml_swift_source_specs(project_yml):
        src_dir = repo_root / rel_dir
        if not src_dir.is_dir():
            continue
        excluded_paths = [(src_dir / ex).resolve() for ex in excludes]
        for swift_file in sorted(src_dir.rglob("*.swift")):
            resolved = swift_file.resolve()
            if resolved in seen_files:
                continue
            if any(resolved == ex or ex in resolved.parents for ex in excluded_paths):
                continue
            seen_files.add(resolved)
            if swift_file.name not in pbx_swift_refs:
                violations.append(
                    f"Swift file under project.yml source `{rel_dir}` is not registered in "
                    f"SAV-E.xcodeproj/project.pbxproj: {swift_file.relative_to(repo_root).as_posix()}"
                )
    return sorted(violations)


class XcodePlistContractTests(unittest.TestCase):
    def test_no_silent_drop_infoplist_key_build_settings(self):
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        pbxproj = (ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        violations = find_unsafe_infoplist_key_settings(project_yml, pbxproj)
        self.assertEqual(violations, [], "\n".join(violations))

    def test_project_yml_and_pbxproj_stay_in_sync(self):
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        pbxproj = (ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        violations = find_project_sync_violations(project_yml, pbxproj, ROOT)
        self.assertEqual(violations, [], "\n".join(violations))

    def test_all_project_yml_swift_files_are_registered_in_pbxproj(self):
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        pbxproj = (ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        violations = find_unregistered_swift_files(project_yml, pbxproj, ROOT)
        self.assertEqual(violations, [], "\n".join(violations))

    def test_shipping_plists_entitlements_and_privacy_manifests_parse_and_hold_invariants(self):
        info_plists = {
            "SAVE": ROOT / "SAV-E/Info.plist",
            "SAVEClip": ROOT / "SAV-EClip/Info.plist",
            "SAVEShareExtension": ROOT / "SAV-EShareExtension/Info.plist",
            "SAVEActionExtension": ROOT / "SAV-EActionExtension/Info.plist",
        }
        parsed_plists: dict[str, dict] = {}
        for target, path in info_plists.items():
            self.assertTrue(path.is_file(), f"Missing Info.plist for {target}: {path}")
            data = plistlib.loads(path.read_bytes())
            self.assertIsInstance(data, dict, f"{path} must parse to a plist dict")
            self.assertEqual(
                data.get("CFBundleShortVersionString"),
                "$(MARKETING_VERSION)",
                f"{path} must reference $(MARKETING_VERSION), not a hardcoded version",
            )
            self.assertEqual(
                data.get("CFBundleVersion"),
                "$(CURRENT_PROJECT_VERSION)",
                f"{path} must reference $(CURRENT_PROJECT_VERSION), not a hardcoded build",
            )
            parsed_plists[target] = data

        # Localization parity across main app, App Clip, and Share Extension.
        save_locs = parsed_plists["SAVE"].get("CFBundleLocalizations")
        self.assertIsInstance(save_locs, list)
        self.assertGreaterEqual(len(save_locs), 5)
        for target in ("SAVEClip", "SAVEShareExtension", "SAVEActionExtension"):
            self.assertEqual(
                parsed_plists[target].get("CFBundleLocalizations"),
                save_locs,
                f"{target} CFBundleLocalizations drifted from SAVE ({save_locs})",
            )

        # SAVEClip critical keys that must never silently drop back to INFOPLIST_KEY_* strings.
        clip = parsed_plists["SAVEClip"]
        self.assertIsInstance(clip.get("NSAppClip"), dict, "SAV-EClip/Info.plist must define NSAppClip dict")
        self.assertIn("savvy", clip.get("LSApplicationQueriesSchemes", []))
        clip_fonts = clip.get("UIAppFonts", [])
        self.assertIn("Caveat-SemiBold.ttf", clip_fonts)
        self.assertIn("Iansui-ClipTitles.ttf", clip_fonts)

        # Main SAVE Info.plist critical keys.
        main_app = parsed_plists["SAVE"]
        url_schemes = {
            scheme
            for entry in main_app.get("CFBundleURLTypes", [])
            for scheme in entry.get("CFBundleURLSchemes", [])
        }
        self.assertTrue({"savvy", "wanderly"}.issubset(url_schemes), f"Missing URL schemes: {url_schemes}")
        self.assertTrue(main_app.get("NSLocationWhenInUseUsageDescription"))
        self.assertIs(main_app.get("ITSAppUsesNonExemptEncryption"), False)

        # Share Extension Info.plist critical keys.
        share_ext = parsed_plists["SAVEShareExtension"]
        self.assertIsInstance(share_ext.get("NSExtension"), dict)
        self.assertEqual(share_ext["NSExtension"].get("NSExtensionPointIdentifier"), "com.apple.share-services")

        # Action Extension Info.plist critical keys.
        action_ext = parsed_plists["SAVEActionExtension"]
        self.assertIsInstance(action_ext.get("NSExtension"), dict)
        self.assertEqual(action_ext["NSExtension"].get("NSExtensionPointIdentifier"), "com.apple.ui-services")
        self.assertEqual(
            action_ext["NSExtension"].get("NSExtensionPrincipalClass"),
            "$(PRODUCT_MODULE_NAME).ActionViewController",
        )
        self.assertTrue(action_ext.get("CFBundleSymbolName"), "SAVEActionExtension must set CFBundleSymbolName")
        action_vc_src = (ROOT / "SAV-EActionExtension/ActionViewController.swift").read_text(encoding="utf-8")
        self.assertNotIn(
            "@objc(ActionViewController)",
            action_vc_src,
            "ActionViewController must not strip its module-qualified ObjC runtime name when Info.plist uses $(PRODUCT_MODULE_NAME).ActionViewController",
        )

        # All shipping entitlements parse cleanly and share the canonical App Group.
        for rel in (
            "SAV-E/SAV-E.entitlements",
            "SAV-EClip/SAV-EClip.entitlements",
            "SAV-EShareExtension/SAV-EShareExtension.entitlements",
            "SAV-EActionExtension/SAV-EActionExtension.entitlements",
        ):
            ent = plistlib.loads((ROOT / rel).read_bytes())
            self.assertEqual(
                ent.get("com.apple.security.application-groups"),
                ["group.com.wanderly.app"],
                f"{rel} must use canonical App Group ['group.com.wanderly.app']",
            )

        # All PrivacyInfo.xcprivacy manifests parse cleanly as valid XML plists.
        for rel in (
            "SAV-E/Resources/PrivacyInfo.xcprivacy",
            "SAV-EClip/PrivacyInfo.xcprivacy",
            "SAV-EShareExtension/PrivacyInfo.xcprivacy",
            "SAV-EActionExtension/PrivacyInfo.xcprivacy",
        ):
            manifest = plistlib.loads((ROOT / rel).read_bytes())
            self.assertIsInstance(manifest, dict, f"{rel} must parse to a dict")
            self.assertIsInstance(manifest.get("NSPrivacyTracking"), bool, f"{rel} missing boolean NSPrivacyTracking")
            self.assertIsInstance(
                manifest.get("NSPrivacyAccessedAPITypes"),
                list,
                f"{rel} missing NSPrivacyAccessedAPITypes array",
            )

    def test_negative_proof_catches_silent_drop_infoplist_keys_and_version_drift(self):
        bad_yml = (
            "targets:\n"
            "  SAVEClip:\n"
            "    type: application.on-demand-install-capable\n"
            "    settings:\n"
            "      base:\n"
            "        CURRENT_PROJECT_VERSION: \"254\"\n"
            "        MARKETING_VERSION: \"1.0.1\"\n"
            "        INFOPLIST_KEY_NSAppClip: '[\"NSAppClipRequestLocationConfirmation\": false]'\n"
            "        INFOPLIST_KEY_UIAppFonts:\n"
            "          - Caveat-SemiBold.ttf\n"
        )
        bad_pbx = (
            '/* SAVEClip */ = { isa = PBXNativeTarget; };\n'
            'CURRENT_PROJECT_VERSION = 253;\n'
            'MARKETING_VERSION = 1.0.1;\n'
            'INFOPLIST_KEY_LSApplicationQueriesSchemes = (savvy,);\n'
        )
        key_hits = find_unsafe_infoplist_key_settings(bad_yml, bad_pbx)
        self.assertEqual(len(key_hits), 3, f"Expected 3 unsafe INFOPLIST_KEY_* hits, got: {key_hits}")

        sync_hits = find_project_sync_violations(bad_yml, bad_pbx, ROOT)
        self.assertTrue(
            any("CURRENT_PROJECT_VERSION drift" in msg for msg in sync_hits),
            f"Expected CURRENT_PROJECT_VERSION drift, got: {sync_hits}",
        )

        # Negative probe for unregistered Swift source file in project.pbxproj
        unregistered_hits = find_unregistered_swift_files(
            project_yml=(
                "targets:\n"
                "  SAVETests:\n"
                "    type: bundle.unit-test\n"
                "    sources:\n"
                "      - path: Tests/SAVETests\n"
            ),
            pbxproj='/* empty pbxproj without any Swift file references */',
            repo_root=ROOT,
        )
        self.assertTrue(
            any("OverlordCrossFlowInvariantTests.swift" in msg for msg in unregistered_hits),
            f"Expected missing Swift file detection, got: {unregistered_hits[:5]}",
        )


if __name__ == "__main__":
    unittest.main()
