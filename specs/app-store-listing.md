# Savvy — App Store Listing (1.0.0)

Ready-to-paste App Store Connect metadata. Voice: warm, practical, not hypey
(see `app-store-screenshots/SAVE-App-Store-Screenshot-Design-Spec.md` §10).
Bundle `com.wanderly.app` · version `1.0.0` · build `110`.

> Char limits: App Name 30 · Subtitle 30 · Promotional Text 170 · Keywords 100 · Description 4000.

---

## English (Primary — en-US)

**App Name** (18)
```
Savvy: Save Places
```

**Subtitle** (29)
```
A private map of saved places
```

**Promotional Text** (≤170)
```
Reels, links, screenshots, a friend's text — Savvy turns the places you mean to remember into one private map you can actually search. No public feed, no noise.
```

**Keywords** (≤100, comma-separated, no wasted spaces)
```
save places,place memory,private map,travel,restaurant list,saved spots,food map,bookmark,trip,notes
```

**Description**
```
You lose the best places. A friend sends a restaurant in a text, you save a Reel "for later," you screenshot a map link — and a month later it's all gone.

Savvy fixes that. Paste a link, a screenshot, or a note, and Savvy finds the real place behind it and drops it on one private map. No retyping, no copy-pasting addresses.

WHAT IT DOES
• Save from anywhere — Instagram, TikTok, Threads, 小紅書, Google or Apple Maps, a friend's message, or a plain note.
• Get the real place — Savvy figures out the actual spot behind a messy link, with the source kept as proof.
• You confirm before it counts — uncertain clues wait in Review, so your map never fills up with wrong guesses.
• Ask your own map — "dinner tonight, walkable?" gets answered from places you already saved and trust, not the open internet.
• Build your passport — every confirmed spot becomes a private map stamp, organized by city.

PRIVATE BY DEFAULT
Savvy is a personal notebook for places, not a social network. No feed, no followers, no public reviews. Your map is yours.

Savvy is for the places you actually want to remember — and actually find again.
```

**What's New** (1.0.0)
```
First public release of Savvy.

• Save places from links, screenshots, and messages onto one private map
• Review before anything counts — no wrong pins
• Ask your saved map for what's nearby and open
• Your private passport of places, by city

Thanks for trying Savvy. Tell us what to build next.
```

---

## Traditional Chinese (zh-Hant)

**App Name** (≤30, future localization)
```
Savvy：把連結存成地點
```

**Subtitle** (≤30)
```
你的私人地點地圖
```

**Promotional Text**
```
Reel、連結、截圖、朋友傳的訊息 —— Savvy 把你想記住的地點變成一張可以搜尋的私人地圖。沒有公開動態，沒有雜訊。
```

**Keywords**
```
存地點,地點記憶,私人地圖,旅遊,美食地圖,收藏,餐廳清單,地圖筆記,行程,口袋名單
```

**Description**
```
好地方總是會弄丟。朋友傳了家餐廳、你存了一支「之後再看」的 Reel、截了一張地圖連結 —— 一個月後全都不見了。

Savvy 解決這件事。貼上連結、截圖或筆記，Savvy 會找出背後真正的地點，幫你釘在同一張私人地圖上。不用重打、不用複製貼上地址。

它能做什麼
• 從任何地方存 —— Instagram、TikTok、Threads、小紅書、Google／Apple 地圖、朋友的訊息，或一段純文字筆記。
• 找出真正的地點 —— Savvy 從凌亂的連結認出實際的店，並保留來源當作憑證。
• 你確認過才算數 —— 不確定的線索會先進「確認」，地圖不會被錯誤的猜測塞滿。
• 直接問你的地圖 —— 「今晚走路到得了的晚餐？」由你存過、信任的地點來回答，不是整個網路。
• 累積你的護照 —— 每個確認過的地點變成一枚私人地圖章，依城市整理。

預設私密
Savvy 是地點的私人筆記本，不是社群網路。沒有動態、沒有追蹤、沒有公開評論。你的地圖只屬於你。

Savvy 為了那些你真的想記住、也真的想再找到的地方而生。
```

---

## Store configuration

