# Savvy Pro — App Store Connect Pricing & Paywall Launch Checklist (2026-12-22)

> **Canonical Launch Timestamp:** **`2026-12-22T08:00:00Z`** (Dec 22 16:00 UTC+8), matching live Apple App Store Pre-Order Lookup.
> **Trial Billing Mechanics:** Annual (`savvy.pro.annual`, `P7D` 7-day free trial) started on launch day (**Dec 22**) converts to paid billing on **Dec 29**; monthly (`savvy.pro.monthly`, no trial) bills immediately on **Dec 22**.

This checklist aligns App Store Connect (ASC) subscription configuration with the iOS client (`SAVEProAccessPolicy`, `SAVEPro.storekit`, `SavvyPaywallView`) and backend entitlement/quota enforcement (`savedPlaceLimit.ts`).

---

## 1. Live Commercial Policy (Client + Backend Parity)

| Boundary | Value | Authoritative Source |
|---|---|---|
| Day-1 Purchasing | `purchasingIsAvailable = true` | `ios/SAV-EShared/SAVEProAccessPolicy.swift` |
| Cold-Launch Paywall | `showsAutomaticLaunchPaywall = false` | `ios/SAV-EShared/SAVEProAccessPolicy.swift` |
| Post-Onboarding Offer | Dismissible `SavvyPaywallView(trigger: .onboardingOffer)` shown **once** after a newly onboarded, authenticated, non-Pro user confirms their **first real saved place** (`0 -> >= 1`, never cold at 0 saved places, never on replay or returning accounts) | `SaveApp.swift`, `MapViewModel.swift`, `OnboardingView.swift` |
| Free Saved Places Cap | **50 confirmed places** (51st parks in Review / Unplaced inbox) | `SAVEProAccessPolicy.freeSavedPlaceLimit`, `PendingShareStore` (`ClipListHandoff.freeLimit`), `backend/src/savedPlaceLimit.ts` |
| Free Daily Savvy AI | **10 requests/day** | `SAVEProAccessPolicy.freeDailyAILimit`, `backend/src/aiQuota.ts` |
| Entitlement Authority | Server-authoritative StoreKit 2 signed JWS verification + Apple Server Notifications V2 | `SaveStoreKitService.swift`, `SaveEntitlementStore.swift`, backend `/v0/entitlements` |

---

## 2. Subscription Group & Product IDs

Create one Auto-Renewable Subscription Group in **App Store Connect → Savvy → Monetization → Subscriptions**:

- **Subscription Group Reference Name:** `Savvy Pro`
- **Group Localization Display Name (all locales):** `Savvy Pro`

| Reference Name | Product ID | Duration | Introductory Offer | Group Level |
|---|---|---|---|---|
| `Savvy Pro Annual` | `savvy.pro.annual` | `1 Year` (`P1Y`) | **7-day Free Trial (`P7D`)** — New subscribers | 1 |
| `Savvy Pro Monthly` | `savvy.pro.monthly` | `1 Month` (`P1M`) | None | 1 |

### StoreKit Metadata Descriptions (Keep Synced with `50` Free Cap)

- **English (`en-US`):**
  - Display Name: `Savvy Pro`
  - Description: `Unlimited saved places & Savvy AI. Free plan includes 50 places & 10 AI/day.`
- **Traditional Chinese (`zh-Hant`):**
  - Display Name: `Savvy Pro`
  - Description: `無限收藏地點與 Savvy AI。免費版可收藏 50 個地點、每日 10 次 AI。`
- **Simplified Chinese (`zh-Hans`):**
  - Display Name: `Savvy Pro`
  - Description: `无限收藏地点与 Savvy AI。免费版可收藏 50 个地点、每日 10 次 AI。`
- **Japanese (`ja`):**
  - Display Name: `Savvy Pro`
  - Description: `保存数と Savvy AI が無制限。無料版は 50 件・1日 10 回まで。`
- **Korean (`ko`):**
  - Display Name: `Savvy Pro`
  - Description: `무제한 장소 저장 및 Savvy AI. 무료 플랜은 50곳·하루 AI 10회 포함.`

---

## 3. 7-Day Free Trial Setup (`savvy.pro.annual`)

