#!/usr/bin/env python3
"""Deterministic CI contract tests for Swift 6 default-MainActor delegate safety.

`project.yml` enables `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` on shipping iOS
targets (`SAVE`, `SAVEClip`, `SAVEShareExtension`, `SAVEActionExtension`).
Any `URLSession*Delegate` class invoked on a background delegate queue (including
`delegateQueue: nil`) MUST be `nonisolated` — either at the class declaration or on
every `urlSession(...)` callback — otherwise Swift 6 synthesizes a `@MainActor`
runtime isolation check that traps with `SIGTRAP` on the first callback.
"""

from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_swiftui_api_contracts import (
    ROOT,
    SWIFTLINT_YML,
    iter_linted_swift_files,
    parse_swiftlint_config,
    strip_swift_comments,
)

URLSESSION_DELEGATE_CLASS_RX = re.compile(
    r"(?P<header>^[ \t]*(?:(?:private|fileprivate|internal|public|open|final|nonisolated|@MainActor|@objc(?:\([^)]*\))?)\s+)*"
    r"class\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*:[^{]*\bURLSession(?:Data|Task|Download|Stream|WebSocket)?Delegate\b[^{]*)\{",
    re.MULTILINE,
)

URLSESSION_FUNC_RX = re.compile(
    r"(?P<prefix>^[ \t]*(?:(?:private|fileprivate|internal|public|open|override|final|nonisolated|@objc)\s+)*)"
    r"func\s+urlSession\s*\(",
    re.MULTILINE,
)

# SwiftUI's `PasteButton(payloadType:onPaste:)` takes a non-`@Sendable` closure that
# iOS may invoke off-main. Under `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor`, the
# closure implicitly inherits `@MainActor` and traps with `SIGTRAP` on entry unless
# it is explicitly `@Sendable` and hops onto `Task { @MainActor in ... }` first.
PASTE_BUTTON_CLOSURE_RX = re.compile(
    r"\bPasteButton\s*\([^)]*\)\s*\{",
)
PASTE_BUTTON_SAFE_PREFIX_RX = re.compile(
    r"^\s*@Sendable\s+(?:\[[^\]]+\]\s+)?(?:\([^)]*\)|[A-Za-z_][A-Za-z0-9_]*)\s+in\s+Task\s*\{\s*@MainActor\s+in\b",
)


def find_mainactor_paste_button_violations(source: str) -> list[tuple[int, str]]:
    """Return `(1-based line, detail)` for `PasteButton` callbacks missing `@Sendable` + MainActor hop."""
    cleaned = strip_swift_comments(source, blank_string_contents=True)
    violations: list[tuple[int, str]] = []
    for match in PASTE_BUTTON_CLOSURE_RX.finditer(cleaned):
        body_prefix = cleaned[match.end() : match.end() + 200]
        if not PASTE_BUTTON_SAFE_PREFIX_RX.match(body_prefix):
            lineno = cleaned.count("\n", 0, match.start()) + 1
            violations.append(
                (
                    lineno,
                    "PasteButton closure under SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor must start with "
                    "`@Sendable ... in Task { @MainActor in`",
                )
            )
    return violations


def _extract_brace_body(source: str, open_brace_index: int) -> str:
    depth = 0
    for idx in range(open_brace_index, len(source)):
        ch = source[idx]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return source[open_brace_index + 1 : idx]
    return source[open_brace_index + 1 :]


def find_mainactor_urlsession_delegate_violations(source: str) -> list[tuple[int, str]]:
    """Return `(1-based line, detail)` for URLSession delegates missing `nonisolated`."""
    cleaned = strip_swift_comments(source, blank_string_contents=True)
    violations: list[tuple[int, str]] = []
    for match in URLSESSION_DELEGATE_CLASS_RX.finditer(cleaned):
        header = match.group("header")
        name = match.group("name")
        if re.search(r"\bnonisolated\b", header):
            continue
        body = _extract_brace_body(cleaned, match.end() - 1)
        func_matches = list(URLSESSION_FUNC_RX.finditer(body))
        if not func_matches:
            lineno = cleaned.count("\n", 0, match.start()) + 1
            violations.append((lineno, f"{name} (class not nonisolated)"))
            continue
        for fn in func_matches:
            if not re.search(r"\bnonisolated\b", fn.group("prefix")):
                offset = match.end() + fn.start()
                lineno = cleaned.count("\n", 0, offset) + 1
                violations.append((lineno, f"{name}.urlSession(...) missing nonisolated"))
    return violations


class ConcurrencyIsolationContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.cfg = parse_swiftlint_config(SWIFTLINT_YML)
        cls.swift_files = iter_linted_swift_files(cls.cfg)

    def test_project_uses_default_mainactor_isolation(self) -> None:
        project_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIn("SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor", project_yml)

    def test_all_shipping_urlsession_delegates_are_nonisolated(self) -> None:
        violations: list[str] = []
        scanned_delegates = 0
        for swift_file in self.swift_files:
            src = swift_file.read_text(encoding="utf-8", errors="replace")
            cleaned = strip_swift_comments(src, blank_string_contents=True)
            scanned_delegates += len(URLSESSION_DELEGATE_CLASS_RX.findall(cleaned))
            rel = swift_file.relative_to(ROOT)
            for lineno, detail in find_mainactor_urlsession_delegate_violations(src):
                violations.append(f"{rel}:{lineno} {detail}")
        self.assertGreaterEqual(
            scanned_delegates,
            8,
            "Expected to inspect at least 8 shipping URLSession*Delegate classes",
        )
        self.assertEqual(
            violations,
            [],
            "URLSession*Delegate callbacks under SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor must be nonisolated:\n"
            + "\n".join(violations),
        )

    def test_all_shipping_paste_button_callbacks_are_sendable_and_hop_to_main(self) -> None:
        violations: list[str] = []
        scanned_paste_buttons = 0
        for swift_file in self.swift_files:
            src = swift_file.read_text(encoding="utf-8", errors="replace")
            cleaned = strip_swift_comments(src, blank_string_contents=True)
            scanned_paste_buttons += len(PASTE_BUTTON_CLOSURE_RX.findall(cleaned))
            rel = swift_file.relative_to(ROOT)
            for lineno, detail in find_mainactor_paste_button_violations(src):
                violations.append(f"{rel}:{lineno} {detail}")
        self.assertGreaterEqual(
            scanned_paste_buttons,
            2,
            "Expected to inspect at least 2 shipping PasteButton callbacks",
        )
        self.assertEqual(
            violations,
            [],
            "PasteButton callbacks under SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor must be @Sendable and hop to MainActor:\n"
            + "\n".join(violations),
        )

    def test_paste_button_isolation_contract_probes(self) -> None:
        bad_bare = """
        PasteButton(payloadType: String.self) { strings in
            handleZeroPromptPaste(strings)
        }
        """
        bad_task_only = """
        PasteButton(payloadType: String.self) { strings in
            Task { @MainActor in handleZeroPromptPaste(strings) }
        }
        """
        bad_sendable_no_hop = """
        PasteButton(payloadType: String.self) { @Sendable strings in
            handleZeroPromptPaste(strings)
        }
        """
        good_basic = """
        PasteButton(payloadType: String.self) { @Sendable strings in
            Task { @MainActor in
                handleZeroPromptPaste(strings)
            }
        }
        """
        good_capture_list = """
        PasteButton(payloadType: String.self) { @Sendable [requested = source] strings in
            Task { @MainActor in
                guard source == requested else { return }
            }
        }
        """
        good_comment = """
        // PasteButton(payloadType: String.self) { strings in }
        """
        self.assertTrue(find_mainactor_paste_button_violations(bad_bare))
        self.assertTrue(find_mainactor_paste_button_violations(bad_task_only))
        self.assertTrue(find_mainactor_paste_button_violations(bad_sendable_no_hop))
        self.assertEqual(find_mainactor_paste_button_violations(good_basic), [])
        self.assertEqual(find_mainactor_paste_button_violations(good_capture_list), [])
        self.assertEqual(find_mainactor_paste_button_violations(good_comment), [])

    def test_urlsession_delegate_contract_probes(self) -> None:
        bad_class = """
        private final class UnsafeFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {}
        }
        """
        bad_redirect = """
        private final class UnsafeRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(
                _ session: URLSession,
                task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) { completionHandler(nil) }
        }
        """
        good_class = """
        private nonisolated final class SafeFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {}
        }
        """
        good_method = """
        private final class SafeRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
            nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
        }
        """
        self.assertTrue(find_mainactor_urlsession_delegate_violations(bad_class))
        self.assertTrue(find_mainactor_urlsession_delegate_violations(bad_redirect))
        self.assertEqual(find_mainactor_urlsession_delegate_violations(good_class), [])
        self.assertEqual(find_mainactor_urlsession_delegate_violations(good_method), [])


if __name__ == "__main__":
    unittest.main()
