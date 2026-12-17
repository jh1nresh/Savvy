# Savvy Agent Contract

## Product State Boundaries

- Keep **Source Clues**, **Review Candidates**, and user-confirmed **Map Stamps** distinct on every surface.
- External sources supply evidence only; only explicit user confirmation creates saved place memory (never silently confirm/publish on analysis, import, sign-in, or preview close).
- Unified Search + Multi-Turn Savvy AI (`backend/src/assistantQuery.ts`) builds itineraries from saved Map Stamps (with optional Google Maps grounding) and never silently confirms suggestions.
- `Search:` retrieval lines are context only, never proof a venue serves an item. Never fabricate places or IDs.

## Monetization & Privacy Boundaries

- Server-authoritative StoreKit 2 JWS owns Pro entitlements (never grant Pro client-side), with the sole server-side exception of operator-configured comped accounts via `SAVVY_PRO_ALLOWLIST_USER_IDS`; over-cap free saves park in Review / Unplaced inbox (never dropped); never auto-show a cold-launch paywall.
- Funnel telemetry (`SaveFunnelAnalytics` + `POST /v0/analytics/events`) must emit zero PII, locally SHA-256 hash account IDs, and fail-open offline or without `POSTHOG_API_KEY`.
- Automated contract gates: `Tests/ci/test_agent_contracts.py` and `Tests/ci/test_monetization_contracts.py`. Launch runbooks: `docs/asc-pricing-and-paywall-checklist.md`, `docs/funnel-attribution-setup.md`.

## Design Authority

- Code tokens win over Markdown (`EditsPalette`, `AuthEditsPalette`, `ClipEditsPalette`). Visual and UX intent live in `DESIGN.md` and `DESIGN-CLIP.md`.

## Approval Boundaries

- Require explicit approval before PR merge, prod schema/secrets edits, deploys (`railway up`, `vercel --prod`, TestFlight/App Store Connect), or destructive cleanup.
