#!/usr/bin/env python3
"""Cross-stack iOS <-> Backend <-> Web config parity contracts.

Runs in CI / contracts (<0.1s) on EVERY PR, closing the blind spot where
diff-scoped CI skips the `backend` job on iOS-only PRs and skips `ios` on
backend-only PRs:
1. Gemini model parity across SAV-EShared/SAVEProductionConfig.swift,
   backend/src/server.ts, backend/src/analysisUsage.ts (pricing), and .env.example.
2. Apple App Site Association (AASA) JSON validity, dual-path identity, and
   parity with project.yml team/bundle IDs and SAV-E/SAV-EClip entitlements.
3. Bundled UIAppFonts declared in SAV-E/Info.plist and SAV-EClip/Info.plist
   actually exist on disk under SAV-E/Resources/.
"""

from __future__ import annotations

import json
import plistlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def find_gemini_model_parity_violations(
    ios_config_swift: str,
    server_ts: str,
    analysis_usage_ts: str,
    env_example: str,
) -> list[str]:
    violations: list[str] = []

    ios_match = re.search(r"defaultGeminiModelFallbacks\s*=\s*\[([^\]]+)\]", ios_config_swift)
    server_match = re.search(r'SAVE_GEMINI_PROXY_MODELS\s*\?\?\s*"([^"]+)"', server_ts)
    env_match = re.search(r"(?m)^SAVE_GEMINI_PROXY_MODELS=(.+)$", env_example)

    if not ios_match:
        return ["Could not parse defaultGeminiModelFallbacks from SAV-EShared/SAVEProductionConfig.swift"]
    if not server_match:
        return ["Could not parse default SAVE_GEMINI_PROXY_MODELS from backend/src/server.ts"]
    if not env_match:
        return ["Could not parse SAVE_GEMINI_PROXY_MODELS from .env.example"]

    ios_models = re.findall(r'"([^"]+)"', ios_match.group(1))
    server_models = [m.strip() for m in server_match.group(1).split(",") if m.strip()]
    env_models = [m.strip() for m in env_match.group(1).split(",") if m.strip()]
    priced_models = set(re.findall(r'"gemini:([^"]+)"\s*:', analysis_usage_ts))

    if not ios_models:
        violations.append("SAV-EShared/SAVEProductionConfig.swift defaultGeminiModelFallbacks is empty")

    for model in ios_models:
        if model not in server_models:
            violations.append(
                f"iOS fallback Gemini model `{model}` missing from backend/src/server.ts default SAVE_GEMINI_PROXY_MODELS ({server_models})"
            )
        if model not in env_models:
            violations.append(
                f"iOS fallback Gemini model `{model}` missing from .env.example SAVE_GEMINI_PROXY_MODELS ({env_models})"
            )

    for model in sorted(set(ios_models) | set(server_models)):
        if model not in priced_models:
            violations.append(
                f"Default Gemini model `{model}` missing `\"gemini:{model}\"` entry in backend/src/analysisUsage.ts analysisPrices"
            )

    return violations


def _extract_target_setting(project_yml: str, target: str, key: str) -> str | None:
    start = project_yml.find(f"  {target}:\n")
    if start == -1:
        return None
    next_target = re.search(r"\n  [A-Za-z0-9_-]+:\n", project_yml[start + 10 :])
    section = project_yml[start : start + 10 + next_target.start()] if next_target else project_yml[start:]
    match = re.search(rf'(?m)^\s*{re.escape(key)}:\s*"?([^"\n#]+)"?', section)
    return match.group(1).strip() if match else None


def find_aasa_and_entitlement_parity_violations(
    project_yml: str,
    well_known_aasa_text: str,
    root_aasa_text: str,
    main_entitlements: dict,
    clip_entitlements: dict,
) -> list[str]:
    violations: list[str] = []

    if well_known_aasa_text != root_aasa_text:
        violations.append(
            "save-rn/public/.well-known/apple-app-site-association and "
            "save-rn/public/apple-app-site-association drifted; keep both byte-identical"
        )

    try:
        aasa = json.loads(well_known_aasa_text)
    except json.JSONDecodeError as exc:
        return [f"apple-app-site-association is not valid JSON: {exc}"]

    team = _extract_target_setting(project_yml, "SAVE", "DEVELOPMENT_TEAM")
    main_bundle = _extract_target_setting(project_yml, "SAVE", "PRODUCT_BUNDLE_IDENTIFIER")
    clip_bundle = _extract_target_setting(project_yml, "SAVEClip", "PRODUCT_BUNDLE_IDENTIFIER")

    if not team or not main_bundle or not clip_bundle:
        return [
            f"Could not extract team/bundle identifiers from project.yml (team={team}, SAVE={main_bundle}, SAVEClip={clip_bundle})"
        ]

    expected_main_app_id = f"{team}.{main_bundle}"
    expected_clip_app_id = f"{team}.{clip_bundle}"

    aasa_app_ids = {
        app_id
        for detail in aasa.get("applinks", {}).get("details", [])
        for app_id in detail.get("appIDs", [])
    }
    aasa_clip_ids = set(aasa.get("appclips", {}).get("apps", []))

    if expected_main_app_id not in aasa_app_ids:
        violations.append(
            f"AASA applinks.details[*].appIDs missing expected SAVE app ID `{expected_main_app_id}` (found {sorted(aasa_app_ids)})"
        )
    if expected_clip_app_id not in aasa_clip_ids:
        violations.append(
            f"AASA appclips.apps missing expected SAVEClip app ID `{expected_clip_app_id}` (found {sorted(aasa_clip_ids)})"
        )

    main_domains = set(main_entitlements.get("com.apple.developer.associated-domains", []))
    clip_domains = set(clip_entitlements.get("com.apple.developer.associated-domains", []))
    missing_clip_domains_in_main = sorted(clip_domains - main_domains)
    if missing_clip_domains_in_main:
        violations.append(
            f"SAV-EClip associated-domains missing from SAV-E.entitlements: {missing_clip_domains_in_main}"
        )

    expected_clip_parent = f"$(AppIdentifierPrefix){main_bundle}"
    expected_main_clip_ref = f"$(AppIdentifierPrefix){clip_bundle}"
    if expected_clip_parent not in clip_entitlements.get("com.apple.developer.parent-application-identifiers", []):
        violations.append(
            f"SAV-EClip.entitlements parent-application-identifiers missing `{expected_clip_parent}`"
        )
    if expected_main_clip_ref not in main_entitlements.get("com.apple.developer.associated-appclip-app-identifiers", []):
        violations.append(
            f"SAV-E.entitlements associated-appclip-app-identifiers missing `{expected_main_clip_ref}`"
        )

    return violations


