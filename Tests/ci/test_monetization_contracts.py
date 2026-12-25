#!/usr/bin/env python3
"""Executable CI contract checks for Savvy Day-1 monetization, free-cap parity,
StoreKit 2 config, post-onboarding paywall gate, and 5-step funnel telemetry.

Replaces mechanically enforceable prose previously carried in `AGENTS.md`.
Includes permanent negative fixture tests proving every checker catches real
drift/violations without mutating live source files.
"""

from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

EXPECTED_FREE_SAVED_PLACE_LIMIT = 50
EXPECTED_FREE_DAILY_AI_LIMIT = 10
EXPECTED_ANNUAL_TRIAL_ISO = "P7D"
EXPECTED_ANNUAL_TRIAL_DAYS = 7

EXPECTED_IOS_FUNNEL_EVENTS = (
    "app_first_open",
    "onboarding_completed",
    "first_place_saved",
    "paywall_viewed",
    "paywall_dismissed",
    "trial_or_purchase_started",
    "purchase_completed",
    "purchase_failed",
    "restore_completed",
)

REQUIRED_FORBIDDEN_PII_KEYS = (
    "email",
    "phone",
    "address",
    "place_name",
    "latitude",
    "longitude",
    "token",
    "authorization",
)


def check_pro_access_policy(swift_text: str) -> list[str]:
    """Verify authoritative monetization flags & limits in SAVEProAccessPolicy.swift."""
    violations: list[str] = []
    expected_assignments = {
        "purchasingIsAvailable": "true",
        "showsAutomaticLaunchPaywall": "false",
        "firstMapStampRequiresPurchase": "false",
        "coreMemoryLoopIsFree": "true",
        "enforcementEnabled": "false",
        "freeSavedPlaceLimit": str(EXPECTED_FREE_SAVED_PLACE_LIMIT),
        "freeDailyAILimit": str(EXPECTED_FREE_DAILY_AI_LIMIT),
    }
    for name, expected in expected_assignments.items():
        match = re.search(
            rf"\bstatic\s+let\s+{re.escape(name)}\s*=\s*([A-Za-z0-9_]+)\b",
            swift_text,
        )
        if not match:
            violations.append(f"SAVEProAccessPolicy missing `static let {name}`")
        elif match.group(1) != expected:
            violations.append(
                f"SAVEProAccessPolicy.{name} is `{match.group(1)}`, expected `{expected}`"
            )
    return violations


def check_storekit_config(raw_json: str) -> list[str]:
    """Verify SAVEPro.storekit is valid JSON with P7D annual trial and 50/10 copy parity."""
    violations: list[str] = []
    try:
        data = json.loads(raw_json)
    except json.JSONDecodeError as exc:
        return [f"SAVEPro.storekit is not valid JSON: {exc}"]

    subs: dict[str, dict] = {}
    for group in data.get("subscriptionGroups", []):
        for sub in group.get("subscriptions", []):
            pid = sub.get("productID")
            if isinstance(pid, str):
                subs[pid] = sub

    annual = subs.get("savvy.pro.annual")
    if annual is None:
        violations.append("SAVEPro.storekit missing product `savvy.pro.annual`")
    else:
        if annual.get("recurringSubscriptionPeriod") != "P1Y":
            violations.append(
                f"savvy.pro.annual recurringSubscriptionPeriod is `{annual.get('recurringSubscriptionPeriod')}`, expected `P1Y`"
            )
        intro = annual.get("introductoryOffer")
        if not isinstance(intro, dict):
            violations.append("savvy.pro.annual missing introductoryOffer")
        else:
            if intro.get("paymentMode") != "free":
                violations.append(
                    f"savvy.pro.annual introductoryOffer.paymentMode is `{intro.get('paymentMode')}`, expected `free`"
                )
            if intro.get("subscriptionPeriod") != EXPECTED_ANNUAL_TRIAL_ISO:
                violations.append(
                    f"savvy.pro.annual introductoryOffer.subscriptionPeriod is `{intro.get('subscriptionPeriod')}`, expected `{EXPECTED_ANNUAL_TRIAL_ISO}`"
                )

    monthly = subs.get("savvy.pro.monthly")
    if monthly is None:
        violations.append("SAVEPro.storekit missing product `savvy.pro.monthly`")
    else:
        if monthly.get("recurringSubscriptionPeriod") != "P1M":
            violations.append(
                f"savvy.pro.monthly recurringSubscriptionPeriod is `{monthly.get('recurringSubscriptionPeriod')}`, expected `P1M`"
            )
        if monthly.get("introductoryOffer") is not None:
            violations.append(
                "savvy.pro.monthly must have introductoryOffer = null (trial differentiation stays on annual)"
            )

    for pid in ("savvy.pro.annual", "savvy.pro.monthly"):
        sub = subs.get(pid)
        if not sub:
            continue
        locs = {
            loc.get("locale"): loc.get("description", "")
            for loc in sub.get("localizations", [])
            if isinstance(loc, dict)
        }
        for locale in ("en_US", "zh_Hant"):
            desc = locs.get(locale)
            if not desc:
                violations.append(f"{pid} missing `{locale}` localization description")
                continue
            if re.search(r"\b(?:15|500)\b", desc):
                violations.append(f"{pid} ({locale}) contains stale cap in description: {desc!r}")
            if str(EXPECTED_FREE_SAVED_PLACE_LIMIT) not in desc:
                violations.append(
                    f"{pid} ({locale}) description missing free cap `{EXPECTED_FREE_SAVED_PLACE_LIMIT}`: {desc!r}"
                )
            if str(EXPECTED_FREE_DAILY_AI_LIMIT) not in desc:
                violations.append(
                    f"{pid} ({locale}) description missing daily AI cap `{EXPECTED_FREE_DAILY_AI_LIMIT}`: {desc!r}"
                )

    return violations


