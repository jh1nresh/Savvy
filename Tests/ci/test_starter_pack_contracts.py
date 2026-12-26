#!/usr/bin/env python3
"""Deterministic cross-boundary contract gate for Starter Pack language & wire parity.

Verifies:
  1. `STARTER_LANGUAGES` in `backend/src/starterPack.ts` matches `AppLanguage` raw values in iOS.
  2. Every JSON key decoded by iOS `RemoteStarterPackPlace.CodingKeys` exists on TS `StarterPackPlace`.
  3. `backend/src/starterPack.ts` never leaks Chinese `consensus.summary` to `language === "en"`.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STARTER_TS = ROOT / "backend" / "src" / "starterPack.ts"
STARTER_SWIFT = ROOT / "SAV-E" / "Services" / "SavvyStarterBundleService.swift"
LANG_SWIFT = ROOT / "SAV-E" / "Localization" / "AppLanguageSettings.swift"


def extract_ts_starter_languages(ts_source: str) -> list[str]:
    match = re.search(r"const\s+STARTER_LANGUAGES\s*=\s*\[([^\]]+)\]", ts_source)
    if not match:
        return []
    return [a or b for a, b in re.findall(r'"([^"]+)"|\'([^\']+)\'', match.group(1))]


def extract_ios_app_languages(swift_source: str) -> list[str]:
    match = re.search(r"\benum\s+AppLanguage\s*:\s*String[^{]*\{([\s\S]*?)\n\s*(?:var|func|\})", swift_source)
    if not match:
        return []
    return re.findall(r'^\s*case\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*"([^"]+)"', match.group(1), flags=re.MULTILINE)


def extract_ts_starter_place_fields(ts_source: str) -> set[str]:
    match = re.search(r"\bexport\s+type\s+StarterPackPlace\s*=\s*\{([\s\S]*?)\n\};", ts_source)
    if not match:
        return set()
    return set(re.findall(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\??\s*:", match.group(1), flags=re.MULTILINE))


def extract_ios_remote_starter_place_keys(swift_source: str) -> set[str]:
    struct_match = re.search(
        r"\bstruct\s+RemoteStarterPackPlace\s*:[^{]*\{([\s\S]*?)\n    \}",
        swift_source,
    )
    if not struct_match:
        return set()
    body = struct_match.group(1)
    keys_match = re.search(r"\benum\s+CodingKeys\s*:[^{]*\{([\s\S]*?)\}", body)
    if not keys_match:
        return set()
    keys: set[str] = set()
    for line in keys_match.group(1).splitlines():
        m = re.match(r'^\s*case\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*=\s*"([^"]+)")?', line)
        if m:
            keys.add(m.group(2) or m.group(1))
    return keys


def find_english_summary_fallback_leak(ts_source: str) -> bool:
    """Detect `summary_en?.trim() || consensus.summary` unconditional fallback for English."""
    return bool(
        re.search(
            r"summary_en\?\.\s*trim\(\)\s*\|\|\s*consensus\.summary\b",
            ts_source,
        )
    )


class StarterPackContractTests(unittest.TestCase):
    def test_starter_languages_match_ios_app_language_raw_values(self) -> None:
        ts_langs = extract_ts_starter_languages(STARTER_TS.read_text(encoding="utf-8"))
        ios_langs = extract_ios_app_languages(LANG_SWIFT.read_text(encoding="utf-8"))
        self.assertGreaterEqual(len(ts_langs), 5)
        self.assertEqual(
            set(ts_langs),
            set(ios_langs),
            f"STARTER_LANGUAGES ({ts_langs}) drifted from iOS AppLanguage ({ios_langs})",
        )

    def test_ios_remote_starter_place_keys_exist_on_backend_starter_pack_place(self) -> None:
        ts_fields = extract_ts_starter_place_fields(STARTER_TS.read_text(encoding="utf-8"))
        ios_keys = extract_ios_remote_starter_place_keys(STARTER_SWIFT.read_text(encoding="utf-8"))
        self.assertGreaterEqual(len(ts_fields), 10)
        self.assertGreaterEqual(len(ios_keys), 10)
        missing = sorted(ios_keys - ts_fields)
        self.assertEqual(
            missing,
            [],
            f"iOS RemoteStarterPackPlace decodes key(s) missing from backend StarterPackPlace: {missing}",
        )

    def test_backend_starter_pack_does_not_unconditionally_fallback_to_chinese_summary(self) -> None:
        ts_source = STARTER_TS.read_text(encoding="utf-8")
        self.assertFalse(
            find_english_summary_fallback_leak(ts_source),
            "backend/src/starterPack.ts unconditionally falls back from summary_en to Chinese consensus.summary",
        )
        # Negative probe: verify the guard catches the leaked pattern.
        probe = 'const summary = (chinese && consensus.summary?.trim()) || consensus.summary_en?.trim() || consensus.summary?.trim() || null;'
        self.assertTrue(find_english_summary_fallback_leak(probe))

    def test_all_snapshot_city_slugs_have_starter_bundle_metadata_and_geo_qualifiers(self) -> None:
        import json

        pack = json.loads((ROOT / "SAV-E" / "Resources" / "CanonicalSocialPackSnapshot.json").read_text(encoding="utf-8"))
        swift = STARTER_SWIFT.read_text(encoding="utf-8")
        alias_block = swift.split("private static let slugAliasNormalization: [String: String] = [")[1].split("]")[0]
        slug_aliases = dict(re.findall(r'"([^"]+)"\s*:\s*"([^"]+)"', alias_block))
        meta_block = swift.split("private static let metadataBySlug: [String: CityMetadata] = [")[1].split("private static let slugAliasNormalization")[0]
        meta_entries = dict(re.findall(r'"([a-z0-9_]+)"\s*:\s*CityMetadata\(([^\n]+)\)', meta_block))
        qual_block = swift.split("private static let citySpecificQualifiersBySlug: [String: Set<String>] = [")[1].split("static func matchesGeographicQualifiers")[0]
        explicit_qual_slugs = set(re.findall(r'"([a-z0-9_]+)"\s*:', qual_block))

        def normalize_slug(raw_city: str) -> str:
            primary = raw_city.strip().lower().split(",", 1)[0]
            slug = "_".join(tok for tok in re.split(r"[^a-z0-9]+", primary) if tok)
            return slug_aliases.get(slug, slug)

        snapshot_slugs = sorted({normalize_slug(p["city"]) for p in pack.get("places", []) if p.get("city")})
        self.assertGreaterEqual(len(snapshot_slugs), 73)
        missing_metadata = [s for s in snapshot_slugs if s not in meta_entries]
        self.assertEqual(missing_metadata, [], f"Snapshot city slug(s) missing from StarterBundleCityPreset.metadataBySlug: {missing_metadata}")

        missing_qualifiers = [
            slug for slug in snapshot_slugs
            if slug not in explicit_qual_slugs and "," not in (re.search(r'queryCity:\s*"([^"]+)"', meta_entries[slug]).group(1) if re.search(r'queryCity:\s*"([^"]+)"', meta_entries[slug]) else "")
        ]
        self.assertEqual(missing_qualifiers, [], f"Non-US city slug(s) missing from citySpecificQualifiersBySlug: {missing_qualifiers}")


if __name__ == "__main__":
    unittest.main()
