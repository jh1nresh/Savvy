#!/usr/bin/env python3
"""Savvy App Store Connect Metadata Localization CLI.

Manages, validates, translates, and pushes localized App Store metadata across
all 39 official Apple App Store Connect locales.

Safety invariants:
- `validate`, `status`, `translate` (default --dry-run), and `push` (default
  dry-run) run 100% offline with zero network calls or credentials.
- Live App Store Connect mutations ONLY execute when BOTH `--apply` and
  `--confirm` are explicitly passed with ASC_ISSUER_ID, ASC_KEY_ID, and
  ASC_PRIVATE_KEY_PATH environment variables.
"""

from __future__ import annotations

import argparse
import base64
from dataclasses import asdict, dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from typing import Any
from urllib import error as urllib_error
from urllib import request as urllib_request

ASC_API_BASE = "https://api.appstoreconnect.apple.com/v1"
DEFAULT_METADATA_PATH = (
    Path(__file__).resolve().parent.parent / "docs" / "aso" / "metadata-master.json"
)

# All 39 official Apple App Store Connect locale codes and display names.
OFFICIAL_ASC_LOCALES: dict[str, str] = {
    "ar-SA": "Arabic",
    "ca": "Catalan",
    "cs": "Czech",
    "da": "Danish",
    "de-DE": "German",
    "el": "Greek",
    "en-AU": "English (Australia)",
    "en-CA": "English (Canada)",
    "en-GB": "English (U.K.)",
    "en-US": "English (U.S.)",
    "es-ES": "Spanish (Spain)",
    "es-MX": "Spanish (Mexico)",
    "fi": "Finnish",
    "fr-CA": "French (Canada)",
    "fr-FR": "French",
    "he": "Hebrew",
    "hi": "Hindi",
    "hr": "Croatian",
    "hu": "Hungarian",
    "id": "Indonesian",
    "it": "Italian",
    "ja": "Japanese",
    "ko": "Korean",
    "ms": "Malay",
    "nl-NL": "Dutch",
    "no": "Norwegian",
    "pl": "Polish",
    "pt-BR": "Portuguese (Brazil)",
    "pt-PT": "Portuguese (Portugal)",
    "ro": "Romanian",
    "ru": "Russian",
    "sk": "Slovak",
    "sv": "Swedish",
    "th": "Thai",
    "tr": "Turkish",
    "uk": "Ukrainian",
    "vi": "Vietnamese",
    "zh-Hans": "Chinese (Simplified)",
    "zh-Hant": "Chinese (Traditional)",
}

WAVE_LOCALES: dict[int, tuple[str, ...]] = {
    1: ("en-US", "zh-Hant", "zh-Hans", "ja", "ko", "en-GB", "en-AU", "en-CA"),
    2: (
        "de-DE",
        "fr-FR",
        "es-ES",
        "es-MX",
        "pt-BR",
        "it",
        "nl-NL",
        "sv",
        "vi",
        "th",
        "id",
        "ms",
    ),
    3: (
        "ar-SA",
        "ca",
        "cs",
        "da",
        "el",
        "fi",
        "fr-CA",
        "he",
        "hi",
        "hr",
        "hu",
        "no",
        "pl",
        "pt-PT",
        "ro",
        "ru",
        "sk",
        "tr",
        "uk",
    ),
}

# Apple App Store Connect metadata character limits.
FIELD_LIMITS: dict[str, int] = {
    "name": 30,
    "subtitle": 30,
    "keywords": 100,
    "promotionalText": 170,
    "description": 4000,
    "whatsNew": 4000,
}

APP_INFO_TEXT_FIELDS = ("name", "subtitle")
VERSION_TEXT_FIELDS = ("promotionalText", "keywords", "description", "whatsNew")
REQUIRED_READY_FIELDS = ("name", "subtitle", "keywords", "description")
VALID_STATUSES = frozenset({"ready", "translated", "stub"})
EDITABLE_VERSION_STATES = frozenset(
    {
        "PREPARE_FOR_SUBMISSION",
        "DEVELOPER_REJECTED",
        "REJECTED",
        "METADATA_REJECTED",
        "WAITING_FOR_REVIEW",
    }
)

PLACEHOLDER_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"\bTODO\b"),
    re.compile(r"\bTBD\b"),
    re.compile(r"\bFIXME\b", re.IGNORECASE),
    re.compile(r"\bPLACEHOLDER\b", re.IGNORECASE),
    re.compile(r"LOREM\s+IPSUM", re.IGNORECASE),
    re.compile(r"\[TRANSLATE[^\]]*\]", re.IGNORECASE),
    re.compile(r"\{\{[^}]+\}\}"),
    re.compile(r"<[A-Z0-9_]+>"),
    re.compile(r"\bXXX\b"),
)

CJK_RANGE_RE = re.compile(r"[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]")
TOKEN_SPLIT_RE = re.compile(r"[^\w]+", re.UNICODE)


@dataclass(frozen=True)
class ValidationIssue:
    severity: str  # "error" or "warning"
    locale: str
    field: str
    code: str
    message: str


@dataclass
class ValidationReport:
    errors: list[ValidationIssue]
    warnings: list[ValidationIssue]
    checked_locales: int

    @property
    def ok(self) -> bool:
        return len(self.errors) == 0

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "checkedLocales": self.checked_locales,
            "errorCount": len(self.errors),
            "warningCount": len(self.warnings),
            "errors": [asdict(item) for item in self.errors],
            "warnings": [asdict(item) for item in self.warnings],
        }


def load_metadata(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict) or not isinstance(data.get("locales"), dict):
        raise ValueError(f"Invalid metadata master JSON structure in {path}")
    return data


