import Foundation

enum SAVEProductionConfig {
    // Existing App Store identifiers stay on com.wanderly until a separate app migration is planned.
    static let legacyProductionBundleID = "com.wanderly.app"
    nonisolated static let appGroupSuiteName = "group.com.wanderly.app"
    nonisolated static let currentCustomURLScheme = "savvy"
    nonisolated static let legacyCustomURLScheme = "wanderly"
    nonisolated static let pendingPlacesFileName = "pending-places.json"
    nonisolated static let pendingReviewCandidatesFileName = "pending-review-candidates.json"

    nonisolated static let defaultPlaceShareBaseURL = "https://savvy.jeezlabs.io/p"
    nonisolated static let defaultTripShareBaseURL = "https://savvy.jeezlabs.io/trip"
    nonisolated static let defaultListShareBaseURL = "https://savvy.jeezlabs.io/list"
    nonisolated static let acceptedWebShareHosts: Set<String> = [
        "savvy.jeezlabs.io",
        "sav-e-app.vercel.app",
    ]
    nonisolated static let defaultAPIBaseURL = "https://save-backend-production.up.railway.app"
    nonisolated static let defaultPostHogHost = "https://us.i.posthog.com"
    // Public Privy client identifiers (same values shipped in Secrets.plist.template).
    // Runtime resolution still prefers environment variables and Secrets.plist overrides,
    // falling back here so a Release build never dead-ends on missing public Privy IDs.
    nonisolated static let defaultPrivyAppID = "cmnttqw3q038x0cle8vnlki39"
    nonisolated static let defaultPrivyAppClientID = "client-WY6XpSj5cs9CrZjfDUuBAcS1sWtDG5eF1RTqYs9fqmvFw"
    // Strongest current flash-class model first; transport falls back to the
    // next entry on unsupportedModel (400), 404 (model unavailable), 429, or 5xx.
    static let defaultGeminiModelFallbacks = ["gemini-4-hydrogen", "gemini-3.5-flash", "gemini-2.5-flash"]

    private static let gemini4ThinkingLevels: Set<String> = ["low", "medium", "high", "xhigh"]