| Field | Value |
|---|---|
| Primary category | Travel |
| Secondary category | Lifestyle |
| Price | Free |
| Age rating | 4+ (no objectionable content) |
| Privacy Policy URL | `https://savvy.jeezlabs.io/privacy` |
| Support URL | `https://savvy.jeezlabs.io/support` |
| Marketing URL | `https://savvy.jeezlabs.io/?lang=en` *(US)* / `https://savvy.jeezlabs.io/` *(TW)* |
| Localizations | English (US), Chinese (Traditional) |

### App Privacy (nutrition label) — data the app uses

| Service | Data type | Linked to user | Used for |
|---|---|---|---|
| Privy (sign-in) | Email / Apple / Google identifier | Yes | App Functionality, Account |
| Supabase (backend) | Saved places, reviews, profile | Yes | App Functionality |
| LocationService | Precise location | No* | App Functionality (nearby search) — not stored as identity |
| Google Places / Gemini | Search query text | No | App Functionality |

\* Confirm exact behavior against code before answering the ASC privacy form; do not over-declare.

### Screenshots to upload
Use the v5 sets (not the older v3 filenames):

- iPhone 6.5" (1242×2688): `specs/app-store-screenshots/v5/`
- iPhone 6.9" (1260×2736): `specs/app-store-screenshots/v5-iphone-69/`
- 13-inch iPad (2048×2732): `specs/app-store-screenshots/v5-ipad-13/`

Slots: `01-stop-losing-places` · `02-paste-a-link` ·
`03-confirm-before-map` · `04-private-map-stamps` · `05-place-passport`.
Check each contact sheet before upload. App icon:
`SAV-E/Resources/Assets.xcassets/AppIcon.appiconset/SaveAppIcon.png`.

### Subscription terms (Day-1 IAP attached — updated 2026-12-11)

Day-1 monetization posture (PR `jh1nresh/SAV-E#652`; see `ios/docs/asc-pricing-and-paywall-checklist.md` for PPP regional overrides such as Taiwan `NT$490/yr` / `NT$90/mo`, Japan `¥3,800/yr`, Korea `₩39,000/yr`, and SEA/IN/LatAm tiers): US base pricing is monthly **$6.99** (`savvy.pro.monthly`) and annual **$39.99** with a **7-day free trial (`P7D`)** (`savvy.pro.annual`). `SAVEPro.storekit` is local sandbox config and does **not** update App Store Connect — create and attach both subscriptions in ASC before submitting.

```
Savvy Pro is an optional auto-renewing subscription for unlimited saved places and Savvy AI. Free includes 50 saved places and 10 daily Savvy AI requests.

• Monthly: $6.99
• Annual: $39.99 (7-day free trial)
Payment is charged to your Apple Account. Subscriptions renew automatically unless cancelled at least 24 hours before the period ends. Manage or cancel anytime in Settings. Privacy: https://savvy.jeezlabs.io/privacy  Terms: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
```

### Pre-Launch ASC Sync Gate (2026-12-14 Audit)

Before releasing `1.0.1` on **`2026-12-22`** (`2026-12-22T08:00:00Z` / Dec 22 16:00 UTC+8, matching the live Apple App Store Pre-Order release timestamp):
- [ ] Sync US & TW App Store descriptions above into ASC (`id6769216556`) so `Instagram Reels`, `TikTok`, `Threads`, `小紅書`, and the 50-place Free / 7-day Pro trial terms are live (currently missing from live Pre-Order copy).
- [ ] Verify Privacy (`https://savvy.jeezlabs.io/privacy`), Support (`https://savvy.jeezlabs.io/support`), and US Marketing URL (`https://savvy.jeezlabs.io/?lang=en`) in ASC.
- [x] Launch date aligned across docs & comms to **`2026-12-22` (`2026-12-22T08:00:00Z` / Dec 22 16:00 UTC+8)** matching live ASC Pre-Order Lookup. Trial billing mechanics: annual (`savvy.pro.annual`) 7-day free trial started on Dec 22 converts to paid billing on **Dec 29**; monthly (`savvy.pro.monthly`) has no trial and bills immediately on **Dec 22**.