def check_free_cap_parity(
    *,
    policy_swift: str,
    pending_share_swift: str,
    clip_policy_swift: str,
    clip_planner_swift: str,
    storekit_json: str,
    backend_limit_ts: str,
    backend_ai_quota_ts: str,
) -> list[str]:
    """Verify cross-repo parity for freeSavedPlaceLimit (50), freeDailyAILimit (10), and trial (7d)."""
    violations: list[str] = []

    violations.extend(check_pro_access_policy(policy_swift))
    violations.extend(check_storekit_config(storekit_json))

    # SAV-E/Models/PendingShareStore.swift: delegates to SAVEProAccessPolicy.freeSavedPlaceLimit or equals 50
    if not re.search(
        rf"\bstatic\s+let\s+freeLimit\s*=\s*(?:SAVEProAccessPolicy\.freeSavedPlaceLimit|{EXPECTED_FREE_SAVED_PLACE_LIMIT})\b",
        pending_share_swift,
    ):
        violations.append(
            f"PendingShareStore.swift freeLimit must equal SAVEProAccessPolicy.freeSavedPlaceLimit ({EXPECTED_FREE_SAVED_PLACE_LIMIT})"
        )

    # SAV-EClip/SavvyClipPaywallModels.swift: SavvyClipPolicyConfig.default
    clip_cap = re.search(r"\bfreeSavedPlaceLimit\s*:\s*(\d+)\b", clip_policy_swift)
    if not clip_cap or int(clip_cap.group(1)) != EXPECTED_FREE_SAVED_PLACE_LIMIT:
        violations.append(
            f"SavvyClipPolicyConfig.default freeSavedPlaceLimit mismatch (got {clip_cap.group(1) if clip_cap else None}, expected {EXPECTED_FREE_SAVED_PLACE_LIMIT})"
        )
    clip_trial = re.search(r"\bfreeTrialDays\s*:\s*(\d+)\b", clip_policy_swift)
    if not clip_trial or int(clip_trial.group(1)) != EXPECTED_ANNUAL_TRIAL_DAYS:
        violations.append(
            f"SavvyClipPolicyConfig.default freeTrialDays mismatch (got {clip_trial.group(1) if clip_trial else None}, expected {EXPECTED_ANNUAL_TRIAL_DAYS})"
        )
    clip_launch = re.search(r"\bshowsAutomaticLaunchPaywall\s*:\s*(true|false)\b", clip_policy_swift)
    if not clip_launch or clip_launch.group(1) != "false":
        violations.append(
            "SavvyClipPolicyConfig.default showsAutomaticLaunchPaywall must be false"
        )

    # SAV-EClip/ClipListSavePlanner.swift: ClipListSaveCounts.freeLimit = 50
    clip_counts_cap = re.search(r"\bstatic\s+let\s+freeLimit\s*=\s*(\d+)\b", clip_planner_swift)
    if not clip_counts_cap or int(clip_counts_cap.group(1)) != EXPECTED_FREE_SAVED_PLACE_LIMIT:
        violations.append(
            f"ClipListSaveCounts.freeLimit mismatch (got {clip_counts_cap.group(1) if clip_counts_cap else None}, expected {EXPECTED_FREE_SAVED_PLACE_LIMIT})"
        )

    # backend/src/savedPlaceLimit.ts
    ts_cap = re.search(r"\bexport\s+const\s+freeSavedPlaceLimit\s*=\s*(\d+)\s*;", backend_limit_ts)
    if not ts_cap or int(ts_cap.group(1)) != EXPECTED_FREE_SAVED_PLACE_LIMIT:
        violations.append(
            f"backend/src/savedPlaceLimit.ts freeSavedPlaceLimit mismatch (got {ts_cap.group(1) if ts_cap else None}, expected {EXPECTED_FREE_SAVED_PLACE_LIMIT})"
        )

    # backend/src/aiQuota.ts
    ts_ai = re.search(r"\bexport\s+const\s+FREE_DAILY_AI_LIMIT\s*=\s*(\d+)\s*;", backend_ai_quota_ts)
    if not ts_ai or int(ts_ai.group(1)) != EXPECTED_FREE_DAILY_AI_LIMIT:
        violations.append(
            f"backend/src/aiQuota.ts FREE_DAILY_AI_LIMIT mismatch (got {ts_ai.group(1) if ts_ai else None}, expected {EXPECTED_FREE_DAILY_AI_LIMIT})"
        )

    return violations


