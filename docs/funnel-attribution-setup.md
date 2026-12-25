# Savvy Funnel Telemetry & Attribution Setup (5-Minute Guide)

Savvy ships with a zero-dependency, fail-open 5-step funnel telemetry loop across **iOS**, **backend**, and **web**. Even before pasting a PostHog API key, events mirror cleanly to the backend (`POST /v0/analytics/events`) as structured JSON logs (`kind: "savvy_funnel_event"`).

---

## 1. The 5-Step Funnel Events

| Step | Event Name | Source | Key Properties | Deduplication |
|---|---|---|---|---|
| 1 | `app_first_open` | iOS (`SaveApp.swift`) | `app_version`, `build_number`, `locale`, `platform` | Once per install |
| 2 | `onboarding_completed` | iOS (`SaveApp.swift`) | — | Non-replay onboarding |
| 3 | `first_place_saved` | iOS (`MapViewModel.swift`) | `source` (`review_confirm`, `map_candidate`, `shared_place`, `share_extension`, `list_item`, `clip_handoff`, `friend_save`, `google_takeout`) | Once per account/install |
| 4 | `paywall_viewed` | iOS (`SavvyPaywallView.swift` / `SavvyPaywallModels.swift`) | `trigger` (`onboarding_offer`, `passport`, `saved_place_limit`, `daily_ai_limit`), `saved_place_count`, `free_limit` | Per view |
| 4b | `paywall_dismissed` | iOS (`SavvyPaywallView.swift`) | `trigger` | Per dismissal |
| 4c | `trial_or_purchase_started` | iOS (`SavvyPaywallModels.swift`) | `product_id`, `trigger`, `has_free_trial` | Per tap |
| 5 | `purchase_completed` | iOS (`SaveStoreKitService.swift`) | `product_id`, `is_restore` | Server-verified Pro only |
| 5b | `purchase_failed` | iOS (`SaveStoreKitService.swift`) | `product_id`, `reason` (canonical code) | On failure |
| 5c | `restore_completed` | iOS (`SaveStoreKitService.swift`) | `product_id`, `success` | User-initiated restore |
| Web | `app_store_cta_click` / `testflight_cta_click` | Web (`AffiliateClickTracker.tsx`) | `destination`, `surface`, `page`, `utm_source`, `utm_medium`, `utm_campaign`, `utm_content`, `referrer_host`, `apple_ct`, `apple_pt` | Per click |

**Privacy & Safety Guarantees:**
- Zero PII: emails, names, addresses, place names, coordinates, and auth tokens are never sent.
- Signed-in account IDs are locally one-way SHA-256 hashed (`acct_<24 hex>`); signed-out installs use a random UUID (`inst_<uuid>`).
- Fail-open: missing keys, offline devices, or backend errors never block UI or crash saves/purchases.

---

## 2. Drop In `POSTHOG_API_KEY` (2 Minutes)

