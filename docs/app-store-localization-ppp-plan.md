# Savvy iOS — App Store Localization & PPP Pricing Execution Playbook (~5 Hours)

> **Goal:** Execute the 2-move international growth playbook for **Savvy** (`com.wanderly.app`, Apple ID `6769216556`) in a single focused ~5-hour session without touching Swift/iOS app code:
> 1. **Move 1 (Discovery & Conversion):** Localize App Store metadata and 6-slide marketing screenshots across all **39 official Apple App Store Connect (ASC) locales** (**39/39 ready**).
> 2. **Move 2 (Willingness-to-Pay & Revenue):** Localize **Savvy Pro** subscription pricing (`savvy.pro.annual` & `savvy.pro.monthly`) by GDP per capita / PPP across all **175 Apple storefronts** with AI-COGS-optimized floor guards (`+11.6%` modeled post-AI-COGS contribution uplift).

---

## 0. Canonical App & Commercial Reference

Every script and config in this playbook is pinned to Savvy's real codebase (`project.yml`, `SAV-E/Resources/SAVEPro.storekit`, `SAV-EShared/SAVEProAccessPolicy.swift`, `docs/asc-pricing-and-paywall-checklist.md`):

| Field | Value |
|---|---|
| App Name | `Savvy` |
| Bundle ID | `com.wanderly.app` |
| App Store Apple ID | `6769216556` |
| Subscription Group | `Savvy Pro` |
| Annual Product ID | `savvy.pro.annual` (`P1Y`, US base `$39.99`, **7-day free trial `P7D`**) |
| Monthly Product ID | `savvy.pro.monthly` (`P1M`, US base `$6.99`, no introductory offer) |
| Free Plan Limits | `50` confirmed saved places · `10` Savvy AI requests/day |
| In-App Languages (Wave 1 Core) | `en`, `zh-Hant`, `zh-Hans`, `ja`, `ko` |
| Design System | Pure Edits Monochrome Light (`#FFFFFF` / `#FAF9F4`, `#111111` ink, `#FF4D6D` Rose-Coral subtle dot only) |

> **Safety Guarantee:** All three automation CLIs run **100% offline / DRY-RUN by default**. No script ever stores secrets in git, and live App Store Connect API v1 mutations are hard-blocked unless **BOTH** `--apply` **AND** `--confirm` are explicitly passed with valid `ASC_*` environment variables.

---

## 1. Playbook Inventory (Files & Commands)

All commands below assume working directory `ios/` (`/Users/jhinresh/projects/savvy/ios`).

| Track | Config / Assets | Runner CLI | Unit Tests | Current Readiness |
|---|---|---|---|---|
| **Move 1A — Metadata (39 locales)** | `docs/aso/metadata-master.json` | `scripts/asc-localize-metadata.py` | `scripts/tests/test_asc_localize_metadata.py` | **39/39 ready** (0 errors, 0 warnings) |
| **Move 1B — Screenshots (6 slides × 39 locales)** | `docs/aso/screenshot-copy.json` + `docs/aso/raw-captures/` | `scripts/capture-appstore-screenshots.sh` + `scripts/asc-localize-screenshots.py` | `scripts/tests/test_asc_localize_screenshots.py` | **39/39 ready** (30 live Simulator captures -> 468 RGB PNGs: 39 × 6 × 2 sizes) |
| **Move 2 — PPP Pricing (175 storefronts)** | `scripts/ppp-tiers.json` | `scripts/asc-ppp-pricing.py` | `scripts/tests/test_asc_ppp_pricing.py` | **175/175 mapped** (23 tuned key markets, 0 warnings) |
| **Companion Launch Checklist** | `docs/asc-pricing-and-paywall-checklist.md` | — | — | Paywall Guideline 3.1.2(c) parity |

---

## 2. ~5-Hour Execution Timeline