class CrossStackConfigContractTests(unittest.TestCase):
    def test_live_gemini_model_parity_across_ios_backend_pricing_and_env_example(self):
        violations = find_gemini_model_parity_violations(
            ios_config_swift=(ROOT / "SAV-EShared/SAVEProductionConfig.swift").read_text(encoding="utf-8"),
            server_ts=(ROOT / "backend/src/server.ts").read_text(encoding="utf-8"),
            analysis_usage_ts=(ROOT / "backend/src/analysisUsage.ts").read_text(encoding="utf-8"),
            env_example=(ROOT / ".env.example").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_live_aasa_and_xcode_entitlements_parity(self):
        violations = find_aasa_and_entitlement_parity_violations(
            project_yml=(ROOT / "project.yml").read_text(encoding="utf-8"),
            well_known_aasa_text=(ROOT / "save-rn/public/.well-known/apple-app-site-association").read_text(encoding="utf-8"),
            root_aasa_text=(ROOT / "save-rn/public/apple-app-site-association").read_text(encoding="utf-8"),
            main_entitlements=plistlib.loads((ROOT / "SAV-E/SAV-E.entitlements").read_bytes()),
            clip_entitlements=plistlib.loads((ROOT / "SAV-EClip/SAV-EClip.entitlements").read_bytes()),
        )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_live_ui_app_fonts_exist_on_disk_for_save_and_save_clip(self):
        main_plist = plistlib.loads((ROOT / "SAV-E/Info.plist").read_bytes())
        clip_plist = plistlib.loads((ROOT / "SAV-EClip/Info.plist").read_bytes())
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")

        missing: list[str] = []
        for font_rel in main_plist.get("UIAppFonts", []):
            if not (ROOT / "SAV-E/Resources" / font_rel).is_file():
                missing.append(f"SAV-E/Info.plist UIAppFonts missing file: SAV-E/Resources/{font_rel}")

        for font_name in clip_plist.get("UIAppFonts", []):
            font_path = ROOT / "SAV-E/Resources/DisplayFont" / font_name
            if not font_path.is_file():
                missing.append(f"SAV-EClip/Info.plist UIAppFonts missing file: {font_path.relative_to(ROOT)}")
            if f"SAV-E/Resources/DisplayFont/{font_name}" not in project_yml:
                missing.append(f"SAV-EClip/Info.plist font `{font_name}` not bundled in project.yml")

        self.assertEqual(missing, [], "\n".join(missing))

    def test_negative_proof_catches_gemini_and_aasa_cross_stack_drift(self):
        gemini_hits = find_gemini_model_parity_violations(
            ios_config_swift='static let defaultGeminiModelFallbacks = ["gemini-5-unlisted", "gemini-3.5-flash"]',
            server_ts='const allowed = new Set((process.env.SAVE_GEMINI_PROXY_MODELS ?? "gemini-3.5-flash").split(","))',
            analysis_usage_ts='export const analysisPrices = { "gemini:gemini-3.5-flash": {} };',
            env_example="SAVE_GEMINI_PROXY_MODELS=gemini-3.5-flash\n",
        )
        self.assertEqual(len(gemini_hits), 3, f"Expected 3 cross-stack Gemini violations, got: {gemini_hits}")

        aasa_hits = find_aasa_and_entitlement_parity_violations(
            project_yml=(
                "targets:\n"
                "  SAVE:\n"
                "    settings:\n"
                "      base:\n"
                "        DEVELOPMENT_TEAM: TEAM123456\n"
                "        PRODUCT_BUNDLE_IDENTIFIER: com.example.app\n"
                "  SAVEClip:\n"
                "    settings:\n"
                "      base:\n"
                "        PRODUCT_BUNDLE_IDENTIFIER: com.example.app.Clip\n"
            ),
            well_known_aasa_text='{"applinks":{"details":[{"appIDs":["WRONG.com.example.app"]}]},"appclips":{"apps":[]}}',
            root_aasa_text='{"applinks":{"details":[]},"appclips":{"apps":[]}}',
            main_entitlements={"com.apple.developer.associated-domains": [], "com.apple.developer.associated-appclip-app-identifiers": []},
            clip_entitlements={"com.apple.developer.associated-domains": ["appclips:example.com"], "com.apple.developer.parent-application-identifiers": []},
        )
        self.assertGreaterEqual(len(aasa_hits), 5, f"Expected >=5 AASA/entitlement violations, got: {aasa_hits}")


if __name__ == "__main__":
    unittest.main()