def save_metadata(path: Path, data: dict[str, Any]) -> None:
    tmp_path = path.with_suffix(path.suffix + ".tmp")
    with tmp_path.open("w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    tmp_path.replace(path)


def expected_wave_for_locale(locale: str) -> int | None:
    for wave_num, codes in WAVE_LOCALES.items():
        if locale in codes:
            return wave_num
    return None


def get_field_value(entry: dict[str, Any], field: str) -> str:
    if field in APP_INFO_TEXT_FIELDS or field == "privacyPolicyUrl":
        container = entry.get("appInfo") or {}
    else:
        container = entry.get("version") or {}
    val = container.get(field, "")
    return "" if val is None else str(val)


def set_field_value(entry: dict[str, Any], field: str, value: str) -> None:
    if field in APP_INFO_TEXT_FIELDS or field == "privacyPolicyUrl":
        entry.setdefault("appInfo", {})[field] = value
    else:
        entry.setdefault("version", {})[field] = value


def _extract_tokens(text: str) -> set[str]:
    raw_tokens = TOKEN_SPLIT_RE.split(text.casefold())
    return {tok for tok in raw_tokens if len(tok) >= 2}


def _find_placeholder(text: str) -> str | None:
    for pattern in PLACEHOLDER_PATTERNS:
        match = pattern.search(text)
        if match:
            return match.group(0)
    return None


def _token_overlaps_heading(keyword: str, heading_text: str, heading_tokens: set[str]) -> bool:
    kw_norm = keyword.strip().casefold()
    if not kw_norm:
        return False
    # Exact token match for space-delimited scripts (Latin, Korean, Cyrillic, etc.)
    kw_parts = _extract_tokens(kw_norm)
    if kw_parts and (kw_parts & heading_tokens):
        return True
    # Substring match for CJK / Kana scripts where words are not space-separated
    if CJK_RANGE_RE.search(kw_norm) and len(kw_norm) >= 2:
        if kw_norm in heading_text.casefold():
            return True
    return False


def validate_locale_entry(locale: str, entry: dict[str, Any]) -> tuple[list[ValidationIssue], list[ValidationIssue]]:
    errors: list[ValidationIssue] = []
    warnings: list[ValidationIssue] = []

    if locale not in OFFICIAL_ASC_LOCALES:
        errors.append(
            ValidationIssue(
                severity="error",
                locale=locale,
                field="locale",
                code="INVALID_LOCALE_CODE",
                message=f"'{locale}' is not one of Apple's 39 official App Store Connect locale codes.",
            )
        )

    expected_wave = expected_wave_for_locale(locale)
    wave = entry.get("wave")
    if expected_wave is not None and wave != expected_wave:
        errors.append(
            ValidationIssue(
                severity="error",
                locale=locale,
                field="wave",
                code="WAVE_MISMATCH",
                message=f"Expected wave {expected_wave} for '{locale}', got {wave!r}.",
            )
        )

    status = entry.get("status", "stub")
    if status not in VALID_STATUSES:
        errors.append(
            ValidationIssue(
                severity="error",
                locale=locale,
                field="status",
                code="INVALID_STATUS",
                message=f"Invalid status {status!r}; expected one of {sorted(VALID_STATUSES)}.",
            )
        )

    # Check URL fields regardless of status.
    for url_field in ("privacyPolicyUrl", "marketingUrl", "supportUrl"):
        url_val = get_field_value(entry, url_field).strip()
        if url_val and not url_val.startswith("https://"):
            errors.append(
                ValidationIssue(
                    severity="error",
                    locale=locale,
                    field=url_field,
                    code="INVALID_URL",
                    message=f"{url_field} must start with 'https://', got {url_val!r}.",
                )
            )

    all_text_fields = APP_INFO_TEXT_FIELDS + VERSION_TEXT_FIELDS
    field_values = {f: get_field_value(entry, f) for f in all_text_fields}
    has_any_content = any(v.strip() for v in field_values.values())

    if status == "stub" and not has_any_content:
        return errors, warnings

    # Required fields for ready/translated locales.
    if status in {"ready", "translated"}:
        for req_field in REQUIRED_READY_FIELDS:
            if not field_values[req_field].strip():
                errors.append(
                    ValidationIssue(
                        severity="error",
                        locale=locale,
                        field=req_field,
                        code="EMPTY_REQUIRED_FIELD",
                        message=f"Required field '{req_field}' is empty for status='{status}'.",
                    )
                )

    # Character limits & placeholder checks.
    for field, limit in FIELD_LIMITS.items():
        val = field_values[field]
        length = len(val)
        if length > limit:
            errors.append(
                ValidationIssue(
                    severity="error",
                    locale=locale,
                    field=field,
                    code="CHAR_LIMIT_EXCEEDED",
                    message=f"Field '{field}' has {length} chars (Apple max {limit}, over by {length - limit}).",
                )
            )
        placeholder = _find_placeholder(val)
        if placeholder:
            issue = ValidationIssue(
                severity="error" if status in {"ready", "translated"} else "warning",
                locale=locale,
                field=field,
                code="UNTRANSLATED_PLACEHOLDER",
                message=f"Untranslated placeholder {placeholder!r} found in '{field}'.",
            )
            if issue.severity == "error":
                errors.append(issue)
            else:
                warnings.append(issue)

    # Keyword linting.
    name_val = field_values["name"]
    subtitle_val = field_values["subtitle"]
    keywords_val = field_values["keywords"]

    # Check word duplication between name and subtitle.
    name_tokens = _extract_tokens(name_val)
    subtitle_tokens = _extract_tokens(subtitle_val)
    shared_heading = sorted(name_tokens & subtitle_tokens)
    if shared_heading:
        warnings.append(
            ValidationIssue(
                severity="warning",
                locale=locale,
                field="subtitle",
                code="SUBTITLE_DUPLICATES_NAME",
                message=f"Subtitle repeats term(s) already in name: {', '.join(shared_heading)}.",
            )
        )

    if keywords_val:
        if "，" in keywords_val:
            warnings.append(
                ValidationIssue(
                    severity="warning",
                    locale=locale,
                    field="keywords",
                    code="KEYWORD_FULLWIDTH_COMMA",
                    message="Keywords contain full-width comma '，'; use ASCII ',' for Apple indexing.",
                )
            )
        if re.search(r",\s+|\s+,", keywords_val):
            warnings.append(
                ValidationIssue(
                    severity="warning",
                    locale=locale,
                    field="keywords",
                    code="KEYWORD_SPACE_AROUND_COMMA",
                    message="Spaces next to commas in keywords waste character budget (use 'a,b' not 'a, b').",
                )
            )

        raw_parts = keywords_val.split(",")
        seen_keywords: set[str] = set()
        heading_combined = f"{name_val} {subtitle_val}"
        heading_tokens = name_tokens | subtitle_tokens

        for part in raw_parts:
            stripped = part.strip()
            if not stripped:
                warnings.append(
                    ValidationIssue(
                        severity="warning",
                        locale=locale,
                        field="keywords",
                        code="KEYWORD_EMPTY_TOKEN",
                        message="Keywords contain an empty segment (extra or trailing comma).",
                    )
                )
                continue
            norm = stripped.casefold()
            if norm in seen_keywords:
                warnings.append(
                    ValidationIssue(
                        severity="warning",
                        locale=locale,
                        field="keywords",
                        code="KEYWORD_DUPLICATE_INTERNAL",
                        message=f"Duplicate keyword '{stripped}' inside keywords list.",
                    )
                )
            seen_keywords.add(norm)

            if _token_overlaps_heading(stripped, heading_combined, heading_tokens):
                warnings.append(
                    ValidationIssue(
                        severity="warning",
                        locale=locale,
                        field="keywords",
                        code="KEYWORD_DUPLICATES_NAME_OR_SUBTITLE",
                        message=f"Keyword '{stripped}' repeats a term already indexed in name/subtitle.",
                    )
                )

    return errors, warnings


def select_locales(
    data: dict[str, Any],
    wave: str = "all",
    locales: list[str] | None = None,
) -> list[str]:
    all_keys = list(data["locales"].keys())
    if locales:
        requested = []
        for code in locales:
            if code not in data["locales"]:
                raise ValueError(f"Locale '{code}' not found in metadata file.")
            if code not in requested:
                requested.append(code)
        return requested
    if wave == "all":
        return all_keys
    wave_int = int(wave)
    return [code for code in all_keys if data["locales"][code].get("wave") == wave_int]


def validate_metadata(
    data: dict[str, Any],
    wave: str = "all",
    locales: list[str] | None = None,
) -> ValidationReport:
    errors: list[ValidationIssue] = []
    warnings: list[ValidationIssue] = []
    all_entries: dict[str, Any] = data["locales"]

    if wave == "all" and not locales:
        missing = sorted(set(OFFICIAL_ASC_LOCALES.keys()) - set(all_entries.keys()))
        for code in missing:
            errors.append(
                ValidationIssue(
                    severity="error",
                    locale=code,
                    field="locale",
                    code="MISSING_OFFICIAL_LOCALE",
                    message=f"Official Apple ASC locale '{code}' ({OFFICIAL_ASC_LOCALES[code]}) is missing.",
                )
            )
        waves_section = data.get("waves")
        if isinstance(waves_section, dict):
            for wave_num, expected_codes in WAVE_LOCALES.items():
                declared = (waves_section.get(str(wave_num)) or {}).get("locales")
                if declared is not None and set(declared) != set(expected_codes):
                    errors.append(
                        ValidationIssue(
                            severity="error",
                            locale=f"wave-{wave_num}",
                            field="waves",
                            code="WAVE_DEFINITION_MISMATCH",
                            message=f"waves.{wave_num}.locales does not match canonical Wave {wave_num} locale set.",
                        )
                    )

    selected = select_locales(data, wave=wave, locales=locales)
    for code in selected:
        loc_errors, loc_warnings = validate_locale_entry(code, all_entries[code])
        errors.extend(loc_errors)
        warnings.extend(loc_warnings)

    return ValidationReport(errors=errors, warnings=warnings, checked_locales=len(selected))


def compute_status(data: dict[str, Any]) -> dict[str, Any]:
    entries: dict[str, Any] = data["locales"]
    waves_summary: dict[str, dict[str, Any]] = {}
    totals = {"total": 0, "ready": 0, "translated": 0, "stub": 0}

    for wave_num in (1, 2, 3):
        codes = [c for c, v in entries.items() if v.get("wave") == wave_num]
        counts = {"total": len(codes), "ready": 0, "translated": 0, "stub": 0}
        by_status: dict[str, list[str]] = {"ready": [], "translated": [], "stub": []}
        for code in codes:
            st = entries[code].get("status", "stub")
            if st not in counts:
                st = "stub"
            counts[st] += 1
            by_status[st].append(code)
        completed = counts["ready"] + counts["translated"]
        pct = round((completed / counts["total"] * 100.0), 1) if counts["total"] else 0.0
        waves_summary[str(wave_num)] = {
            **counts,
            "completed": completed,
            "percentComplete": pct,
            "localesByStatus": by_status,
        }
        for key in totals:
            totals[key] += counts[key]

    total_completed = totals["ready"] + totals["translated"]
    total_pct = round((total_completed / totals["total"] * 100.0), 1) if totals["total"] else 0.0

    utilization: dict[str, dict[str, str]] = {}
    for code, entry in entries.items():
        if entry.get("status") in {"ready", "translated"}:
            utilization[code] = {
                f: f"{len(get_field_value(entry, f))}/{FIELD_LIMITS[f]}"
                for f in ("name", "subtitle", "keywords", "promotionalText")
            }

    return {
        "app": data.get("app", {}),
        "totalLocales": totals["total"],
        "ready": totals["ready"],
        "translated": totals["translated"],
        "stub": totals["stub"],
        "completed": total_completed,
        "percentComplete": total_pct,
        "waves": waves_summary,
        "charUtilization": utilization,
    }


def format_status_table(summary: dict[str, Any]) -> str:
    app = summary.get("app", {})
    lines = [
        f"Savvy App Store Metadata Coverage — {app.get('name', 'Savvy')} v{app.get('version', '?')} (Apple ID: {app.get('appleId', '?')})",
        "",
        f"{'Wave':<10} {'Total':>6} {'Ready':>6} {'Trans':>6} {'Stub':>6} {'Done %':>8}",
        "-" * 48,
    ]
    for wave_key in ("1", "2", "3"):
        w = summary["waves"][wave_key]
        lines.append(
            f"{'Wave ' + wave_key:<10} {w['total']:>6} {w['ready']:>6} {w['translated']:>6} {w['stub']:>6} {w['percentComplete']:>7.1f}%"
        )
    lines.append("-" * 48)
    lines.append(
        f"{'TOTAL':<10} {summary['totalLocales']:>6} {summary['ready']:>6} {summary['translated']:>6} {summary['stub']:>6} {summary['percentComplete']:>7.1f}%"
    )

    util = summary.get("charUtilization") or {}
    if util:
        lines.extend(
            [
                "",
                "Authored Locale Character Budgets:",
                f"{'Locale':<10} {'Name(/30)':>10} {'Sub(/30)':>10} {'KW(/100)':>10} {'Promo(/170)':>12}",
                "-" * 56,
            ]
        )
        for code, fields in util.items():
            lines.append(
                f"{code:<10} {fields['name']:>10} {fields['subtitle']:>10} {fields['keywords']:>10} {fields['promotionalText']:>12}"
            )
    return "\n".join(lines)


def build_translation_prompt_packet(
    data: dict[str, Any],
    target_locale: str,
    source_locale: str = "en-US",
    feedback: list[str] | None = None,
) -> dict[str, Any]:
    if source_locale not in data["locales"]:
        raise ValueError(f"Source locale '{source_locale}' not found in metadata.")
    if target_locale not in data["locales"]:
        raise ValueError(f"Target locale '{target_locale}' not found in metadata.")

    source_entry = data["locales"][source_locale]
    target_entry = data["locales"][target_locale]
    language_name = target_entry.get("languageName") or OFFICIAL_ASC_LOCALES.get(
        target_locale, target_locale
    )

    source_fields = {
        "name": get_field_value(source_entry, "name"),
        "subtitle": get_field_value(source_entry, "subtitle"),
        "promotionalText": get_field_value(source_entry, "promotionalText"),
        "keywords": get_field_value(source_entry, "keywords"),
        "description": get_field_value(source_entry, "description"),
        "whatsNew": get_field_value(source_entry, "whatsNew"),
    }

    system_prompt = (
        "You are an expert App Store Optimization (ASO) localizer for iOS apps. "
        "Translate and adapt Savvy's App Store metadata naturally for the target storefront. "
        "Respond ONLY with a single valid JSON object containing exact keys: "
        "name, subtitle, promotionalText, keywords, description, whatsNew."
    )

    rules = [
        f"Target locale: {target_locale} ({language_name}).",
        "Keep the brand name 'Savvy' and 'Savvy Pro' unchanged.",
        "Preserve factual commercial limits: free plan includes 15 confirmed saved places and 10 Savvy AI requests/day; Savvy Pro annual includes a 7-day free trial for eligible new subscribers.",
        "Preserve all legal/support URLs exactly (https://savvy.jeezlabs.io/privacy, https://savvy.jeezlabs.io/terms, https://savvy.jeezlabs.io/support).",
        "STRICT APPLE CHARACTER LIMITS (hard ceiling, never exceed):",
        f"  - name: <= {FIELD_LIMITS['name']} characters",
        f"  - subtitle: <= {FIELD_LIMITS['subtitle']} characters",
        f"  - keywords: <= {FIELD_LIMITS['keywords']} characters",
        f"  - promotionalText: <= {FIELD_LIMITS['promotionalText']} characters",
        f"  - description: <= {FIELD_LIMITS['description']} characters",
        f"  - whatsNew: <= {FIELD_LIMITS['whatsNew']} characters",
        "ASO KEYWORD RULES:",
        "  - Use ASCII commas ',' with NO spaces after commas (e.g. 'cafe,restaurant,trip').",
        "  - NEVER repeat words already used in name or subtitle inside keywords.",
        "  - NEVER include third-party trademarks (Instagram, TikTok, Google, Threads, Xiaohongshu) in name, subtitle, or keywords.",
        "  - Do NOT include emojis or placeholder markers like TODO/TBD.",
    ]
    if feedback:
        rules.append("FIX THESE VALIDATION FAILURES FROM THE PREVIOUS ATTEMPT:")
        for item in feedback:
            rules.append(f"  - {item}")

    user_prompt = (
        "\n".join(rules)
        + "\n\nSOURCE METADATA ("
        + source_locale
        + "):\n"
        + json.dumps(source_fields, ensure_ascii=False, indent=2)
    )

    return {
        "locale": target_locale,
        "languageName": language_name,
        "wave": target_entry.get("wave"),
        "sourceLocale": source_locale,
        "limits": dict(FIELD_LIMITS),
        "systemPrompt": system_prompt,
        "userPrompt": user_prompt,
        "sourceMetadata": source_fields,
    }


def _strip_json_fences(raw_text: str) -> str:
    text = raw_text.strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text)
        text = re.sub(r"\s*```$", "", text)
    return text.strip()