def check_onboarding_paywall_gate(save_app_swift: str, onboarding_view_swift: str) -> list[str]:
    """Verify dismissible post-onboarding offer presents once via AppStorage, skips replay, and waits for first save."""
    violations: list[str] = []
    for label, text in (
        ("SaveApp.swift", save_app_swift),
        ("OnboardingView.swift", onboarding_view_swift),
    ):
        if '@AppStorage("savvy.hasSeenOnboardingPaywall")' not in text:
            violations.append(f"{label} missing @AppStorage(\"savvy.hasSeenOnboardingPaywall\")")
        if "!isReplay && !hasSeenOnboardingPaywall" not in text:
            violations.append(f"{label} missing `!isReplay && !hasSeenOnboardingPaywall` guard")
        if "trigger: .onboardingOffer" not in text:
            violations.append(f"{label} missing `trigger: .onboardingOffer` paywall presentation")
    if "savedPlaceCount >= 1" not in save_app_swift:
        violations.append(
            "SaveApp.swift missing `savedPlaceCount >= 1` first-save guard (must never fire cold at 0 saved places)"
        )
    if "previousSavedPlaceCount == 0" not in save_app_swift:
        violations.append(
            "SaveApp.swift missing `previousSavedPlaceCount == 0` guard (must not ambush returning accounts)"
        )
    if "!isPro" not in save_app_swift:
        violations.append("SaveApp.swift missing `!isPro` guard on post-onboarding paywall")
    return violations


def check_cold_launch_onboarding_no_flash(save_app_swift: str) -> list[str]:
    """Verify cold launch never flashes OnboardingView while authState == .unknown and heals flags on auth."""
    violations: list[str] = []
    fn_match = re.search(
        r"static\s+func\s+shouldShowWelcomeBeforeAuthResolves\b[\s\S]*?->\s*Bool\s*\{([\s\S]*?)\n    \}",
        save_app_swift,
    )
    if not fn_match:
        violations.append("SaveApp.swift missing shouldShowWelcomeBeforeAuthResolves")
    else:
        body = fn_match.group(1)
        if "!hasCompletedOnboarding" in body or "!hasCompletedOneLineWelcome" in body:
            violations.append(
                "shouldShowWelcomeBeforeAuthResolves must not gate on !hasCompletedOnboarding (flashes OnboardingView before Keychain auth restores)"
            )
        if "forceOnboardingForUITests" not in body:
            violations.append("shouldShowWelcomeBeforeAuthResolves must return forceOnboardingForUITests")

    sync_match = re.search(
        r"private\s+func\s+syncAuthenticatedFunnelAndOnboardingPaywall\s*\(\)\s*\{([\s\S]*?)\n    \}",
        save_app_swift,
    )
    if not sync_match:
        violations.append("SaveApp.swift missing syncAuthenticatedFunnelAndOnboardingPaywall")
    else:
        sync_body = sync_match.group(1)
        if "hasCompletedOnboarding = true" not in sync_body:
            violations.append(
                "syncAuthenticatedFunnelAndOnboardingPaywall must heal hasCompletedOnboarding = true for authenticated users"
            )
        if "hasCompletedOneLineWelcome = true" not in sync_body:
            violations.append(
                "syncAuthenticatedFunnelAndOnboardingPaywall must heal hasCompletedOneLineWelcome = true for authenticated users"
            )
    return violations