    /// Normalizes `generationConfig.thinkingConfig` for the target model without mutating `body`.
    /// Gemini 4 Hydrogen defaults to `thinkingLevel: "high"` and rejects `thinkingBudget` / `"minimal"`.
    static func normalizedGeminiRequestBody(_ body: [String: Any], for model: String) -> [String: Any] {
        var result = body
        let rawConfig = body["generationConfig"] as? [String: Any]
        let rawThinking = rawConfig?["thinkingConfig"] as? [String: Any]

        if model.hasPrefix("gemini-4-") {
            var nextConfig = rawConfig ?? [:]
            var nextThinking: [String: Any] = [:]
            if let rawThinking {
                for (key, value) in rawThinking where key != "thinkingBudget" && key != "thinking_budget" && key != "thinkingLevel" && key != "thinking_level" {
                    nextThinking[key] = value
                }
            }
            let requested = (rawThinking?["thinkingLevel"] as? String ?? rawThinking?["thinking_level"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            nextThinking["thinkingLevel"] = requested.flatMap { gemini4ThinkingLevels.contains($0) ? $0 : nil } ?? "low"
            nextConfig["thinkingConfig"] = nextThinking
            result["generationConfig"] = nextConfig
            return result
        }

        if model.hasPrefix("gemini-2.5-"), var nextConfig = rawConfig, var nextThinking = rawThinking,
           nextThinking["thinkingLevel"] != nil || nextThinking["thinking_level"] != nil {
            nextThinking.removeValue(forKey: "thinkingLevel")
            nextThinking.removeValue(forKey: "thinking_level")
            if nextThinking.isEmpty {
                nextConfig.removeValue(forKey: "thinkingConfig")
            } else {
                nextConfig["thinkingConfig"] = nextThinking
            }
            result["generationConfig"] = nextConfig
        }
        return result
    }

    static func geminiGenerateContentURL(apiKey: String, model: String) -> URL {
        URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)")!
    }

    nonisolated static func supportsCustomURLScheme(_ url: URL) -> Bool {
        url.scheme == currentCustomURLScheme || url.scheme == legacyCustomURLScheme
    }

    nonisolated static func isAcceptedWebShareHost(_ host: String?) -> Bool {
        guard let normalized = host?.lowercased() else { return false }
        return acceptedWebShareHosts.contains(normalized)
    }

    static func allowsClientGeminiFallback(bundle: Bundle = .main) -> Bool {
        let value = configValue(for: ["SAVE_ALLOW_CLIENT_GEMINI"], bundle: bundle)?.lowercased()
        return value == "true" || value == "1" || value == "yes"
    }

    static func clientGeminiAPIKeyIfAllowed(bundle: Bundle = .main) -> String? {
        guard allowsClientGeminiFallback(bundle: bundle) else { return nil }
        return configValue(for: ["GEMINI_API_KEY"], bundle: bundle)
    }

    static func configValue(for keys: [String], bundle: Bundle = .main) -> String? {
        for key in keys {
            if let value = normalizedConfigValue(ProcessInfo.processInfo.environment[key]) {
                return value
            }
            if let value = normalizedConfigValue(keyFromPlist(key, bundle: bundle)) {
                return value
            }
        }
        return nil
    }

    static func resolvedPrivyAppID(bundle: Bundle = .main) -> String {
        configValue(for: ["PRIVY_APP_ID"], bundle: bundle) ?? defaultPrivyAppID
    }

    static func resolvedPrivyAppClientID(bundle: Bundle = .main) -> String {
        configValue(for: ["PRIVY_APP_CLIENT_ID"], bundle: bundle) ?? defaultPrivyAppClientID
    }

    static func URLConfigValue(for keys: [String], bundle: Bundle = .main) -> String? {
        configValue(for: keys, bundle: bundle).map(removingTrailingSlashes(from:))
    }

    static func resolvedAPIBaseURL(bundle: Bundle = .main) -> String {
        URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"], bundle: bundle) ?? defaultAPIBaseURL
    }

    nonisolated static var postHogAPIKey: String? {
        resolvedPostHogAPIKey(bundle: .main)
    }

    nonisolated static var postHogHost: String {
        resolvedPostHogHost(bundle: .main)
    }

    nonisolated static func resolvedPostHogAPIKey(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        analyticsConfigValue(
            for: ["POSTHOG_API_KEY", "SAVE_POSTHOG_API_KEY"],
            bundle: bundle,
            environment: environment
        )
    }

    nonisolated static func resolvedPostHogHost(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        let raw = analyticsConfigValue(
            for: ["POSTHOG_HOST", "SAVE_POSTHOG_HOST"],
            bundle: bundle,
            environment: environment
        ) ?? defaultPostHogHost
        let cleaned = removingTrailingSlashes(from: raw)
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil
        else {
            return defaultPostHogHost
        }
        return cleaned
    }

    nonisolated static func funnelAnalyticsMirrorURL(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        if let flag = analyticsConfigValue(
            for: ["SAVE_FUNNEL_BACKEND_MIRROR"],
            bundle: bundle,
            environment: environment
        )?.lowercased(),
           ["false", "0", "no", "off"].contains(flag) {
            return nil
        }
        let base = analyticsConfigValue(
            for: ["SAVE_API_URL", "WANDERLY_API_URL"],
            bundle: bundle,
            environment: environment
        ).map(removingTrailingSlashes(from:)) ?? defaultAPIBaseURL
        guard let url = URL(string: "\(base)/v0/analytics/events"),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else {
            return nil
        }
        return url
    }

    nonisolated static func analyticsConfigValue(
        for keys: [String],
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        for key in keys {
            if let value = normalizedConfigValue(environment[key]) {
                return value
            }
            if let infoValue = bundle.object(forInfoDictionaryKey: key) as? String,
               let value = normalizedConfigValue(infoValue) {
                return value
            }
            if let value = normalizedConfigValue(keyFromPlist(key, bundle: bundle)) {
                return value
            }
        }
        return nil
    }

    nonisolated static func keyFromPlist(_ key: String, bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "Secrets", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return dict[key] as? String
    }

    nonisolated static func normalizedConfigValue(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value != "YOUR_KEY_HERE",
              value != "REPLACE_ME",
              value != "clxxxxx",
              value != "phc_YOUR_KEY_HERE",
              value != "YOUR_POSTHOG_API_KEY"
        else { return nil }
        return value
    }

    nonisolated static func removingTrailingSlashes(from value: String) -> String {
        var result = value
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}

// Per-import correlation never enters place evidence, notes, or share payloads.
enum SAVEAnalysisScope {
    @TaskLocal static var current: SAVEAnalysisContext?

    static func measure<T>(_ operation: SAVEAnalysisClientEvent.Operation, outcome: (T) -> SAVEAnalysisClientEvent.Outcome = { _ in .success }, work: () async throws -> T) async rethrows -> T {
        guard let context = current else { return try await work() }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let result = try await work()
            await context.record(operation, outcome: outcome(result), started: started)
            return result
        } catch {
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            await context.record(operation, outcome: cancelled ? .cancelled : .failure, started: started)
            throw error
        }
    }

    static func httpOutcome(_ result: (Data, URLResponse)) -> SAVEAnalysisClientEvent.Outcome {
        guard let response = result.1 as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { return .failure }
        return .success
    }
}

struct SAVEAnalysisClientEvent: Codable, Sendable {
    enum Operation: String, Codable, Sendable {
        case metadata, publicSearch = "public_search", appleMaps = "apple_maps"
        case chinaPlaces = "china_places", localOCR = "local_ocr"
    }
    enum Outcome: String, Codable, Sendable { case success, failure, cancelled }
    let event_id: UUID
    let operation: Operation
    let outcome: Outcome
    let duration_ms: Int
}

actor SAVEAnalysisContext {
    nonisolated let id: UUID
    private var events: [SAVEAnalysisClientEvent] = []
    private var eventsTruncated = false
    private var captureIDs: [UUID] = []
    private var hasReviewCandidate = false
    private var providerFailed = false
    private var denied = false

    init(id: UUID) { self.id = id }
    func record(_ operation: SAVEAnalysisClientEvent.Operation, outcome: SAVEAnalysisClientEvent.Outcome, started: TimeInterval) {
        // Bound payloads and never accept arbitrary source/query/error strings.
        guard events.count < 64 else { eventsTruncated = true; return }
        events.append(SAVEAnalysisClientEvent(event_id: UUID(), operation: operation, outcome: outcome,
            duration_ms: min(300_000, max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000)))))
    }
    func addCapture(_ id: UUID) { if !captureIDs.contains(id) { captureIDs.append(id) } }
    func foundReviewCandidate() { hasReviewCandidate = true }
    func markProviderFailure() { providerFailed = true }
    func markDenied() { denied = true; providerFailed = true }
    func checkAllowed() throws { if denied { throw SAVEAnalysisError.denied } }
    func snapshot(outcome: String? = nil) -> (outcome: String, captureIDs: [UUID], events: [SAVEAnalysisClientEvent], eventsTruncated: Bool) {
        (outcome ?? (hasReviewCandidate ? "review_candidate" : providerFailed ? "failed" : "source_only"), captureIDs, events, eventsTruncated)
    }
}