def _call_gemini_json(
    packet: dict[str, Any], api_key: str, model: str = "gemini-2.5-flash"
) -> dict[str, str]:
    url = (
        f"https://generativelanguage.googleapis.com/v1beta/models/"
        f"{model}:generateContent?key={api_key}"
    )
    payload = {
        "systemInstruction": {"parts": [{"text": packet["systemPrompt"]}]},
        "contents": [{"role": "user", "parts": [{"text": packet["userPrompt"]}]}],
        "generationConfig": {
            "temperature": 0.3,
            "responseMimeType": "application/json",
        },
    }
    req = urllib_request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib_request.urlopen(req, timeout=60) as resp:
        body = json.loads(resp.read().decode("utf-8"))
    candidates = body.get("candidates") or []
    if not candidates:
        raise RuntimeError(f"Gemini returned no candidates: {body}")
    text = candidates[0]["content"]["parts"][0]["text"]
    parsed = json.loads(_strip_json_fences(text))
    if not isinstance(parsed, dict):
        raise ValueError("Gemini output was not a JSON object.")
    return {k: str(v) for k, v in parsed.items()}


def _call_openai_json(
    packet: dict[str, Any], api_key: str, model: str = "gpt-4o-mini"
) -> dict[str, str]:
    url = "https://api.openai.com/v1/chat/completions"
    payload = {
        "model": model,
        "temperature": 0.3,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": packet["systemPrompt"]},
            {"role": "user", "content": packet["userPrompt"]},
        ],
    }
    req = urllib_request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )
    with urllib_request.urlopen(req, timeout=60) as resp:
        body = json.loads(resp.read().decode("utf-8"))
    text = body["choices"][0]["message"]["content"]
    parsed = json.loads(_strip_json_fences(text))
    if not isinstance(parsed, dict):
        raise ValueError("OpenAI output was not a JSON object.")
    return {k: str(v) for k, v in parsed.items()}


