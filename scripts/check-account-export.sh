#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output="$(mktemp -d "${TMPDIR:-/tmp}/save-account-export-check.XXXXXX")"
trap 'find "$output" -maxdepth 1 -type f -delete; rmdir "$output"' EXIT
xcrun swiftc -swift-version 6 -D DEBUG -parse-as-library \
  "$repo_root/SAV-E/Services/DebugVaultExporter.swift" \
  "$repo_root/SAV-E/Services/AccountSessionGateLogic.swift" \
  "$repo_root/scripts/account-export-check/main.swift" \
  -o "$output/check-account-export"
"$output/check-account-export"