| Block | Duration | Deliverable |
|---|---|---|
| **Phase 0: Prerequisites & Safety Check** | `0:00 – 0:30` (30m) | Verify Python env, run all unit tests, provision & export ASC API key locally (never committed). |
| **Phase 1: Move 1A — ASO Metadata (All 39 Locales)** | `0:30 – 1:30` (60m) | Validate all 39/39 locales, inspect dry-run payloads, push Wave 1 -> all 39 locales to ASC. |
| **Phase 2: Move 1B — Localized Screenshots (468 PNGs)** | `1:30 – 3:15` (105m) | Refresh/verify real app captures in `docs/aso/raw-captures/`, render `6.9"` & `6.5"` RGB PNGs across all 39 locales, dry-run & upload sets. |
| **Phase 3: Move 2 — PPP Subscription Pricing (175 Storefronts)** | `3:15 – 4:15` (60m) | Inspect `--plan` & `--simulate`, export CSV audit, dry-run ASC payloads, apply AI-COGS-optimized PPP schedule with grandfathering. |
| **Phase 4: Pre-Flight Verification & Rollout** | `4:15 – 5:00` (45m) | Verify ASC draft state, review screenshots & localized paywall disclosures, submit & baseline KPIs. |

---

## Phase 0 (0:00–0:30) — Prerequisites & ASC API Key Setup

### 0.1 Verify Local Toolchain & Run All Offline Unit Tests

```bash
cd /Users/jhinresh/projects/savvy/ios

# Confirm Python 3, Pillow (with raqm/HarfBuzz for RTL/complex scripts), and PyJWT
python3 --version
python3 -c "import PIL, jwt; from PIL import features; print('PIL:', PIL.__version__, 'raqm:', features.check('raqm'), 'PyJWT:', jwt.__version__)"

# Run all 3 automation test suites (100% offline)
python3 -m unittest -v scripts/tests/test_asc_localize_metadata.py
python3 -m unittest -v scripts/tests/test_asc_localize_screenshots.py
python3 -m unittest -v scripts/tests/test_asc_ppp_pricing.py
```

### 0.2 Create an App Store Connect API Key (Never Commit `.p8`)

> **Local Readiness Check:** As of the latest offline audit, `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY_PATH`, `ios/.env`, and `~/.appstoreconnect/private_keys/AuthKey_*.p8` are **not yet provisioned locally**. Complete the steps below before running any `--apply --confirm` command.

1. Open **App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys**.
2. Click **+** and generate a key with **App Manager** (or **Admin**) role — required for both version metadata/screenshots and subscription pricing.
3. Download `AuthKey_<KEY_ID>.p8` and store it outside any git repo (e.g. `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`, `chmod 600`).
4. Export environment variables in your current shell only when you are ready for live `--apply --confirm` runs:

```bash
export ASC_ISSUER_ID="<your-issuer-uuid>"
export ASC_KEY_ID="<your-10-char-key-id>"
export ASC_PRIVATE_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8"
export ASC_APP_ID="6769216556"
```

---

## Phase 1 (0:30–1:30) — Move 1A: App Store Metadata Localization (39/39 Ready)

### Wave Breakdown (All 39 Official ASC Locales Complete)