def resolve_llm_provider(provider: str) -> tuple[str, str]:
    gemini_key = os.environ.get("GEMINI_API_KEY", "").strip()
    openai_key = os.environ.get("OPENAI_API_KEY", "").strip()
    if provider == "gemini":
        if not gemini_key:
            raise RuntimeError("GEMINI_API_KEY is not set.")
        return "gemini", gemini_key
    if provider == "openai":
        if not openai_key:
            raise RuntimeError("OPENAI_API_KEY is not set.")
        return "openai", openai_key
    if gemini_key:
        return "gemini", gemini_key
    if openai_key:
        return "openai", openai_key
    raise RuntimeError(
        "No LLM API key found. Set GEMINI_API_KEY or OPENAI_API_KEY, or run with --dry-run."
    )


def translate_locale_live(
    data: dict[str, Any],
    target_locale: str,
    source_locale: str,
    provider: str,
    api_key: str,
    model: str | None = None,
    max_retries: int = 3,
) -> dict[str, Any]:
    feedback: list[str] = []
    last_errors: list[ValidationIssue] = []

    for attempt in range(1, max_retries + 1):
        packet = build_translation_prompt_packet(
            data, target_locale, source_locale=source_locale, feedback=feedback
        )
        if provider == "gemini":
            result = _call_gemini_json(
                packet, api_key, model=model or "gemini-2.5-flash"
            )
        else:
            result = _call_openai_json(packet, api_key, model=model or "gpt-4o-mini")

        candidate = json.loads(json.dumps(data["locales"][target_locale]))
        candidate["status"] = "translated"
        candidate["sourceLocale"] = source_locale
        for field in APP_INFO_TEXT_FIELDS + VERSION_TEXT_FIELDS:
            if field in result:
                set_field_value(candidate, field, result[field].strip())

        errors, warnings = validate_locale_entry(target_locale, candidate)
        if not errors:
            candidate["notes"] = (
                f"Translated via {provider} ({model or 'default'}) on attempt {attempt}; "
                f"{len(warnings)} ASO warning(s)."
            )
            return candidate

        last_errors = errors
        feedback = [f"[{err.field}] {err.message}" for err in errors]

    err_summary = "; ".join(f"{e.field}: {e.message}" for e in last_errors)
    raise RuntimeError(
        f"Translation for '{target_locale}' failed validation after {max_retries} attempts: {err_summary}"
    )