def check_funnel_telemetry_wiring(
    *,
    pbxproj_text: str,
    swift_analytics_text: str,
    backend_analytics_text: str,
    server_ts_text: str,
) -> list[str]:
    """Verify 5-step funnel telemetry registration, endpoint mount, event parity, and PII guards."""
    violations: list[str] = []

    if not re.search(r"SaveFunnelAnalytics\.swift\s*\*/\s*=\s*\{\s*isa\s*=\s*PBXFileReference\b", pbxproj_text):
        violations.append("SAV-E.xcodeproj/project.pbxproj missing PBXFileReference for SaveFunnelAnalytics.swift")
    if not re.search(
        r"SaveFunnelAnalytics\.swift in Sources\s*\*/\s*=\s*\{\s*isa\s*=\s*PBXBuildFile\b",
        pbxproj_text,
    ):
        violations.append("SAV-E.xcodeproj/project.pbxproj missing PBXBuildFile for SaveFunnelAnalytics.swift in Sources")

    if not re.search(
        r'request\.method\s*===\s*"POST"\s*&&\s*url\.pathname\s*===\s*"/v0/analytics/events"',
        server_ts_text,
    ):
        violations.append('backend/src/server.ts missing `POST /v0/analytics/events` route mount')

    # Extract backend ALLOWED_FUNNEL_EVENTS
    allow_match = re.search(
        r"ALLOWED_FUNNEL_EVENTS\s*=\s*new\s+Set(?:<string>)?\(\s*\[([\s\S]*?)\]\s*\)",
        backend_analytics_text,
    )
    if not allow_match:
        violations.append("backend/src/funnelAnalytics.ts missing ALLOWED_FUNNEL_EVENTS set")
        backend_events: set[str] = set()
    else:
        backend_events = set(re.findall(r'"([a-z0-9_]+)"', allow_match.group(1)))

    for event in EXPECTED_IOS_FUNNEL_EVENTS:
        if f'return "{event}"' not in swift_analytics_text:
            violations.append(f"SaveFunnelAnalytics.swift missing event name `{event}`")
        if event not in backend_events:
            violations.append(f"backend/src/funnelAnalytics.ts ALLOWED_FUNNEL_EVENTS missing `{event}`")

    # Privacy invariants: local SHA-256 hashing + backend PII stripping
    if "SHA256.hash(" not in swift_analytics_text or 'return "acct_' not in swift_analytics_text:
        violations.append("SaveFunnelAnalytics.swift must locally SHA-256 hash account IDs with `acct_` prefix")

    allowlist_match = re.search(
        r"ALLOWED_PROPERTY_VALIDATORS\s*(?::[^=]+)?=\s*\{([\s\S]*?)\};",
        backend_analytics_text,
    )
    forbidden_match = re.search(
        r"FORBIDDEN_PROPERTY_KEYS\s*=\s*new\s+Set(?:<string>)?\(\s*\[([\s\S]*?)\]\s*\)",
        backend_analytics_text,
    )
    if allowlist_match:
        allowed_keys = set(re.findall(r"^\s*([a-zA-Z0-9_]+)\s*:", allowlist_match.group(1), re.MULTILINE))
        leaked_pii = [k for k in REQUIRED_FORBIDDEN_PII_KEYS if k in allowed_keys]
        if leaked_pii:
            violations.append(
                f"backend/src/funnelAnalytics.ts ALLOWED_PROPERTY_VALIDATORS permits forbidden PII keys: {leaked_pii}"
            )
    elif forbidden_match:
        forbidden_keys = set(re.findall(r'"([a-z0-9_]+)"', forbidden_match.group(1)))
        missing_pii = [k for k in REQUIRED_FORBIDDEN_PII_KEYS if k not in forbidden_keys]
        if missing_pii:
            violations.append(
                f"backend/src/funnelAnalytics.ts FORBIDDEN_PROPERTY_KEYS missing PII keys: {missing_pii}"
            )
    else:
        violations.append("backend/src/funnelAnalytics.ts missing ALLOWED_PROPERTY_VALIDATORS or FORBIDDEN_PROPERTY_KEYS guard")

    return violations


def check_design_docs_no_stale_500_cap(doc_text: str, doc_name: str = "DESIGN.md") -> list[str]:
    """Block stale 500-place free-tier claims in active design docs."""
    violations: list[str] = []
    if re.search(r"(?:Free(?:\s+Limit|\s+Tier)?[^\n]*\b500\b|\*\*500\*\*\s+confirmed)", doc_text, re.IGNORECASE):
        violations.append(f"{doc_name} contains stale 500-place free tier claim (current cap is {EXPECTED_FREE_SAVED_PLACE_LIMIT})")
    return violations


def _extract_brace_block(text: str, anchor_pattern: str) -> str | None:
    """Return the substring inside the balanced `{ ... }` immediately following `anchor_pattern`."""
    match = re.search(anchor_pattern, text)
    if not match:
        return None
    start = text.find("{", match.end() - 1)
    if start == -1:
        return None
    depth = 0
    for idx in range(start, len(text)):
        ch = text[idx]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[start + 1 : idx]
    return None