enum SAVEAnalysisError: LocalizedError {
    case denied
    var errorDescription: String? { "Your source is kept. Analysis is unavailable right now. Please try again later." }
    static func isControlDenial(_ data: Data) -> Bool {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = body["code"] as? String else { return false }
        return ["analysis_limit_exceeded", "analysis_controls_unavailable", "analysis_closed", "analysis_not_found"].contains(code)
    }
}

struct SourceSearchFailureReason: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case insufficientSource = "insufficient_source"
        case providerFailure = "provider_failure"
    }
    let kind: Kind
    let reason: String?
    let stage: String?

    var englishMessage: String {
        if kind == .providerFailure { return "Your source is kept. A lookup service could not finish. Please try again later." }
        switch reason {
        case "login_required": return "This post needs a login. Add its caption, an address, or a screenshot to identify the place."
        case "source_out_of_bounds": return "Your source is kept. The text is too long to analyze; use a shorter source or screenshot."
        case "expired": return "This link has expired. Add the post caption, an address, or a screenshot to identify the place."
        default: return "Your source is kept. Add the post caption, an address, or a screenshot to identify the place."
        }
    }
    var traditionalChineseMessage: String {
        if kind == .providerFailure { return "來源已保留。查詢服務暫時無法完成，請稍後再試。" }
        switch reason {
        case "login_required": return "這則貼文需要登入。請補上貼文文字、地址或截圖，協助辨識地點。"
        case "source_out_of_bounds": return "來源已保留。文字太長，尚未完成分析；請改用較短的原文或截圖。"
        case "expired": return "這個連結已失效。請補上貼文文字、地址或截圖，協助辨識地點。"
        default: return "來源已保留。請補上貼文文字、地址或截圖，協助辨識地點。"
        }
    }
}