def build_app_info_localization_payload(
    locale: str,
    entry: dict[str, Any],
    app_info_id: str,
    existing_localization_id: str | None = None,
) -> dict[str, Any]:
    attributes: dict[str, Any] = {
        "name": get_field_value(entry, "name"),
        "subtitle": get_field_value(entry, "subtitle"),
    }
    privacy_url = get_field_value(entry, "privacyPolicyUrl").strip()
    if privacy_url:
        attributes["privacyPolicyUrl"] = privacy_url

    if existing_localization_id:
        return {
            "method": "PATCH",
            "endpoint": f"{ASC_API_BASE}/appInfoLocalizations/{existing_localization_id}",
            "body": {
                "data": {
                    "type": "appInfoLocalizations",
                    "id": existing_localization_id,
                    "attributes": attributes,
                }
            },
        }

    return {
        "method": "POST",
        "endpoint": f"{ASC_API_BASE}/appInfoLocalizations",
        "body": {
            "data": {
                "type": "appInfoLocalizations",
                "attributes": {"locale": locale, **attributes},
                "relationships": {
                    "appInfo": {
                        "data": {"type": "appInfos", "id": app_info_id}
                    }
                },
            }
        },
    }


def build_version_localization_payload(
    locale: str,
    entry: dict[str, Any],
    version_id: str,
    existing_localization_id: str | None = None,
    skip_whats_new: bool = False,
) -> dict[str, Any]:
    attributes: dict[str, Any] = {
        "description": get_field_value(entry, "description"),
        "keywords": get_field_value(entry, "keywords"),
        "promotionalText": get_field_value(entry, "promotionalText"),
    }
    whats_new = get_field_value(entry, "whatsNew")
    if whats_new and not skip_whats_new:
        attributes["whatsNew"] = whats_new

    marketing_url = get_field_value(entry, "marketingUrl").strip()
    if marketing_url:
        attributes["marketingUrl"] = marketing_url
    support_url = get_field_value(entry, "supportUrl").strip()
    if support_url:
        attributes["supportUrl"] = support_url

    if existing_localization_id:
        return {
            "method": "PATCH",
            "endpoint": f"{ASC_API_BASE}/appStoreVersionLocalizations/{existing_localization_id}",
            "body": {
                "data": {
                    "type": "appStoreVersionLocalizations",
                    "id": existing_localization_id,
                    "attributes": attributes,
                }
            },
        }

    return {
        "method": "POST",
        "endpoint": f"{ASC_API_BASE}/appStoreVersionLocalizations",
        "body": {
            "data": {
                "type": "appStoreVersionLocalizations",
                "attributes": {"locale": locale, **attributes},
                "relationships": {
                    "appStoreVersion": {
                        "data": {"type": "appStoreVersions", "id": version_id}
                    }
                },
            }
        },
    }


def build_push_plan(
    data: dict[str, Any],
    wave: str = "all",
    locales: list[str] | None = None,
    app_id: str | None = None,
    app_info_id: str = "<APP_INFO_ID>",
    version_id: str = "<APP_STORE_VERSION_ID>",
    include_translated: bool = False,
    skip_whats_new: bool = False,
    existing_app_info_ids: dict[str, str] | None = None,
    existing_version_ids: dict[str, str] | None = None,
) -> dict[str, Any]:
    allowed_statuses = {"ready", "translated"} if include_translated else {"ready"}
    selected = select_locales(data, wave=wave, locales=locales)
    pushable = [
        code
        for code in selected
        if data["locales"][code].get("status") in allowed_statuses
    ]
    skipped = [code for code in selected if code not in pushable]

    if pushable:
        report = validate_metadata(data, wave=wave, locales=pushable)
        if not report.ok:
            details = "; ".join(
                f"{e.locale}.{e.field}: {e.message}" for e in report.errors
            )
            raise ValueError(f"Refusing to build push plan — validation errors: {details}")

    existing_info = existing_app_info_ids or {}
    existing_ver = existing_version_ids or {}

    operations: list[dict[str, Any]] = []
    for code in pushable:
        entry = data["locales"][code]
        operations.append(
            {
                "locale": code,
                "wave": entry.get("wave"),
                "status": entry.get("status"),
                "appInfoLocalization": build_app_info_localization_payload(
                    code,
                    entry,
                    app_info_id=app_info_id,
                    existing_localization_id=existing_info.get(code),
                ),
                "appStoreVersionLocalization": build_version_localization_payload(
                    code,
                    entry,
                    version_id=version_id,
                    existing_localization_id=existing_ver.get(code),
                    skip_whats_new=skip_whats_new,
                ),
            }
        )

    return {
        "mode": "dry-run",
        "appId": app_id or data.get("app", {}).get("appleId", ""),
        "appInfoId": app_info_id,
        "versionId": version_id,
        "includedStatuses": sorted(allowed_statuses),
        "pushLocaleCount": len(pushable),
        "skippedLocaleCount": len(skipped),
        "skippedLocales": skipped,
        "operations": operations,
    }


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _der_to_raw_ecdsa_rs(der_sig: bytes, coord_size: int = 32) -> bytes:
    """Convert ASN.1 DER-encoded ECDSA signature to raw R||S format (RFC 7515 ES256)."""
    if len(der_sig) < 8 or der_sig[0] != 0x30:
        raise ValueError("Invalid DER ECDSA signature header.")
    idx = 2 if der_sig[1] < 0x80 else 2 + (der_sig[1] & 0x7F)
    if der_sig[idx] != 0x02:
        raise ValueError("Missing INTEGER tag for R in DER signature.")
    r_len = der_sig[idx + 1]
    r_start = idx + 2
    r_bytes = der_sig[r_start : r_start + r_len]
    s_idx = r_start + r_len
    if der_sig[s_idx] != 0x02:
        raise ValueError("Missing INTEGER tag for S in DER signature.")
    s_len = der_sig[s_idx + 1]
    s_start = s_idx + 2
    s_bytes = der_sig[s_start : s_start + s_len]

    r_int = int.from_bytes(r_bytes, "big")
    s_int = int.from_bytes(s_bytes, "big")
    return r_int.to_bytes(coord_size, "big") + s_int.to_bytes(coord_size, "big")