- **Wave 1 (8/8 `ready`):** `en-US`, `zh-Hant`, `zh-Hans`, `ja`, `ko`, `en-GB`, `en-AU`, `en-CA` (matches Savvy's 5 native in-app languages + deduplicated English storefronts).
- **Wave 2 (12/12 `ready`):** `de-DE`, `fr-FR`, `es-ES`, `es-MX`, `pt-BR`, `it`, `nl-NL`, `sv`, `vi`, `th`, `id`, `ms`.
- **Wave 3 (19/19 `ready`):** `ar-SA`, `ca`, `cs`, `da`, `el`, `fi`, `fr-CA`, `he`, `hi`, `hr`, `hu`, `no`, `pl`, `pt-PT`, `ro`, `ru`, `sk`, `tr`, `uk`.

### Cross-Localization Keyword Architecture (10-Locale US Stack + Global English Dedup)

Apple's US App Store indexes **10 locales** (`en-US` + `es-MX`, `fr-FR`, `pt-BR`, `vi`, `ru`, `ar-SA`, `zh-Hant`, `zh-Hans`, `ko` = up to **1,600 indexed characters**), while `en-GB` cross-indexes across UK/AU/CA/EU/SG/Asia:

- **US English 7-Cluster Stack (`en-US` + 6 non-in-app secondary locales):** Visible `name`, `subtitle`, `promotionalText`, and `description` remain **100% native** in `es-MX`, `fr-FR`, `pt-BR`, `vi`, `ru`, and `ar-SA` to protect local storefront CVR, while their hidden 100-char `keywords` fields each carry a self-contained US English intent cluster (social/reel saving, cafes/bars/date night, visited/passport/scratch map, offline Tokyo/Japan/Europe & taxi card, custom/want-to-go/friends map, AI planner/nearby/dinner ideas).
- **US Native CJK + Korean (`zh-Hant`, `zh-Hans`, `ko`) & `ja`:** Kept 100% native and packed to `99–100/100` keyword chars.
- **Global English Deduplication (`en-GB` vs. `en-AU` / `en-CA`):** Zero keyword overlap between `en-GB` and `en-AU`/`en-CA`, doubling unique English search indexing across UK, AU/NZ, CA, SG, EU, and Asia.
- **Wave 1 First-2-Slide Conversion Hooks (`docs/aso/screenshot-copy.json`):** Slides 1–2 across all 8 Wave 1 locales lead with pain-first saving + clear map outcome (zero internal jargon) and free-to-start framing.
- **Automated Regression Guard:** `test_us_and_global_english_cross_localization_invariants` in `scripts/tests/test_asc_localize_metadata.py` enforces these invariants.

### 1.1 Validate All 39 Locales

```bash
# Inspect Wave 1 / 2 / 3 completion table (39/39 ready = 100.0%)
python3 scripts/asc-localize-metadata.py status

# Enforce all 39 official ASC codes, Apple char limits (30/30/100/170/4000),
# keyword deduplication, zero spaces after commas, and zero placeholder markers
python3 scripts/asc-localize-metadata.py validate --strict
```

*(Need to refresh copy for a future release? Run `python3 scripts/asc-localize-metadata.py translate --wave 2 --dry-run --overwrite --export-dir /tmp/savvy-aso-prompts` offline, or add `--apply --provider auto --max-retries 3` with `GEMINI_API_KEY` / `OPENAI_API_KEY`.)*

### 1.2 Dry-Run & Live Push to App Store Connect

```bash
# 1. DRY-RUN (default — zero network calls): inspect exact ASC v1 JSON:API payloads for all 39 locales
python3 scripts/asc-localize-metadata.py push --wave all --out /tmp/savvy-asc-metadata-all39-dryrun.json

# 2. LIVE PUSH — Wave 1 first (requires BOTH --apply AND --confirm + ASC_* env vars)
python3 scripts/asc-localize-metadata.py push --wave 1 --app-id 6769216556 --apply --confirm

# 3. LIVE PUSH — All 39 locales (pass --skip-whats-new if submitting an initial 1.0 release)
python3 scripts/asc-localize-metadata.py push --wave all --app-id 6769216556 --apply --confirm
```

> **Ordering Rule:** Always push metadata **before** uploading screenshots so every `appStoreVersionLocalization` resource already exists on the editable App Store Version.

---

## Phase 2 (1:30–3:15) — Move 1B: Localized 6.9" & 6.5" App Store Screenshots (39/39 Ready)

### 6-Slide Savvy Screenshot Story (`docs/aso/screenshot-copy.json`)

Each slide maps 1-to-1 to a real Savvy iPhone screen with strict script-aware length budgets (`latin`: badge ≤24, headline ≤38, subheadline ≤82; `cjk`: badge ≤14, headline ≤20, subheadline ≤42) and verified native macOS font shaping across Latin, CJK (`PingFang TC/SC`, `Hiragino Sans`, `Apple SD Gothic Neo`), Cyrillic, Greek, Vietnamese, Thai (`Thonburi`), Hindi (`Kohinoor Devanagari`), and RTL Arabic/Hebrew (`Arial` + Pillow `raqm` HarfBuzz/FriBidi with zero tofu glyphs):

| # | Slide ID (`rawFilename`) | Real App Surface | Conversion Job |
|---|---|---|---|
| 1 | `01-capture-anywhere` | Share Extension + `Plan to review` sheet | Instant hook: save from any link or screenshot |
| 2 | `02-map-stamps` | `Map` tab (`LivePlanningMapRoot` / Apple MapKit) | Visual proof: clean personal Map Stamps |
| 3 | `03-review-with-evidence` | Candidate review sheet (`instagram.com`, `threads.net`) | Trust differentiator: source receipts, zero mystery pins |
| 4 | `04-savvy-ai-dock` | Unified Bottom Liquid Glass Search + Savvy AI | AI utility grounded strictly in your saved list |
| 5 | `05-saved-photo-wall` | `Saved` 2-column Photo Wall (`SavedGalleryWall`) + `Trips` | Aesthetic appeal: calm monochrome library by city |
| 6 | `06-offline-passport` | Top-right `&` Savvy Passport + Offline Travel Vault | Travel utility: offline addresses & Show Driver |

### 2.1 Validate All 39 Screenshot Locales

```bash
# Check Wave 1 / 2 / 3 screenshot copy status (39/39 ready)
python3 scripts/asc-localize-screenshots.py status

# Strictly validate all 39 ASC locales & char/line budgets
python3 scripts/asc-localize-screenshots.py validate --wave all --strict
```

### 2.2 Render Production 6.9" & 6.5" PNGs Using Real App Captures (`--raw-dir`)

`docs/aso/raw-captures/` stores real Savvy iOS app captures organized by Savvy's 5 in-app languages (`en/`, `zh-Hant/`, `zh-Hans/`, `ja/`, `ko/`). `asc-localize-screenshots.py render --raw-dir` automatically maps all 39 ASC locales to their matching in-app language folder (falling back to `en/` raw UI for the 31 locales without in-app UI translations yet, while rendering each locale's native marketing headline, subheadline, and badge):