1. Create a free PostHog project at [posthog.com](https://posthog.com) (US Cloud: `https://us.i.posthog.com`, or EU Cloud: `https://eu.i.posthog.com`).
2. Copy your **Project API Key** (`phc_...` — public write-only ingestion token).
3. **iOS (choose one — resolved in priority order: Env → `Info.plist` → `Secrets.plist`):**
   - **Recommended for Release builds:** Add `POSTHOG_API_KEY` (and optionally `POSTHOG_HOST`) to `ios/SAV-E/Resources/Secrets.plist` (which is packaged by the `Package App Secrets.plist` build phase and gitignored) OR set them in your Xcode Cloud / CI release environment / `Info.plist`.
   - Leave `POSTHOG_API_KEY` unset in local dev if you want PostHog disabled; `SAVEProductionConfig.postHogAPIKey` fails silently when unset or set to a placeholder.
   - Backend mirror (`POST <SAVE_API_URL>/v0/analytics/events`) runs automatically; set `SAVE_FUNNEL_BACKEND_MIRROR=false` only if you want to disable backend log mirroring.
4. **Web (Vercel — optional):**
   - In Vercel project settings for `savvy.jeezlabs.io`, add:
     - `NEXT_PUBLIC_POSTHOG_API_KEY=phc_...` (optional; web CTA clicks already beacon to `https://save-backend-production.up.railway.app/v0/analytics/events`)
     - `NEXT_PUBLIC_POSTHOG_HOST=https://us.i.posthog.com` (optional, defaults to US Cloud)
5. **Create the 1-page PostHog Funnel Insight:**
   - Steps: `app_first_open` → `onboarding_completed` → `first_place_saved` → `paywall_viewed` → `trial_or_purchase_started` → `purchase_completed`
   - Breakdown by `locale` or `trigger` to see first-save onboarding paywall vs. 50-place cap conversion.
   - Treat the tap as intent and purchase completion as access. Neither proves a first charge.

### Verified trial reporting

Apply `backend/sql/subscription-trial-funnel.sql` only with separate production approval after the entitlement ordering migration. Fresh databases include these columns. Until applied, eligible writes log a warning and entitlement processing continues.

Run the read-only `backend/scripts/trial-funnel.sql` against the authorized backend database. It groups registered Production subscriptions by UTC start date. `trial_started` requires a signed initial, zero-price introductory free trial. `conversions_observed` counts the first positive-price automatic renewal at or after expiry and before day 30 from trial start. For a stable comparison divide `trial_converted_to_paid` by `mature_trials` only when the latter is positive. Both include only subscriptions observed for a full 30 days since trial start.

These are gross subscription counts. Later refunds do not reverse historical milestones. Deleted accounts disappear. Apple notifications received before account binding are counted only after binding. Missing signed fields, missed deliveries and subscriptions with no observed trial transaction can undercount. No historical backfill is inferred. These counts cannot establish net revenue or conversion per unique paywall viewer.

---

## 3. Configure App Store Connect Campaign Links (`?pt=...&ct=...&mt=8`) (3 Minutes)

Apple App Analytics attributes App Store views, downloads, and proceeds directly inside **App Store Connect → Analytics → Sources → Campaigns** when links carry `pt` (Provider Token), `ct` (Campaign Token, ≤ 40 chars), and `mt=8` (iOS App Store).

### Step A — Find Your Provider Token (`pt`)
1. Open [App Store Connect](https://appstoreconnect.apple.com) → **Analytics** → **Savvy** (`id6769216556`).
2. Open **Acquisition** → **Campaigns** → click **Generate a Campaign Link**.
3. Copy the numeric `pt=` value from the generated URL (e.g., `pt=126789012`).

### Step B — Enable Automatic Web-to-App Store Attribution
1. In Vercel environment variables for `savvy.jeezlabs.io`, set:
   ```
   NEXT_PUBLIC_APP_STORE_PROVIDER_TOKEN=<your_numeric_pt>
   ```
2. Whenever a visitor arrives on `savvy.jeezlabs.io` with UTM parameters (e.g., `https://savvy.jeezlabs.io/?utm_source=threads&utm_medium=social&utm_campaign=taipei-yuanshan`):
   - `AffiliateClickTracker.tsx` persists the UTMs in `sessionStorage` (`savvy_aff_attr_v1`).
   - On any click to `https://apps.apple.com/...`, it automatically appends `?pt=<pt>&ct=<utm_source>_<utm_campaign>&mt=8` (preserving any pre-tagged params) AND beacons `app_store_cta_click` with full UTM + `apple_ct` metadata.
   - Direct visitors without `utm_source` keep the clean App Store URL untouched.

### Step C — Ready-to-Use Direct Campaign Links (Bio / Social Profiles)
Replace `<PT>` with your numeric App Store Connect Provider Token:

| Channel | Destination | Link |
|---|---|---|
| Threads `@savvysave_` Bio (Web landing) | `savvy.jeezlabs.io` | `https://savvy.jeezlabs.io/?utm_source=threads&utm_medium=bio&utm_campaign=savvysave_profile` |
| Threads Direct App Store | App Store | `https://apps.apple.com/app/savvy-turn-links-into-pins/id6769216556?pt=<PT>&ct=threads_bio&mt=8` |
| X Launch Bio / Pinned Post | App Store | `https://apps.apple.com/app/savvy-turn-links-into-pins/id6769216556?pt=<PT>&ct=x_launch&mt=8` |
| TikTok Slideshow Bio | App Store | `https://apps.apple.com/app/savvy-turn-links-into-pins/id6769216556?pt=<PT>&ct=tiktok_bio&mt=8` |
| Metro / Explore Web Guides | Automatic | Handled automatically when visitors arrive with `utm_source` |

*(Note: App Store Connect requires ≥ 5 unique campaign downloads before a `ct` row appears in the Campaigns table.)*

---

## 4. Verifying Telemetry Before PostHog Is Configured

Check Railway logs for `save-backend` and filter by:
```
savvy_funnel_event
```
Every client event emits a single structured JSON line:
```json
{"kind":"savvy_funnel_event","received_at":"2026-12-22T08:00:00.000Z","event":"paywall_viewed","distinct_id":"acct_...","timestamp":"2026-12-22T08:00:00.000Z","properties":{"trigger":"onboarding_offer","free_limit":50,"platform":"ios","app_version":"1.0.1","locale":"zh-Hant"}}
```

---

## 5. Optional RevenueCat Migration Trigger (> 50 Paying Users)

**Day-1 Recommendation: Do NOT add RevenueCat yet.**
Savvy already has native StoreKit 2 (`SaveStoreKitService`), server-authoritative receipt verification + Apple Server Notifications v2 (`/v0/notifications/apple`), and 5-step PostHog funnel tracking with zero third-party SDK weight or revenue share.

**Migrate to RevenueCat only once Savvy crosses > 50 active paying subscribers** (or > ~$150 MRR), when the operational leverage pays for the SDK complexity:
- **Trigger signals:**
  1. Active paying subscribers exceed **50** and you want rapid paywall copy/pricing A/B experiments without App Store binary reviews.
  2. You need automated churn/billing-retry win-back webhooks, cohort LTV/realized MRR charts, or Android/web cross-platform entitlements.
- **Low-friction migration path when triggered:**
  - Keep `SAVEProAccessPolicy.ProductID` (`savvy.pro.annual`, `savvy.pro.monthly`) and App Store Connect products unchanged.
  - Keep `SaveFunnelAnalytics` event names identical so historical PostHog funnels stay continuous.
  - Forward RevenueCat webhooks (`INITIAL_PURCHASE`, `RENEWAL`, `CANCELLATION`, `BILLING_ISSUE`) into PostHog + your backend entitlement table.