def generate_asc_jwt(
    issuer_id: str,
    key_id: str,
    private_key_path: Path,
    ttl_seconds: int = 1200,
) -> str:
    if ttl_seconds > 1200:
        raise ValueError("Apple ASC JWT lifetime must not exceed 1200 seconds (20 minutes).")
    if not private_key_path.is_file():
        raise FileNotFoundError(f"ASC private key file not found: {private_key_path}")

    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {
        "iss": issuer_id,
        "iat": now,
        "exp": now + ttl_seconds,
        "aud": "appstoreconnect-v1",
    }

    try:
        import jwt  # type: ignore[import-not-found]

        key_pem = private_key_path.read_text(encoding="utf-8")
        token = jwt.encode(payload, key_pem, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})
        return token if isinstance(token, str) else token.decode("ascii")
    except ImportError:
        pass

    signing_input = (
        f"{_b64url(json.dumps(header, separators=(',', ':')).encode('utf-8'))}."
        f"{_b64url(json.dumps(payload, separators=(',', ':')).encode('utf-8'))}"
    ).encode("ascii")

    with tempfile.NamedTemporaryFile(delete=False) as tmp_in:
        tmp_in.write(signing_input)
        tmp_in_path = Path(tmp_in.name)
    try:
        proc = subprocess.run(
            [
                "openssl",
                "dgst",
                "-sha256",
                "-sign",
                str(private_key_path),
                str(tmp_in_path),
            ],
            check=True,
            capture_output=True,
        )
        raw_sig = _der_to_raw_ecdsa_rs(proc.stdout, coord_size=32)
    finally:
        tmp_in_path.unlink(missing_ok=True)

    return f"{signing_input.decode('ascii')}.{_b64url(raw_sig)}"


def _asc_request(
    method: str,
    url: str,
    token: str,
    body: dict[str, Any] | None = None,
) -> dict[str, Any]:
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }
    encoded_body = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        encoded_body = json.dumps(body).encode("utf-8")

    req = urllib_request.Request(url, data=encoded_body, headers=headers, method=method)
    try:
        with urllib_request.urlopen(req, timeout=60) as resp:
            raw = resp.read().decode("utf-8")
            return json.loads(raw) if raw else {}
    except urllib_error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"ASC API {method} {url} failed ({exc.code}): {err_body}") from exc


def _resolve_live_asc_credentials() -> tuple[str, str, Path]:
    issuer_id = os.environ.get("ASC_ISSUER_ID", "").strip()
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    key_path_str = os.environ.get("ASC_PRIVATE_KEY_PATH", "").strip()
    missing = [
        name
        for name, val in (
            ("ASC_ISSUER_ID", issuer_id),
            ("ASC_KEY_ID", key_id),
            ("ASC_PRIVATE_KEY_PATH", key_path_str),
        )
        if not val
    ]
    if missing:
        raise RuntimeError(
            f"Missing required App Store Connect environment variable(s): {', '.join(missing)}"
        )
    key_path = Path(key_path_str).expanduser()
    if not key_path.is_file():
        raise FileNotFoundError(f"ASC_PRIVATE_KEY_PATH does not exist: {key_path}")
    return issuer_id, key_id, key_path


def select_editable_app_info_id(info_list: list[dict[str, Any]], app_id: str) -> str:
    if not info_list:
        raise RuntimeError(f"No appInfos found for app {app_id}.")
    editable = [
        info
        for info in info_list
        if (
            (info.get("attributes") or {}).get("state") in EDITABLE_VERSION_STATES
            or (info.get("attributes") or {}).get("appStoreState") in EDITABLE_VERSION_STATES
        )
    ]
    if not editable:
        states = [
            (info.get("attributes") or {}).get("state")
            or (info.get("attributes") or {}).get("appStoreState")
            or "UNKNOWN"
            for info in info_list
        ]
        raise RuntimeError(
            f"No editable appInfo found for app {app_id} (found states: {', '.join(states)}). "
            "Pass --app-info-id explicitly."
        )
    return str(editable[0]["id"])