```bash
# Render all 39 locales x 6 slides x 2 display sizes = 468 opaque RGB PNGs
#   6.9" -> 1320x2868 (APP_IPHONE_67)
#   6.5" -> 1284x2778 (APP_IPHONE_65)
python3 scripts/asc-localize-screenshots.py render \
  --raw-dir docs/aso/raw-captures \
  --output-dir /tmp/savvy-screenshots-prod-all39 \
  --device all \
  --wave all
```

*(Need offline wireframe previews before re-capturing? Pass `--placeholder` instead of `--raw-dir`. Need `1290x2796` instead of `1320x2868`? Pass `--device 6.9-alt`.)*

### 2.3 Dry-Run & Live Upload to App Store Connect

```bash
# 1. DRY-RUN (default — zero network calls): validates exact pixel dimensions,
#    rejects RGBA alpha channels, computes MD5 checksums & byte sizes across all 78 sets (468 PNGs)
python3 scripts/asc-localize-screenshots.py upload \
  --input-dir /tmp/savvy-screenshots-prod-all39 \
  --app-id 6769216556 \
  --version 1.0.2 \
  --device all \
  --manifest-out /tmp/savvy-asc-screenshots-all39-dryrun.json

# 2. LIVE UPLOAD (requires BOTH --apply AND --confirm + ASC_* env vars)
#    Tip: start with Wave 1 (`--locale en-US,zh-Hant,zh-Hans,ja,ko,en-GB,en-AU,en-CA`), then omit --locale for all 39.
python3 scripts/asc-localize-screenshots.py upload \
  --input-dir /tmp/savvy-screenshots-prod-all39 \
  --app-id 6769216556 \
  --version 1.0.2 \
  --device all \
  --apply --confirm
```

