#!/usr/bin/env python3
"""Deterministic contract gate ensuring English surfaces never silently fall back to Chinese consensus text.

Prevents callers in shipping Swift targets from bypassing `CanonicalSocialConsensus.displaySummary(language:)`
(or `displayHighlights` / `displayCaveats`) with ad-hoc `summaryEn ?? ...summary` expressions.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

SWIFT_SHIPPING_DIRS = (
    "SAV-E",
    "SAV-EClip",
    "SAV-EShareExtension",
    "SAV-EShared",
    "Prototypes/DatePlanDemo/Main",
)

CONSENSUS_MODEL_REL = "SAV-E/Models/CanonicalSocialConsensus.swift"

BYPASS_PATTERNS = (
    (
        "summaryEn fallback to Chinese summary",
        re.compile(r"\bsummaryEn\s*\?\?\s*[^\n;]*\bsummary\b"),
    ),
    (
        "highlightsEn fallback to Chinese highlights",
        re.compile(r"\bhighlightsEn\s*\?\?\s*[^\n;]*\bhighlights\b"),
    ),
    (
        "caveatsEn fallback to Chinese caveats",
        re.compile(r"\bcaveatsEn\s*\?\?\s*[^\n;]*\bcaveats\b"),
    ),
    (
        "retired boolean displaySummary/Highlights/Caveats(chinese:) overload",
        re.compile(r"\bdisplay(?:Summary|Highlights|Caveats)\s*\(\s*chinese\s*:"),
    ),
)


def _strip_swift_comments(text: str) -> str:
    out: list[str] = []
    i, n = 0, len(text)
    block_depth = 0
    in_str = False
    escaped = False
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_str:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            i += 1
        elif ch == '"':
            in_str = True
            out.append(ch)
            i += 1
        elif ch == "/" and nxt == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif ch == "/" and nxt == "*":
            block_depth = 1
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def find_english_consensus_bypass_violations(sources: dict[str, str]) -> list[str]:
    violations: list[str] = []
    for rel, raw in sorted(sources.items()):
        if rel == CONSENSUS_MODEL_REL:
            continue
        cleaned = _strip_swift_comments(raw)
        for label, rx in BYPASS_PATTERNS:
            for match in rx.finditer(cleaned):
                lineno = cleaned.count("\n", 0, match.start()) + 1
                violations.append(f"{rel}:{lineno} [{label}]")
    return violations


class EnglishConsensusContractTests(unittest.TestCase):
    def test_no_shipping_swift_bypasses_english_consensus_display_helpers(self) -> None:
        sources: dict[str, str] = {}
        for rel_dir in SWIFT_SHIPPING_DIRS:
            root_dir = ROOT / rel_dir
            if not root_dir.is_dir():
                continue
            for swift_file in sorted(root_dir.rglob("*.swift")):
                if "DebugBridge" in swift_file.parts or "Testing" in swift_file.parts:
                    continue
                rel = swift_file.relative_to(ROOT).as_posix()
                sources[rel] = swift_file.read_text(encoding="utf-8", errors="replace")

        self.assertGreater(len(sources), 40)
        violations = find_english_consensus_bypass_violations(sources)
        self.assertEqual(
            violations,
            [],
            "Shipping Swift code bypasses CanonicalSocialConsensus.displaySummary/Highlights/Caveats(language:):\n  "
            + "\n  ".join(violations),
        )

    def test_contract_scanner_catches_negative_probe_bypasses(self) -> None:
        probe = {
            "SAV-E/Services/FakeCaller.swift": (
                "let text = record.unbiasedConsensus.summaryEn ?? record.unbiasedConsensus.summary\n"
                "let old = consensus.displaySummary(chinese: false)\n"
            )
        }
        hits = find_english_consensus_bypass_violations(probe)
        self.assertEqual(len(hits), 2, f"Expected scanner to catch both probes, got: {hits}")


if __name__ == "__main__":
    unittest.main()