def execute_live_push(
    data: dict[str, Any],
    wave: str,
    locales: list[str] | None,
    app_id: str,
    app_info_id: str | None,
    version_id: str | None,
    include_translated: bool,
    skip_whats_new: bool,
) -> dict[str, Any]:
    issuer_id, key_id, key_path = _resolve_live_asc_credentials()
    token = generate_asc_jwt(issuer_id, key_id, key_path)

    resolved_app_info_id = app_info_id
    if not resolved_app_info_id:
        infos = _asc_request("GET", f"{ASC_API_BASE}/apps/{app_id}/appInfos?limit=10", token)
        info_list = infos.get("data") or []
        resolved_app_info_id = select_editable_app_info_id(info_list, app_id)

    resolved_version_id = version_id
    if not resolved_version_id:
        versions = _asc_request(
            "GET",
            f"{ASC_API_BASE}/apps/{app_id}/appStoreVersions?filter[platform]=IOS&limit=10",
            token,
        )
        version_list = versions.get("data") or []
        editable = [
            v
            for v in version_list
            if (v.get("attributes") or {}).get("appStoreState") in EDITABLE_VERSION_STATES
        ]
        if not editable:
            raise RuntimeError(
                f"No editable iOS appStoreVersion found for app {app_id}. Pass --version-id explicitly."
            )
        resolved_version_id = editable[0]["id"]

    existing_info_resp = _asc_request(
        "GET",
        f"{ASC_API_BASE}/appInfos/{resolved_app_info_id}/appInfoLocalizations?limit=200",
        token,
    )
    existing_info_map = {
        item["attributes"]["locale"]: item["id"]
        for item in existing_info_resp.get("data") or []
        if "attributes" in item and "locale" in item["attributes"]
    }

    existing_ver_resp = _asc_request(
        "GET",
        f"{ASC_API_BASE}/appStoreVersions/{resolved_version_id}/appStoreVersionLocalizations?limit=200",
        token,
    )
    existing_ver_map = {
        item["attributes"]["locale"]: item["id"]
        for item in existing_ver_resp.get("data") or []
        if "attributes" in item and "locale" in item["attributes"]
    }

    plan = build_push_plan(
        data,
        wave=wave,
        locales=locales,
        app_id=app_id,
        app_info_id=resolved_app_info_id,
        version_id=resolved_version_id,
        include_translated=include_translated,
        skip_whats_new=skip_whats_new,
        existing_app_info_ids=existing_info_map,
        existing_version_ids=existing_ver_map,
    )
    plan["mode"] = "live"

    info_results: dict[str, tuple[str, str | None]] = {}
    for op in plan["operations"]:
        info_op = op["appInfoLocalization"]
        info_resp = _asc_request(info_op["method"], info_op["endpoint"], token, info_op["body"])
        info_results[op["locale"]] = (
            info_op["method"],
            (info_resp.get("data") or {}).get("id"),
        )

    # Apple automatically creates stub appStoreVersionLocalizations when new
    # appInfoLocalizations are posted; refresh the map before writing version metadata.
    refreshed_ver_resp = _asc_request(
        "GET",
        f"{ASC_API_BASE}/appStoreVersions/{resolved_version_id}/appStoreVersionLocalizations?limit=200",
        token,
    )
    refreshed_ver_map = {
        item["attributes"]["locale"]: item["id"]
        for item in refreshed_ver_resp.get("data") or []
        if "attributes" in item and "locale" in item["attributes"]
    }

    results: list[dict[str, Any]] = []
    for op in plan["operations"]:
        loc = op["locale"]
        ver_op = dict(op["appStoreVersionLocalization"])
        if ver_op["method"] == "POST" and loc in refreshed_ver_map:
            existing_ver_id = refreshed_ver_map[loc]
            attrs = dict((ver_op["body"].get("data") or {}).get("attributes") or {})
            attrs.pop("locale", None)
            ver_op = {
                "method": "PATCH",
                "endpoint": f"{ASC_API_BASE}/appStoreVersionLocalizations/{existing_ver_id}",
                "body": {
                    "data": {
                        "type": "appStoreVersionLocalizations",
                        "id": existing_ver_id,
                        "attributes": attrs,
                    }
                },
            }
        ver_resp = _asc_request(ver_op["method"], ver_op["endpoint"], token, ver_op["body"])
        info_method, info_loc_id = info_results[loc]
        results.append(
            {
                "locale": loc,
                "appInfoMethod": info_method,
                "appInfoLocalizationId": info_loc_id,
                "versionMethod": ver_op["method"],
                "versionLocalizationId": (ver_resp.get("data") or {}).get("id"),
            }
        )
    plan["results"] = results
    return plan


def cmd_validate(args: argparse.Namespace) -> int:
    data = load_metadata(Path(args.file))
    report = validate_metadata(data, wave=args.wave, locales=args.locale)
    if args.json:
        print(json.dumps(report.to_dict(), ensure_ascii=False, indent=2))
    else:
        print(
            f"Validated {report.checked_locales} locale(s): "
            f"{len(report.errors)} error(s), {len(report.warnings)} warning(s)."
        )
        for err in report.errors:
            print(f"  [ERROR]   {err.locale}.{err.field} ({err.code}): {err.message}")
        for warn in report.warnings:
            print(f"  [WARNING] {warn.locale}.{warn.field} ({warn.code}): {warn.message}")

    if report.errors:
        return 1
    if args.strict and report.warnings:
        return 1
    return 0


def cmd_status(args: argparse.Namespace) -> int:
    data = load_metadata(Path(args.file))
    summary = compute_status(data)
    if args.json:
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    else:
        print(format_status_table(summary))
    return 0


