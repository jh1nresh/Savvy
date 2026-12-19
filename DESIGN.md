---
version: alpha
name: Savvy iOS — Pure Edits Monochrome Light
description: Visual, token, and UX contract for Savvy iOS (LivePlanningMapRoot). White canvas, soft neutral grouped surfaces, deep monochrome ink, and 0.5pt hairlines keep saved venue photography and native 2D Apple MapKit pins as the sole source of visual energy.
---

# Savvy Design System

Visual and UX judgment contract for Savvy iOS (`LivePlanningMapRoot`). Exact runtime tokens live in code (`EditsPalette`, `AuthEditsPalette`, `ProfileEditsPalette`) — code always wins over Markdown. Automated token, typography, legacy-view, and UI copy lints live in `Tests/ci/test_agent_contracts.py`.

## Overview

Savvy pairs two Light Mode surfaces with strict visual restraint:

1. **Pure Edits Monochrome Light (Core App, Profile, Share Extension, Paywall, Launch)** — Pure white canvas, soft neutral cards, deep monochrome ink, and `0.5pt` hairlines let saved venue photography, native 2D Apple MapKit pins, and place names carry all visual energy. Savvy Rose-Coral is strictly reserved for subtle accents (wordmark dot, destructive confirmation icon badge, and Map Heat Zones) — never page washes or primary CTAs.
2. **Cutout Editorial Entry (Onboarding & Sign-In Only)** — Clean light canvas framing `SavvyWordmark`, real bundled venue photography as fanned editorial cards, and a zero-CLS headline flowing into Sign-In.

## Colors

The palette is built from a single cool-neutral monochrome ramp locked to Light Mode values so white capsules and neutral cards never invert unexpectedly.

- **Primary (`#111111`):** Obsidian monochrome ink for primary text, leading icons, and solid capsule CTAs (`18.9:1` on white).
- **Secondary (`#6E6E73`):** Calm slate gray for section headers, metadata, trailing values, and helper copy (`5.0:1` on white, `4.6:1` on `#F2F2F5`).
- **Neutral Surface (`#F2F2F5`):** Soft grouped card and input container fill on a `#FFFFFF` canvas, separated by `0.5pt` `#E5E5EA` hairlines.
- **Accent (`#FF4D6D`):** Savvy Rose-Coral used strictly for brand punctuation (wordmark dot), optional Map Heat Zones, and isolated destructive confirmation accents — never for routine buttons or backgrounds.
- **Destructive (`#C0392B`):** Semantic red (`Color.saveError`) reserved for irreversible or session-ending actions (`Sign Out`, `Delete Account`, `5.0:1` contrast on `#F2F2F5`).

```yaml
colors:
  primary: "#111111"
  secondary: "#6E6E73"
  tertiary: "#FF4D6D"
  neutral: "#F2F2F5"
  error: "#C0392B"
  light:
    canvas: "#FFFFFF"
    card: "#F2F2F5"
    active-pill: "#EBEBEF"
    ink: "#111111"
    muted: "#6E6E73"
    hairline: "#E5E5EA"
```

## Typography

**SF Pro Everywhere** (system sans-serif paired with PingFang TC / SC / Hiragino / Apple SD Gothic Neo across locales). Never use `design: .rounded` in active Edits surfaces. Use `.monospacedDigit()` (tabular numerals) on all counts, quotas, distances, and prices, and SF Mono solely for machine codes such as referral codes (`SAVVY-XXXXXX`).

- **Hierarchy comes from size and color contrast, not heavy weights or loud badges.**
- **Compact pills and navigation titles** stay single-line (`.lineLimit(1)`).

```yaml
typography:
  headline-lg:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Display, PingFang TC, sans-serif"
    fontSize: 22px
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: -0.02em
  headline-md:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, PingFang TC, sans-serif"
    fontSize: 17px
    fontWeight: 600
    lineHeight: 1.25
  body-md:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, PingFang TC, sans-serif"
    fontSize: 15px
    fontWeight: 500
    lineHeight: 1.35
  body-sm:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, PingFang TC, sans-serif"
    fontSize: 13px
    fontWeight: 400
    lineHeight: 1.4
  label-md:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, PingFang TC, sans-serif"
    fontSize: 13px
    fontWeight: 600
    lineHeight: 1.25
  label-sm:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, PingFang TC, sans-serif"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 1.25
  code-mono:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: 14px
    fontWeight: 700
    lineHeight: 1.2
```