def check_ios_backend_funnel_property_parity(
    swift_analytics_text: str,
    backend_analytics_text: str,
) -> list[str]:
    """Enforce cross-stack parity between Swift `SaveFunnelAnalytics.swift` and
    backend `backend/src/funnelAnalytics.ts` for all emitted event names,
    property keys, and allowlisted enum values (onboarding source_app/backlog_tier,
    paywall triggers). Runs in Ubuntu `CI/contracts` (<0.2s) even on iOS-only PRs.
    """
    violations: list[str] = []

    # 1. Extract backend ALLOWED_FUNNEL_EVENTS & ALLOWED_PROPERTY_VALIDATORS
    allow_events_match = re.search(
        r"ALLOWED_FUNNEL_EVENTS\s*=\s*new\s+Set(?:<string>)?\(\s*\[([\s\S]*?)\]\s*\)",
        backend_analytics_text,
    )
    if not allow_events_match:
        return ["backend/src/funnelAnalytics.ts missing ALLOWED_FUNNEL_EVENTS set"]
    backend_events = set(re.findall(r'"([a-z0-9_]+)"', allow_events_match.group(1)))

    allow_props_block = _extract_brace_block(
        backend_analytics_text,
        r"ALLOWED_PROPERTY_VALIDATORS\s*(?::[^=]+)?=\s*\{",
    )
    if allow_props_block is None:
        return ["backend/src/funnelAnalytics.ts missing ALLOWED_PROPERTY_VALIDATORS map"]
    backend_prop_keys = set(
        re.findall(r"^\s*([a-zA-Z0-9_]+)\s*:", allow_props_block, re.MULTILINE)
    )

    # 2. Every event emitted by SaveFunnelEvent.name (+ backend mirror `session_identified`) must be allowed
    name_block = _extract_brace_block(swift_analytics_text, r"var\s+name\s*:\s*String\s*\{")
    if name_block is None:
        violations.append("SaveFunnelAnalytics.swift missing `var name: String` block")
    else:
        swift_events = set(re.findall(r'return\s+"([a-z0-9_]+)"', name_block))
        if '"event": "session_identified"' in swift_analytics_text:
            swift_events.add("session_identified")
        if not swift_events:
            violations.append("SaveFunnelAnalytics.swift emitted zero funnel event names")
        missing_events = sorted(swift_events - backend_events)
        if missing_events:
            violations.append(
                f"SaveFunnelAnalytics.swift emits event(s) missing from backend ALLOWED_FUNNEL_EVENTS: {missing_events}"
            )

    # 3. Every property key emitted by SaveFunnelEvent.properties or baseProperties must be in ALLOWED_PROPERTY_VALIDATORS
    props_block = _extract_brace_block(
        swift_analytics_text,
        r"var\s+properties\s*:\s*\[String\s*:\s*SaveFunnelPropertyValue\]\s*\{",
    )
    if props_block is None:
        violations.append("SaveFunnelAnalytics.swift missing `var properties: [String: SaveFunnelPropertyValue]` block")
    else:
        swift_event_prop_keys = set(re.findall(r'props\["([a-zA-Z0-9_$]+)"\]\s*=', props_block))
        swift_event_prop_keys.update(re.findall(r'"([a-zA-Z0-9_$]+)"\s*:\s*\.', props_block))
        if not swift_event_prop_keys:
            violations.append("SaveFunnelAnalytics.swift extracted zero event property keys")

        base_prop_keys: set[str] = set()
        for base_match in re.finditer(
            r"let\s+baseProperties\s*:\s*\[String\s*:\s*Any\]\s*=\s*\[([\s\S]*?)\]",
            swift_analytics_text,
        ):
            base_prop_keys.update(re.findall(r'"([a-zA-Z0-9_$]+)"\s*:', base_match.group(1)))

        emitted_keys = swift_event_prop_keys | base_prop_keys
        missing_prop_keys = sorted(emitted_keys - backend_prop_keys)
        if missing_prop_keys:
            violations.append(
                f"SaveFunnelAnalytics.swift emits property key(s) missing from backend ALLOWED_PROPERTY_VALIDATORS: {missing_prop_keys}"
            )

    # 4. Allowlisted enum values parity: source_app, backlog_tier, paywall trigger
    def _extract_swift_string_set(name: str) -> set[str]:
        m = re.search(rf"{re.escape(name)}\s*:\s*Set<String>\s*=\s*\[([\s\S]*?)\]", swift_analytics_text)
        return set(re.findall(r'"([^"]+)"', m.group(1))) if m else set()

    for swift_set_name, backend_key in (
        ("allowedOnboardingSourceApps", "source_app"),
        ("allowedOnboardingBacklogTiers", "backlog_tier"),
    ):
        swift_values = _extract_swift_string_set(swift_set_name)
        if not swift_values:
            violations.append(f"SaveFunnelAnalytics.swift missing non-empty `{swift_set_name}` set")
            continue
        regex_match = re.search(
            rf"{re.escape(backend_key)}\s*:\s*boundedString\(/\^([^/]+)\$/",
            allow_props_block,
        )
        if not regex_match:
            violations.append(
                f"backend/src/funnelAnalytics.ts missing boundedString regex for `{backend_key}`"
            )
            continue
        pattern = re.compile(rf"^{regex_match.group(1)}$")
        rejected = sorted(v for v in swift_values if not pattern.match(v))
        if rejected:
            violations.append(
                f"SaveFunnelAnalytics.swift `{swift_set_name}` values rejected by backend `{backend_key}` validator: {rejected}"
            )

    trigger_block = _extract_brace_block(swift_analytics_text, r"var\s+analyticsKey\s*:\s*String\s*\{")
    backend_triggers_match = re.search(
        r"PAYWALL_TRIGGERS\s*=\s*new\s+Set(?:<string>)?\(\s*\[([\s\S]*?)\]\s*\)",
        backend_analytics_text,
    )
    if trigger_block is None or not backend_triggers_match:
        violations.append("Unable to verify SavvyPaywallTrigger.analyticsKey vs backend PAYWALL_TRIGGERS parity")
    else:
        swift_triggers = set(re.findall(r'return\s+"([a-z0-9_]+)"', trigger_block))
        backend_triggers = set(re.findall(r'"([a-z0-9_]+)"', backend_triggers_match.group(1)))
        missing_triggers = sorted(swift_triggers - backend_triggers)
        if missing_triggers:
            violations.append(
                f"SavvyPaywallTrigger.analyticsKey values missing from backend PAYWALL_TRIGGERS: {missing_triggers}"
            )

    return violations