def cmd_translate(args: argparse.Namespace) -> int:
    metadata_path = Path(args.file)
    data = load_metadata(metadata_path)
    selected = select_locales(data, wave=args.wave, locales=args.locale)

    targets = [
        code
        for code in selected
        if code != args.source
        and (args.overwrite or data["locales"][code].get("status") != "ready")
    ]

    is_dry_run = args.dry_run or not args.apply
    if is_dry_run:
        packets = [
            build_translation_prompt_packet(data, code, source_locale=args.source)
            for code in targets
        ]
        if args.export_dir:
            out_dir = Path(args.export_dir)
            out_dir.mkdir(parents=True, exist_ok=True)
            manifest = []
            for packet in packets:
                pkt_path = out_dir / f"{packet['locale']}.prompt.json"
                pkt_path.write_text(
                    json.dumps(packet, ensure_ascii=False, indent=2) + "\n",
                    encoding="utf-8",
                )
                manifest.append({"locale": packet["locale"], "file": str(pkt_path)})
            (out_dir / "manifest.json").write_text(
                json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
            print(
                f"[DRY-RUN] Exported {len(packets)} translation prompt packet(s) to {out_dir}"
            )
        elif args.json:
            print(json.dumps({"mode": "dry-run", "count": len(packets), "packets": packets}, ensure_ascii=False, indent=2))
        else:
            print(
                f"[DRY-RUN] Prepared {len(packets)} translation prompt packet(s) "
                f"(wave={args.wave}, source={args.source})."
            )
            for packet in packets:
                print(
                    f"  - {packet['locale']} ({packet['languageName']}, Wave {packet['wave']}): "
                    f"limits name<={FIELD_LIMITS['name']} sub<={FIELD_LIMITS['subtitle']} "
                    f"kw<={FIELD_LIMITS['keywords']} promo<={FIELD_LIMITS['promotionalText']}"
                )
            if packets:
                print("\nSample prompt packet (first target):")
                print(packets[0]["userPrompt"][:700] + ("..." if len(packets[0]["userPrompt"]) > 700 else ""))
        return 0

    provider, api_key = resolve_llm_provider(args.provider)
    updated_count = 0
    for code in targets:
        print(f"Translating {code} via {provider}...")
        updated_entry = translate_locale_live(
            data,
            target_locale=code,
            source_locale=args.source,
            provider=provider,
            api_key=api_key,
            model=args.model,
            max_retries=args.max_retries,
        )
        data["locales"][code] = updated_entry
        updated_count += 1
        save_metadata(metadata_path, data)
    print(f"Translated and saved {updated_count} locale(s) into {metadata_path}.")
    return 0


def cmd_push(args: argparse.Namespace) -> int:
    if args.apply != args.confirm:
        print(
            "ERROR: Live App Store Connect mutation requires BOTH --apply AND --confirm.",
            file=sys.stderr,
        )
        return 2

    data = load_metadata(Path(args.file))
    app_id = args.app_id or str(data.get("app", {}).get("appleId", ""))

    if args.apply and args.confirm:
        result = execute_live_push(
            data=data,
            wave=args.wave,
            locales=args.locale,
            app_id=app_id,
            app_info_id=args.app_info_id,
            version_id=args.version_id,
            include_translated=args.include_translated,
            skip_whats_new=args.skip_whats_new,
        )
        if args.out:
            out_path = Path(args.out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(
                json.dumps(result, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
        if args.json:
            print(json.dumps(result, ensure_ascii=False, indent=2))
        else:
            print(
                f"[LIVE] Pushed {result['pushLocaleCount']} locale(s) to App Store Connect "
                f"(appId={result['appId']}, appInfoId={result['appInfoId']}, versionId={result['versionId']})."
            )
        return 0

    plan = build_push_plan(
        data=data,
        wave=args.wave,
        locales=args.locale,
        app_id=app_id,
        app_info_id=args.app_info_id or "<APP_INFO_ID>",
        version_id=args.version_id or "<APP_STORE_VERSION_ID>",
        include_translated=args.include_translated,
        skip_whats_new=args.skip_whats_new,
    )

    if args.out:
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(
            json.dumps(plan, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

    if args.json:
        print(json.dumps(plan, ensure_ascii=False, indent=2))
    else:
        print(
            f"[DRY-RUN] Built App Store Connect v1 payloads for {plan['pushLocaleCount']} locale(s) "
            f"(skipped {plan['skippedLocaleCount']} stub/unready locale(s))."
        )
        print(f"App ID: {plan['appId']} | No live API calls were made.")
        for op in plan["operations"]:
            info_attrs = op["appInfoLocalization"]["body"]["data"]["attributes"]
            ver_attrs = op["appStoreVersionLocalization"]["body"]["data"]["attributes"]
            print(
                f"  - {op['locale']:<8} (Wave {op['wave']}) "
                f"appInfo[{op['appInfoLocalization']['method']}] name={len(info_attrs['name'])}/30 sub={len(info_attrs['subtitle'])}/30 | "
                f"version[{op['appStoreVersionLocalization']['method']}] kw={len(ver_attrs['keywords'])}/100 promo={len(ver_attrs['promotionalText'])}/170 desc={len(ver_attrs['description'])}/4000"
            )
        if args.out:
            print(f"Dry-run manifest written to: {args.out}")
        print("To mutate live App Store Connect, re-run with BOTH --apply and --confirm.")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="asc-localize-metadata.py",
        description="Validate, translate, and push Savvy App Store metadata across all 39 official ASC locales.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # validate
    p_val = sub.add_parser("validate", help="Validate locale codes, Apple char limits, placeholders, and ASO keywords.")
    p_val.add_argument("--file", default=str(DEFAULT_METADATA_PATH), help="Path to metadata-master.json")
    p_val.add_argument("--wave", choices=("1", "2", "3", "all"), default="all", help="Wave to validate (default: all)")
    p_val.add_argument("--locale", action="append", help="Specific locale code(s) to validate (repeatable)")
    p_val.add_argument("--strict", action="store_true", help="Exit non-zero if any warnings are emitted")
    p_val.add_argument("--json", action="store_true", help="Emit JSON report")
    p_val.set_defaults(func=cmd_validate)

    # status
    p_stat = sub.add_parser("status", help="Show localization coverage across Wave 1, Wave 2, and Wave 3.")
    p_stat.add_argument("--file", default=str(DEFAULT_METADATA_PATH), help="Path to metadata-master.json")
    p_stat.add_argument("--json", action="store_true", help="Emit JSON status summary")
    p_stat.set_defaults(func=cmd_status)

    # translate
    p_tr = sub.add_parser("translate", help="Export offline translation prompt packets (--dry-run default) or translate via Gemini/OpenAI (--apply).")
    p_tr.add_argument("--file", default=str(DEFAULT_METADATA_PATH), help="Path to metadata-master.json")
    p_tr.add_argument("--wave", choices=("1", "2", "3", "all"), default="all", help="Wave to target (default: all)")
    p_tr.add_argument("--locale", action="append", help="Specific locale code(s) to translate (repeatable)")
    p_tr.add_argument("--source", default="en-US", help="Source locale (default: en-US)")
    p_tr.add_argument("--dry-run", action="store_true", help="Export/print prompt packets offline without calling any LLM API (default unless --apply)")
    p_tr.add_argument("--apply", action="store_true", help="Call live LLM API (GEMINI_API_KEY or OPENAI_API_KEY) and save validated translations")
    p_tr.add_argument("--export-dir", help="Directory to write structured .prompt.json packets in dry-run mode")
    p_tr.add_argument("--provider", choices=("auto", "gemini", "openai"), default="auto", help="LLM provider for live translation")
    p_tr.add_argument("--model", help="Override default LLM model name")
    p_tr.add_argument("--max-retries", type=int, default=3, help="Max char-limit validation retries per locale (default: 3)")
    p_tr.add_argument("--overwrite", action="store_true", help="Include locales already marked status='ready'")
    p_tr.add_argument("--json", action="store_true", help="Emit JSON prompt packets in dry-run mode")
    p_tr.set_defaults(func=cmd_translate)

    # push
    p_push = sub.add_parser("push", help="Build ASC v1 localization payloads (DRY-RUN by default; requires --apply AND --confirm for live push).")
    p_push.add_argument("--file", default=str(DEFAULT_METADATA_PATH), help="Path to metadata-master.json")
    p_push.add_argument("--wave", choices=("1", "2", "3", "all"), default="all", help="Wave to push (default: all)")
    p_push.add_argument("--locale", action="append", help="Specific locale code(s) to push (repeatable)")
    p_push.add_argument("--app-id", help="App Store Connect Apple ID (defaults to app.appleId in metadata file)")
    p_push.add_argument("--app-info-id", help="Explicit ASC appInfo resource ID")
    p_push.add_argument("--version-id", help="Explicit ASC appStoreVersion resource ID")
    p_push.add_argument("--include-translated", action="store_true", help="Also include locales with status='translated' (default: only status='ready')")
    p_push.add_argument("--skip-whats-new", action="store_true", help="Omit whatsNew (useful for initial 1.0 submission)")
    p_push.add_argument("--out", help="Optional path to write full JSON payload manifest")
    p_push.add_argument("--json", action="store_true", help="Print full JSON payload manifest to stdout")
    p_push.add_argument("--apply", action="store_true", help="Enable live ASC mutation (MUST be paired with --confirm)")
    p_push.add_argument("--confirm", action="store_true", help="Confirm live ASC mutation (MUST be paired with --apply)")
    p_push.set_defaults(func=cmd_push)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
