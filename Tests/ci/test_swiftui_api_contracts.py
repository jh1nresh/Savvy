#!/usr/bin/env python3
"""Deterministic CI contract tests backed by `.swiftlint.yml` as single source of truth.

Runs in the fast `contracts` CI job (Ubuntu, Python stdlib only) so deprecated SwiftUI
API rules configured as `severity: error` in `.swiftlint.yml` are enforced on every PR
even when the `swiftlint` binary is not installed.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SWIFTLINT_YML = ROOT / ".swiftlint.yml"


def _unquote_yaml_scalar(raw: str) -> str:
    val = raw.strip()
    if len(val) >= 2 and val[0] == "'" and val[-1] == "'":
        return val[1:-1].replace("''", "'")
    if len(val) >= 2 and val[0] == '"' and val[-1] == '"':
        inner = val[1:-1]
        # Minimal YAML double-quoted unescaping sufficient for messages/regexes
        return (
            inner.replace('\\"', '"')
            .replace("\\\\", "\\")
        )
    return val


def parse_swiftlint_config(path: Path) -> dict[str, object]:
    """Minimal stdlib parser for `.swiftlint.yml` (`included`, `excluded`, `custom_rules`)."""
    included: list[str] = []
    excluded: list[str] = []
    custom_rules: dict[str, dict[str, str]] = {}

    section: str | None = None
    current_rule: str | None = None

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent == 0:
            current_rule = None
            key = stripped.rstrip(":")
            section = key if stripped.endswith(":") else None
            continue

        if section in ("included", "excluded") and stripped.startswith("- "):
            item = _unquote_yaml_scalar(stripped[2:])
            (included if section == "included" else excluded).append(item)
            continue

        if section == "custom_rules":
            if indent == 2 and stripped.endswith(":"):
                current_rule = stripped[:-1].strip()
                custom_rules[current_rule] = {}
            elif indent >= 4 and current_rule is not None and ":" in stripped:
                k, v = stripped.split(":", 1)
                custom_rules[current_rule][k.strip()] = _unquote_yaml_scalar(v)

    return {
        "included": included,
        "excluded": excluded,
        "custom_rules": custom_rules,
    }


_SWIFT_LEX_RE = re.compile(
    r'"""[\s\S]*?"""'       # multiline string literal
    r'|"(?:\\.|[^"\\\n])*"' # single-line string literal
    r'|//[^\n]*'            # line comment
    r'|/\*'                 # block comment open (supports nesting)
)
_BLOCK_COMMENT_RE = re.compile(r"/\*|\*/")
_NON_NEWLINE_RE = re.compile(r"[^\n]")


def strip_swift_comments(src: str, *, blank_string_contents: bool = True) -> str:
    """Strip Swift `//` and nested `/* ... */` comments (preserving line numbers).

    Uses two compiled regexes (~160x faster than char-by-char Python iteration):
    - outside block comments (`block_depth == 0`), tokenizes strings, `//`, and `/*`;
    - inside block comments (`block_depth > 0`), scans ONLY `/*` and `*/` so `//` or
      quotes inside a block comment never swallow the closing `*/`.
    When `blank_string_contents` is True, string literal interiors are replaced with
    spaces so code-API regexes never false-positive on text like `Text("A + B")`.
    """
    out: list[str] = []
    pos = 0
    n = len(src)
    block_depth = 0
    while pos < n:
        if block_depth > 0:
            match = _BLOCK_COMMENT_RE.search(src, pos)
            if match is None:
                nl = src.count("\n", pos)
                if nl:
                    out.append("\n" * nl)
                break
            nl = src.count("\n", pos, match.start())
            if nl:
                out.append("\n" * nl)
            if match.group(0) == "/*":
                block_depth += 1
            else:
                block_depth -= 1
                if block_depth == 0:
                    out.append(" ")
            pos = match.end()
            continue

        match = _SWIFT_LEX_RE.search(src, pos)
        if match is None:
            out.append(src[pos:])
            break
        if match.start() > pos:
            out.append(src[pos : match.start()])
        tok = match.group(0)
        if tok.startswith("//"):
            out.append(" ")
        elif tok == "/*":
            block_depth = 1
            out.append(" ")
        elif tok.startswith('"""'):
            if blank_string_contents:
                out.append('"""' + _NON_NEWLINE_RE.sub(" ", tok[3:-3]) + '"""')
            else:
                out.append(tok)
        else:
            if blank_string_contents:
                out.append('"' + (" " * (len(tok) - 2)) + '"')
            else:
                out.append(tok)
        pos = match.end()
    return "".join(out)


def iter_linted_swift_files(cfg: dict[str, object]) -> list[Path]:
    included = [str(p) for p in cfg["included"]]  # type: ignore[index]
    excluded = [ROOT / str(p) for p in cfg["excluded"]]  # type: ignore[index]
    files: list[Path] = []
    for inc in included:
        inc_path = ROOT / inc
        if not inc_path.is_dir():
            continue
        for swift_file in sorted(inc_path.rglob("*.swift")):
            if any(
                swift_file == ex or ex in swift_file.parents
                for ex in excluded
            ):
                continue
            files.append(swift_file)
    return files