def check_backend_agents_service_name(backend_agents_text: str) -> list[str]:
    """Ensure backend/AGENTS.md uses the live Railway service `save-backend`, not retired `wanderly-api`."""
    violations: list[str] = []
    if "wanderly-api" in backend_agents_text or "project `wanderly`" in backend_agents_text:
        violations.append("backend/AGENTS.md references retired Railway service `wanderly-api` / project `wanderly` instead of `save-backend`")
    if "save-backend" not in backend_agents_text:
        violations.append("backend/AGENTS.md must name live Railway service `save-backend`")
    return violations


class MonetizationContractLiveTests(unittest.TestCase):
    """Live repository assertions proving Savvy currently obeys every contract."""

    def test_live_free_cap_and_monetization_parity(self):
        violations = check_free_cap_parity(
            policy_swift=(ROOT / "SAV-EShared/SAVEProAccessPolicy.swift").read_text(encoding="utf-8"),
            pending_share_swift=(ROOT / "SAV-E/Models/PendingShareStore.swift").read_text(encoding="utf-8"),
            clip_policy_swift=(ROOT / "SAV-EClip/SavvyClipPaywallModels.swift").read_text(encoding="utf-8"),
            clip_planner_swift=(ROOT / "SAV-EClip/ClipListSavePlanner.swift").read_text(encoding="utf-8"),
            storekit_json=(ROOT / "SAV-E/Resources/SAVEPro.storekit").read_text(encoding="utf-8"),
            backend_limit_ts=(ROOT / "backend/src/savedPlaceLimit.ts").read_text(encoding="utf-8"),
            backend_ai_quota_ts=(ROOT / "backend/src/aiQuota.ts").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], f"Monetization/cap parity violations: {violations}")

    def test_store_listing_matches_free_saved_place_limit(self):
        listing = (ROOT / "specs/app-store-listing.md").read_text(encoding="utf-8")
        self.assertIn(f"Free includes {EXPECTED_FREE_SAVED_PLACE_LIMIT} saved places", listing)
        self.assertNotRegex(listing, r"\b15(?: saved places|-place Free)")

    def test_live_onboarding_paywall_once_only_gate(self):
        violations = check_onboarding_paywall_gate(
            save_app_swift=(ROOT / "SAV-E/App/SaveApp.swift").read_text(encoding="utf-8"),
            onboarding_view_swift=(ROOT / "SAV-E/Views/Onboarding/OnboardingView.swift").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], f"Post-onboarding paywall gate violations: {violations}")

    def test_live_funnel_telemetry_wiring_and_privacy(self):
        violations = check_funnel_telemetry_wiring(
            pbxproj_text=(ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8"),
            swift_analytics_text=(ROOT / "SAV-E/Services/SaveFunnelAnalytics.swift").read_text(encoding="utf-8"),
            backend_analytics_text=(ROOT / "backend/src/funnelAnalytics.ts").read_text(encoding="utf-8"),
            server_ts_text=(ROOT / "backend/src/server.ts").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], f"Funnel telemetry wiring violations: {violations}")

    def test_live_ios_backend_funnel_property_and_allowlist_parity(self):
        violations = check_ios_backend_funnel_property_parity(
            swift_analytics_text=(ROOT / "SAV-E/Services/SaveFunnelAnalytics.swift").read_text(encoding="utf-8"),
            backend_analytics_text=(ROOT / "backend/src/funnelAnalytics.ts").read_text(encoding="utf-8"),
        )
        self.assertEqual(violations, [], f"Cross-stack iOS<->Backend funnel parity violations: {violations}")

    def test_live_design_docs_have_no_stale_500_cap(self):
        violations: list[str] = []
        for rel in ("DESIGN.md", "specs/DESIGN-build238.md"):
            path = ROOT / rel
            if path.exists():
                violations.extend(check_design_docs_no_stale_500_cap(path.read_text(encoding="utf-8"), rel))
        self.assertEqual(violations, [], f"Stale free-cap prose in design docs: {violations}")

    def test_live_backend_agents_uses_save_backend_service(self):
        path = ROOT / "backend/AGENTS.md"
        self.assertTrue(path.exists(), "backend/AGENTS.md missing")
        violations = check_backend_agents_service_name(path.read_text(encoding="utf-8"))
        self.assertEqual(violations, [], f"backend/AGENTS.md Railway service violations: {violations}")


