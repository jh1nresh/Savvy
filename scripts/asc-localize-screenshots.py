#!/usr/bin/env python3
"""App Store Connect localized screenshot validator, renderer, and uploader for Savvy.

Safety invariants:
- Offline by default: `validate`, `status`, and `render` never touch the network.
- `upload` is DRY-RUN by default: it validates PNG dimensions/RGB mode, computes MD5
  checksums and byte sizes, and emits the exact App Store Connect API v1 upload plan.
- Live ASC API mutations require BOTH `--apply` and `--confirm` plus environment
  variables `ASC_ISSUER_ID`, `ASC_KEY_ID`, and `ASC_PRIVATE_KEY_PATH`.
"""

from __future__ import annotations

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import glob
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

ASC_API_BASE = "https://api.appstoreconnect.apple.com"

# All 39 official Apple App Store Connect localization locale codes.
OFFICIAL_ASC_LOCALES: frozenset[str] = frozenset(
    {
        "ar-SA",
        "ca",
        "cs",
        "da",
        "de-DE",
        "el",
        "en-AU",
        "en-CA",
        "en-GB",
        "en-US",
        "es-ES",
        "es-MX",
        "fi",
        "fr-CA",
        "fr-FR",
        "he",
        "hi",
        "hr",
        "hu",
        "id",
        "it",
        "ja",
        "ko",
        "ms",
        "nl-NL",
        "no",
        "pl",
        "pt-BR",
        "pt-PT",
        "ro",
        "ru",
        "sk",
        "sv",
        "th",
        "tr",
        "uk",
        "vi",
        "zh-Hans",
        "zh-Hant",
    }
)

CJK_LOCALES: frozenset[str] = frozenset({"zh-Hant", "zh-Hans", "ja", "ko"})
RTL_LOCALES: frozenset[str] = frozenset({"ar-SA", "he"})

# Map all 39 ASC locales to Savvy's 5 native in-app capture directories (falling back to 'en').
def in_app_language_for_locale(locale: str) -> str:
    if locale in ("zh-Hant", "zh-Hans", "ja", "ko"):
        return locale
    return "en"

MIN_SLIDES = 1
MAX_SLIDES = 10

PLACEHOLDER_PATTERNS = (
    re.compile(r"\bTODO\b", re.IGNORECASE),
    re.compile(r"\bTBD\b", re.IGNORECASE),
    re.compile(r"\bFIXME\b", re.IGNORECASE),
    re.compile(r"\[TRANSLATE\]", re.IGNORECASE),
    re.compile(r"\[PLACEHOLDER\]", re.IGNORECASE),
)

DEVICE_SPECS: dict[str, dict[str, Any]] = {
    "6.9": {
        "key": "6.9",
        "label": 'iPhone 6.9" (1320x2868)',
        "width": 1320,
        "height": 2868,
        "asc_display_type": "APP_IPHONE_67",
    },
    "6.9-alt": {
        "key": "6.9-alt",
        "label": 'iPhone 6.9"/6.7" (1290x2796)',
        "width": 1290,
        "height": 2796,
        "asc_display_type": "APP_IPHONE_67",
    },
    "6.5": {
        "key": "6.5",
        "label": 'iPhone 6.5" (1284x2778)',
        "width": 1284,
        "height": 2778,
        "asc_display_type": "APP_IPHONE_65",
    },
}

ALLOWED_DIMENSIONS_BY_DISPLAY_TYPE: dict[str, set[tuple[int, int]]] = {
    "APP_IPHONE_67": {(1320, 2868), (1290, 2796), (2868, 1320), (2796, 1290)},
    "APP_IPHONE_65": {(1284, 2778), (1242, 2688), (2778, 1284), (2688, 1242)},
}

# CJK punctuation that should not start a wrapped line.
CJK_NO_LINE_START = set("。、，！？：；・」』）】》〉〜ー.,!?;:)")


@dataclass(frozen=True)
class ValidationResult:
    errors: list[str]
    warnings: list[str]
    checked_locales: int
    ready_locales: int
    pending_locales: int

    @property
    def ok(self) -> bool:
        return len(self.errors) == 0


def default_copy_path() -> Path:
    script_dir = Path(__file__).resolve().parent
    return script_dir.parent / "docs" / "aso" / "screenshot-copy.json"


def load_copy_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        raise ValueError(f"Expected JSON object in {path}")
    return data


def _hex_to_rgb(value: str) -> tuple[int, int, int]:
    cleaned = value.strip().lstrip("#")
    if len(cleaned) != 6:
        raise ValueError(f"Invalid hex color: {value}")
    return (int(cleaned[0:2], 16), int(cleaned[2:4], 16), int(cleaned[4:6], 16))


def _is_cjk_char(ch: str) -> bool:
    code = ord(ch)
    return (
        0x3000 <= code <= 0x30FF
        or 0x3400 <= code <= 0x4DBF
        or 0x4E00 <= code <= 0x9FFF
        or 0xAC00 <= code <= 0xD7AF
        or 0xF900 <= code <= 0xFAFF
        or 0xFF00 <= code <= 0xFFEF
    )


