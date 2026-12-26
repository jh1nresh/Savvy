#!/usr/bin/env python3
"""Single-command evidence-producing verification CLI for Savvy iOS (SAV-E).

Usage:
  python3 scripts/verify_evidence.py --contracts
  python3 scripts/verify_evidence.py --contracts --sim-screenshot map-home
  python3 scripts/verify_evidence.py --contracts --ui-test SAV-EUITests/SomeSuite/testFlow
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
CI_TESTS_DIR = ROOT / "Tests" / "ci"


def run_step(name: str, cmd: list[str], cwd: Path = ROOT) -> dict[str, Any]:
    t0 = time.monotonic()
    proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True)
    elapsed_ms = int((time.monotonic() - t0) * 1000)
    return {
        "step": name,
        "command": cmd,
        "exit_code": proc.returncode,
        "passed": proc.returncode == 0,
        "elapsed_ms": elapsed_ms,
        "stdout_tail": proc.stdout.strip().splitlines()[-20:],
        "stderr_tail": proc.stderr.strip().splitlines()[-20:],
    }


def discover_contract_steps() -> list[tuple[str, list[str]]]:
    steps: list[tuple[str, list[str]]] = []
    for name, suite_dir in [("ci_contracts_suite", CI_TESTS_DIR), ("scripts_tests_suite", ROOT / "scripts" / "tests")]:
        if suite_dir.is_dir():
            steps.append((name, [sys.executable, "-B", "-m", "unittest", "discover", "-s", str(suite_dir), "-p", "test_*.py"]))
    bridge_script = ROOT / "backend" / "scripts" / "check-ios-backend-contracts.mjs"
    if bridge_script.is_file() and shutil.which("node"):
        steps.append(("ios_backend_bridge_contracts", ["node", str(bridge_script)]))
    ios_core_script = ROOT / "scripts" / "check-ios-core-invariants.sh"
    if sys.platform == "darwin" and ios_core_script.is_file() and shutil.which("xcrun"):
        steps.append(("ios_core_swift_invariants", ["bash", str(ios_core_script)]))
    return steps


def capture_sim_screenshot(out_dir: Path, label: str) -> tuple[dict[str, Any], str | None]:
    safe = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in label)
    shot_path = out_dir / f"sim-{safe}.png"
    step = run_step(
        f"sim_screenshot:{safe}",
        ["xcrun", "simctl", "io", "booted", "screenshot", str(shot_path)],
    )
    if step["passed"] and shot_path.exists():
        return step, str(shot_path)
    step["passed"] = False
    return step, None


def extract_xcresult_attachments(xcresult: Path, attach_dir: Path) -> tuple[dict[str, Any], list[str]]:
    """Export XCTAttachment images from an xcresult without any hardcoded screenshot minimum."""
    attach_dir.mkdir(parents=True, exist_ok=True)
    candidates = [
        ["xcrun", "xcresulttool", "export", "attachments", "--path", str(xcresult), "--output-path", str(attach_dir)],
        ["xcrun", "xcresulttool", "export", "--type", "attachments", "--path", str(xcresult), "--output-path", str(attach_dir)],
    ]
    step: dict[str, Any] | None = None
    for cmd in candidates:
        attempt = run_step("extract_xcresult_attachments", cmd)
        step = attempt
        if attempt["passed"]:
            break

    if step is None or not step["passed"]:
        last_err = (step or {}).get("stderr_tail", [])
        t0 = time.monotonic()
        copied = 0
        for ext_pat in ("*.png", "*.jpg", "*.jpeg"):
            for src in xcresult.rglob(ext_pat):
                if src.is_file():
                    shutil.copy2(src, attach_dir / src.name)
                    copied += 1
        step = {
            "step": "extract_xcresult_attachments",
            "command": ["fallback-copy", str(xcresult), str(attach_dir)],
            "exit_code": 0 if copied > 0 else 1,
            "passed": copied > 0,
            "elapsed_ms": int((time.monotonic() - t0) * 1000),
            "stdout_tail": [f"fallback copied {copied} image attachment(s)"],
            "stderr_tail": [] if copied > 0 else (last_err or ["xcresulttool export failed and fallback found 0 images"]),
        }

    images = sorted(
        str(p)
        for p in attach_dir.rglob("*")
        if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg"}
    )
    return step, images


def detect_default_simulator_destination() -> str:
    """Pick the currently booted iPhone simulator, else first available iPhone simulator."""
    try:
        proc = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        if proc.returncode == 0:
            devices_by_runtime = json.loads(proc.stdout).get("devices", {})
            iphone_devices: list[dict[str, Any]] = []
            for runtime, devices in devices_by_runtime.items():
                if "iOS" not in runtime:
                    continue
                for dev in devices:
                    if dev.get("isAvailable", True) and "iPhone" in dev.get("name", ""):
                        iphone_devices.append(dev)
            booted = next((d for d in iphone_devices if d.get("state") == "Booted"), None)
            chosen = booted or (iphone_devices[0] if iphone_devices else None)
            if chosen and chosen.get("udid"):
                return f"platform=iOS Simulator,id={chosen['udid']}"
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return "generic/platform=iOS Simulator"


def run_ui_test(
    out_dir: Path,
    only_testing: str,
    scheme: str,
    destination: str,
) -> tuple[list[dict[str, Any]], list[str]]:
    xcresult = out_dir / "ui-test.xcresult"
    cmd = [
        "xcodebuild",
        "test",
        "-project",
        str(ROOT / "SAV-E.xcodeproj"),
        "-scheme",
        scheme,
        "-destination",
        destination,
        f"-only-testing:{only_testing}",
        "-resultBundlePath",
        str(xcresult),
    ]
    steps = [run_step(f"xcodebuild:{only_testing}", cmd)]
    screenshots: list[str] = []

    if xcresult.exists():
        ext_step, screenshots = extract_xcresult_attachments(
            xcresult, out_dir / "attachments"
        )
        steps.append(ext_step)

    return steps, screenshots


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Run Savvy iOS contract gates and optional Simulator/UI visual evidence."
    )
    parser.add_argument(
        "--contracts",
        action="store_true",
        help="Run all Tests/ci/test_*_contracts.py deterministic contract gates",
    )
    parser.add_argument(
        "--sim-screenshot",
        action="append",
        default=[],
        metavar="LABEL",
        help="Capture a screenshot from the currently booted iOS Simulator",
    )
    parser.add_argument(
        "--ui-test",
        default=None,
        metavar="TARGET/CLASS[/METHOD]",
        help="Run targeted xcodebuild -only-testing suite and extract PNG attachments",
    )
    parser.add_argument(
        "--scheme",
        default="SAV-E",
        help="Xcode scheme for --ui-test (default: SAV-E)",
    )
    parser.add_argument(
        "--destination",
        default=None,
        help="xcodebuild destination for --ui-test (default: auto-detected booted/available iPhone simulator)",
    )
    args = parser.parse_args()
    destination = args.destination or detect_default_simulator_destination()

    run_contracts = args.contracts or (not args.sim_screenshot and not args.ui_test)

    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H-%M-%SZ")
    out_dir = ROOT / ".verify-evidence" / stamp
    out_dir.mkdir(parents=True, exist_ok=True)

    steps: list[dict[str, Any]] = []
    screenshots: list[str] = []

    if run_contracts:
        contract_steps = discover_contract_steps()
        if not contract_steps:
            print(f"ERROR: no contract steps found in {CI_TESTS_DIR}", file=sys.stderr)
            return 2
        for step_name, cmd in contract_steps:
            steps.append(run_step(step_name, cmd))

    for label in args.sim_screenshot:
        step, shot = capture_sim_screenshot(out_dir, label)
        steps.append(step)
        if shot:
            screenshots.append(shot)

    if args.ui_test:
        ui_steps, ui_shots = run_ui_test(
            out_dir, args.ui_test, args.scheme, destination
        )
        steps.extend(ui_steps)
        screenshots.extend(ui_shots)

    all_passed = bool(steps) and all(s["passed"] for s in steps)

    evidence = {
        "surface": "savvy-ios",
        "repo_root": str(ROOT),
        "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        "passed": all_passed,
        "steps": steps,
        "screenshots": screenshots,
    }

    evidence_path = out_dir / "evidence.json"
    evidence_path.write_text(json.dumps(evidence, indent=2, ensure_ascii=False) + "\n")

    print(f"[{'PASS' if all_passed else 'FAIL'}] Savvy iOS evidence -> {evidence_path}")
    for s in steps:
        print(f"  - {s['step']}: {'OK' if s['passed'] else 'FAIL'} ({s['elapsed_ms']}ms)")
        if not s["passed"]:
            for line in (s["stderr_tail"] or s["stdout_tail"])[-8:]:
                print(f"      {line}")
    if screenshots:
        print("  Screenshots:")
        for shot in screenshots:
            print(f"    - {shot}")

    return 0 if all_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
