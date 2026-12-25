# Savvy iOS (`SAV-E`) — Feature & Verification Map

Compact map for agents modifying the Savvy iPhone App or backend.

## 1-Command Verification Loop (Hands & Eyes)

```bash
# Fast deterministic contract gates (~2s) -> .verify-evidence/<ts>/evidence.json
python3 scripts/verify_evidence.py --contracts

# Contracts + live booted iOS Simulator screenshot
python3 scripts/verify_evidence.py --contracts --sim-screenshot map-home

# Contracts + targeted xcodebuild UI test + extracted screenshot attachments
python3 scripts/verify_evidence.py --contracts --ui-test SAV-EUITests/<Class>/<method>
```

## Core Screens & Code Entry Points

| Surface | Primary Files | Contract / Verification |
| --- | --- | --- |
| App entry & auth routing | `SAV-E/App/SaveApp.swift` | `Tests/ci/test_agent_contracts.py` |
| Saved / Map root switch | `Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift` | `Tests/ci/test_swiftui_api_contracts.py` |
| Saved Library & Photo Wall | `Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift`, `SavedGalleryWall.swift` | `Tests/ci/test_gallery_photo_catalog.py` |
| Embedded Pocket City Map | `Prototypes/TaipeiPocketCity/` | `scripts/run-map-peek-motion-evidence.sh` |
| Paywall, 50-place cap & StoreKit 2 | `backend/src/savedPlaceLimit.ts`, StoreKit/Paywall Swift views | `Tests/ci/test_monetization_contracts.py`, `Tests/ci/test_capture_paywall_share_ux_contracts.py` |
| Unified Search & Savvy AI | `backend/src/assistantQuery.ts` | `Tests/ci/test_agent_contracts.py` |
| SQL schema & cross-stack config | `backend/`, Info.plist / entitlements | `Tests/ci/test_sql_schema_contracts.py`, `Tests/ci/test_cross_stack_config_contracts.py`, `Tests/ci/test_xcode_plist_contracts.py` |

## Required Review Evidence Before Merging Changes

1. `.verify-evidence/<timestamp>/evidence.json` with `"passed": true`.
2. For any UI/layout/paywall/map change: Simulator screenshot or extracted `xcresult` PNG inspected via `read_file`.