## Layout

All core spacing sits on a **4pt grid** (`16pt` page margins, `16pt` card internal horizontal padding, `20pt` vertical rhythm between distinct sections, `>= 44pt` hit targets on every interactive control).

### Core Navigation Surfaces

- **Golden 3 Main Tabs:** `收藏` (`Saved`) | `地圖` (`Map`) | `旅程` (`Trips`).
- **Unified Bottom Liquid Glass Search + Multi-Turn Savvy AI:** All place search and AI trip planning live in one bottom dock — compact card for quick local search, expanding to a full-height scrollable multi-turn chat when an AI thread is active. Never add standalone AI/Gemini trip buttons outside this dock.
- **Top-Right Corner Ear (`&`):** Anchored black Ampersand ear opens Profile/Account without crowding main tabs.
- **Silent Launch & Loading:** Cold-launch shows only the monochrome wordmark + quiet hairline rail (zero spinners, zero loading copy, zero artificial delay); Saved loading uses a text-free, spinner-free 2-column skeleton grid.
- **Unified Share-as-Prompt (`Plan to review`):** Screenshots, social links, Google Maps links/lists, and copied text share one compact Pure Edits Monochrome Light `Plan to review` sheet with selectable places and a 2-button `編輯` / `確認儲存` bar.

### Profile & Settings Information Architecture

Settings and account sheets follow strict **Inset-Grouped Calmness** and **Progressive Disclosure**:

- **External Section Headers:** Place quiet `12pt` semibold `#6E6E73` section headers outside and `6pt` above each grouped card (`20pt` gap from the prior section) so groups breathe instead of stacking boxed headings inside boxed cards.
- **Single Aligned Icon Rail:** Every row in a grouped list — navigation rows, toggle rows, and destructive rows — shares one fixed `24pt` monochrome leading icon column + `12pt` gap (`36pt` text origin). Never put bordered white icon boxes around some rows and bare icons on others.
- **Inset Row Dividers:** Hairline `0.5pt` `#E5E5EA` dividers align to the text column (`36pt` leading inset) rather than cutting edge-to-edge through the icon rail.
- **Priority Ordering:** Order Profile groups strictly by user frequency and intent: **Identity** → **Plan & Offline** → **Preferences** → **Support & Legal** → **Account Actions**. Keep infrequent legal links below everyday preferences, and isolate destructive actions (`Sign Out`, `Delete Account`) in their own bottom group.
- **Progressive Disclosure for Multi-Control Flows:** Settings rows stay scannable (1 title line + optional trailing value or 1–2 concise lines of disclosure copy). Multi-step or form-heavy workflows (such as Invite Friends code sharing + friend-code redemption) open in a dedicated sheet from a single clean summary row rather than embedding text fields and multi-button toolbars inline inside a settings list.

```yaml
spacing:
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  xxl: 24px
  page-margin: 16px
  section-gap: 20px
  row-min-height: 48px
  icon-rail: 24px
  row-divider-inset: 36px
```

## Elevation & Depth

Depth comes strictly from **tonal surface steps and `0.5pt` hairlines**, never heavy drop shadows or nested card cages:

- **Layer 0 (Canvas):** `#FFFFFF` page background and opaque white navigation bars.
- **Layer 1 (Grouped Container):** `#F2F2F5` inset cards with a quiet `0.5pt` `#E5E5EA` border.
- **Layer 2 (Interactive Control / Sheet Overlay):** Pure `#FFFFFF` pills/fields inside a `#F2F2F5` container only for editable inputs or focused confirmation overlays (e.g., Sign Out floating card with subtle neutral shadow). Never nest bordered white icon tiles inside grey cards.

## Shapes

Use continuous rounded corners (`RoundedRectangle(cornerRadius:style: .continuous)`) with nested radii that step down cleanly from outer cards (`18px`) to inner controls (`12px`) and full capsules (`9999px`) for primary buttons and compact status pills.

```yaml
rounded:
  sm: 8px
  md: 12px
  lg: 18px
  xl: 24px
  sheet: 36px
  full: 9999px
```

## Motion & Micro-interaction

**Physical-Restraint Motion:** Fast tactile press (`scale(0.97)`), origin-aware enter (`scale(0.95) -> 1`, never `scale(0)`), faster exit, zero idle loops, GPU-only `transform`/`opacity`, and strict `accessibilityReduceMotion` fallbacks.