struct SAVEGeminiTransport {
    var modelFallbacks: [String] = SAVEProductionConfig.defaultGeminiModelFallbacks
    var session: URLSession = .shared
    var accessTokenProvider: (() async throws -> String)?
    /// App Review demo: returns an anonymous backend guest token when available.
    /// When the normal Privy access token is missing (demo session), the proxy
    /// request authenticates with `x-save-guest-token` instead of a Bearer JWT.
    var guestTokenProvider: (() -> String?)?
    var directAPIKey: String? = SAVEProductionConfig.clientGeminiAPIKeyIfAllowed()
    var apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"])
    var requestTimeout: TimeInterval = 30
    var maxAttemptsPerModel: Int = 2
    var transientRetryDelayNanoseconds: UInt64 = 500_000_000

    func generateContent(body: [String: Any]) async throws -> [String: Any] {
        var lastError: Error?
        for model in modelFallbacks {
            do {
                return try await generateContentWithRetry(body: body, model: model)
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                if case SAVEGeminiTransportError.unsupportedModel = error {
                    if lastError == nil { lastError = error }
                    continue
                }
                lastError = error
                if case SAVEGeminiTransportError.upstreamStatus(let status) = error,
                   status == 404 || status == 429 || (500...599).contains(status) {
                    continue
                }
                break
            }
        }
        await SAVEAnalysisScope.current?.markProviderFailure()
        throw lastError ?? SAVEGeminiTransportError.emptyResponse
    }

    private func generateContentWithRetry(body: [String: Any], model: String) async throws -> [String: Any] {
        let attempts = max(maxAttemptsPerModel, 1)
        var lastError: Error?
        for attempt in 1...attempts {
            try Task.checkCancellation()
            do {
                return try await generateContent(body: body, model: model)
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                lastError = error
                guard attempt < attempts, isTransientError(error) else { throw error }
                // Brief backoff so a momentary 429/5xx/network blip does not
                // fail the whole link parse.
                try await Task.sleep(nanoseconds: transientRetryDelayNanoseconds << UInt64(attempt - 1))
            }
        }
        throw lastError ?? SAVEGeminiTransportError.emptyResponse
    }

