#!/usr/bin/env python3
"""Deterministic CI contracts for Taiwan `zh-Hant` App Store ASO metadata,
`marketingUrl` liveness parity, and 1-to-1 sync between `docs/aso/metadata-master.json`
and `specs/app-store-listing.md`.

Includes permanent negative fixture tests proving every checker catches real
drift, dead domains, trademark/hype violations, or missing monetization disclosures
without mutating live files.
"""

from __future__ import annotations

import copy
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
METADATA_MASTER_PATH = ROOT / "docs" / "aso" / "metadata-master.json"
LISTING_SPEC_PATH = ROOT / "specs" / "app-store-listing.md"

CANONICAL_MARKETING_URL = "https://savvy.jeezlabs.io"
DEAD_APP_SUBDOMAIN_URL = "https://app.savvy.jeezlabs.io"

BANNED_HEADING_TRADEMARKS = (
    "instagram",
    "tiktok",
    "threads",
    "xiaohongshu",
    "小紅書",
    "google",
    "facebook",
    "line",
)
BANNED_HEADING_COMPETITORS = (
    "存起來",
    "存餐廳",
    "foomap",
    "foodgram",
    "verevel",
    "mapstr",
    "tuckii",
    "fsnap",
    "keepnest",
)
BANNED_VISIBLE_HYPE_PATTERNS = (
    re.compile(r"#\s*1\b", re.IGNORECASE),
    re.compile(r"\bfree\b", re.IGNORECASE),
    re.compile(r"免費"),
    re.compile(r"第一名|第1名|最強|全台第一"),
)

CJK_CHAR_RE = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff]")


def _cjk_bigrams(text: str) -> set[str]:
    """Extract contiguous 2-char CJK bigrams within unbroken CJK runs."""
    runs = re.findall(r"[\u3400-\u4dbf\u4e00-\u9fff]{2,}", text)
    bigrams: set[str] = set()
    for run in runs:
        for idx in range(len(run) - 1):
            bigrams.add(run[idx : idx + 2])
    return bigrams


def extract_zh_hant_from_listing_md(markdown_text: str) -> dict[str, str]:
    """Parse the `## Traditional Chinese (zh-Hant)` section of `specs/app-store-listing.md`."""
    section_match = re.search(
        r"^## Traditional Chinese \(zh-Hant\)\s*\n([\s\S]*?)(?=^---\s*$|^##\s+)",
        markdown_text,
        re.MULTILINE,
    )
    if not section_match:
        raise ValueError("specs/app-store-listing.md missing `## Traditional Chinese (zh-Hant)` section")

    body = section_match.group(1)
    label_map = {
        "App Name": "name",
        "Subtitle": "subtitle",
        "Promotional Text": "promotionalText",
        "Keywords": "keywords",
        "Description": "description",
    }
    parsed: dict[str, str] = {}
    for label, key in label_map.items():
        pattern = re.compile(
            rf"\*\*{re.escape(label)}\*\*[^\n]*\n```\n([\s\S]*?)\n```",
            re.MULTILINE,
        )
        m = pattern.search(body)
        if not m:
            raise ValueError(f"specs/app-store-listing.md zh-Hant section missing `**{label}**` code block")
        parsed[key] = m.group(1)
    return parsed


def check_marketing_url_contracts(metadata: dict) -> list[str]:
    """Ensure dead `app.savvy.jeezlabs.io` (NXDOMAIN) never ships in app or locale marketingUrl."""
    violations: list[str] = []
    app_url = (metadata.get("app") or {}).get("marketingUrl", "")
    if app_url != CANONICAL_MARKETING_URL:
        violations.append(
            f"app.marketingUrl is `{app_url}`, expected `{CANONICAL_MARKETING_URL}`"
        )

    for locale, entry in sorted((metadata.get("locales") or {}).items()):
        ver_url = ((entry.get("version") or {}).get("marketingUrl") or "").strip()
        if DEAD_APP_SUBDOMAIN_URL in ver_url:
            violations.append(
                f"locales.{locale}.version.marketingUrl uses dead NXDOMAIN `{DEAD_APP_SUBDOMAIN_URL}`"
            )
        elif ver_url != CANONICAL_MARKETING_URL:
            violations.append(
                f"locales.{locale}.version.marketingUrl is `{ver_url}`, expected `{CANONICAL_MARKETING_URL}`"
            )
    return violations