```yaml
motion:
  tactile-press:
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 240ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  surface-exit:
    duration: 160ms
    delay: 0ms
    timingFunction: cubic-bezier(0.3, 0, 1, 1)
```

## Voice & Content Strategy

- **Bilingual Voice (`zh-Hant` / `en`, plus `zh-Hans`, `ja`, `ko`):** Direct, local-savvy sentence case with concrete verb-outcome labels (`複製地址` / `Copy address`, `給司機看` / `Show driver`); no marketing hype, exclamation spam, or redundant explanations when a confirmation dialog already explains the action.
- **Commercial Truth:** Single source of truth for the free saved-place limit is `SAVEProAccessPolicy.freeSavedPlaceLimit`. Savvy Pro uses localized StoreKit pricing with zero dark patterns.
- **Google G6 MapKit Compliance:** Native 2D Apple MapKit for the core map. Map pin thumbnails strictly use map-safe non-Google sources (bundled photos, verified direct/social covers, AMap in Mainland China, `source_og`, Wikimedia Commons, Apple Look Around); Google Places photos appear strictly inside Place Detail with attribution.
- **Honest Local Vault:** Offline Travel Vault reports only verified durable local records.
- **Transparent AI & Privacy Disclosure:** Keep third-party AI provider disclosure (`Google Gemini`) visible directly on the AI Data Sharing toggle in concise 1–2 line copy so compliance never turns into a 5-line wall of text.

## Components

Core Pure Edits Monochrome Light component tokens shared across Profile, Sheets, and Core App surfaces:

```yaml
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.light.canvas}"
    typography: "{typography.label-md}"
    rounded: "{rounded.full}"
    height: 46px
  button-secondary:
    backgroundColor: "{colors.light.canvas}"
    textColor: "{colors.primary}"
    typography: "{typography.label-md}"
    rounded: "{rounded.full}"
    height: 44px
  card-grouped:
    backgroundColor: "{colors.neutral}"
    textColor: "{colors.light.ink}"
    rounded: "{rounded.lg}"
    padding: 16px
  row-settings:
    backgroundColor: "{colors.light.card}"
    textColor: "{colors.light.ink}"
    typography: "{typography.body-md}"
    height: 48px
  row-destructive:
    backgroundColor: "{colors.light.card}"
    textColor: "{colors.error}"
    typography: "{typography.body-md}"
    height: 48px
  pill-meta:
    backgroundColor: "{colors.light.active-pill}"
    textColor: "{colors.light.ink}"
    typography: "{typography.label-sm}"
    rounded: "{rounded.full}"
  section-header:
    backgroundColor: "{colors.light.canvas}"
    textColor: "{colors.light.muted}"
    typography: "{typography.label-sm}"
  divider-inset:
    backgroundColor: "{colors.light.hairline}"
    height: 1px
  input-field:
    backgroundColor: "{colors.light.canvas}"
    textColor: "{colors.light.ink}"
    typography: "{typography.body-md}"
    rounded: "{rounded.md}"
    height: 46px
```

## Do's and Don'ts

- **Do** show compact host badges (`instagram.com`, `threads.net`, `maps.google.com`) instead of raw URLs, keep detail nav bars opaque white, and give empty states concrete actions.
- **Do** keep every row inside a grouped settings card aligned on one `24pt` monochrome icon rail, place trailing values (`繁體中文`, `0/5`, `已快取 5 筆`) inline on the right, and move multi-control forms (like Invite Friends code + redeem input) into focused modal sheets.
- **Do** assign distinct SF Symbols across adjacent settings sections (e.g., `shield.lefthalf.filled` for AI Data Sharing vs `hand.raised` for Privacy Policy).
- **Do** maintain WCAG AA contrast (`>= 4.5:1`), `>= 44pt` tap targets, and `.monospacedDigit()` on every count, quota, distance, and price.
- **Don't** build synthetic 3-step phone-mockup carousels, nested card cages (including bordered white icon squares inside grey cards), eyebrow kickers, decorative stat strips, redundant bookmark buttons wrapping pills, or deleted private-note clutter.
- **Don't** dump inline text inputs, multi-button copy/share toolbars, or 4-line disclaimers directly inside a settings list when progressive disclosure or concise 1–2 line copy achieves the same clarity.