    private func isTransientError(_ error: Error) -> Bool {
        if case SAVEGeminiTransportError.upstreamStatus(let status) = error {
            return status == 429 || (500...599).contains(status)
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func generateContent(body: [String: Any], model: String) async throws -> [String: Any] {
        if let proxied = try await generateViaBackendProxy(body: body, model: model) {
            return proxied
        }
        guard SAVEAnalysisScope.current == nil else { throw SAVEAnalysisError.denied }
        guard let directAPIKey, !directAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SAVEGeminiTransportError.notConfigured
        }
        return try await generateDirect(body: body, model: model, apiKey: directAPIKey)
    }

    private func generateViaBackendProxy(body: [String: Any], model: String) async throws -> [String: Any]? {
        try await SAVEAnalysisScope.current?.checkAllowed()
        guard let apiBaseURL else {
            return nil
        }
        // Prefer the real Privy JWT. If it's unavailable (App Review demo session,
        // where `accessTokenProvider` throws), fall back to the anonymous guest
        // token via the `x-save-guest-token` header which the proxy accepts.
        let guestToken = guestTokenProvider?().flatMap { $0.isEmpty ? nil : $0 }
        let authorization: (header: String, value: String)?
        if let accessTokenProvider {
            do {
                authorization = ("Authorization", "Bearer \(try await accessTokenProvider())")
            } catch {
                // No Privy JWT. Use the guest token if we have one (demo mode);
                // otherwise preserve the original behavior and surface the error.
                guard let guestToken else { throw error }
                authorization = ("x-save-guest-token", guestToken)
            }
        } else if let guestToken {
            authorization = ("x-save-guest-token", guestToken)
        } else {
            return nil
        }
        guard let authorization else { return nil }

        var proxyBody = SAVEProductionConfig.normalizedGeminiRequestBody(body, for: model)
        proxyBody["model"] = model
        let requestBody = try JSONSerialization.data(withJSONObject: proxyBody)
        guard let url = URL(string: "\(apiBaseURL)/v0/llm/gemini-generate-content") else {
            throw SAVEGeminiTransportError.notConfigured
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorization.value, forHTTPHeaderField: authorization.header)
        request.setValue(SAVEAnalysisScope.current?.id.uuidString, forHTTPHeaderField: "x-save-analysis-id")
        request.httpBody = requestBody
        return try await decodeResponse(for: request, isBackendProxy: true)
    }

    private func generateDirect(body: [String: Any], model: String, apiKey: String) async throws -> [String: Any] {
        let endpoint = SAVEProductionConfig.geminiGenerateContentURL(apiKey: apiKey, model: model)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let normalizedBody = SAVEProductionConfig.normalizedGeminiRequestBody(body, for: model)
        request.httpBody = try JSONSerialization.data(withJSONObject: normalizedBody)
        return try await decodeResponse(for: request)
    }

    private struct ProxyErrorEnvelope: Decodable {
        let error: String
        let status: Int?
    }

    private func decodeResponse(for request: URLRequest, isBackendProxy: Bool = false) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SAVEGeminiTransportError.emptyResponse
        }
        guard http.statusCode == 200 else {
            if isBackendProxy, SAVEAnalysisError.isControlDenial(data) {
                await SAVEAnalysisScope.current?.markDenied()
                throw SAVEAnalysisError.denied
            }
            if isBackendProxy, http.statusCode != 401, http.statusCode != 403,
               let envelope = try? JSONDecoder().decode(ProxyErrorEnvelope.self, from: data) {
                if http.statusCode == 400, envelope.error == "Unsupported Gemini model" {
                    throw SAVEGeminiTransportError.unsupportedModel
                }
                if (500...599).contains(http.statusCode), envelope.error == "Gemini upstream request failed",
                   let status = envelope.status, (400...599).contains(status) {
                    throw SAVEGeminiTransportError.upstreamStatus(status)
                }
            }
            throw SAVEGeminiTransportError.upstreamStatus(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SAVEGeminiTransportError.emptyResponse
        }
        return json
    }
}

enum SAVEGeminiTransportError: Error {
    case notConfigured
    case unsupportedModel
    case upstreamStatus(Int)
    case emptyResponse
}