def check_zh_hant_aso_and_listing_parity(metadata: dict, listing_md: str) -> list[str]:
    """Verify Taiwan `zh-Hant` ASO metadata invariants, monetization terms, and listing doc sync."""
    violations: list[str] = []
    zh = (metadata.get("locales") or {}).get("zh-Hant")
    if not isinstance(zh, dict):
        return ["metadata-master.json missing `locales.zh-Hant`"]

    app_info = zh.get("appInfo") or {}
    version = zh.get("version") or {}
    name = str(app_info.get("name") or "")
    subtitle = str(app_info.get("subtitle") or "")
    promo = str(version.get("promotionalText") or "")
    keywords = str(version.get("keywords") or "")
    description = str(version.get("description") or "")

    # 1. Apple character limits & keyword density
    limits = [
        ("name", name, 1, 30),
        ("subtitle", subtitle, 1, 30),
        ("keywords", keywords, 95, 100),
        ("promotionalText", promo, 1, 170),
        ("description", description, 200, 4000),
    ]
    for field_name, val, min_len, max_len in limits:
        if not (min_len <= len(val) <= max_len):
            violations.append(
                f"zh-Hant {field_name} length {len(val)} outside [{min_len}, {max_len}]"
            )

    # 2. High-intent Taiwan App Store / Google TW / ChatGPT TW (Bing) head coverage
    for token in ("Savvy", "美食地圖", "IG", "餐廳", "收藏"):
        if token not in name:
            violations.append(f"zh-Hant name missing primary head token `{token}`: {name!r}")
    for token in ("口袋名單", "無業配"):
        if token not in subtitle:
            violations.append(f"zh-Hant subtitle missing complementary token `{token}`: {subtitle!r}")

    # 3. Zero CJK bigram waste between Name and Subtitle
    shared_bigrams = sorted(_cjk_bigrams(name) & _cjk_bigrams(subtitle))
    if shared_bigrams:
        violations.append(
            f"zh-Hant subtitle repeats CJK 2-gram(s) already in name: {shared_bigrams}"
        )

    # 4. Keyword hygiene: ASCII commas, no spaces around commas, no duplicates, no heading overlap
    if "，" in keywords or re.search(r",\s+|\s+,", keywords):
        violations.append("zh-Hant keywords must use ASCII commas with zero surrounding spaces")
    kw_list = [k for k in keywords.split(",")]
    if any(not k for k in kw_list):
        violations.append("zh-Hant keywords contains empty token")
    norm_seen: set[str] = set()
    heading_low = f"{name} {subtitle}".casefold()
    for kw in kw_list:
        low_kw = kw.casefold()
        if low_kw in norm_seen:
            violations.append(f"zh-Hant duplicate keyword `{kw}`")
        norm_seen.add(low_kw)
        if CJK_CHAR_RE.search(low_kw) and len(low_kw) >= 2 and low_kw in heading_low:
            violations.append(f"zh-Hant keyword `{kw}` duplicates name/subtitle heading")

    # 5. Apple App Review Guideline 2.3.7: no third-party trademarks, competitor names, or hype in headings/keywords
    for field_name, val in (("name", name), ("subtitle", subtitle), ("keywords", keywords)):
        low = val.casefold()
        for tm in BANNED_HEADING_TRADEMARKS:
            if tm in low:
                violations.append(f"zh-Hant {field_name} contains third-party trademark `{tm}`")
        for comp in BANNED_HEADING_COMPETITORS:
            if comp in low:
                violations.append(f"zh-Hant {field_name} contains competitor name `{comp}`")

    for field_name, val in (("name", name), ("subtitle", subtitle)):
        for pat in BANNED_VISIBLE_HYPE_PATTERNS:
            if pat.search(val):
                violations.append(
                    f"zh-Hant visible {field_name} contains App Review hype/free claim matching `{pat.pattern}`"
                )

    # 6. ChatGPT TW / Google TW natural-language prompts + mandatory monetization/legal contracts
    for prompt_term in ("IG Reels", "Threads", "小紅書", "Google Maps"):
        if prompt_term not in promo:
            violations.append(f"zh-Hant promotionalText missing `{prompt_term}`")
        if prompt_term not in description:
            violations.append(f"zh-Hant description missing `{prompt_term}`")

    required_desc_clauses = (
        "免費版可確認收藏 50 個地點",
        "每日 10 次 Savvy AI",
        "年訂方案含 7 天免費試用",
        "https://savvy.jeezlabs.io/privacy",
        "https://savvy.jeezlabs.io/terms",
        "https://savvy.jeezlabs.io/support",
    )
    for clause in required_desc_clauses:
        if clause not in description:
            violations.append(f"zh-Hant description missing required contract clause `{clause}`")

    # 7. 1-to-1 sync with specs/app-store-listing.md
    try:
        spec_fields = extract_zh_hant_from_listing_md(listing_md)
    except ValueError as exc:
        violations.append(str(exc))
        return violations

    master_fields = {
        "name": name,
        "subtitle": subtitle,
        "promotionalText": promo,
        "keywords": keywords,
        "description": description,
    }
    for key, expected_val in master_fields.items():
        if spec_fields.get(key) != expected_val:
            violations.append(
                f"specs/app-store-listing.md zh-Hant `{key}` drifted from docs/aso/metadata-master.json"
            )

    if DEAD_APP_SUBDOMAIN_URL in listing_md:
        violations.append(
            f"specs/app-store-listing.md references dead NXDOMAIN `{DEAD_APP_SUBDOMAIN_URL}`"
        )

    return violations


