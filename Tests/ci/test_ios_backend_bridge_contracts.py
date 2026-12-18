#!/usr/bin/env python3
"""Run the zero-dependency iOS <-> Backend contract gate on every PR.

In `.github/workflows/ci.yml`, the `backend` job only triggers when backend files
change, leaving Swift-only PRs blind to cross-boundary wire/schema/pasteboard
regressions. Wrapping `backend/scripts/check-ios-backend-contracts.mjs` here
ensures both the fast Ubuntu `contracts` CI job and
`python3 scripts/verify_evidence.py --contracts` run it on every change (~90ms).
"""

from __future__ import annotations

import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONTRACT_SCRIPT = ROOT / "backend" / "scripts" / "check-ios-backend-contracts.mjs"


class IosBackendBridgeContractTests(unittest.TestCase):
    def test_ios_backend_contracts_script_passes(self) -> None:
        self.assertTrue(
            CONTRACT_SCRIPT.is_file(),
            f"Missing cross-boundary contract script: {CONTRACT_SCRIPT}",
        )
        node = shutil.which("node")
        self.assertIsNotNone(node, "node must be installed to run cross-boundary contract checks")
        assert node is not None
        proc = subprocess.run(
            [node, str(CONTRACT_SCRIPT)],
            cwd=str(ROOT / "backend"),
            capture_output=True,
            text=True,
        )
        self.assertEqual(
            proc.returncode,
            0,
            "iOS <-> Backend cross-boundary contract gate failed:\n"
            + proc.stdout
            + proc.stderr,
        )


if __name__ == "__main__":
    unittest.main()