def _estimate_line_count(text: str, max_chars_per_line: int) -> int:
    if not text:
        return 0
    total_lines = 0
    for paragraph in text.splitlines() or [""]:
        paragraph = paragraph.strip()
        if not paragraph:
            total_lines += 1
            continue
        if max_chars_per_line <= 0:
            total_lines += 1
            continue
        # Conservative estimate respecting word boundaries when spaces exist.
        if " " in paragraph and not any(_is_cjk_char(c) for c in paragraph):
            words = paragraph.split()
            lines = 1
            current = 0
            for word in words:
                addition = len(word) if current == 0 else len(word) + 1
                if current + addition <= max_chars_per_line:
                    current += addition
                else:
                    lines += 1
                    current = len(word)
            total_lines += lines
        else:
            total_lines += max(1, (len(paragraph) + max_chars_per_line - 1) // max_chars_per_line)
    return total_lines


def _select_locales(
    locales_map: dict[str, Any],
    wave: str | None = None,
    locales_filter: list[str] | None = None,
) -> list[str]:
    selected: list[str] = []
    filter_set = set(locales_filter) if locales_filter else None
    for code, entry in locales_map.items():
        if filter_set is not None and code not in filter_set:
            continue
        if wave and wave != "all":
            try:
                target_wave = int(wave)
            except ValueError as exc:
                raise ValueError(f"Invalid wave value: {wave}") from exc
            if entry.get("wave") != target_wave:
                continue
        selected.append(code)
    if filter_set is not None:
        missing = sorted(filter_set - set(locales_map.keys()))
        if missing:
            raise ValueError(f"Unknown locale(s) not present in copy JSON: {', '.join(missing)}")
    return selected


def validate_copy_data(
    data: dict[str, Any],
    *,
    wave: str | None = None,
    locales_filter: list[str] | None = None,
    strict: bool = False,
) -> ValidationResult:
    errors: list[str] = []
    warnings: list[str] = []

    locales_map = data.get("locales")
    budgets = data.get("budgets")
    slide_order = data.get("slideOrder")

    if not isinstance(locales_map, dict) or not locales_map:
        return ValidationResult(["Missing or empty 'locales' map."], [], 0, 0, 0)
    if not isinstance(budgets, dict) or not budgets:
        return ValidationResult(["Missing or empty 'budgets' configuration."], [], 0, 0, 0)
    if not isinstance(slide_order, list) or not (MIN_SLIDES <= len(slide_order) <= MAX_SLIDES):
        return ValidationResult(
            [f"'slideOrder' must contain between {MIN_SLIDES} and {MAX_SLIDES} slides."],
            [],
            0,
            0,
            0,
        )

    canonical_ids: list[str] = []
    for item in slide_order:
        sid = item.get("id") if isinstance(item, dict) else None
        if not isinstance(sid, str) or not sid.strip():
            errors.append("Every entry in 'slideOrder' must have a non-empty string 'id'.")
        elif sid in canonical_ids:
            errors.append(f"Duplicate slide id in 'slideOrder': {sid}")
        else:
            canonical_ids.append(sid)

    # Check all keys in locales against official 39 Apple ASC locale codes.
    all_codes = set(locales_map.keys())
    invalid_codes = sorted(all_codes - OFFICIAL_ASC_LOCALES)
    for code in invalid_codes:
        errors.append(f"Invalid Apple ASC locale code: '{code}'")

    missing_official = sorted(OFFICIAL_ASC_LOCALES - all_codes)
    if missing_official:
        errors.append(
            f"Copy JSON is missing {len(missing_official)} official ASC locale(s): "
            + ", ".join(missing_official)
        )

    try:
        target_codes = _select_locales(locales_map, wave=wave, locales_filter=locales_filter)
    except ValueError as exc:
        errors.append(str(exc))
        return ValidationResult(errors, warnings, 0, 0, 0)

    ready_count = 0
    pending_count = 0

    for code in target_codes:
        entry = locales_map[code]
        if not isinstance(entry, dict):
            errors.append(f"[{code}] Locale entry must be a JSON object.")
            continue

        loc_wave = entry.get("wave")
        if loc_wave not in (1, 2, 3):
            errors.append(f"[{code}] 'wave' must be 1, 2, or 3 (got {loc_wave!r}).")

        status = entry.get("status")
        if status not in ("ready", "pending"):
            errors.append(f"[{code}] 'status' must be 'ready' or 'pending' (got {status!r}).")
            continue

        profile_name = entry.get("budgetProfile")
        if profile_name not in budgets:
            errors.append(f"[{code}] Unknown budgetProfile: {profile_name!r}.")
            continue
        budget = budgets[profile_name]

        if code in CJK_LOCALES and profile_name != "cjk":
            warnings.append(f"[{code}] CJK locale is using non-cjk budgetProfile '{profile_name}'.")

        slides = entry.get("slides")
        if not isinstance(slides, list):
            errors.append(f"[{code}] 'slides' must be a list.")
            continue

        if not (MIN_SLIDES <= len(slides) <= MAX_SLIDES):
            errors.append(
                f"[{code}] Slide count {len(slides)} is outside Apple's {MIN_SLIDES}-{MAX_SLIDES} limit."
            )

        slide_ids = [s.get("id") for s in slides if isinstance(s, dict)]
        if slide_ids != canonical_ids:
            errors.append(
                f"[{code}] Slide IDs {slide_ids} do not match canonical slideOrder {canonical_ids}."
            )

        if status == "pending":
            pending_count += 1
            if strict:
                errors.append(f"[{code}] Locale status is 'pending' (strict mode requires 'ready').")
            continue

        ready_count += 1
        for idx, slide in enumerate(slides, start=1):
            if not isinstance(slide, dict):
                errors.append(f"[{code}] Slide #{idx} must be an object.")
                continue
            sid = slide.get("id", f"#{idx}")
            for field, max_chars_key, max_lines_key in (
                ("badge", "badgeMaxChars", "badgeMaxLines"),
                ("headline", "headlineMaxChars", "headlineMaxLines"),
                ("subheadline", "subheadlineMaxChars", "subheadlineMaxLines"),
            ):
                val = slide.get(field)
                if not isinstance(val, str) or not val.strip():
                    errors.append(f"[{code}:{sid}] Missing or empty '{field}'.")
                    continue
                for pat in PLACEHOLDER_PATTERNS:
                    if pat.search(val):
                        errors.append(
                            f"[{code}:{sid}] '{field}' contains untranslated placeholder marker: {val!r}"
                        )
                max_chars = int(budget[max_chars_key])
                max_lines = int(budget[max_lines_key])
                if len(val) > max_chars:
                    errors.append(
                        f"[{code}:{sid}] '{field}' length {len(val)} exceeds budget {max_chars}: {val!r}"
                    )
                explicit_lines = len(val.splitlines())
                if explicit_lines > max_lines:
                    errors.append(
                        f"[{code}:{sid}] '{field}' has {explicit_lines} lines (max {max_lines}): {val!r}"
                    )
                # Conservative characters-per-line estimate based on budget / max_lines.
                approx_cpl = max(1, (max_chars + max_lines - 1) // max_lines + 4)
                est_lines = _estimate_line_count(val, approx_cpl)
                if est_lines > max_lines:
                    warnings.append(
                        f"[{code}:{sid}] '{field}' may wrap to {est_lines} lines (target <= {max_lines})."
                    )

    return ValidationResult(
        errors=errors,
        warnings=warnings,
        checked_locales=len(target_codes),
        ready_locales=ready_count,
        pending_locales=pending_count,
    )


# ---------------------------------------------------------------------------
# Font discovery & text layout helpers (macOS CJK + Latin safe)
# ---------------------------------------------------------------------------

_PINGFANG_CACHE: str | None = None
_PINGFANG_SEARCHED: bool = False


def _find_pingfang_ttc() -> str | None:
    global _PINGFANG_CACHE, _PINGFANG_SEARCHED
    if _PINGFANG_SEARCHED:
        return _PINGFANG_CACHE
    _PINGFANG_SEARCHED = True
    direct = [
        "/System/Library/Fonts/PingFang.ttc",
        "/Library/Fonts/PingFang.ttc",
    ]
    for path in direct:
        if os.path.exists(path):
            _PINGFANG_CACHE = path
            return path
    matches = sorted(glob.glob("/System/Library/AssetsV2/**/PingFang.ttc", recursive=True))
    if matches:
        _PINGFANG_CACHE = matches[0]
        return _PINGFANG_CACHE
    return None


def load_font_for_locale(locale: str, size: int, weight: str = "bold") -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    """Resolve a crisp macOS system font supporting the target locale's script."""
    candidates: list[tuple[str, int]] = []
    pingfang = _find_pingfang_ttc()

    if locale == "zh-Hant":
        if pingfang:
            candidates.append((pingfang, 10 if weight == "bold" else (6 if weight == "medium" else 2)))
        candidates.extend(
            [
                ("/System/Library/Fonts/Hiragino Sans GB.ttc", 2 if weight == "bold" else 0),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    elif locale == "zh-Hans":
        if pingfang:
            candidates.append((pingfang, 11 if weight == "bold" else (7 if weight == "medium" else 3)))
        candidates.extend(
            [
                ("/System/Library/Fonts/Hiragino Sans GB.ttc", 2 if weight == "bold" else 0),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    elif locale == "ja":
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"
                    if weight == "bold"
                    else "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc",
                    0,
                ),
                ("/System/Library/Fonts/Hiragino Sans GB.ttc", 2 if weight == "bold" else 0),
            ]
        )
        if pingfang:
            candidates.append((pingfang, 10 if weight == "bold" else 2))
        candidates.append(("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0))
    elif locale == "ko":
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/AppleSDGothicNeo.ttc",
                    6 if weight == "bold" else (2 if weight == "medium" else 0),
                ),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    elif locale in ("ar-SA", "he"):
        # Arial / Arial Bold contain full Arabic, Hebrew, AND Latin glyphs (e.g. "Savvy AI",
        # "Instagram", "Apple Maps") with proper HarfBuzz/raqm ligatures and zero tofu boxes.
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
                    if weight in ("bold", "medium")
                    else "/System/Library/Fonts/Supplemental/Arial.ttf",
                    0,
                ),
                (
                    "/System/Library/Fonts/Supplemental/Tahoma Bold.ttf"
                    if weight in ("bold", "medium")
                    else "/System/Library/Fonts/Supplemental/Tahoma.ttf",
                    0,
                ),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    elif locale == "hi":
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/Kohinoor.ttc",
                    3 if weight == "bold" else (1 if weight == "medium" else 0),
                ),
                ("/System/Library/Fonts/Supplemental/Devanagari Sangam MN.ttc", 1 if weight == "bold" else 0),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    elif locale == "th":
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/Supplemental/Thonburi.ttc",
                    1 if weight in ("bold", "medium") else 0,
                ),
                ("/System/Library/Fonts/ThonburiUI.ttc", 0),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )
    else:
        candidates.extend(
            [
                (
                    "/System/Library/Fonts/HelveticaNeue.ttc",
                    1 if weight == "bold" else (10 if weight == "medium" else 0),
                ),
                ("/System/Library/Fonts/SFNS.ttf", 0),
                (
                    "/System/Library/Fonts/Avenir Next.ttc",
                    0 if weight == "bold" else (5 if weight == "medium" else 7),
                ),
                (
                    "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
                    if weight == "bold"
                    else "/System/Library/Fonts/Supplemental/Arial.ttf",
                    0,
                ),
                ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
            ]
        )

    for font_path, face_index in candidates:
        if not os.path.exists(font_path):
            continue
        try:
            return ImageFont.truetype(font_path, size=size, index=face_index)
        except OSError:
            continue

    return ImageFont.load_default()


def _measure_text_width(
    draw: ImageDraw.ImageDraw,
    text: str,
    font: ImageFont.FreeTypeFont | ImageFont.ImageFont,
    direction: str = "ltr",
) -> float:
    try:
        return float(draw.textlength(text, font=font, direction=direction))
    except (TypeError, KeyError, ValueError):
        return float(draw.textlength(text, font=font))


def _draw_text_safe(
    draw: ImageDraw.ImageDraw, xy: tuple[float, float], text: str, *,
    fill: tuple[int, ...], font: ImageFont.FreeTypeFont | ImageFont.ImageFont, direction: str = "ltr",
) -> None:
    try:
        draw.text(xy, text, fill=fill, font=font, direction=direction)
    except (TypeError, KeyError, ValueError):
        draw.text(xy, text, fill=fill, font=font)


def _thai_grapheme_clusters(text: str) -> list[str]:
    """Split Thai text into grapheme clusters without detaching combining vowels/tone marks."""
    clusters: list[str] = []
    for ch in text:
        code = ord(ch)
        is_thai_mark = code == 0x0E31 or (0x0E34 <= code <= 0x0E3A) or (0x0E47 <= code <= 0x0E4E)
        if is_thai_mark and clusters:
            clusters[-1] += ch
        else:
            clusters.append(ch)
    return clusters