class MonetizationContractNegativeProofTests(unittest.TestCase):
    """Permanent negative tests proving every checker catches intentionally broken fixtures."""

    def _valid_storekit_obj(self) -> dict:
        return json.loads((ROOT / "SAV-E/Resources/SAVEPro.storekit").read_text(encoding="utf-8"))

    def test_negative_catches_purchasing_disabled_and_launch_paywall_enabled(self):
        broken_policy = (
            (ROOT / "SAV-EShared/SAVEProAccessPolicy.swift")
            .read_text(encoding="utf-8")
            .replace("purchasingIsAvailable = true", "purchasingIsAvailable = false")
            .replace("showsAutomaticLaunchPaywall = false", "showsAutomaticLaunchPaywall = true")
        )
        violations = check_pro_access_policy(broken_policy)
        self.assertTrue(any("purchasingIsAvailable" in v for v in violations), violations)
        self.assertTrue(any("showsAutomaticLaunchPaywall" in v for v in violations), violations)

    def test_negative_catches_cap_mismatch_15_vs_50_across_surfaces(self):
        policy = (ROOT / "SAV-EShared/SAVEProAccessPolicy.swift").read_text(encoding="utf-8")
        pending = (ROOT / "SAV-E/Models/PendingShareStore.swift").read_text(encoding="utf-8")
        clip_policy = (ROOT / "SAV-EClip/SavvyClipPaywallModels.swift").read_text(encoding="utf-8")
        clip_planner = (ROOT / "SAV-EClip/ClipListSavePlanner.swift").read_text(encoding="utf-8")
        storekit = (ROOT / "SAV-E/Resources/SAVEPro.storekit").read_text(encoding="utf-8")
        backend_limit = (ROOT / "backend/src/savedPlaceLimit.ts").read_text(encoding="utf-8")
        backend_ai = (ROOT / "backend/src/aiQuota.ts").read_text(encoding="utf-8")

        violations = check_free_cap_parity(
            policy_swift=policy.replace("freeSavedPlaceLimit = 50", "freeSavedPlaceLimit = 15"),
            pending_share_swift=pending.replace("SAVEProAccessPolicy.freeSavedPlaceLimit", "15"),
            clip_policy_swift=clip_policy.replace("freeSavedPlaceLimit: 50", "freeSavedPlaceLimit: 15"),
            clip_planner_swift=clip_planner.replace("static let freeLimit = 50", "static let freeLimit = 15"),
            storekit_json=storekit.replace("50 places", "15 places"),
            backend_limit_ts=backend_limit.replace("freeSavedPlaceLimit = 50;", "freeSavedPlaceLimit = 15;"),
            backend_ai_quota_ts=backend_ai.replace("FREE_DAILY_AI_LIMIT = 10;", "FREE_DAILY_AI_LIMIT = 20;"),
        )
        self.assertGreaterEqual(len(violations), 7, f"Expected >=7 cap/AI mismatches, got: {violations}")
        self.assertTrue(any("SAVEProAccessPolicy.freeSavedPlaceLimit" in v for v in violations), violations)
        self.assertTrue(any("PendingShareStore.swift" in v for v in violations), violations)
        self.assertTrue(any("SavvyClipPolicyConfig.default freeSavedPlaceLimit" in v for v in violations), violations)
        self.assertTrue(any("ClipListSaveCounts.freeLimit" in v for v in violations), violations)
        self.assertTrue(any("stale cap" in v for v in violations), violations)
        self.assertTrue(any("savedPlaceLimit.ts" in v for v in violations), violations)
        self.assertTrue(any("FREE_DAILY_AI_LIMIT" in v for v in violations), violations)

    def test_negative_catches_storekit_invalid_json_and_P3D_trial_regression(self):
        bad_json_violations = check_storekit_config("{not valid json")
        self.assertTrue(any("not valid JSON" in v for v in bad_json_violations), bad_json_violations)

        broken = self._valid_storekit_obj()
        broken["subscriptionGroups"][0]["subscriptions"][0]["introductoryOffer"]["subscriptionPeriod"] = "P3D"
        broken["subscriptionGroups"][0]["subscriptions"][1]["introductoryOffer"] = {
            "paymentMode": "free",
            "subscriptionPeriod": "P7D",
        }
        violations = check_storekit_config(json.dumps(broken))
        self.assertTrue(any("P3D" in v and "P7D" in v for v in violations), violations)
        self.assertTrue(any("savvy.pro.monthly" in v for v in violations), violations)

    def test_negative_catches_broken_onboarding_paywall_guard(self):
        save_app = (
            (ROOT / "SAV-E/App/SaveApp.swift")
            .read_text(encoding="utf-8")
            .replace("!isReplay && !hasSeenOnboardingPaywall", "true")
            .replace("savedPlaceCount >= 1", "true")
            .replace("previousSavedPlaceCount == 0", "true")
            .replace("!isPro", "true")
        )
        onboarding = (ROOT / "SAV-E/Views/Onboarding/OnboardingView.swift").read_text(encoding="utf-8").replace(
            '@AppStorage("savvy.hasSeenOnboardingPaywall")', ""
        )
        violations = check_onboarding_paywall_gate(save_app, onboarding)
        self.assertTrue(any("SaveApp.swift" in v for v in violations), violations)
        self.assertTrue(any("savedPlaceCount >= 1" in v for v in violations), violations)
        self.assertTrue(any("previousSavedPlaceCount == 0" in v for v in violations), violations)
        self.assertTrue(any("!isPro" in v for v in violations), violations)
        self.assertTrue(any("OnboardingView.swift" in v for v in violations), violations)

    def test_negative_catches_unwired_funnel_telemetry_or_missing_pii_guard(self):
        pbxproj = (ROOT / "SAV-E.xcodeproj/project.pbxproj").read_text(encoding="utf-8").replace(
            "SaveFunnelAnalytics.swift in Sources", "OtherFile.swift in Sources"
        )
        swift_analytics = (ROOT / "SAV-E/Services/SaveFunnelAnalytics.swift").read_text(encoding="utf-8").replace(
            "SHA256.hash(", "rawID("
        )
        backend_analytics = (
            (ROOT / "backend/src/funnelAnalytics.ts")
            .read_text(encoding="utf-8")
            .replace('"purchase_completed",', "")
            .replace("platform: boundedString", "email: strictBoolean,\n  platform: boundedString")
        )
        server_ts = (ROOT / "backend/src/server.ts").read_text(encoding="utf-8").replace(
            '"/v0/analytics/events"', '"/v0/disabled"'
        )
        violations = check_funnel_telemetry_wiring(
            pbxproj_text=pbxproj,
            swift_analytics_text=swift_analytics,
            backend_analytics_text=backend_analytics,
            server_ts_text=server_ts,
        )
        self.assertTrue(any("PBXBuildFile" in v for v in violations), violations)
        self.assertTrue(any("/v0/analytics/events" in v for v in violations), violations)
        self.assertTrue(any("purchase_completed" in v for v in violations), violations)
        self.assertTrue(any("SHA-256" in v for v in violations), violations)
        self.assertTrue(any("ALLOWED_PROPERTY_VALIDATORS" in v for v in violations), violations)

    def test_negative_catches_ios_backend_funnel_property_or_allowlist_drift(self):
        swift_analytics = (ROOT / "SAV-E/Services/SaveFunnelAnalytics.swift").read_text(encoding="utf-8")
        backend_analytics = (ROOT / "backend/src/funnelAnalytics.ts").read_text(encoding="utf-8")

        drifted_swift = (
            swift_analytics
            .replace('props["backlog_tier"] = .string(sanitizedBacklog)', 'props["backlog_tier"] = .string(sanitizedBacklog)\n                props["unregistered_drift_key"] = .string("oops")')
            .replace('"hundredPlus",', '"hundredPlus",\n        "thousandPlus",')
            .replace('return "onboarding_offer"', 'return "onboarding_offer_v2"')
        )
        violations = check_ios_backend_funnel_property_parity(
            swift_analytics_text=drifted_swift,
            backend_analytics_text=backend_analytics,
        )
        self.assertTrue(any("unregistered_drift_key" in v for v in violations), violations)
        self.assertTrue(any("thousandPlus" in v for v in violations), violations)
        self.assertTrue(any("onboarding_offer_v2" in v for v in violations), violations)

    def test_negative_catches_stale_500_cap_and_retired_wanderly_service(self):
        doc_violations = check_design_docs_no_stale_500_cap("- **Free Limit**: **500** confirmed places.", "DESIGN.md")
        self.assertTrue(any("500" in v for v in doc_violations), doc_violations)

        agents_violations = check_backend_agents_service_name(
            "- **Deploy:** `railway up --service wanderly-api --detach`, project `wanderly`."
        )
        self.assertTrue(any("wanderly-api" in v for v in agents_violations), agents_violations)

    def test_cold_launch_onboarding_never_flashes_before_auth_resolves(self):
        save_app = (ROOT / "SAV-E/App/SaveApp.swift").read_text(encoding="utf-8")
        self.assertEqual(check_cold_launch_onboarding_no_flash(save_app), [])

    def test_negative_catches_cold_launch_onboarding_flash_regression(self):
        save_app = (ROOT / "SAV-E/App/SaveApp.swift").read_text(encoding="utf-8")
        regressed = (
            save_app
            .replace("        forceOnboardingForUITests\n    }", "        forceOnboardingForUITests || !hasCompletedOnboarding\n    }", 1)
            .replace("hasCompletedOnboarding = true", "// removed")
        )
        violations = check_cold_launch_onboarding_no_flash(regressed)
        self.assertTrue(any("!hasCompletedOnboarding" in v for v in violations), violations)
        self.assertTrue(any("syncAuthenticatedFunnelAndOnboardingPaywall" in v for v in violations), violations)


if __name__ == "__main__":
    unittest.main()
