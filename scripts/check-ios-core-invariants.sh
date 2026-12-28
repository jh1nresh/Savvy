#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output="$(mktemp -d "${TMPDIR:-/tmp}/save-ios-core-invariants.XXXXXX")"
trap 'find "$output" -maxdepth 1 -type f -delete; rmdir "$output"' EXIT
mac_sdk="$(xcrun --sdk macosx --show-sdk-path)"

xcrun swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
  -target arm64-apple-ios17.0-macabi -sdk "$mac_sdk" \
  -F "$mac_sdk/System/iOSSupport/System/Library/Frameworks" \
  "$repo_root/SAV-EShared/SAVEProductionConfig.swift" \
  "$repo_root/SAV-EShared/SocialPlaceEvidence.swift" \
  "$repo_root/SAV-EShared/SocialOCRCandidateHeuristics.swift" \
  "$repo_root/SAV-EShared/SocialPlaceParser.swift" \
  "$repo_root/SAV-E/Models/CanonicalSocialConsensus.swift" \
  "$repo_root/SAV-E/Services/CanonicalSocialConsensusStore.swift" \
  "$repo_root/SAV-E/Services/SavvyStarterBundleService.swift" \
  "$repo_root/scripts/ios-core-check/main.swift" \
  -o "$output/check-ios-core-invariants"

"$output/check-ios-core-invariants" "$repo_root"