def wrap_text_pixels(
    draw: ImageDraw.ImageDraw,
    text: str,
    font: ImageFont.FreeTypeFont | ImageFont.ImageFont,
    max_width: int,
    *,
    cjk_mode: bool,
    word_spaced: bool = False,
    direction: str = "ltr",
    thai_mode: bool = False,
) -> list[str]:
    """Wrap text cleanly within `max_width` pixels with balanced 2-line anti-widow logic."""
    if not text:
        return []

    def _greedy_wrap(paragraph: str, limit_w: float) -> list[str]:
        if _measure_text_width(draw, paragraph, font, direction) <= limit_w:
            return [paragraph]
        if cjk_mode and not word_spaced:
            tokens = re.findall(r"[A-Za-z0-9][A-Za-z0-9.+&'-]*|[\u30A0-\u30FF]+|\s+|.", paragraph)
            out: list[str] = []
            current = ""
            for token in tokens:
                candidate = (current + token).strip() if not current else current + token
                if _measure_text_width(draw, candidate, font, direction) <= limit_w:
                    current = candidate
                else:
                    if token in CJK_NO_LINE_START and current:
                        current += token
                        out.append(current.strip())
                        current = ""
                    else:
                        if current.strip():
                            out.append(current.strip())
                        current = token.lstrip()
            if current.strip():
                out.append(current.strip())
            return out
        words = paragraph.split()
        out = []
        current = ""
        for word in words:
            if thai_mode and _measure_text_width(draw, word, font, direction) > limit_w:
                # Break an unspaced Thai run safely on grapheme clusters
                if current:
                    out.append(current)
                    current = ""
                for cluster in _thai_grapheme_clusters(word):
                    cand = current + cluster
                    if _measure_text_width(draw, cand, font, direction) <= limit_w:
                        current = cand
                    else:
                        if current:
                            out.append(current)
                        current = cluster
                continue
            candidate = word if not current else f"{current} {word}"
            if _measure_text_width(draw, candidate, font, direction) <= limit_w:
                current = candidate
            else:
                if current:
                    out.append(current)
                current = word
        if current:
            out.append(current)
        return out

    lines: list[str] = []
    for paragraph in text.splitlines():
        paragraph = paragraph.strip()
        if not paragraph:
            continue
        wrapped = _greedy_wrap(paragraph, max_width)
        # Re-balance 2-line wraps to eliminate ugly 1-2 character widows (e.g. '案' or '過。').
        if len(wrapped) == 2:
            w1 = _measure_text_width(draw, wrapped[0], font, direction)
            w2 = _measure_text_width(draw, wrapped[1], font, direction)
            if w1 > 0 and (w2 / w1) < 0.42:
                total_w = _measure_text_width(draw, paragraph, font, direction)
                # Try tightening target width toward 55%-72% of total width for a balanced split.
                for factor in (0.56, 0.62, 0.68, 0.74):
                    target = min(max_width, max(total_w * factor, max_width * 0.48))
                    balanced = _greedy_wrap(paragraph, target)
                    if len(balanced) == 2 and all(
                        _measure_text_width(draw, ln, font, direction) <= max_width for ln in balanced
                    ):
                        bw1 = _measure_text_width(draw, balanced[0], font, direction)
                        bw2 = _measure_text_width(draw, balanced[1], font, direction)
                        if bw1 > 0 and (bw2 / bw1) > (w2 / w1):
                            wrapped = balanced
                            break
        lines.extend(wrapped)

    return lines


def fit_wrapped_text(
    draw: ImageDraw.ImageDraw,
    text: str,
    locale: str,
    *,
    weight: str,
    initial_size: int,
    min_size: int,
    max_width: int,
    max_lines: int,
    cjk_mode: bool,
    direction: str = "ltr",
) -> tuple[ImageFont.FreeTypeFont | ImageFont.ImageFont, list[str]]:
    """Shrink font size incrementally until wrapped lines fit within `max_lines` & `max_width`."""
    word_spaced = locale == "ko" or not cjk_mode
    thai_mode = locale == "th"
    size = initial_size
    while size >= min_size:
        font = load_font_for_locale(locale, size=size, weight=weight)
        lines = wrap_text_pixels(
            draw,
            text,
            font,
            max_width,
            cjk_mode=cjk_mode,
            word_spaced=word_spaced,
            direction=direction,
            thai_mode=thai_mode,
        )
        widest = max((_measure_text_width(draw, line, font, direction) for line in lines), default=0)
        if len(lines) <= max_lines and widest <= max_width:
            return font, lines
        size -= 4
    font = load_font_for_locale(locale, size=min_size, weight=weight)
    lines = wrap_text_pixels(
        draw,
        text,
        font,
        max_width,
        cjk_mode=cjk_mode,
        word_spaced=word_spaced,
        direction=direction,
        thai_mode=thai_mode,
    )
    return font, lines[:max_lines]


# ---------------------------------------------------------------------------
# Savvy Pure Edits Monochrome Light Placeholder Screen Generator
# ---------------------------------------------------------------------------