1. Open **`savvy.pro.annual`** → **Subscription Prices** → **Introductory Offers** → **Create Introductory Offer**.
2. **Countries or Regions:** Select **All Countries or Regions**.
3. **Start Date / End Date:** Start immediately, **No End Date**.
4. **Type of Introductory Offer:** **Free**.
5. **Duration:** **1 Week** (7 days; matches `P7D` in `SAVEPro.storekit`).
6. Confirm **`savvy.pro.monthly`** has **no** introductory offer so the annual plan carries clear trial differentiation (launch-day billing: annual trials started on **Dec 22** convert on **Dec 29**; monthly subscriptions bill immediately on **Dec 22**).
7. Verify on-device with StoreKit testing that `SavvyPaywallView` dynamically checks StoreKit 2 intro-offer eligibility (`Product.SubscriptionInfo.isEligibleForIntroOffer`) and renders:
   - **Eligible annual trial:**
     - Primary CTA: `Start 7-day free trial` / `開始 7 天免費試用`
     - Sticky dock reassurance: `No payment due now` / `今日無須付款`
     - 3-node timeline (`savvyPaywall.trialTimeline`): `Today: Full access ($0 today)` → `Day 5: Trial reminder` (with explicit Day-5 local notification toggle `savvyPaywall.trialReminderToggle`, default ON, backed by `UNUserNotificationCenter` identifier `savvy.trial.day5.reminder` at `5 * 86_400`s; toggling OFF switches icon from `bell.badge.fill` to `calendar.badge.checkmark`, drops reminder copy, and cancels any pending request) → `Day 7: Renews at $39.99/yr · Cancel anytime`
   - **Ineligible returning subscriber or Monthly (`freeTrialDays == nil`):**
     - Hides all 7-day free trial badges, 3-node timeline, and Day-5 reminder toggle.
     - Primary CTA falls back to honest price-anchored copy (`Continue · $39.99/yr` or `Continue · $6.99/mo`) with `Billed today · Cancel anytime in Apple Settings` reassurance.

---

## 4. Recommended Regional / PPP Localized Price Tiers

Set the **United States (`USD`)** base price first, let Apple equalize default prices across all 175 storefronts, and then apply manual regional price-point overrides for high-priority growth markets:

| Region / Market | Currency | `savvy.pro.annual` (7-day free trial) | `savvy.pro.monthly` | Annual vs. Monthly Savings | Notes |
|---|---|---|---|---|---|
| **North America & EU** (Base: US, CA, UK, EU, AU) | `USD` (base) | **$39.99 / yr** (~$3.33/mo) | **$6.99 / mo** | ~52% | Base storefront matches `SAVEPro.storekit` |
| **Taiwan** (Primary 12/22 Threads launch market) | `TWD` | **NT$490 / yr** (~NT$41/mo) | **NT$90 / mo** | ~55% | PPP-calibrated sweet spot for TW food/travel audience |
| **Japan** | `JPY` | **¥3,800 / yr** (~¥317/mo) | **¥700 / mo** | ~55% | Strong domestic travel & food-list willingness to pay |
| **South Korea** | `KRW` | **₩39,000 / yr** (~₩3,250/mo) | **₩6,900 / mo** | ~53% | Aligned with KR lifestyle subscription norms |
| **Southeast Asia, India & LatAm** (SG*, MY, TH, PH, ID, VN, IN, BR, MX) | Local eq. | **~$17.99–$19.99 / yr eq.** | **~$2.99–$3.99 / mo eq.** | ~50–55% | *Keep Singapore closer to ~$29.99/yr (S$39.98/yr) if desired; use ~$17.99–$19.99/yr eq. for emerging SEA/IN/LatAm |

> **Dynamic Pricing Guarantee:** `SavvyPaywallView` never hardcodes storefront currency symbols or price strings. StoreKit 2 `Product.displayPrice` and `Product.priceFormatStyle` automatically compute the localized annual price, monthly equivalent, and `Save XX%` pill for every storefront above.

### ASC Regional Override Steps
1. Open **`savvy.pro.annual`** → **Subscription Prices** → **Add Subscription Price**.
2. Set Base Country/Region = **United States**, Price = **$39.99**, click **Next**.
3. On the per-country pricing review table, override:
   - Taiwan → **NT$490**
   - Japan → **¥3,800**
   - South Korea → **₩39,000**
   - India, Brazil, Mexico, Thailand, Malaysia, Indonesia, Philippines, Vietnam → closest ASC tier to **$17.99–$19.99 USD** equivalent.