/// Deterministic datum conversion between WGS-84, GCJ-02 (AutoNavi / Amap), and BD-09 (Baidu).
///
/// Apple MapKit uses AutoNavi's GCJ-02 road/POI basemap inside Mainland China and WGS-84
/// everywhere else (including Taiwan, Hong Kong, Macau, and rest of world). Stored Place
/// records keep their provider coordinates and `coordinateSystem` intact; callers project
/// onto `mapKitCoordinate` for MapKit surfaces or `wgs84Coordinate` for CoreLocation/OSM math.
nonisolated enum ChinaCoordinateTransform {
    nonisolated struct Coordinate: Equatable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    private static let krasovskySemiMajorAxis = 6_378_245.0
    private static let krasovskyEccentricitySquared = 0.00669342162296594323
    private static let baiduPi = Double.pi * 3_000.0 / 180.0

    // Mainland China land & coastal polygon (longitude, latitude). Excludes Taiwan, HK, Macau, Korea, Japan, Vietnam.
    private static let mainlandPolygon: [(Double, Double)] = [
        (109.45, 18.12), (111.30, 19.85), (110.50, 20.30), (113.52, 22.10),
        (113.88, 22.46), (114.03, 22.51), (114.13, 22.53), (114.62, 22.55),
        (117.50, 23.40), (119.00, 24.80), (120.00, 25.55), (121.20, 27.50),
        (122.60, 30.00), (122.40, 31.50), (121.20, 34.50), (122.85, 37.50),
        (122.60, 38.80), (123.50, 39.65), (124.45, 39.85), (126.90, 41.80), (130.65, 42.70),
        (131.30, 45.00), (134.80, 48.40), (130.70, 49.00), (127.50, 50.30),
        (123.50, 53.55), (119.50, 50.00), (115.50, 48.00), (111.50, 45.00),
        (105.00, 42.50), (96.40, 42.80), (91.00, 47.50), (86.50, 49.20),
        (82.50, 47.20), (79.90, 42.20), (73.50, 39.40), (75.50, 36.80),
        (79.00, 34.50), (81.50, 30.20), (88.90, 27.30), (92.00, 27.80),
        (97.50, 28.40), (97.50, 24.00), (100.10, 21.40), (103.90, 22.50),
        (106.70, 21.90), (108.00, 21.50), (108.55, 18.80),
    ]

    static func isValid(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite
            && (-90.0...90.0).contains(latitude)
            && (-180.0...180.0).contains(longitude)
            && (latitude != 0.0 || longitude != 0.0)
    }

    static func isInsideMainlandChina(latitude: Double, longitude: Double) -> Bool {
        guard isValid(latitude: latitude, longitude: longitude),
              (18.1...53.6).contains(latitude),
              (73.4...135.1).contains(longitude) else {
            return false
        }
        // Taiwan + Penghu, Kinmen, Matsu
        if (21.75...25.45).contains(latitude) && (119.30...122.30).contains(longitude) { return false }
        if (24.38...24.53).contains(latitude) && (118.20...118.50).contains(longitude) { return false }
        if (25.94...26.40).contains(latitude) && (119.88...120.55).contains(longitude) { return false }
        // Hong Kong & Macau
        if isInsideHongKong(latitude: latitude, longitude: longitude) { return false }
        if (22.10...22.215).contains(latitude) && (113.52...113.60).contains(longitude) { return false }

        var inside = false
        var j = mainlandPolygon.count - 1
        for i in mainlandPolygon.indices {
            let (xi, yi) = mainlandPolygon[i]
            let (xj, yj) = mainlandPolygon[j]
            if ((yi > latitude) != (yj > latitude))
                && (longitude < (xj - xi) * (latitude - yi) / (yj - yi) + xi) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func wgs84ToGCJ02(latitude: Double, longitude: Double) -> Coordinate {
        guard isInsideMainlandChina(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        let delta = gcj02Delta(latitude: latitude, longitude: longitude)
        return Coordinate(latitude: latitude + delta.latitude, longitude: longitude + delta.longitude)
    }

    static func gcj02ToWGS84(latitude: Double, longitude: Double) -> Coordinate {
        guard isInsideMainlandChina(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        var wgsLat = latitude
        var wgsLon = longitude
        for _ in 0..<6 {
            let delta = gcj02Delta(latitude: wgsLat, longitude: wgsLon)
            let errLat = (wgsLat + delta.latitude) - latitude
            let errLon = (wgsLon + delta.longitude) - longitude
            wgsLat -= errLat
            wgsLon -= errLon
            if abs(errLat) < 1e-9 && abs(errLon) < 1e-9 { break }
        }
        return Coordinate(latitude: wgsLat, longitude: wgsLon)
    }

    static func bd09ToGCJ02(latitude: Double, longitude: Double) -> Coordinate {
        guard isValid(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        let x = longitude - 0.0065
        let y = latitude - 0.006
        let z = (x * x + y * y).squareRoot() - 0.00002 * sin(y * baiduPi)
        let theta = atan2(y, x) - 0.000003 * cos(x * baiduPi)
        return Coordinate(latitude: z * sin(theta), longitude: z * cos(theta))
    }

    static func gcj02ToBD09(latitude: Double, longitude: Double) -> Coordinate {
        guard isValid(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        let z = (longitude * longitude + latitude * latitude).squareRoot() + 0.00002 * sin(latitude * baiduPi)
        let theta = atan2(latitude, longitude) + 0.000003 * cos(longitude * baiduPi)
        return Coordinate(latitude: z * sin(theta) + 0.006, longitude: z * cos(theta) + 0.0065)
    }

    static func wgs84Coordinate(
        latitude: Double,
        longitude: Double,
        coordinateSystem: String?
    ) -> Coordinate {
        guard isValid(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        switch normalizedSystem(coordinateSystem) {
        case "GCJ-02":
            return gcj02ToWGS84(latitude: latitude, longitude: longitude)
        case "BD-09":
            let gcj = bd09ToGCJ02(latitude: latitude, longitude: longitude)
            return gcj02ToWGS84(latitude: gcj.latitude, longitude: gcj.longitude)
        default:
            return Coordinate(latitude: latitude, longitude: longitude)
        }
    }

    /// Projects stored coordinates onto Apple MapKit's active basemap datum:
    /// GCJ-02 inside Mainland China, WGS-84 everywhere else.
    static func mapKitCoordinate(
        latitude: Double,
        longitude: Double,
        coordinateSystem: String?
    ) -> Coordinate {
        guard isValid(latitude: latitude, longitude: longitude) else {
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        switch normalizedSystem(coordinateSystem) {
        case "GCJ-02":
            if isInsideMainlandChina(latitude: latitude, longitude: longitude) {
                return Coordinate(latitude: latitude, longitude: longitude)
            }
            return gcj02ToWGS84(latitude: latitude, longitude: longitude)
        case "BD-09":
            let gcj = bd09ToGCJ02(latitude: latitude, longitude: longitude)
            if isInsideMainlandChina(latitude: gcj.latitude, longitude: gcj.longitude) {
                return gcj
            }
            return gcj02ToWGS84(latitude: gcj.latitude, longitude: gcj.longitude)
        default:
            return wgs84ToGCJ02(latitude: latitude, longitude: longitude)
        }
    }

    static func wgs84Coordinate(fromMapKitLatitude latitude: Double, longitude: Double) -> Coordinate {
        gcj02ToWGS84(latitude: latitude, longitude: longitude)
    }

    private static func normalizedSystem(_ raw: String?) -> String {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "GCJ-02", "GCJ02":
            return "GCJ-02"
        case "BD-09", "BD09":
            return "BD-09"
        default:
            return "WGS84"
        }
    }

    /// Piecewise northern border of Hong Kong SAR along Deep Bay, Shenzhen River,
    /// Sha Tau Kok, and Mirs Bay (`(longitude, maxLatitude)` knots, strictly increasing).
    /// Keeps Shenzhen Futian Shuiwei (`22.5180, 114.0650`), Luohu (`22.5330, 114.1130`),
    /// Wenjindu (`22.5420, 114.1380`), and Shatoujiao (`22.5550, 114.2250`) inside
    /// Mainland China while keeping Lok Ma Chau, Lo Wu HK, Ta Kwu Ling, Sha Tau Kok HK,
    /// and Ping Chau inside Hong Kong.
    private static let hongKongNorthBorder: [(lon: Double, lat: Double)] = [
        (113.82, 22.420),
        (113.94, 22.465),
        (114.01, 22.495),
        (114.065, 22.5155),
        (114.113, 22.5305),
        (114.138, 22.5365),
        (114.198, 22.5535),
        (114.225, 22.5485),
        (114.30, 22.555),
        (114.45, 22.555),
    ]

    private static func isInsideHongKong(latitude: Double, longitude: Double) -> Bool {
        guard (22.13...22.555).contains(latitude),
              (113.82...114.45).contains(longitude) else {
            return false
        }
        for index in 0..<(hongKongNorthBorder.count - 1) {
            let left = hongKongNorthBorder[index]
            let right = hongKongNorthBorder[index + 1]
            if longitude >= left.lon && longitude <= right.lon {
                let ratio = (longitude - left.lon) / (right.lon - left.lon)
                let maxLat = left.lat + ratio * (right.lat - left.lat)
                return latitude <= maxLat
            }
        }
        return false
    }

    private static func gcj02Delta(latitude: Double, longitude: Double) -> Coordinate {
        let dLat = transformLatitude(x: longitude - 105.0, y: latitude - 35.0)
        let dLon = transformLongitude(x: longitude - 105.0, y: latitude - 35.0)
        let radLat = latitude / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1.0 - krasovskyEccentricitySquared * magic * magic
        let sqrtMagic = magic.squareRoot()
        let adjustedLat = (dLat * 180.0) / ((krasovskySemiMajorAxis * (1.0 - krasovskyEccentricitySquared)) / (magic * sqrtMagic) * .pi)
        let adjustedLon = (dLon * 180.0) / (krasovskySemiMajorAxis / sqrtMagic * cos(radLat) * .pi)
        return Coordinate(latitude: adjustedLat, longitude: adjustedLon)
    }

    private static func transformLatitude(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * abs(x).squareRoot()
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLongitude(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * abs(x).squareRoot()
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}