class TaiwanAsoMetadataContractTests(unittest.TestCase):
    def test_live_marketing_url_uses_canonical_resolving_origin(self):
        metadata = json.loads(METADATA_MASTER_PATH.read_text(encoding="utf-8"))
        self.assertEqual(check_marketing_url_contracts(metadata), [])

    def test_live_zh_hant_aso_invariants_and_listing_md_sync(self):
        metadata = json.loads(METADATA_MASTER_PATH.read_text(encoding="utf-8"))
        listing_md = LISTING_SPEC_PATH.read_text(encoding="utf-8")
        self.assertEqual(check_zh_hant_aso_and_listing_parity(metadata, listing_md), [])

    def test_negative_catches_dead_marketing_url_drift_trademark_and_hype(self):
        metadata = json.loads(METADATA_MASTER_PATH.read_text(encoding="utf-8"))
        listing_md = LISTING_SPEC_PATH.read_text(encoding="utf-8")

        # 1. Dead marketingUrl detection
        broken_url_meta = copy.deepcopy(metadata)
        broken_url_meta["app"]["marketingUrl"] = DEAD_APP_SUBDOMAIN_URL
        broken_url_meta["locales"]["zh-Hant"]["version"]["marketingUrl"] = DEAD_APP_SUBDOMAIN_URL
        url_violations = check_marketing_url_contracts(broken_url_meta)
        self.assertEqual(len(url_violations), 2, url_violations)

        # 2. Trademark, hype, competitor name, monetization loss, and spec drift detection
        broken_zh = copy.deepcopy(metadata)
        zh_entry = broken_zh["locales"]["zh-Hant"]
        zh_entry["appInfo"]["name"] = "Savvy #1 免費美食地圖與IG餐廳收藏"
        zh_entry["appInfo"]["subtitle"] = "Threads美食地圖與存起來口袋名單"
        zh_entry["version"]["keywords"] = "珍藏, 美食地圖"
        zh_entry["version"]["description"] = zh_entry["version"]["description"].replace(
            "免費版可確認收藏 50 個地點", "免費版可收藏 15 個地點"
        )
        violations = check_zh_hant_aso_and_listing_parity(broken_zh, listing_md)
        self.assertTrue(any("hype/free claim" in v for v in violations), violations)
        self.assertTrue(any("third-party trademark `threads`" in v for v in violations), violations)
        self.assertTrue(any("competitor name `存起來`" in v for v in violations), violations)
        self.assertTrue(any("repeats CJK 2-gram" in v for v in violations), violations)
        self.assertTrue(any("missing required contract clause" in v for v in violations), violations)
        self.assertTrue(any("drifted from docs/aso/metadata-master.json" in v for v in violations), violations)


if __name__ == "__main__":
    unittest.main()