4. Repeat for **`savvy.pro.monthly`** (US = **$6.99**, TW = **NT$90**, JP = **¥700**, KR = **₩6,900**, SEA/IN/LatAm = **~$2.99–$3.99 USD** eq.).
5. Confirm both subscriptions reach **Ready to Submit** status (localized display name, description, pricing, and Review Screenshot attached).

---

## 5. App Store Review Submission & Pre-Flight Checks

Complete every item before submitting the 12/22 (`2026-12-22T08:00:00Z` / Dec 22 16:00 UTC+8) launch build:

- [ ] **Attach Subscriptions to First Submission:** On the App Store version page under **In-App Purchases and Subscriptions**, select both `savvy.pro.annual` and `savvy.pro.monthly` before clicking **Add for Review**.
- [ ] **Review Screenshots:** Upload a clean iPhone screenshot of `SavvyPaywallView` (showing annual + monthly options, trial terms, and close button) to each subscription product's **Review Information** section.
- [ ] **App Store Server Notifications V2:** Verify Production & Sandbox Server URLs are configured in ASC → **App Information → App Store Server Notifications** and return HTTP 200 to test notifications.
- [ ] **Guideline 3.1.2(c) Paywall Compliance:**
  - [ ] No paywall auto-presents on cold launch (`SAVEProAccessPolicy.showsAutomaticLaunchPaywall == false`).
  - [ ] Post-onboarding `SavvyPaywallView(trigger: .onboardingOffer)` waits until the user's **first confirmed saved place** (`savedPlaceCount >= 1`, `previousSavedPlaceCount == 0`, `!isPro`), presents **once**, and is immediately dismissible via both top-right `X` (`savvyPaywall.close`) and `"Continue with Free (50 places)"` (`savvyPaywall.continueFree`).
  - [ ] StoreKit 2 intro offer eligibility (`isEligibleForIntroOffer`) is checked live in `LiveSavvyPaywallStoreClient.loadPlans()`; previously trialed Apple Accounts never see trial badges, timeline, reminder toggle, or `"Start 7-day free trial"` CTA.
  - [ ] Auto-renewal disclosure clearly displays trial length (when eligible), billed price, billing period, Apple Account charge statement (`"Payment is charged to your Apple Account."` in all 5 locales: `en`, `zh-Hant`, `zh-Hans`, `ja`, `ko`), and 24-hour cancellation instructions (`Settings`).
  - [ ] Real Day-5 local notification reminder (`savvy.trial.day5.reminder`) requests `.alert, .sound` authorization only when `.notDetermined` after a trial-eligible purchase succeeds with the toggle ON, and cancels cleanly whenever toggled OFF or purchase fails/cancels.
  - [ ] Sticky bottom action dock keeps the primary CTA, `"Continue with Free (50 places)"`, and working **Restore** (`savvyPaywall.restore`), **Terms** (`https://savvy.jeezlabs.io/terms`), and **Privacy** (`https://savvy.jeezlabs.io/privacy`) links visible without scrolling traps.
- [ ] **End-to-End Sandbox Verification (TestFlight / Sandbox Apple Account):**
  - [ ] Fresh install → complete onboarding → sign in with 0 saved places (NO cold paywall shown) → save 1st real place → dismissible onboarding paywall appears once after save completes → dismiss → never re-shows on relaunch, replay, or returning accounts that already had saved places.
  - [ ] Purchase `savvy.pro.annual` with Sandbox tester → 7-day trial sheet appears → backend verifies JWS → `SaveEntitlementStore.tier` flips to `.pro` → saving 51st place succeeds.
  - [ ] Fresh install on same Sandbox tester → tap **Restore** → Pro entitlement restores via server verification.
  - [ ] Free account with 50 saved places → attempting 51st save parks place in Review inbox (never dropped) and presents `SavvyPaywallView(trigger: .savedPlaceLimit(currentCount: 50))`.
- [ ] **Funnel Telemetry Sanity Check:** Confirm events fire cleanly (`app_first_open` → `onboarding_completed` → `paywall_viewed` → `paywall_dismissed` / `trial_or_purchase_started` → `purchase_completed`) with zero PII.
