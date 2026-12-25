import Foundation
import XCTest
@testable import SAVE

final class SaveFunnelAnalyticsTests: XCTestCase {

    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "savvy.tests.funnel.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)!
    }

    override func tearDown() {
        if let defaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        }
        defaults = nil
        defaultsSuiteName = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private final class RecordedRequests: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var requests: [URLRequest] = []

        func append(_ request: URLRequest) {
            lock.lock()
            requests.append(request)
            lock.unlock()
        }

        func snapshot() -> [URLRequest] {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }
    }

    private func makeAnalytics(
        postHogAPIKey: String? = "phc_test_key_12345",
        postHogHost: String = "https://us.i.posthog.com/",
        backendMirrorURL: URL? = URL(string: "https://api.example.com/v0/analytics/events"),
        shouldThrow: Bool = false,
        recorder: RecordedRequests = RecordedRequests()
    ) -> (SaveFunnelAnalytics, RecordedRequests) {
        let fixedDate = Date(timeIntervalSince1970: 1_765_368_000) // 2025-12-10T12:00:00Z
        let config = SaveFunnelAnalyticsConfiguration(
            postHogAPIKey: postHogAPIKey,
            postHogHost: postHogHost,
            backendMirrorURL: backendMirrorURL,
            appVersion: "1.0.1",
            buildNumber: "253",
            localeIdentifier: "zh-Hant"
        )
        let analytics = SaveFunnelAnalytics(
            userDefaults: defaults,
            configuration: config,
            transport: { request in
                recorder.append(request)
                if shouldThrow {
                    throw URLError(.notConnectedToInternet)
                }
            },
            now: { fixedDate }
        )
        return (analytics, recorder)
    }

    private func decodeJSON(_ data: Data?) throws -> [String: Any] {
        let raw = try XCTUnwrap(data)
        let object = try JSONSerialization.jsonObject(with: raw)
        return try XCTUnwrap(object as? [String: Any])
    }

    // MARK: - Deduplication

    func testAppFirstOpenFiresExactlyOncePerInstall() async throws {
        let (analytics, recorder) = makeAnalytics(backendMirrorURL: nil)

        let first = await analytics.trackAndFlush(.appFirstOpen)
        let second = await analytics.trackAndFlush(.appFirstOpen)

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let requests = recorder.snapshot()
        XCTAssertEqual(requests.count, 1)
        let json = try decodeJSON(requests[0].httpBody)
        XCTAssertEqual(json["event"] as? String, "app_first_open")
    }

    func testFirstPlaceSavedDeduplicatesPerAccountAndInstall() async throws {
        let (analytics, recorder) = makeAnalytics(backendMirrorURL: nil)

        // Anonymous install fires once
        let anonFirst = await analytics.trackAndFlush(.firstPlaceSaved(source: "review_confirm"))
        let anonSecond = await analytics.trackAndFlush(.firstPlaceSaved(source: "map_candidate"))
        XCTAssertTrue(anonFirst)
        XCTAssertFalse(anonSecond)

        // Account A fires once
        let alphaFirst = await analytics.trackAndFlush(.firstPlaceSaved(source: "review_confirm"), accountID: "did:privy:user-alpha")
        let alphaSecond = await analytics.trackAndFlush(.firstPlaceSaved(source: "shared_place"), accountID: "did:privy:user-alpha")
        XCTAssertTrue(alphaFirst)
        XCTAssertFalse(alphaSecond)

        // Account B on same install fires once
        let betaFirst = await analytics.trackAndFlush(.firstPlaceSaved(source: "map_candidate"), accountID: "did:privy:user-beta")
        let betaSecond = await analytics.trackAndFlush(.firstPlaceSaved(source: "map_candidate"), accountID: "did:privy:user-beta")
        XCTAssertTrue(betaFirst)
        XCTAssertFalse(betaSecond)

        let requests = recorder.snapshot()
        XCTAssertEqual(requests.count, 3)

        // Verify raw account IDs never leak into payloads
        for request in requests {
            let bodyString = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8) ?? ""
            XCTAssertFalse(bodyString.contains("user-alpha"))
            XCTAssertFalse(bodyString.contains("user-beta"))
            XCTAssertFalse(bodyString.contains("did:privy:"))
        }
    }

    // MARK: - PostHog & Backend Mirror Formatting

    func testPostHogCaptureAndBackendMirrorPayloadsFormatCorrectly() async throws {
        let (analytics, recorder) = makeAnalytics()

        let accepted = await analytics.trackAndFlush(
            .paywallViewed(trigger: "saved_place_limit", savedPlaceCount: 50, freeLimit: 50),
            accountID: "did:privy:secret-user-id"
        )
        XCTAssertTrue(accepted)

        let requests = recorder.snapshot()
        XCTAssertEqual(requests.count, 2)

        let postHogReq = try XCTUnwrap(requests.first { $0.url?.absoluteString == "https://us.i.posthog.com/capture/" })
        XCTAssertEqual(postHogReq.httpMethod, "POST")
        XCTAssertEqual(postHogReq.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let postHogJSON = try decodeJSON(postHogReq.httpBody)
        XCTAssertEqual(postHogJSON["api_key"] as? String, "phc_test_key_12345")
        XCTAssertEqual(postHogJSON["event"] as? String, "paywall_viewed")
        let distinctID = try XCTUnwrap(postHogJSON["distinct_id"] as? String)
        XCTAssertTrue(distinctID.hasPrefix("acct_"))
        XCTAssertEqual(distinctID.count, 5 + 24)
        XCTAssertEqual(postHogJSON["timestamp"] as? String, "2025-12-10T12:00:00Z")

        let postHogProps = try XCTUnwrap(postHogJSON["properties"] as? [String: Any])
        XCTAssertEqual(postHogProps["$lib"] as? String, "savvy-ios-funnel")
        XCTAssertEqual(postHogProps["platform"] as? String, "ios")
        XCTAssertEqual(postHogProps["app_version"] as? String, "1.0.1")
        XCTAssertEqual(postHogProps["build_number"] as? String, "253")
        XCTAssertEqual(postHogProps["locale"] as? String, "zh-Hant")
        XCTAssertEqual(postHogProps["trigger"] as? String, "saved_place_limit")
        XCTAssertEqual(postHogProps["saved_place_count"] as? Int, 50)
        XCTAssertEqual(postHogProps["free_limit"] as? Int, 50)

        let mirrorReq = try XCTUnwrap(requests.first { $0.url?.absoluteString == "https://api.example.com/v0/analytics/events" })
        XCTAssertEqual(mirrorReq.httpMethod, "POST")
        let mirrorJSON = try decodeJSON(mirrorReq.httpBody)
        XCTAssertNil(mirrorJSON["api_key"], "Backend mirror must never carry PostHog API key")
        XCTAssertEqual(mirrorJSON["event"] as? String, "paywall_viewed")
        XCTAssertEqual(mirrorJSON["distinct_id"] as? String, distinctID)
        let mirrorProps = try XCTUnwrap(mirrorJSON["properties"] as? [String: Any])
        XCTAssertEqual(mirrorProps["trigger"] as? String, "saved_place_limit")
        XCTAssertEqual(mirrorProps["saved_place_count"] as? Int, 50)
        XCTAssertEqual(mirrorProps["free_limit"] as? Int, 50)
    }

    func testAllFunnelEventNamesAndProperties() async throws {
        let (analytics, recorder) = makeAnalytics(backendMirrorURL: nil)

        _ = await analytics.trackAndFlush(.onboardingCompleted)
        _ = await analytics.trackAndFlush(.paywallDismissed(trigger: "onboarding_offer"))
        _ = await analytics.trackAndFlush(
            .trialOrPurchaseStarted(
                productID: SAVEProAccessPolicy.ProductID.annual,
                trigger: "onboarding_offer",
                hasFreeTrial: true
            )
        )
        _ = await analytics.trackAndFlush(
            .purchaseCompleted(productID: SAVEProAccessPolicy.ProductID.annual, isRestore: false)
        )
        _ = await analytics.trackAndFlush(
            .purchaseFailed(productID: SAVEProAccessPolicy.ProductID.monthly, reason: "storekit_error")
        )
        _ = await analytics.trackAndFlush(
            .restoreCompleted(productID: SAVEProAccessPolicy.ProductID.annual, success: true)
        )

        let requests = recorder.snapshot()
        XCTAssertEqual(requests.count, 6)

        let payloads = try requests.map { try decodeJSON($0.httpBody) }
        XCTAssertEqual(
            payloads.compactMap { $0["event"] as? String },
            [
                "onboarding_completed",
                "paywall_dismissed",
                "trial_or_purchase_started",
                "purchase_completed",
                "purchase_failed",
                "restore_completed",
            ]
        )

        let startedProps = try XCTUnwrap(payloads[2]["properties"] as? [String: Any])
        XCTAssertEqual(startedProps["product_id"] as? String, SAVEProAccessPolicy.ProductID.annual)
        XCTAssertEqual(startedProps["trigger"] as? String, "onboarding_offer")
        XCTAssertEqual(startedProps["has_free_trial"] as? Bool, true)

        let completedProps = try XCTUnwrap(payloads[3]["properties"] as? [String: Any])
        XCTAssertEqual(completedProps["product_id"] as? String, SAVEProAccessPolicy.ProductID.annual)
        XCTAssertEqual(completedProps["is_restore"] as? Bool, false)

        let failedProps = try XCTUnwrap(payloads[4]["properties"] as? [String: Any])
        XCTAssertEqual(failedProps["product_id"] as? String, SAVEProAccessPolicy.ProductID.monthly)
        XCTAssertEqual(failedProps["reason"] as? String, "storekit_error")

        let restoreProps = try XCTUnwrap(payloads[5]["properties"] as? [String: Any])
        XCTAssertEqual(restoreProps["product_id"] as? String, SAVEProAccessPolicy.ProductID.annual)
        XCTAssertEqual(restoreProps["success"] as? Bool, true)
    }

    func testPaywallTriggerAnalyticsKeys() {
        XCTAssertEqual(SavvyPaywallTrigger.onboardingOffer.analyticsKey, "onboarding_offer")
        XCTAssertNil(SavvyPaywallTrigger.onboardingOffer.analyticsSavedPlaceCount)
        XCTAssertEqual(SavvyPaywallTrigger.passport.analyticsKey, "passport")
        XCTAssertEqual(SavvyPaywallTrigger.savedPlaceLimit(currentCount: 50).analyticsKey, "saved_place_limit")
        XCTAssertEqual(SavvyPaywallTrigger.savedPlaceLimit(currentCount: 50).analyticsSavedPlaceCount, 50)
        XCTAssertEqual(SavvyPaywallTrigger.dailyAILimitReached().analyticsKey, "daily_ai_limit")
    }

    func testIdentifyLinksInstallAndAccountAndSubsequentPaywallEventsShareDistinctID() async throws {
        let (analytics, recorder) = makeAnalytics()

        // 1. Pre-auth event emits under anonymous install ID (`inst_...`) with `install_id`.
        _ = await analytics.trackAndFlush(.onboardingCompleted)
        let preAuthRequests = recorder.snapshot()
        XCTAssertEqual(preAuthRequests.count, 2)
        let preAuthPayload = try decodeJSON(preAuthRequests[0].httpBody)
        let installID = try XCTUnwrap(preAuthPayload["distinct_id"] as? String)
        XCTAssertTrue(installID.hasPrefix("inst_"))
        let preAuthProps = try XCTUnwrap(preAuthPayload["properties"] as? [String: Any])
        XCTAssertEqual(preAuthProps["install_id"] as? String, installID)

        // 2. Sign-in identify emits PostHog `$identify` + backend mirror `session_identified`
        //    with hashed account ID and original `inst_...` alias, and deduplicates repeat calls.
        let rawUserID = "user-funnel-stitch-42"
        let expectedHashedAccount = try XCTUnwrap(SaveFunnelAnalytics.hashedAccountIdentifier(rawUserID))
        let firstIdentify = await analytics.identifyAndFlush(accountID: rawUserID)
        let secondIdentify = await analytics.identifyAndFlush(accountID: rawUserID)
        XCTAssertTrue(firstIdentify)
        XCTAssertFalse(secondIdentify, "identify must deduplicate repeat calls for the same hashed account")

        let afterIdentifyRequests = recorder.snapshot()
        XCTAssertEqual(afterIdentifyRequests.count, 4)

        let postHogIdentify = try decodeJSON(afterIdentifyRequests[2].httpBody)
        XCTAssertEqual(postHogIdentify["event"] as? String, "$identify")
        XCTAssertEqual(postHogIdentify["distinct_id"] as? String, expectedHashedAccount)
        let postHogIdentifyProps = try XCTUnwrap(postHogIdentify["properties"] as? [String: Any])
        XCTAssertEqual(postHogIdentifyProps["$anon_distinct_id"] as? String, installID)
        XCTAssertEqual(postHogIdentifyProps["install_id"] as? String, installID)

        let mirrorIdentify = try decodeJSON(afterIdentifyRequests[3].httpBody)
        XCTAssertEqual(mirrorIdentify["event"] as? String, "session_identified")
        XCTAssertEqual(mirrorIdentify["distinct_id"] as? String, expectedHashedAccount)
        let mirrorIdentifyProps = try XCTUnwrap(mirrorIdentify["properties"] as? [String: Any])
        XCTAssertEqual(mirrorIdentifyProps["install_id"] as? String, installID)

        // Ensure raw account ID is never leaked into any serialized request body.
        for request in afterIdentifyRequests {
            let bodyText = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8) ?? ""
            XCTAssertFalse(bodyText.contains(rawUserID), "Raw user ID must never be sent to analytics")
        }

        // 3. Subsequent paywall/purchase events with `accountID: nil` inherit the active `acct_...`
        //    distinct ID and still carry `install_id`.
        _ = await analytics.trackAndFlush(
            .paywallViewed(trigger: "onboarding_offer", savedPlaceCount: nil, freeLimit: 50),
            accountID: nil
        )
        let postAuthRequests = recorder.snapshot()
        XCTAssertEqual(postAuthRequests.count, 6)
        let postAuthPostHog = try decodeJSON(postAuthRequests[4].httpBody)
        let postAuthMirror = try decodeJSON(postAuthRequests[5].httpBody)
        XCTAssertEqual(postAuthPostHog["distinct_id"] as? String, expectedHashedAccount)
        XCTAssertEqual(postAuthMirror["distinct_id"] as? String, expectedHashedAccount)
        let postAuthMirrorProps = try XCTUnwrap(postAuthMirror["properties"] as? [String: Any])
        XCTAssertEqual(postAuthMirrorProps["install_id"] as? String, installID)

        // 4. Clearing active account on sign-out reverts anonymous events to `inst_...`.
        analytics.setActiveAccountID(nil)
        _ = await analytics.trackAndFlush(.paywallDismissed(trigger: "onboarding_offer"), accountID: nil)
        let signedOutRequests = recorder.snapshot()
        XCTAssertEqual(signedOutRequests.count, 8)
        let signedOutPostHog = try decodeJSON(signedOutRequests[6].httpBody)
        XCTAssertEqual(signedOutPostHog["distinct_id"] as? String, installID)
    }

    // MARK: - Fail-Open & Config Resolution

    func testUnsetOrPlaceholderPostHogKeyFailsSilentlyWithoutSendingPostHogRequest() async {
        let (analytics, recorder) = makeAnalytics(
            postHogAPIKey: "phc_YOUR_KEY_HERE",
            backendMirrorURL: nil
        )

        let accepted = await analytics.trackAndFlush(.onboardingCompleted)
        XCTAssertTrue(accepted)
        XCTAssertTrue(recorder.snapshot().isEmpty)
    }

    func testOfflineTransportErrorIsSwallowedFailOpen() async {
        let (analytics, recorder) = makeAnalytics(shouldThrow: true)

        let accepted = await analytics.trackAndFlush(.onboardingCompleted)
        XCTAssertTrue(accepted)
        XCTAssertEqual(recorder.snapshot().count, 2)
    }

    func testProductionConfigPostHogAndMirrorResolution() {
        XCTAssertNil(SAVEProductionConfig.resolvedPostHogAPIKey(environment: [:]))
        XCTAssertNil(SAVEProductionConfig.resolvedPostHogAPIKey(environment: ["POSTHOG_API_KEY": "phc_YOUR_KEY_HERE"]))
        XCTAssertEqual(
            SAVEProductionConfig.resolvedPostHogAPIKey(environment: ["POSTHOG_API_KEY": "  phc_live_abc  "]),
            "phc_live_abc"
        )
        XCTAssertEqual(
            SAVEProductionConfig.resolvedPostHogHost(environment: [:]),
            "https://us.i.posthog.com"
        )
        XCTAssertEqual(
            SAVEProductionConfig.resolvedPostHogHost(environment: ["POSTHOG_HOST": "https://eu.i.posthog.com///"]),
            "https://eu.i.posthog.com"
        )
        XCTAssertEqual(
            SAVEProductionConfig.resolvedPostHogHost(environment: ["POSTHOG_HOST": "not-a-url"]),
            "https://us.i.posthog.com"
        )
        XCTAssertEqual(
            SAVEProductionConfig.funnelAnalyticsMirrorURL(environment: ["SAVE_API_URL": "https://api.savvy.test/"])?.absoluteString,
            "https://api.savvy.test/v0/analytics/events"
        )
        XCTAssertNil(
            SAVEProductionConfig.funnelAnalyticsMirrorURL(environment: ["SAVE_FUNNEL_BACKEND_MIRROR": "false"])
        )
    }
}