---

## Phase 3 (3:15–4:15) — Move 2: AI-COGS-Optimized PPP Subscription Pricing (175 Storefronts)

### Why We Raised the Floor & Taiwan Price (Phase 2 Margin Optimization)

Running `asc-ppp-pricing.py --simulate --commission-rate 0.15` (Apple Small Business Program 15%, 72% annual mix, `$0.45/active Pro mo` Gemini AI COGS) showed:
- **Phase 1 baseline (`TWN NT$490/NT$90`, 32% / `$12.99` floor):** Net Revenue `+10.7%`, Blended 12m ARPU `$25.49`, Post-AI-COGS Contribution Uplift **`+2.2%`** (`$39,805.48` → `$40,692.59`).
- **Phase 2 tuned (`TWN NT$690/NT$120`, 42% / `$16.99` floor):** Net Revenue **`+18.8%`** (`$46,252.76` → `$54,956.69`), Blended 12m ARPU **`$27.35`**, Post-AI-COGS Contribution Uplift **`+11.6%`** (`$39,805.48` → `$44,425.73` — **5.3× Phase 1**).

### Guardrails & Key Market Pricing Table (`scripts/ppp-tiers.json`)

- **Global Arbitrage & AI-COGS Floor Guard:** Annual price never drops below **`42%` of US base** (`min_annual_usd: $16.99`, `min_monthly_usd: $2.99`).
- **FX Volatility Buffer:** High-volatility markets (e.g. `TUR`) carry a **`1.15x`** buffer (`$19.54/yr` floor).
- **Tier Multipliers:** T1 Anchor `1.00`, T2 DevAsia/SouthEU `0.75`, T3 Core Growth `0.55`, T4 Upper-Emerging `0.50`, T5 Value-Emerging `0.44` (0 savings-band warnings across all 175 storefronts).
- **Dynamic Client Sync:** `SavvyPaywallView` reads `Product.displayPrice` live from StoreKit 2 — zero iOS code changes required.

| Priority Market | Territory | Currency | `savvy.pro.annual` (7d trial) | `savvy.pro.monthly` | vs. US | Savings |
|---|---|---|---|---|---|---|
| **United States (Base)** | `USA` | `USD` | **$39.99 / yr** | **$6.99 / mo** | 100% | 52% |
| **Taiwan (Primary Launch)** | `TWN` | `TWD` | **NT$690 / yr** ($21.23) | **NT$120 / mo** ($3.69) | 53% | 52% |
| **Japan** | `JPN` | `JPY` | **¥3,800 / yr** ($24.84) | **¥700 / mo** ($4.58) | 62% | 55% |
| **South Korea** | `KOR` | `KRW` | **₩39,000 / yr** ($28.06) | **₩6,900 / mo** ($4.96) | 70% | 53% |
| **Hong Kong** | `HKG` | `HKD` | **HK$228 / yr** ($29.23) | **HK$38 / mo** ($4.87) | 73% | 50% |
| **Singapore** | `SGP` | `SGD` | **S$39.98 / yr** ($29.84) | **S$6.98 / mo** ($5.21) | 75% | 52% |
| **United Kingdom** | `GBR` | `GBP` | **£34.99 / yr** ($44.86) | **£5.99 / mo** ($7.68) | 112% | 51% |
| **Eurozone Core (Tuned)** | `DEU`, `FRA`, `NLD` | `EUR` | **€39.99 / yr** ($43.47) | **€6.99 / mo** ($7.60) | 109% | 52% |
| **Eurozone South (Tuned)** | `ESP`, `ITA` | `EUR` | **€29.99 / yr** ($32.60) | **€5.49 / mo** ($5.97) | 82% | 54% |
| **Canada / Australia** | `CAN` / `AUS` | `CAD` / `AUD` | **CA$49.99** / **A$59.99 / yr** | **CA$8.99** / **A$9.99 / mo** | 91% / 99% | 54% / 50% |
| **Upper-Emerging (T4)** | `MEX`, `BRA`, `MYS`, `THA` | Local | **MX$399 · R$119.90 · RM89.90 · ฿699** ($20.15–$20.85) | **MX$69 · R$19.90 · RM15.90 · ฿119** ($3.45–$3.57) | 50–52% | 50–53% |
| **Value-Emerging (T5)** | `IND`, `IDN`, `VNM`, `PHL` | Local | **₹1,499 · Rp279,000 · ₫449,000 · ₱999** ($17.22–$17.75) | **₹269 · Rp49,000 · ₫79,000 · ₱179** ($3.09–$3.18) | 43–44% | 53–54% |
| **High-FX Buffer (`FX+`)** | `TUR` | `TRY` | **₺699.99 / yr** ($20.29) | **₺124.99 / mo** ($3.62) | 51% | 53% |