def _draw_placeholder_app_screen(
    width: int,
    height: int,
    mockup_type: str,
    palette: dict[str, tuple[int, int, int]],
    locale: str,
) -> Image.Image:
    """Draw a clean, faithful Pure Edits Monochrome Light UI preview inside the iPhone screen."""
    screen = Image.new("RGB", (width, height), palette["canvas"])
    draw = ImageDraw.Draw(screen)

    ink = palette["ink"]
    muted = palette["muted"]
    card = palette["card"]
    pill = palette["pill"]
    hairline = palette["hairline"]
    accent = palette["accent"]

    pad = int(width * 0.06)
    top_y = int(height * 0.075)  # Below Dynamic Island / status bar

    font_brand = load_font_for_locale("en-US", size=max(24, int(width * 0.052)), weight="bold")
    font_title = load_font_for_locale("en-US", size=max(22, int(width * 0.042)), weight="bold")
    font_body = load_font_for_locale("en-US", size=max(18, int(width * 0.032)), weight="medium")
    font_small = load_font_for_locale("en-US", size=max(15, int(width * 0.026)), weight="regular")

    # Top bar: Savvy. wordmark + "&" corner ear (matches DESIGN.md)
    draw.text((pad, top_y), "Savvy", fill=ink, font=font_brand)
    word_w = draw.textlength("Savvy", font=font_brand)
    dot_r = max(5, int(width * 0.008))
    draw.ellipse(
        (
            pad + word_w + dot_r,
            top_y + int(width * 0.038),
            pad + word_w + dot_r * 3,
            top_y + int(width * 0.038) + dot_r * 2,
        ),
        fill=accent,
    )
    # Corner ear "&" button
    ear_size = int(width * 0.095)
    ear_x0 = width - pad - ear_size
    draw.ellipse((ear_x0, top_y, ear_x0 + ear_size, top_y + ear_size), fill=ink)
    ear_font = load_font_for_locale("en-US", size=int(ear_size * 0.55), weight="bold")
    ear_w = draw.textlength("&", font=ear_font)
    draw.text((ear_x0 + (ear_size - ear_w) / 2, top_y + ear_size * 0.16), "&", fill=(255, 255, 255), font=ear_font)

    # Golden 3 Main Tabs bar: Saved | Map | Trips
    tab_y = top_y + ear_size + int(height * 0.022)
    tab_labels = ["Saved", "Map", "Trips"]
    active_tab = {
        "capture_sheet": 0,
        "map_stamps": 1,
        "review_evidence": 0,
        "ai_dock": 1,
        "photo_wall": 0,
        "passport_vault": 2,
    }.get(mockup_type, 1)
    tab_x = pad
    for i, label in enumerate(tab_labels):
        tw = int(draw.textlength(label, font=font_body)) + int(width * 0.06)
        th = int(height * 0.036)
        fill_c = ink if i == active_tab else pill
        text_c = (255, 255, 255) if i == active_tab else muted
        draw.rounded_rectangle((tab_x, tab_y, tab_x + tw, tab_y + th), radius=th // 2, fill=fill_c)
        lw = draw.textlength(label, font=font_body)
        draw.text((tab_x + (tw - lw) / 2, tab_y + th * 0.19), label, fill=text_c, font=font_body)
        tab_x += tw + int(width * 0.022)

    body_y = tab_y + int(height * 0.056)
    body_h = height - body_y - int(height * 0.13)

    if mockup_type == "map_stamps" or mockup_type == "ai_dock":
        # Monochrome Apple MapKit-style vector canvas
        map_box = (pad, body_y, width - pad, body_y + body_h)
        draw.rounded_rectangle(map_box, radius=32, fill=(244, 245, 247), outline=hairline, width=2)
        # Subtle road grid lines
        for frac in (0.22, 0.48, 0.74):
            y_line = int(body_y + body_h * frac)
            draw.line((pad + 12, y_line, width - pad - 12, y_line), fill=(255, 255, 255), width=10)
        for frac in (0.28, 0.62):
            x_line = int(pad + (width - 2 * pad) * frac)
            draw.line((x_line, body_y + 12, x_line, body_y + body_h - 12), fill=(255, 255, 255), width=10)
        # Map Stamp photo pins
        pins = [
            (0.28, 0.28, "Fika Fika Cafe"),
            (0.64, 0.42, "Din Tai Fung"),
            (0.40, 0.64, "Simple Kaffa"),
        ]
        for px_f, py_f, pname in pins:
            px = int(pad + (width - 2 * pad) * px_f)
            py = int(body_y + body_h * py_f)
            r = int(width * 0.044)
            draw.ellipse((px - r, py - r, px + r, py + r), fill=(255, 255, 255), outline=ink, width=4)
            draw.ellipse((px - r + 10, py - r + 10, px + r - 10, py + r - 10), fill=card)
            draw.ellipse((px - 7, py - 7, px + 7, py + 7), fill=accent if pname == "Simple Kaffa" else ink)
            lbl_w = int(draw.textlength(pname, font=font_small)) + 24
            draw.rounded_rectangle(
                (px - lbl_w // 2, py + r + 8, px + lbl_w // 2, py + r + 42),
                radius=14,
                fill=(255, 255, 255),
                outline=hairline,
                width=2,
            )
            draw.text((px - lbl_w // 2 + 12, py + r + 13), pname, fill=ink, font=font_small)

        if mockup_type == "ai_dock":
            # Expanded Savvy AI response card grounded in saved places
            card_top = body_y + int(body_h * 0.44)
            draw.rounded_rectangle(
                (pad + 20, card_top, width - pad - 20, body_y + body_h - 20),
                radius=28,
                fill=(255, 255, 255),
                outline=hairline,
                width=2,
            )
            draw.text((pad + 48, card_top + 28), "Savvy AI · From your saved map", fill=muted, font=font_small)
            draw.text((pad + 48, card_top + 68), "Tonight near Da'an (3 saved)", fill=ink, font=font_title)
            for idx, item in enumerate(("1. Yongkang Beef Noodles · 4 min", "2. Simple Kaffa · 7 min", "3. Moonshine Bar · 11 min")):
                iy = card_top + 134 + idx * 72
                draw.rounded_rectangle(
                    (pad + 48, iy, width - pad - 48, iy + 54),
                    radius=16,
                    fill=card,
                )
                draw.text((pad + 68, iy + 13), item, fill=ink, font=font_small)

    elif mockup_type in ("capture_sheet", "review_evidence"):
        # Plan to review sheet with host badges + Edit / Confirm Save bar
        sheet_box = (pad, body_y, width - pad, body_y + body_h)
        draw.rounded_rectangle(sheet_box, radius=32, fill=card, outline=hairline, width=2)
        draw.text((pad + 36, body_y + 34), "Plan to review · 3 clues", fill=ink, font=font_title)
        hosts = [
            ("Fika Fika Cafe · Taipei", "instagram.com", "Verified source"),
            ("Koffee Mameya · Tokyo", "threads.net", "Screenshot OCR"),
            ("Onion Anguk · Seoul", "maps.google.com", "Map list link"),
        ]
        for idx, (title_txt, host_txt, sub_txt) in enumerate(hosts):
            cy = body_y + 110 + idx * int(body_h * 0.22)
            ch = int(body_h * 0.185)
            draw.rounded_rectangle(
                (pad + 28, cy, width - pad - 28, cy + ch),
                radius=24,
                fill=(255, 255, 255),
                outline=hairline,
                width=2,
            )
            # Check circle
            draw.ellipse((pad + 54, cy + 38, pad + 92, cy + 76), fill=ink)
            draw.text((pad + 114, cy + 32), title_txt, fill=ink, font=font_body)
            # Host badge pill
            hw = int(draw.textlength(host_txt, font=font_small)) + 28
            draw.rounded_rectangle((pad + 114, cy + 84, pad + 114 + hw, cy + 120), radius=14, fill=pill)
            draw.text((pad + 128, cy + 90), host_txt, fill=ink, font=font_small)
            draw.text((pad + 128 + hw + 12, cy + 90), sub_txt, fill=muted, font=font_small)

        # 2-button Edit / Confirm Save bar
        btn_y = body_y + body_h - 110
        mid_x = width // 2
        draw.rounded_rectangle((pad + 28, btn_y, mid_x - 10, btn_y + 76), radius=22, fill=(255, 255, 255), outline=hairline, width=2)
        draw.rounded_rectangle((mid_x + 10, btn_y, width - pad - 28, btn_y + 76), radius=22, fill=ink)
        draw.text((pad + 110, btn_y + 21), "Edit", fill=ink, font=font_body)
        draw.text((mid_x + 64, btn_y + 21), "Confirm Save", fill=(255, 255, 255), font=font_body)

    elif mockup_type == "photo_wall":
        # 2-column 3:4 Savvy Saved Gallery Wall
        gutter = int(width * 0.03)
        col_w = (width - 2 * pad - gutter) // 2
        card_h = int(col_w * 1.18)
        places = [
            ("Taipei · 18", "Rufous Coffee"),
            ("Tokyo · 24", "Savoury Ramen"),
            ("Seoul · 12", "Cafe Layered"),
            ("Kyoto · 9", "Weekenders"),
        ]
        tones = [(236, 234, 229), (229, 232, 236), (239, 235, 232), (232, 236, 233)]
        for i, (city_lbl, place_lbl) in enumerate(places):
            col = i % 2
            row = i // 2
            x0 = pad + col * (col_w + gutter)
            y0 = body_y + row * (card_h + gutter)
            if y0 + card_h > body_y + body_h:
                break
            draw.rounded_rectangle((x0, y0, x0 + col_w, y0 + card_h), radius=24, fill=tones[i], outline=hairline, width=2)
            # Bottom label pill
            draw.rounded_rectangle((x0 + 16, y0 + card_h - 94, x0 + col_w - 16, y0 + card_h - 16), radius=16, fill=(255, 255, 255))
            draw.text((x0 + 30, y0 + card_h - 84), city_lbl, fill=muted, font=font_small)
            draw.text((x0 + 30, y0 + card_h - 52), place_lbl, fill=ink, font=font_body)

    else:
        # Savvy Passport + Offline Travel Vault + Show Driver
        draw.rounded_rectangle((pad, body_y, width - pad, body_y + 240), radius=28, fill=card, outline=hairline, width=2)
        draw.text((pad + 36, body_y + 34), "Savvy Passport", fill=ink, font=font_title)
        draw.text((pad + 36, body_y + 88), "63 Map Stamps  ·  6 Cities  ·  Offline Ready", fill=muted, font=font_small)
        stamps = ["TPE", "TYO", "SEL", "KIX"]
        sx = pad + 36
        for code in stamps:
            draw.rounded_rectangle((sx, body_y + 144, sx + 128, body_y + 206), radius=18, fill=(255, 255, 255), outline=hairline, width=2)
            draw.text((sx + 34, body_y + 160), code, fill=ink, font=font_body)
            sx += 146

        # Show Driver high-contrast address card
        drv_y = body_y + 276
        draw.rounded_rectangle((pad, drv_y, width - pad, body_y + body_h), radius=28, fill=ink)
        draw.text((pad + 40, drv_y + 38), "OFFLINE TRAVEL VAULT · SHOW DRIVER", fill=(180, 180, 188), font=font_small)
        draw.text((pad + 40, drv_y + 96), "Simple Kaffa Flagship", fill=(255, 255, 255), font=font_title)
        draw.text((pad + 40, drv_y + 156), "No. 27, Sec. 2, Zhongxiao E. Rd.", fill=(220, 220, 226), font=font_body)
        draw.rounded_rectangle((pad + 40, drv_y + 240, pad + 320, drv_y + 302), radius=18, fill=(255, 255, 255))
        draw.text((pad + 76, drv_y + 256), "Copy Address", fill=ink, font=font_body)

    # Bottom Unified Liquid Glass Search + Savvy AI dock
    dock_h = int(height * 0.068)
    dock_y = height - dock_h - int(height * 0.036)
    draw.rounded_rectangle(
        (pad, dock_y, width - pad, dock_y + dock_h),
        radius=dock_h // 2,
        fill=card,
        outline=hairline,
        width=2,
    )
    draw.text((pad + 42, dock_y + int(dock_h * 0.28)), "Search saved places or ask Savvy AI...", fill=muted, font=font_small)

    # Subtle locale tag at bottom-right of placeholder viewport for offline proofing
    tag_font = load_font_for_locale("en-US", size=max(13, int(width * 0.02)), weight="regular")
    tag_text = f"PREVIEW · {locale}"
    tw = draw.textlength(tag_text, font=tag_font)
    draw.text((width - pad - tw, height - int(height * 0.025)), tag_text, fill=muted, font=tag_font)

    return screen


def render_single_screenshot(
    *,
    device_key: str,
    locale: str,
    slide_meta: dict[str, Any],
    slide_copy: dict[str, Any],
    palette_hex: dict[str, str],
    budget_profile: str,
    raw_image_path: Path | None,
    output_path: Path,
    placeholder: bool,
) -> dict[str, Any]:
    """Render one localized marketing screenshot PNG (strict RGB, exact Apple dimensions)."""
    spec = DEVICE_SPECS[device_key]
    width: int = spec["width"]
    height: int = spec["height"]
    cjk_mode = budget_profile == "cjk" or locale in CJK_LOCALES
    is_rtl = locale in RTL_LOCALES
    text_dir = "rtl" if is_rtl else "ltr"

    palette = {k: _hex_to_rgb(v) for k, v in palette_hex.items()}
    bg_color = palette["editorialCanvas"] if slide_meta.get("accentVariant") == "ivory" else palette["canvas"]
    ink = palette["ink"]
    muted = palette["muted"]
    pill_bg = palette["pill"]
    hairline = palette["hairline"]
    accent = palette["accent"]
    frame_color = palette["deviceFrame"]

    canvas = Image.new("RGBA", (width, height), bg_color + (255,))
    draw = ImageDraw.Draw(canvas)

    # Subtle top hairline accent framing the editorial header
    margin_x = int(width * 0.075)
    max_text_w = width - 2 * margin_x

    # 1. Pill Badge (with tiny Savvy Rose-Coral dot — matches DESIGN.md accent restraint)
    badge_text = slide_copy["badge"].strip()
    badge_font_size = int(width * (0.032 if cjk_mode else 0.029))
    badge_font = load_font_for_locale(locale, size=badge_font_size, weight="medium")
    badge_text_w = _measure_text_width(draw, badge_text, badge_font, text_dir)
    badge_dot_d = int(width * 0.013)
    badge_pad_x = int(width * 0.032)
    badge_gap = int(width * 0.016)
    badge_h = int(height * 0.030 if locale in ("th", "hi", "ar-SA", "he") else height * 0.028)
    badge_w = int(badge_text_w + badge_pad_x * 2 + badge_dot_d + badge_gap)
    badge_x0 = (width - badge_w) // 2
    badge_y0 = int(height * 0.048)

    draw.rounded_rectangle(
        (badge_x0, badge_y0, badge_x0 + badge_w, badge_y0 + badge_h),
        radius=badge_h // 2,
        fill=pill_bg + (255,),
        outline=hairline + (255,),
        width=2,
    )
    dot_y0 = badge_y0 + (badge_h - badge_dot_d) // 2
    try:
        badge_bbox = draw.textbbox((0, 0), badge_text, font=badge_font, direction=text_dir)
    except (TypeError, KeyError, ValueError):
        badge_bbox = draw.textbbox((0, 0), badge_text, font=badge_font)
    badge_text_h = badge_bbox[3] - badge_bbox[1]
    badge_ty = badge_y0 + (badge_h - badge_text_h) // 2 - badge_bbox[1]

    if is_rtl:
        dot_x0 = badge_x0 + badge_w - badge_pad_x - badge_dot_d
        badge_tx = badge_x0 + badge_pad_x
    else:
        dot_x0 = badge_x0 + badge_pad_x
        badge_tx = dot_x0 + badge_dot_d + badge_gap

    draw.ellipse((dot_x0, dot_y0, dot_x0 + badge_dot_d, dot_y0 + badge_dot_d), fill=accent + (255,))
    _draw_text_safe(draw, (badge_tx, badge_ty), badge_text, fill=ink + (255,), font=badge_font, direction=text_dir)

    # 2. Headline (strict 2-line budget, bold/semibold, centered)
    headline_y = badge_y0 + badge_h + int(height * 0.022)
    headline_font, headline_lines = fit_wrapped_text(
        draw,
        slide_copy["headline"].strip(),
        locale,
        weight="bold",
        initial_size=int(width * (0.068 if cjk_mode else (0.060 if locale in ("th", "hi") else 0.066))),
        min_size=int(width * 0.042),
        max_width=max_text_w,
        max_lines=2,
        cjk_mode=cjk_mode,
        direction=text_dir,
    )
    hl_line_h = int(headline_font.size * (1.36 if locale in ("th", "hi", "ar-SA") else 1.24))
    cur_y = headline_y
    for line in headline_lines:
        lw = _measure_text_width(draw, line, headline_font, text_dir)
        _draw_text_safe(draw, ((width - lw) / 2, cur_y), line, fill=ink + (255,), font=headline_font, direction=text_dir)
        cur_y += hl_line_h

    # 3. Subheadline (strict 2-line budget, muted ink, centered)
    sub_y = cur_y + int(height * 0.014)
    sub_font, sub_lines = fit_wrapped_text(
        draw,
        slide_copy["subheadline"].strip(),
        locale,
        weight="regular",
        initial_size=int(width * (0.036 if cjk_mode else (0.033 if locale in ("th", "hi") else 0.035))),
        min_size=int(width * 0.023),
        max_width=max_text_w,
        max_lines=2,
        cjk_mode=cjk_mode,
        direction=text_dir,
    )
    sub_line_h = int(sub_font.size * (1.46 if locale in ("th", "hi", "ar-SA") else 1.38))
    cur_y = sub_y
    for line in sub_lines:
        lw = _measure_text_width(draw, line, sub_font, text_dir)
        _draw_text_safe(draw, ((width - lw) / 2, cur_y), line, fill=muted + (255,), font=sub_font, direction=text_dir)
        cur_y += sub_line_h

    # 4. Sleek iPhone Device Frame anchored below header copy.
    #    Keep inner screen aspect ratio pinned to iPhone 6.9" (1320:2868) so real Simulator
    #    captures fit edge-to-edge with zero horizontal clipping of the dock or side controls.
    phone_top = max(cur_y + int(height * 0.032), int(height * 0.245))
    phone_w = int(width * 0.805)
    outer_radius = int(phone_w * 0.125)
    bezel = int(phone_w * 0.026)
    inner_radius = max(24, outer_radius - bezel)
    screen_w = phone_w - 2 * bezel
    screen_h = int(round(screen_w * (2868.0 / 1320.0)))
    phone_h = screen_h + 2 * bezel
    phone_x0 = (width - phone_w) // 2
    phone_y0 = phone_top

    # Soft ambient drop shadow behind device frame
    shadow_layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    shadow_draw = ImageDraw.Draw(shadow_layer)
    shadow_draw.rounded_rectangle(
        (phone_x0, phone_y0 + 18, phone_x0 + phone_w, phone_y0 + phone_h + 18),
        radius=outer_radius,
        fill=(17, 17, 17, 36),
    )
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=28))
    canvas = Image.alpha_composite(canvas, shadow_layer)
    draw = ImageDraw.Draw(canvas)

    # Outer titanium-dark iPhone chassis + subtle inner edge highlight
    draw.rounded_rectangle(
        (phone_x0, phone_y0, phone_x0 + phone_w, phone_y0 + phone_h),
        radius=outer_radius,
        fill=frame_color + (255,),
        outline=(58, 56, 53, 255),
        width=4,
    )

    screen_x0 = phone_x0 + bezel
    screen_y0 = phone_y0 + bezel
    screen_w = phone_w - 2 * bezel
    screen_h = phone_h - 2 * bezel

    if not placeholder and raw_image_path is not None and raw_image_path.exists():
        with Image.open(raw_image_path) as raw_img:
            screen_img = ImageOps.fit(raw_img.convert("RGB"), (screen_w, screen_h), method=Image.Resampling.LANCZOS)
    else:
        screen_img = _draw_placeholder_app_screen(
            screen_w,
            screen_h,
            slide_meta.get("mockupType", "map_stamps"),
            palette,
            locale,
        )

    # Clip screen image to rounded screen mask
    mask = Image.new("L", (screen_w, screen_h), 0)
    mask_draw = ImageDraw.Draw(mask)
    mask_draw.rounded_rectangle((0, 0, screen_w, screen_h), radius=inner_radius, fill=255)
    canvas.paste(screen_img, (screen_x0, screen_y0), mask)

    # Dynamic Island pill
    island_w = int(screen_w * 0.27)
    island_h = int(screen_w * 0.072)
    island_x0 = screen_x0 + (screen_w - island_w) // 2
    island_y0 = screen_y0 + int(screen_w * 0.028)
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle(
        (island_x0, island_y0, island_x0 + island_w, island_y0 + island_h),
        radius=island_h // 2,
        fill=(14, 14, 14, 255),
    )

    # App Store Connect strictly requires opaque RGB PNGs (no alpha channel).
    final_rgb = canvas.convert("RGB")
    output_path.parent.mkdir(parents=True, exist_ok=True)
    final_rgb.save(output_path, format="PNG", optimize=True)

    return {
        "locale": locale,
        "device": device_key,
        "ascDisplayType": spec["asc_display_type"],
        "slideId": slide_meta["id"],
        "path": str(output_path),
        "width": final_rgb.width,
        "height": final_rgb.height,
        "mode": final_rgb.mode,
        "bytes": output_path.stat().st_size,
    }


def resolve_raw_capture(input_dir: Path | None, locale: str, raw_filename: str) -> Path | None:
    """Resolve raw app capture for any of the 39 ASC locales.

    Lookup priority:
      1. Exact ASC locale directory (`<dir>/<locale>/<file>`, e.g. `zh-Hant/`, `ja/`, `en-US/`)
      2. Savvy in-app language directory (`en/`, `zh-Hant/`, `zh-Hans/`, `ja/`, `ko/`)
      3. English fallback (`en/`, `en-US/`, `shared/`, or `<dir>/<file>`)
    """
    if input_dir is None:
        return None
    in_app = in_app_language_for_locale(locale)
    candidates = [
        input_dir / locale / raw_filename,
        input_dir / in_app / raw_filename,
        input_dir / "en" / raw_filename,
        input_dir / "en-US" / raw_filename,
        input_dir / "shared" / raw_filename,
        input_dir / raw_filename,
    ]
    for path in candidates:
        if path.exists():
            return path
    return None


# ---------------------------------------------------------------------------
# App Store Connect v1 Upload Plan & Live Execution
# ---------------------------------------------------------------------------


def md5_hex(path: Path) -> str:
    digest = hashlib.md5()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_upload_manifest(
    *,
    input_dir: Path,
    app_id: str,
    version_string: str | None,
    device_keys: list[str],
    locales_filter: list[str] | None = None,
) -> dict[str, Any]:
    """Scan rendered PNGs, verify dimensions & RGB mode, and build exact ASC v1 upload plan."""
    sets: list[dict[str, Any]] = []
    errors: list[str] = []
    filter_set = set(locales_filter) if locales_filter else None

    for device_key in device_keys:
        spec = DEVICE_SPECS[device_key]
        display_type = spec["asc_display_type"]
        allowed_dims = ALLOWED_DIMENSIONS_BY_DISPLAY_TYPE[display_type]

        device_dir = input_dir / device_key
        if not device_dir.exists():
            errors.append(f"Missing rendered device directory: {device_dir}")
            continue

        locale_dirs = sorted(p for p in device_dir.iterdir() if p.is_dir())
        for loc_dir in locale_dirs:
            locale = loc_dir.name
            if filter_set is not None and locale not in filter_set:
                continue
            if locale not in OFFICIAL_ASC_LOCALES:
                errors.append(f"Directory '{loc_dir}' is not a valid official ASC locale code.")
                continue

            pngs = sorted(p for p in loc_dir.glob("*.png") if p.is_file())
            if not pngs:
                errors.append(f"No PNG screenshots found in {loc_dir}")
                continue
            if len(pngs) > MAX_SLIDES:
                errors.append(f"[{locale}:{device_key}] Found {len(pngs)} PNGs (Apple max is {MAX_SLIDES}).")
                continue

            screenshots_plan: list[dict[str, Any]] = []
            for order_idx, png_path in enumerate(pngs, start=1):
                with Image.open(png_path) as img:
                    dims = (img.width, img.height)
                    mode = img.mode
                if dims not in allowed_dims:
                    errors.append(
                        f"{png_path}: dimensions {dims[0]}x{dims[1]} not valid for {display_type} "
                        f"(allowed: {sorted(allowed_dims)})."
                    )
                if mode not in ("RGB", "L"):
                    errors.append(
                        f"{png_path}: image mode is {mode}; Apple App Store Connect rejects PNG alpha channels (must be RGB)."
                    )
                size_bytes = png_path.stat().st_size
                checksum = md5_hex(png_path)
                screenshots_plan.append(
                    {
                        "order": order_idx,
                        "fileName": png_path.name,
                        "filePath": str(png_path),
                        "fileSize": size_bytes,
                        "sourceFileChecksum": checksum,
                        "width": dims[0],
                        "height": dims[1],
                        "mode": mode,
                        "reserveRequest": {
                            "method": "POST",
                            "endpoint": f"{ASC_API_BASE}/v1/appScreenshots",
                            "body": {
                                "data": {
                                    "type": "appScreenshots",
                                    "attributes": {
                                        "fileName": png_path.name,
                                        "fileSize": size_bytes,
                                    },
                                    "relationships": {
                                        "appScreenshotSet": {
                                            "data": {
                                                "type": "appScreenshotSets",
                                                "id": f"<set:{locale}:{display_type}>",
                                            }
                                        }
                                    },
                                }
                            },
                        },
                        "commitRequest": {
                            "method": "PATCH",
                            "endpoint": f"{ASC_API_BASE}/v1/appScreenshots/<screenshotId>",
                            "body": {
                                "data": {
                                    "type": "appScreenshots",
                                    "id": "<screenshotId>",
                                    "attributes": {
                                        "uploaded": True,
                                        "sourceFileChecksum": checksum,
                                    },
                                }
                            },
                        },
                    }
                )

            sets.append(
                {
                    "locale": locale,
                    "device": device_key,
                    "screenshotDisplayType": display_type,
                    "ensureSetRequest": {
                        "method": "POST",
                        "endpoint": f"{ASC_API_BASE}/v1/appScreenshotSets",
                        "body": {
                            "data": {
                                "type": "appScreenshotSets",
                                "attributes": {
                                    "screenshotDisplayType": display_type,
                                },
                                "relationships": {
                                    "appStoreVersionLocalization": {
                                        "data": {
                                            "type": "appStoreVersionLocalizations",
                                            "id": f"<localization:{locale}>",
                                        }
                                    }
                                },
                            }
                        },
                    },
                    "screenshots": screenshots_plan,
                }
            )

    return {
        "mode": "dry-run",
        "appId": app_id,
        "version": version_string,
        "apiBase": ASC_API_BASE,
        "totalSets": len(sets),
        "totalScreenshots": sum(len(s["screenshots"]) for s in sets),
        "errors": errors,
        "sets": sets,
    }


def _generate_asc_jwt(issuer_id: str, key_id: str, private_key_path: Path) -> str:
    try:
        import jwt  # type: ignore[import-untyped]
    except ImportError as exc:
        raise RuntimeError(
            "PyJWT + cryptography are required for live ASC API uploads (`pip install PyJWT cryptography`)."
        ) from exc

    private_key = private_key_path.read_text(encoding="utf-8")
    now = int(time.time())
    payload = {
        "iss": issuer_id,
        "iat": now,
        "exp": now + 15 * 60,
        "aud": "appstoreconnect-v1",
    }
    token = jwt.encode(
        payload,
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
    return token.decode("utf-8") if isinstance(token, bytes) else token


def _asc_request(method: str, url: str, token: str, body: dict[str, Any] | None = None) -> dict[str, Any]:
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }
    data_bytes: bytes | None = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        data_bytes = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data_bytes, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            return json.loads(raw.decode("utf-8")) if raw else {}
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"ASC API {method} {url} failed ({exc.code}): {err_body}") from exc


def _upload_binary_chunks(file_path: Path, upload_operations: list[dict[str, Any]]) -> None:
    file_bytes = file_path.read_bytes()
    for op in upload_operations:
        method = op["method"]
        url = op["url"]
        offset = int(op["offset"])
        length = int(op["length"])
        chunk = file_bytes[offset : offset + length]
        headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        req = urllib.request.Request(url, data=chunk, headers=headers, method=method)
        with urllib.request.urlopen(req, timeout=120) as resp:
            if resp.status not in (200, 201, 204):
                raise RuntimeError(f"Chunk upload failed with HTTP {resp.status} for {file_path.name}")


def execute_live_upload(manifest: dict[str, Any]) -> list[dict[str, Any]]:
    issuer_id = os.environ.get("ASC_ISSUER_ID", "").strip()
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    key_path_str = os.environ.get("ASC_PRIVATE_KEY_PATH", "").strip()
    app_id = manifest["appId"]

    if not issuer_id or not key_id or not key_path_str:
        raise RuntimeError(
            "Missing ASC credentials. Set ASC_ISSUER_ID, ASC_KEY_ID, and ASC_PRIVATE_KEY_PATH."
        )
    if not app_id or app_id.startswith("<"):
        raise RuntimeError("Provide a real --app-id or set ASC_APP_ID before --apply --confirm.")

    key_path = Path(key_path_str).expanduser()
    if not key_path.exists():
        raise RuntimeError(f"ASC_PRIVATE_KEY_PATH not found: {key_path}")

    token_refresh_seconds = 10 * 60  # refresh 5m before 15m JWT expiry during large batches
    token_issued_at = time.monotonic()
    token = _generate_asc_jwt(issuer_id, key_id, key_path)

    def current_token() -> str:
        nonlocal token, token_issued_at
        now = time.monotonic()
        if now - token_issued_at >= token_refresh_seconds:
            token = _generate_asc_jwt(issuer_id, key_id, key_path)
            token_issued_at = now
        return token

    # 1. Resolve editable iOS App Store version (enforce editable state even when --version is passed)
    versions_url = f"{ASC_API_BASE}/v1/apps/{urllib.parse.quote(app_id)}/appStoreVersions?filter[platform]=IOS"
    versions = _asc_request("GET", versions_url, current_token()).get("data", [])
    target_version = None
    desired = manifest.get("version")
    editable_states = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"}
    for ver in versions:
        attrs = ver.get("attributes", {})
        state = attrs.get("appStoreState")
        if desired and attrs.get("versionString") == desired:
            if state not in editable_states:
                raise RuntimeError(
                    f"Requested iOS App Store version '{desired}' is in non-editable state '{state}' "
                    f"(expected one of {sorted(editable_states)})."
                )
            target_version = ver
            break
        if not desired and state in editable_states:
            target_version = ver
            break
    if target_version is None:
        if desired:
            raise RuntimeError(f"Requested editable iOS App Store version '{desired}' not found in ASC.")
        raise RuntimeError("No matching editable iOS App Store version found in ASC.")

    version_id = target_version["id"]

    # 2. Fetch existing appStoreVersionLocalizations
    locs_url = f"{ASC_API_BASE}/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations?limit=200"
    loc_items = _asc_request("GET", locs_url, current_token()).get("data", [])
    loc_id_by_code = {item["attributes"]["locale"]: item["id"] for item in loc_items}

    results: list[dict[str, Any]] = []
    for set_plan in manifest["sets"]:
        locale = set_plan["locale"]
        display_type = set_plan["screenshotDisplayType"]
        loc_id = loc_id_by_code.get(locale)
        if not loc_id:
            raise RuntimeError(
                f"Locale '{locale}' does not exist yet on App Store Version {version_id}. "
                "Run asc-localize-metadata.py push first to create version localizations."
            )

        # 3. Get or create appScreenshotSet; when reusing an existing set, clear prior screenshots
        #    first so re-uploads/rollbacks never hit Apple's 10-screenshot cap or 409 reorder errors.
        sets_url = f"{ASC_API_BASE}/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets?limit=50"
        existing_sets = _asc_request("GET", sets_url, current_token()).get("data", [])
        set_id = None
        reused_existing_set = False
        for existing in existing_sets:
            if existing.get("attributes", {}).get("screenshotDisplayType") == display_type:
                set_id = existing["id"]
                reused_existing_set = True
                break

        deleted_ids: list[str] = []
        if reused_existing_set and set_id:
            existing_shots_url = f"{ASC_API_BASE}/v1/appScreenshotSets/{set_id}/appScreenshots?limit=50"
            existing_shots = _asc_request("GET", existing_shots_url, current_token()).get("data", [])
            for old_shot in existing_shots:
                old_id = old_shot["id"]
                _asc_request("DELETE", f"{ASC_API_BASE}/v1/appScreenshots/{old_id}", current_token())
                deleted_ids.append(old_id)
        else:
            created_set = _asc_request(
                "POST",
                f"{ASC_API_BASE}/v1/appScreenshotSets",
                current_token(),
                {
                    "data": {
                        "type": "appScreenshotSets",
                        "attributes": {"screenshotDisplayType": display_type},
                        "relationships": {
                            "appStoreVersionLocalization": {
                                "data": {"type": "appStoreVersionLocalizations", "id": loc_id}
                            }
                        },
                    }
                },
            )
            set_id = created_set["data"]["id"]

        # 4. Reserve -> upload chunks -> commit each screenshot
        uploaded_ids: list[str] = []
        for shot in set_plan["screenshots"]:
            reserved = _asc_request(
                "POST",
                f"{ASC_API_BASE}/v1/appScreenshots",
                current_token(),
                {
                    "data": {
                        "type": "appScreenshots",
                        "attributes": {
                            "fileName": shot["fileName"],
                            "fileSize": shot["fileSize"],
                        },
                        "relationships": {
                            "appScreenshotSet": {
                                "data": {"type": "appScreenshotSets", "id": set_id}
                            }
                        },
                    }
                },
            )
            shot_id = reserved["data"]["id"]
            upload_ops = reserved["data"]["attributes"].get("uploadOperations", [])
            _upload_binary_chunks(Path(shot["filePath"]), upload_ops)
            _asc_request(
                "PATCH",
                f"{ASC_API_BASE}/v1/appScreenshots/{shot_id}",
                current_token(),
                {
                    "data": {
                        "type": "appScreenshots",
                        "id": shot_id,
                        "attributes": {
                            "uploaded": True,
                            "sourceFileChecksum": shot["sourceFileChecksum"],
                        },
                    }
                },
            )
            uploaded_ids.append(shot_id)

        # 5. Enforce deterministic slide order (clean any stray IDs; skip if already ordered)
        current_shots = _asc_request(
            "GET",
            f"{ASC_API_BASE}/v1/appScreenshotSets/{set_id}/appScreenshots?limit=50",
            current_token(),
        ).get("data", [])
        current_ids = [s["id"] for s in current_shots]
        uploaded_set = set(uploaded_ids)
        for stray_id in current_ids:
            if stray_id not in uploaded_set:
                _asc_request("DELETE", f"{ASC_API_BASE}/v1/appScreenshots/{stray_id}", current_token())
        remaining_ids = [sid for sid in current_ids if sid in uploaded_set]
        if remaining_ids != uploaded_ids and len(remaining_ids) == len(uploaded_ids):
            _asc_request(
                "PATCH",
                f"{ASC_API_BASE}/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
                current_token(),
                {"data": [{"type": "appScreenshots", "id": sid} for sid in uploaded_ids]},
            )
        results.append(
            {
                "locale": locale,
                "screenshotDisplayType": display_type,
                "appScreenshotSetId": set_id,
                "deletedExistingScreenshotIds": deleted_ids,
                "uploadedScreenshotIds": uploaded_ids,
            }
        )

    return results


# ---------------------------------------------------------------------------
# CLI Commands
# ---------------------------------------------------------------------------


def _parse_locales_arg(raw: str | None) -> list[str] | None:
    if not raw:
        return None
    parts = [p.strip() for p in raw.split(",") if p.strip()]
    return parts or None


def _resolve_device_keys(device_arg: str) -> list[str]:
    if device_arg == "all":
        return ["6.9", "6.5"]
    if device_arg not in DEVICE_SPECS:
        raise ValueError(f"Unsupported device '{device_arg}'. Choose from: 6.9, 6.9-alt, 6.5, all")
    return [device_arg]


def cmd_validate(args: argparse.Namespace) -> int:
    data = load_copy_json(Path(args.copy))
    result = validate_copy_data(
        data,
        wave=args.wave,
        locales_filter=_parse_locales_arg(args.locale),
        strict=args.strict,
    )
    if args.json:
        print(
            json.dumps(
                {
                    "ok": result.ok,
                    "checkedLocales": result.checked_locales,
                    "readyLocales": result.ready_locales,
                    "pendingLocales": result.pending_locales,
                    "errors": result.errors,
                    "warnings": result.warnings,
                },
                indent=2,
                ensure_ascii=False,
            )
        )
    else:
        status_label = "PASS" if result.ok else "FAIL"
        print(
            f"[{status_label}] Checked {result.checked_locales} locale(s) "
            f"({result.ready_locales} ready, {result.pending_locales} pending)"
        )
        for warning in result.warnings:
            print(f"  WARN:  {warning}")
        for error in result.errors:
            print(f"  ERROR: {error}")
    return 0 if result.ok else 1


def cmd_status(args: argparse.Namespace) -> int:
    data = load_copy_json(Path(args.copy))
    locales_map = data.get("locales", {})
    by_wave: dict[int, dict[str, list[str]]] = {
        1: {"ready": [], "pending": []},
        2: {"ready": [], "pending": []},
        3: {"ready": [], "pending": []},
    }
    for code, entry in locales_map.items():
        w = int(entry.get("wave", 3))
        st = entry.get("status", "pending")
        by_wave.setdefault(w, {"ready": [], "pending": []})
        by_wave[w].setdefault(st, []).append(code)

    total_ready = sum(len(v["ready"]) for v in by_wave.values())
    total_all = len(locales_map)
    print(f"Savvy Screenshot Copy Coverage: {total_ready}/{total_all} ASC locales ready")
    print(f"{'Wave':<8} {'Ready':<8} {'Pending':<8} {'Total':<8} Locales (ready)")
    print("-" * 76)
    for wave_num in (1, 2, 3):
        r = sorted(by_wave[wave_num]["ready"])
        p = sorted(by_wave[wave_num]["pending"])
        preview = ", ".join(r) if r else "-"
        print(f"Wave {wave_num:<3} {len(r):<8} {len(p):<8} {len(r)+len(p):<8} {preview}")
    return 0


def cmd_render(args: argparse.Namespace) -> int:
    data = load_copy_json(Path(args.copy))
    locales_filter = _parse_locales_arg(args.locale)
    effective_wave = args.wave if args.wave is not None else ("all" if locales_filter else "1")
    validation = validate_copy_data(data, wave=effective_wave, locales_filter=locales_filter, strict=False)
    if not validation.ok:
        for err in validation.errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    device_keys = _resolve_device_keys(args.device)
    locales_map = data["locales"]
    selected_locales = _select_locales(locales_map, wave=effective_wave, locales_filter=locales_filter)
    slide_order = data["slideOrder"]
    slide_meta_by_id = {item["id"]: item for item in slide_order}
    palette_hex = data["app"]["palette"]
    en_slides_by_id = {s["id"]: s for s in locales_map["en-US"]["slides"]}

    input_dir = Path(args.input_dir) if args.input_dir else None
    output_dir = Path(args.output_dir)

    jobs: list[dict[str, Any]] = []
    skipped_pending: list[str] = []

    for locale in selected_locales:
        entry = locales_map[locale]
        is_pending = entry.get("status") != "ready"
        if is_pending and not args.include_pending:
            skipped_pending.append(locale)
            continue

        slides_by_id = {s["id"]: s for s in entry["slides"]}
        for device_key in device_keys:
            for meta in slide_order:
                sid = meta["id"]
                if is_pending:
                    base = en_slides_by_id[sid]
                    slide_copy = {
                        "id": sid,
                        "badge": f"{locale} · {base['badge']}",
                        "headline": base["headline"],
                        "subheadline": base["subheadline"],
                    }
                    profile = "latin"
                else:
                    slide_copy = slides_by_id[sid]
                    profile = entry.get("budgetProfile", "latin")

                raw_path = None if args.placeholder else resolve_raw_capture(input_dir, locale, meta["rawFilename"])
                if not args.placeholder and raw_path is None:
                    print(
                        f"ERROR: Missing raw capture '{meta['rawFilename']}' for locale '{locale}' "
                        f"in {input_dir} (pass --placeholder to render preview wireframes).",
                        file=sys.stderr,
                    )
                    return 1

                out_path = output_dir / device_key / locale / f"{sid}.png"
                jobs.append(
                    {
                        "device_key": device_key,
                        "locale": locale,
                        "slide_meta": slide_meta_by_id[sid],
                        "slide_copy": slide_copy,
                        "palette_hex": palette_hex,
                        "budget_profile": profile,
                        "raw_image_path": raw_path,
                        "output_path": out_path,
                        "placeholder": args.placeholder,
                    }
                )

    max_workers = min(8, max(1, (os.cpu_count() or 4)))
    if len(jobs) > 4:
        with ThreadPoolExecutor(max_workers=max_workers) as pool:
            rendered = list(pool.map(lambda kw: render_single_screenshot(**kw), jobs))
    else:
        rendered = [render_single_screenshot(**kw) for kw in jobs]

    if args.json:
        print(
            json.dumps(
                {
                    "renderedCount": len(rendered),
                    "skippedPending": skipped_pending,
                    "outputDir": str(output_dir),
                    "files": rendered,
                },
                indent=2,
                ensure_ascii=False,
            )
        )
    else:
        print(
            f"Rendered {len(rendered)} screenshot(s) into {output_dir} "
            f"(devices: {', '.join(device_keys)}; skipped pending: {len(skipped_pending)})."
        )
        for item in rendered[:12]:
            print(
                f"  - {item['device']} / {item['locale']} / {item['slideId']} -> "
                f"{item['width']}x{item['height']} {item['mode']} ({item['bytes']:,} bytes)"
            )
        if len(rendered) > 12:
            print(f"  ... and {len(rendered) - 12} more file(s)")
    return 0


def cmd_upload(args: argparse.Namespace) -> int:
    if args.apply ^ args.confirm:
        print(
            "SAFETY BLOCK: Live App Store Connect uploads require BOTH --apply AND --confirm. "
            "Omit both flags to run in safe DRY-RUN mode.",
            file=sys.stderr,
        )
        return 2

    device_keys = _resolve_device_keys(args.device)
    app_id = args.app_id or os.environ.get("ASC_APP_ID", "6769216556")
    manifest = build_upload_manifest(
        input_dir=Path(args.input_dir),
        app_id=app_id,
        version_string=args.version,
        device_keys=device_keys,
        locales_filter=_parse_locales_arg(args.locale),
    )

    if manifest["errors"]:
        for err in manifest["errors"]:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    if args.manifest_out:
        out_path = Path(args.manifest_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    if not (args.apply and args.confirm):
        if args.json:
            print(json.dumps(manifest, indent=2, ensure_ascii=False))
        else:
            print(
                f"[DRY-RUN] Upload plan ready: {manifest['totalSets']} appScreenshotSet(s), "
                f"{manifest['totalScreenshots']} screenshot(s) for appId={manifest['appId']}"
            )
            for s in manifest["sets"]:
                print(
                    f"  Set {s['locale']} ({s['device']} -> {s['screenshotDisplayType']}): "
                    f"{len(s['screenshots'])} PNG(s)"
                )
                for shot in s["screenshots"]:
                    print(
                        f"    #{shot['order']} {shot['fileName']} "
                        f"{shot['width']}x{shot['height']} {shot['fileSize']:,}B md5={shot['sourceFileChecksum']}"
                    )
            print("No network requests were made. Pass --apply --confirm with ASC env vars to upload.")
        return 0

    # Live upload path (explicitly guarded by BOTH --apply AND --confirm)
    manifest["mode"] = "live"
    live_results = execute_live_upload(manifest)
    print(json.dumps({"mode": "live", "uploadedSets": live_results}, indent=2, ensure_ascii=False))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="asc-localize-screenshots.py",
        description="Validate, render, and dry-run/upload localized Savvy App Store screenshots.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_val = sub.add_parser("validate", help="Validate screenshot-copy.json against ASC locales and length budgets.")
    p_val.add_argument("--copy", default=str(default_copy_path()), help="Path to screenshot-copy.json")
    p_val.add_argument("--wave", choices=["1", "2", "3", "all"], default="all", help="Filter by rollout wave")
    p_val.add_argument("--locale", help="Comma-separated ASC locale codes to validate")
    p_val.add_argument("--strict", action="store_true", help="Fail if any selected locale is still 'pending'")
    p_val.add_argument("--json", action="store_true", help="Emit JSON summary")
    p_val.set_defaults(func=cmd_validate)

    p_stat = sub.add_parser("status", help="Show Wave 1/2/3 screenshot localization coverage.")
    p_stat.add_argument("--copy", default=str(default_copy_path()), help="Path to screenshot-copy.json")
    p_stat.set_defaults(func=cmd_status)

    p_ren = sub.add_parser("render", help="Render localized 6.9\" / 6.5\" App Store screenshot PNGs.")
    p_ren.add_argument("--copy", default=str(default_copy_path()), help="Path to screenshot-copy.json")
    p_ren.add_argument(
        "--raw-dir",
        "--input-dir",
        dest="input_dir",
        help="Directory containing raw app captures (<lang>/<slide>.png, e.g. en/, zh-Hant/, zh-Hans/, ja/, ko/)",
    )
    p_ren.add_argument("--output-dir", default="build/aso-screenshots", help="Output directory for rendered PNGs")
    p_ren.add_argument("--device", choices=["6.9", "6.9-alt", "6.5", "all"], default="6.9", help="Target Apple display size")
    p_ren.add_argument("--wave", choices=["1", "2", "3", "all"], default=None, help="Wave to render (default: 1, or 'all' when --locale is specified)")
    p_ren.add_argument("--locale", help="Comma-separated ASC locale codes to render")
    p_ren.add_argument("--placeholder", action="store_true", help="Generate offline Pure Edits Monochrome wireframe previews")
    p_ren.add_argument("--include-pending", action="store_true", help="Render pending locales using en-US fallback text")
    p_ren.add_argument("--json", action="store_true", help="Emit JSON manifest of rendered files")
    p_ren.set_defaults(func=cmd_render)

    p_up = sub.add_parser("upload", help="Build ASC v1 screenshot upload manifest (DRY-RUN by default).")
    p_up.add_argument("--input-dir", required=True, help="Directory of rendered PNGs (<device>/<locale>/*.png)")
    p_up.add_argument("--app-id", help="App Store Connect App ID (or set ASC_APP_ID)")
    p_up.add_argument("--version", help="Target iOS version string (e.g. 1.0.1)")
    p_up.add_argument("--device", choices=["6.9", "6.9-alt", "6.5", "all"], default="6.9", help="Device set(s) to upload")
    p_up.add_argument("--locale", help="Comma-separated ASC locale codes to include")
    p_up.add_argument("--manifest-out", help="Write dry-run ASC v1 upload manifest JSON to path")
    p_up.add_argument("--apply", action="store_true", help="Enable live ASC API writes (requires --confirm)")
    p_up.add_argument("--confirm", action="store_true", help="Explicit confirmation for live ASC API writes")
    p_up.add_argument("--json", action="store_true", help="Emit full JSON upload plan to stdout")
    p_up.set_defaults(func=cmd_upload)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
