# Review Notes — Savvy 1.0.1 (253)

## What the app does
Savvy is a personal place-memory and map companion app. Users save restaurants, cafes, and sights from links, screenshots, or manual search into their own map, review extracted clues before confirming pins, and ask an AI assistant questions grounded in their saved places.

## Test account
Username: <DEMO_ACCOUNT_EMAIL>
Password: <DEMO_ACCOUNT_PASSWORD>

Enter the real demo email and verification code directly in **App Store Connect → App Review Information → Sign-in required** (never commit credentials to git). Reviewers can also test with Sign in with Apple on the sign-in screen.

## How to reach each feature
1. **Sign-In:** Launch the app → tap **Sign in with Apple**, **Continue with Google**, or enter `<DEMO_ACCOUNT_EMAIL>` in the email field and verify with `<DEMO_ACCOUNT_PASSWORD>`.
2. **Saved Places & Map:** After sign-in, the Map tab opens with populated Map Stamps; tap any pin or place row to view place details, notes, and map links.
3. **Add Clue / Capture (Link or Screenshot):** Tap the **+** button on the home/map chrome to paste a link/caption or pick a screenshot via Apple's PhotosPicker. On first AI analysis, an explicit Google Gemini data-sharing consent sheet appears before any request is sent.
4. **AI Assistant (Google Gemini):** Tap the search/AI bar on the Map tab and submit a question about your saved places. On first use, the Google Gemini consent sheet is presented with **Agree & Continue**, **Not Now**, and a Privacy Policy link; declining sends no request. AI responses include a **Report AI response** link to Support.
5. **Savvy Pro Subscription & Restore:** Tap the **Profile** button (top right) → tap **Savvy Pro** to open the subscription paywall (dynamic StoreKit 2 pricing, 7-day annual free trial disclosure, Restore Purchases, Terms of Use, Privacy Policy), or tap **Restore Purchases** directly in Profile. Both work in Sandbox with the demo account or Sign in with Apple.
6. **Account Deletion & AI Consent Toggle:** Open **Profile** → scroll to **Preferences & Account**:
   - Toggle **AI Data Sharing (Google Gemini)** on/off at any time.
   - Tap **Delete Account** → confirm in the destructive dialog to delete account data and sign out (in Reviewer Demo mode this clears isolated demo storage and signs out; for real accounts it calls `DELETE /v0/account` and purges local data).
7. **Share Extension:** From Safari, Instagram, Threads, or Maps, tap the iOS Share sheet → choose **Savvy** to save a link or screenshot clue into the pending review queue.
8. **App Clip (`SAV-EClip`):** Invoked via a shared Savvy place link (`https://sav-e-app.vercel.app/p/<payload>`) to preview a shared place or trip and open the full app via `SKOverlay`.

## Permissions
- **Location When In Use (`NSLocationWhenInUseUsageDescription`):** Requested when the user taps the nearby filter or centers the map on their current location, used solely to sort and display nearby saved places.
- **Photos:** Uses system `PhotosPicker` (out-of-process picker); no full photo library permission (`NSPhotoLibraryUsageDescription`) is requested.
- **Camera / Microphone / Speech / Tracking:** Not requested and not used. `NSPrivacyTracking` is `false`.

## Purchases & subscriptions
- **Products (StoreKit 2 auto-renewable subscriptions):**
  - `savvy.pro.annual` — Yearly subscription with 7-day free introductory trial (price loaded dynamically from StoreKit for the storefront).
  - `savvy.pro.monthly` — Monthly subscription with no introductory trial (price loaded dynamically from StoreKit for the storefront).
- **Trial & cancellation disclosure:** Free for 7 days on the annual plan, then auto-renews unless cancelled at least 24 hours before renewal in Apple Account Settings.
- **Restore & Manage:** **Restore Purchases** (`AppStore.sync()`) is available in both the Paywall footer and **Profile → Savvy Pro & Offline Vault**. **Manage Subscription**, **Support**, **Privacy Policy**, and **Terms of Use** are linked in **Profile → Support & Legal**.

## AI & third-party data
- **Provider:** Google Gemini (proxied through Savvy's backend `/v0/assistant/query` and `/v0/llm/gemini-generate-content`).
- **Data shared:** Only when the user explicitly triggers an AI query or link/screenshot analysis after granting consent: the user's prompt, relevant saved place titles/addresses/coordinates, or the submitted link/caption/screenshot text.
- **Consent & revocation:** A first-use disclosure and consent sheet (`SaveAIConsentSheet`) names **Google Gemini**, explains what is shared, links to `https://savvy.jeezlabs.io/privacy`, and offers **Agree & Continue** / **Not Now** (declining sends zero requests). Users can revoke or re-enable consent anytime in **Profile → Preferences & Account → AI Data Sharing (Google Gemini)**.
- **Output scoping & reporting:** AI itinerary/place suggestions are personal planning aids validated against the user's saved places and map candidates (not a public UGC social feed), and AI responses provide a **Report AI response** link to `https://savvy.jeezlabs.io/support`.

## Anything unusual
- **Public Legal & Support URLs (no login required):**
  - Privacy Policy: `https://savvy.jeezlabs.io/privacy`
  - Terms of Use: `https://savvy.jeezlabs.io/terms`
  - Support: `https://savvy.jeezlabs.io/support`
- **Export compliance:** `ITSAppUsesNonExemptEncryption` is `false` (standard HTTPS/TLS only).
- **Privacy manifests:** `PrivacyInfo.xcprivacy` is bundled in all three targets (`SAVE`, `SAVEClip`, `SAVEShareExtension`).