### 3.1 Plan, Simulate Revenue Impact, and Export CSV Audit (100% Offline)

```bash
# Review tuned key markets table (or pass --markets all for all 175 territories)
python3 scripts/asc-ppp-pricing.py --plan --markets key

# Model US-equalized vs PPP net revenue, ARPU & post-AI-COGS contribution (+11.6% uplift)
python3 scripts/asc-ppp-pricing.py --simulate --commission-rate 0.15

# Export full 175-storefront pricing schedule to CSV for finance/spreadsheet sign-off
python3 scripts/asc-ppp-pricing.py --export-csv /tmp/savvy-ppp-pricing.csv --markets all
```

### 3.2 Dry-Run & Live Push to App Store Connect

```bash
# 1. DRY-RUN (default — zero network calls): inspect exact ASC v1
#    GET /v1/subscriptions/{id}/pricePoints + POST /v1/subscriptionPrices payloads
python3 scripts/asc-ppp-pricing.py --dry-run --markets key --output-json /tmp/savvy-asc-pricing-dryrun.json

# 2. LIVE APPLY — Key Markets First (recommended rollout)
#    Requires BOTH --apply AND --confirm + ASC_* env vars.
#    --preserve-current-price (default true) grandfathers existing subscribers.
python3 scripts/asc-ppp-pricing.py \
  --apply --confirm \
  --markets key \
  --app-id 6769216556 \
  --preserve-current-price

# 3. LIVE APPLY — All 175 Storefronts (after verifying key markets in ASC UI)
python3 scripts/asc-ppp-pricing.py \
  --apply --confirm \
  --markets all \
  --app-id 6769216556 \
  --preserve-current-price
```

*(Tip: Schedule pricing changes cleanly for a future launch window with `--start-date YYYY-MM-DD`, or target a single subscription with `--product annual` / `--product monthly` or explicit `--annual-subscription-id` / `--monthly-subscription-id`.)*

---

## Phase 4 (4:15–5:00) — Dry-Run & Live Rollout Checklist

### Pre-Apply Verification
- [ ] All 3 unit test suites pass cleanly (`test_asc_localize_metadata.py`, `test_asc_localize_screenshots.py`, `test_asc_ppp_pricing.py`).
- [ ] `git status` inside `ios/` confirms zero unintended edits to Swift, `.xcodeproj`, or `SAVEPro.storekit`.
- [ ] Dry-run manifests inspected (`/tmp/savvy-asc-metadata-all39-dryrun.json`, `/tmp/savvy-asc-screenshots-all39-dryrun.json`, `/tmp/savvy-asc-pricing-dryrun.json`).
- [ ] Visually inspected rendered `6.9"` & `6.5"` PNGs across `en-US`, `zh-Hant`, `ja`, `ko`, `ar-SA`, `hi`, and `th` (real app screens composited cleanly, zero tofu glyphs, no alpha channel).
- [ ] CSV pricing schedule reviewed (`/tmp/savvy-ppp-pricing.csv`) — TW `NT$690/NT$120`, JP `¥3,800/¥700`, KR `₩39,000/₩6,900`, and `42% / $16.99` AI-COGS floor guard confirmed.