def scan_source(rule_id: str, regex_str: str, source: str) -> list[int]:
    """Return 1-based line numbers matching a `.swiftlint.yml` custom rule."""
    # Rules inspecting string key names (like @AppStorage("apiKey")) keep string contents.
    needs_strings = '"' in regex_str
    cleaned = strip_swift_comments(source, blank_string_contents=not needs_strings)
    rx = re.compile(regex_str)
    return [cleaned.count("\n", 0, m.start()) + 1 for m in rx.finditer(cleaned)]


class SwiftUIApiContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.cfg = parse_swiftlint_config(SWIFTLINT_YML)
        cls.rules: dict[str, dict[str, str]] = cls.cfg["custom_rules"]  # type: ignore[assignment]
        cls.swift_files = iter_linted_swift_files(cls.cfg)

    def test_swiftlint_config_is_well_formed_and_covers_shipping_targets(self) -> None:
        self.assertTrue(SWIFTLINT_YML.is_file(), ".swiftlint.yml must exist at repo root")
        self.assertGreaterEqual(len(self.rules), 10)
        self.assertGreater(len(self.swift_files), 50)
        for rule_id, spec in self.rules.items():
            for required in ("name", "regex", "message", "severity"):
                self.assertIn(required, spec, f"{rule_id} missing `{required}`")
            self.assertIn(spec["severity"], ("error", "warning"), f"{rule_id} invalid severity")
            # Every regex in .swiftlint.yml must compile cleanly
            re.compile(spec["regex"])

    def test_shipping_swift_dirs_from_project_yml_are_covered_by_swiftlint(self) -> None:
        """Ensure no shipping Swift source directory in project.yml escapes .swiftlint.yml."""
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        shipping_targets = {"SAVE", "SAVEClip", "SAVEShareExtension", "SAVEActionExtension"}
        in_targets = False
        current_target: str | None = None
        in_sources = False
        source_paths: list[str] = []

        for raw in project_yml.splitlines():
            stripped = raw.strip()
            if not stripped or stripped.startswith("#"):
                continue
            indent = len(raw) - len(raw.lstrip(" "))
            if indent == 0:
                in_targets = stripped == "targets:"
                current_target = None
                in_sources = False
                continue
            if not in_targets:
                continue
            if indent == 2 and stripped.endswith(":"):
                current_target = stripped[:-1]
                in_sources = False
                continue
            if current_target not in shipping_targets:
                continue
            if indent == 4:
                in_sources = stripped == "sources:"
                continue
            if in_sources and indent == 6 and stripped.startswith("- path:"):
                source_paths.append(stripped.split(":", 1)[1].strip().strip("'\""))

        linted_set = set(self.swift_files)
        missing_dirs: list[str] = []
        for rel in source_paths:
            candidate = ROOT / rel
            if not candidate.is_dir():
                continue
            swift_under = [
                f for f in candidate.rglob("*.swift")
                if "DebugBridge" not in f.parts
            ]
            if swift_under and not any(f in linted_set for f in swift_under):
                missing_dirs.append(rel)

        self.assertEqual(
            missing_dirs,
            [],
            "Shipping Swift directories in project.yml are excluded from .swiftlint.yml: "
            + ", ".join(missing_dirs),
        )

    def test_shipping_targets_have_zero_error_severity_swiftui_api_violations(self) -> None:
        error_rules = [
            (rid, re.compile(spec["regex"]), '"' in spec["regex"])
            for rid, spec in self.rules.items()
            if spec["severity"] == "error"
        ]
        self.assertGreaterEqual(len(error_rules), 6)
        violations: list[str] = []
        for swift_file in self.swift_files:
            src = swift_file.read_text(encoding="utf-8", errors="replace")
            lines = src.splitlines()
            rel = swift_file.relative_to(ROOT)
            cleaned_blank = strip_swift_comments(src, blank_string_contents=True)
            cleaned_keep: str | None = None
            for rid, rx, needs_strings in error_rules:
                if needs_strings:
                    if cleaned_keep is None:
                        cleaned_keep = strip_swift_comments(src, blank_string_contents=False)
                    target = cleaned_keep
                else:
                    target = cleaned_blank
                for m in rx.finditer(target):
                    lineno = target.count("\n", 0, m.start()) + 1
                    line = lines[lineno - 1].strip() if lineno <= len(lines) else ""
                    violations.append(f"{rel}:{lineno} [{rid}] {line}")
        self.assertEqual(
            violations,
            [],
            "Deprecated SwiftUI API error-severity violations found:\n" + "\n".join(violations),
        )

    def test_strip_swift_comments_handles_nested_blocks_multiline_strings_and_line_numbers(self) -> None:
        sample = (
            'let url = "https://example.com /* not a comment */"\n'
            '/* outer /* nested .cornerRadius(8) */ still comment\n'
            '   .cornerRadius(9) */\n'
            'let multi = """\n'
            '// inside multiline .cornerRadius(10)\n'
            '"""\n'
            'box.cornerRadius(12) // trailing comment\n'
        )
        self.assertEqual(
            scan_source("swiftui_no_corner_radius", self.rules["swiftui_no_corner_radius"]["regex"], sample),
            [7],
        )
        preserved = strip_swift_comments(sample, blank_string_contents=False)
        self.assertIn("https://example.com /* not a comment */", preserved)
        self.assertNotIn("nested .cornerRadius(8)", preserved)
        self.assertEqual(preserved.count("\n"), sample.count("\n"))

        # Overlord counterexamples: `//` and `"` inside block comments must never swallow `*/`.
        for label, bad_block, expected_lines in [
            ("line comment before block close", "/*\n// foo */\nbox.cornerRadius(12)\n", [3]),
            ("unmatched quote before block close", '/* "note */\nbox.cornerRadius(12)\n', [2]),
            ("quoted close on same line", '/* "note */ box.cornerRadius(12)\n', [1]),
            ("nested block with // and quotes", '/* "a" /* nested // */ "b" */\nbox.cornerRadius(12)\n', [2]),
        ]:
            self.assertEqual(
                scan_source("swiftui_no_corner_radius", self.rules["swiftui_no_corner_radius"]["regex"], bad_block),
                expected_lines,
                f"Block comment counterexample failed: {label}",
            )

    def test_negative_and_positive_probes_for_every_custom_rule(self) -> None:
        """Prove every custom rule catches real violations and ignores safe modern usage."""
        probes: dict[str, tuple[list[str], list[str]]] = {
            "swiftui_no_corner_radius": (
                ["RoundedRectangle(cornerRadius: 8).cornerRadius(12)"],
                [
                    "box.clipShape(.rect(cornerRadius: 12))",
                    "// .cornerRadius(12)",
                    'let note = ".cornerRadius(12)"',
                ],
            ),
            "swiftui_no_onchange_single_param": (
                [".onChange(of: query) { newValue in search(newValue) }"],
                [
                    ".onChange(of: query) { _, newValue in search(newValue) }",
                    ".onChange(of: query) { search() }",
                ],
            ),
            "swiftui_no_legacy_navbar_placement": (
                ["ToolbarItem(placement: .navigationBarLeading) {}", "ToolbarItem(placement: .navigationBarTrailing) {}"],
                ["ToolbarItem(placement: .topBarLeading) {}", "ToolbarItem(placement: .topBarTrailing) {}"],
            ),
            "swiftui_no_legacy_overlay_alignment": (
                [
                    'Text("x").overlay(Circle(), alignment: .topTrailing)',
                    'Text("x").overlay(Circle().strokeBorder(.red), alignment: .bottom)',
                ],
                [
                    'Text("x").overlay(alignment: .topTrailing) { Circle() }',
                    "Divider().overlay(Color.gray)",
                ],
            ),
            "swiftui_no_text_plus_concat": (
                [
                    'Text("Hello") + Text("World")',
                    'Text("Hello").foregroundStyle(.red)\n + Text("World").bold()',
                ],
                [
                    'Text("\\(a)\\(b)")',
                    'Text("A + Text(fake) inside string")',
                ],
            ),
            "swiftui_no_appstorage_secrets": (
                [
                    '@AppStorage("userToken") var token = ""',
                    '@AppStorage("api_key") var key = ""',
                    '@AppStorage("accountPassword") var pw = ""',
                ],
                [
                    '@AppStorage("hasSeenOnboarding") var seen = false',
                    '// @AppStorage("secret") var s = ""',
                ],
            ),
            "swiftui_no_foreground_color": (
                ['Text("Hi").foregroundColor(.red)'],
                ['Text("Hi").foregroundStyle(.red)'],
            ),
            "swiftui_no_shows_indicators_false": (
                ["ScrollView(.horizontal, showsIndicators: false) { HStack {} }"],
                ["ScrollView(.horizontal) { HStack {} }.scrollIndicators(.hidden)"],
            ),
            "swiftui_prefer_entry_macro": (
                ["private struct MyKey: EnvironmentKey { static let defaultValue = 0 }"],
                ["extension EnvironmentValues { @Entry var myValue = 0 }"],
            ),
            "swiftui_prefer_sensory_feedback": (
                [
                    "let g = UIImpactFeedbackGenerator(style: .light)",
                    "let n = UINotificationFeedbackGenerator()",
                ],
                [".sensoryFeedback(.impact(weight: .light), trigger: count)"],
            ),
        }

        self.assertEqual(
            set(probes.keys()),
            set(self.rules.keys()),
            "Every rule in .swiftlint.yml must have positive and negative probe coverage",
        )

        for rid, (must_fail, must_pass) in probes.items():
            regex = self.rules[rid]["regex"]
            for bad in must_fail:
                hits = scan_source(rid, regex, bad)
                self.assertTrue(hits, f"Rule `{rid}` failed to catch violation: {bad!r}")
            for good in must_pass:
                hits = scan_source(rid, regex, good)
                self.assertEqual(hits, [], f"Rule `{rid}` false-positived on safe code: {good!r}")


if __name__ == "__main__":
    unittest.main()