### Recommended Staged Rollout Sequence
1. **Wave 1 Metadata (`en-US`, `zh-Hant`, `zh-Hans`, `ja`, `ko`, `en-GB`, `en-AU`, `en-CA`)** → push via `python3 scripts/asc-localize-metadata.py push --wave 1 --app-id 6769216556 --apply --confirm` (or `--wave all` for all 39 at once).
2. **Localized Screenshots (`6.9"` + `6.5"`)** → upload via `python3 scripts/asc-localize-screenshots.py upload --input-dir /tmp/savvy-screenshots-prod-all39 --app-id 6769216556 --version 1.0.2 --device all --apply --confirm`.
3. **Key Markets PPP Pricing (23 storefronts)** → apply via `python3 scripts/asc-ppp-pricing.py --apply --confirm --markets key --app-id 6769216556 --preserve-current-price`.
4. **Verify in ASC Web UI + Sandbox Device:** Confirm both `savvy.pro.annual` (with `P7D` 7-day free trial) and `savvy.pro.monthly` show **Ready to Submit** and match `docs/asc-pricing-and-paywall-checklist.md` (Guideline 3.1.2(c) disclosures, Restore Purchases, localized currency rendering).
5. **Expand PPP Pricing to Remaining 152 Storefronts** (`--markets all`) once key markets are verified in ASC.

### Safe Rollback
- **Metadata / Screenshots:** Editable in ASC until version release; re-run `python3 scripts/asc-localize-metadata.py push` / `python3 scripts/asc-localize-screenshots.py upload` from a prior git commit of `metadata-master.json` / `screenshot-copy.json` (live screenshot upload automatically deletes existing screenshots in a reused set before uploading replacements).
- **Pricing:** Pricing updates use `--preserve-current-price` (existing subscribers are never negatively impacted); to revert a territory, update `scripts/ppp-tiers.json` and re-run `python3 scripts/asc-ppp-pricing.py --apply --confirm --territories <CODE> --app-id 6769216556`.

---

## 5. Post-Launch KPI Tracking & Quarterly Hygiene (Days 1–30+)

Track weekly in **App Store Connect → Analytics** + Savvy's privacy-safe funnel telemetry (`docs/funnel-attribution-setup.md`):

| Funnel Stage | Metric | Target / Decision Rule |
|---|---|---|
| **ASO Discovery** | App Store Impressions & Search Tap-Through Rate by Territory | Compare Wave 1 (`TW`, `JP`, `KR`, `US`) & Wave 2 (`DE`, `FR`, `BR`, `MX`, `TH`, `VN`) 14 days pre vs. post. Swap low-volume keywords in `metadata-master.json` every 4–6 weeks. |
| **Storefront Conversion** | Product Page Views → First-Time Downloads (CVR) by Locale | Baseline target: `+15–35%` CVR lift in localized CJK & Wave 2/3 locales after localized screenshots go live. Prioritize custom localized raw captures for any locale lagging `< 4%` CVR. |
| **Paywall & Trial** | `paywall_viewed` → `trial_or_purchase_started` by Storefront | Monitor `TWN` (`NT$690`), `JPN`, `KOR`, and emerging SEA/LatAm separately. Track Day-7 trial-to-paid conversion and AI COGS per active Pro user. |
| **Contribution Margin** | Net Proceeds minus Gemini AI COGS per 1,000 Impressions | Verify realized post-AI-COGS contribution uplift stays positive across every PPP tier (target `>= +10%` blended uplift vs. US-equalized). |
| **FX & Inflation Guard** | Quarterly USD-Equivalent Check | Run `python3 scripts/asc-ppp-pricing.py --plan --markets all` quarterly; adjust any territory whose FX drift pushes annual USD-equivalent below the `$16.99` / `42%` floor (`$19.54` for `FX+` markets). |
