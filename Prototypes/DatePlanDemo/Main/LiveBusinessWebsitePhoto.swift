#if SAVVY_MAIN_APP
import Combine
import Darwin
import ImageIO
import LinkPresentation
import UIKit
import UniformTypeIdentifiers

@MainActor
protocol LiveBusinessWebsitePhotoReading {
    func imageData(for website: URL) async throws -> Data?
    func cancel()
}

/// Ephemeral official-website preview only. The caller must supply a matched MKMapItem.url.
@MainActor
final class LiveBusinessWebsitePhotoModel: ObservableObject {
    nonisolated static let maximumImageBytes = 8 * 1_024 * 1_024
    nonisolated static let maximumImageDimension = 1_600
    enum State: Equatable { case idle, loading, loaded, missing, rejected, failed }
    @Published private(set) var image: UIImage?
    @Published private(set) var sourceURL: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var state: State = .idle
    private let readerFactory: @MainActor () -> any LiveBusinessWebsitePhotoReading
    private let sessionIsCurrent: @MainActor (String, Int) -> Bool
    private let timeoutNanoseconds: UInt64
    private var reader: (any LiveBusinessWebsitePhotoReading)?
    private var revision = 0

    convenience init() {
        self.init(sessionIsCurrent: { owner, generation in
            let auth = PrivyAuthService.shared
            guard case .authenticated(let current) = auth.authState else { return false }
            return current == owner && auth.sessionGeneration == generation
        })
    }

    convenience init(sessionIsCurrent: @escaping @MainActor (String, Int) -> Bool) {
        self.init(readerFactory: { LiveLinkPresentationPhotoReader() }, sessionIsCurrent: sessionIsCurrent)
    }

    init(readerFactory: @escaping @MainActor () -> any LiveBusinessWebsitePhotoReading,
         sessionIsCurrent: @escaping @MainActor (String, Int) -> Bool,
         timeoutNanoseconds: UInt64 = 8_000_000_000) {
        self.readerFactory = readerFactory
        self.sessionIsCurrent = sessionIsCurrent
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    func load(website: URL?, ownerSubject: String, generation: Int) async {
        guard !Task.isCancelled else { return }
        cancel()
        guard sessionIsCurrent(ownerSubject, generation) else { return }
        guard let website else { state = .missing; return }
        guard let accepted = Self.acceptedWebsite(website) else { state = .rejected; return }
        let ticket = revision
        let currentReader = readerFactory()
        reader = currentReader; isLoading = true; state = .loading
        let deadline = Task { @MainActor [weak self, timeoutNanoseconds] in
            do { try await Task.sleep(nanoseconds: timeoutNanoseconds) } catch { return }
            guard let self, self.revision == ticket else { return }
            self.cancel(); self.state = .failed
        }
        defer { deadline.cancel() }
        do {
            let data = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await currentReader.imageData(for: accepted)
            } onCancel: {
                Task { @MainActor [weak self] in
                    if self?.revision == ticket { self?.cancel() }
                }
            }
            guard ticket == revision else { return }
            guard !Task.isCancelled, sessionIsCurrent(ownerSubject, generation) else { cancel(); return }
            reader = nil; isLoading = false
            guard let data else { state = .missing; return }
            guard data.count <= Self.maximumImageBytes,
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: Self.maximumImageDimension,
                    kCGImageSourceShouldCacheImmediately: false
                  ] as CFDictionary) else { state = .failed; return }
            image = UIImage(cgImage: thumbnail); sourceURL = accepted; state = .loaded
        } catch {
            guard ticket == revision else { return }
            guard sessionIsCurrent(ownerSubject, generation) else { cancel(); return }
            reader = nil; isLoading = false
            state = error is CancellationError || Task.isCancelled ? .idle : .failed
        }
    }

    /// The owning view calls this on disappearance as well as explicit cancellation.
    func cancel() {
        revision &+= 1
        reader?.cancel(); reader = nil
        image = nil; sourceURL = nil; isLoading = false; state = .idle
    }

    nonisolated static func acceptedWebsite(_ url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let rawHost = url.host?.lowercased() else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let labels = host.split(separator: ".")
        var ipv4 = in_addr()
        guard labels.count >= 2, !host.contains(":"), !host.contains("["),
              host.withCString({ inet_aton($0, &ipv4) }) == 0,
              !["localhost", "local", "internal", "lan", "home", "test", "invalid"].contains(String(labels.last ?? "")) else { return nil }
        let excluded = ["google.com", "google.cn", "googleapis.com", "googleusercontent.com", "maps.apple.com",
                        "amap.com", "gaode.com", "baidu.com", "facebook.com", "fb.com", "fb.me", "instagram.com",
                        "threads.net", "x.com", "twitter.com", "xiaohongshu.com", "xhslink.com", "dianping.com",
                        "douyin.com", "tiktok.com", "weibo.com", "weixin.qq.com", "youtube.com", "youtu.be"]
        guard !excluded.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              !labels.contains(where: { ["google", "tripadvisor", "booking", "airbnb"].contains(String($0)) }) else { return nil }
        return url
    }
}

/// Callback metadata never crosses actors. Only image bytes/errors and Sendable Progress do.
@MainActor
private final class LiveLinkPresentationPhotoReader: LiveBusinessWebsitePhotoReading {
    private var provider: LPMetadataProvider?
    private var progress: Progress?
    private var continuation: CheckedContinuation<Data?, Error>?
    private var token: UUID?

    func imageData(for website: URL) async throws -> Data? {
        cancel()
        let ticket = UUID()
        token = ticket
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let provider = LPMetadataProvider()
            provider.timeout = 8
            self.provider = provider
            provider.startFetchingMetadata(for: website) { @Sendable [weak self] metadata, error in
                guard let self else { return }
                if let error {
                    Task { @MainActor in self.finish(ticket, .failure(error)) }
                    return
                }
                guard let metadata,
                      LiveBusinessWebsitePhotoModel.acceptedWebsite(metadata.url ?? website) != nil,
                      let imageProvider = metadata.imageProvider,
                      let type = imageProvider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
                    Task { @MainActor in self.finish(ticket, .success(nil)) }
                    return
                }
                // Read the provider's temporary file inside its callback, with a hard byte cap.
                let progress = imageProvider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable [weak self] file, error in
                    guard let self else { return }
                    let result: Result<Data?, Error> = Result {
                        if let error { throw error }
                        guard let file else { return nil }
                        let limit = LiveBusinessWebsitePhotoModel.maximumImageBytes
                        if let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
                            throw CocoaError(.fileReadTooLarge)
                        }
                        let handle = try FileHandle(forReadingFrom: file)
                        defer { try? handle.close() }
                        let data = try handle.read(upToCount: limit + 1) ?? Data()
                        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
                        return data
                    }
                    Task { @MainActor in
                        self.finish(ticket, result)
                    }
                }
                Task { @MainActor in
                    guard self.token == ticket else { progress.cancel(); return }
                    self.progress = progress
                }
            }
        }
    }

    func cancel() {
        token = nil
        let pending = continuation; continuation = nil
        provider?.cancel(); provider = nil
        progress?.cancel(); progress = nil
        pending?.resume(throwing: CancellationError())
    }

    private func finish(_ ticket: UUID, _ result: Result<Data?, Error>) {
        guard token == ticket else { return }
        token = nil
        let pending = continuation; continuation = nil
        provider = nil; progress = nil
        pending?.resume(with: result)
    }
}

/// Free platform-provided link preview, held in memory only. Never writes Place
/// metadata and never falls back to the publisher's avatar/icon provider.
@MainActor
final class LiveSocialPreviewStore {
    static let shared = LiveSocialPreviewStore()
    private final class Entry: NSObject {
        let image: UIImage
        let expiry = Date().addingTimeInterval(900)
        init(_ image: UIImage) { self.image = image }
    }
    private let cache = NSCache<NSString, Entry>()
    private var active = 0
    init() { cache.countLimit = 64; cache.totalCostLimit = 24 * 1_024 * 1_024 }

    private final class Selection: NSObject {
        let id: String; let image: UIImage
        let expiry = Date().addingTimeInterval(900)
        init(_ id: String, _ image: UIImage) { self.id = id; self.image = image }
    }
    private let selections = NSCache<NSString, Selection>()
    private var selecting = Set<String>()

    // Saved and detail share the chosen post, including a second-choice image
    // when the first source is unavailable. Only decoded images enter this cache.
    func selection(for originals: [LiveReviewedOriginal],
                   fetch: ((LiveSourcePostURL) async -> UIImage?)? = nil) async -> (id: String, image: UIImage)? {
        let candidates = originals.filter { $0.isVisible() }
        guard !candidates.isEmpty else { return nil }
        let key = candidates.map { $0.place.provider + ":" + $0.place.providerPlaceID + ":" + $0.id }.joined(separator: "|")
        let deadline = Date().addingTimeInterval(35)
        while selecting.contains(key) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
            guard Date() < deadline else { return nil }
        }
        guard !Task.isCancelled else { return nil }
        if let hit = selections.object(forKey: key as NSString), hit.expiry > Date(),
           candidates.contains(where: { $0.id == hit.id && $0.isVisible() }) { return (hit.id, hit.image) }
        selecting.insert(key)
        defer { selecting.remove(key) }
        for original in candidates {
            guard !Task.isCancelled else { return nil }
            guard original.isVisible() else { continue }
            let image: UIImage?
            if let fetch { image = await fetch(original.source) }
            else { image = await self.image(for: original.source) }
            guard !Task.isCancelled else { return nil }
            if let image, original.isVisible() {
                selections.countLimit = 24; selections.totalCostLimit = 12 * 1_024 * 1_024
                selections.setObject(Selection(original.id, image), forKey: key as NSString,
                    cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
                return (original.id, image)
            }
        }
        return nil
    }

    nonisolated static func samePost(_ received: URL?, as requested: LiveSourcePostURL) -> Bool {
        guard let received, var parts = URLComponents(url: received, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil else { return false }
        // Instagram's metadata may add the author's username to the same post.
        if ["instagram.com", "www.instagram.com"].contains(parts.host?.lowercased() ?? "") {
            let segments = parts.path.split(separator: "/")
            if segments.count == 3, ["p", "reel"].contains(String(segments[1])),
               segments[0].range(of: #"^[A-Za-z0-9._]+$"#, options: .regularExpression) != nil {
                parts.path = "/\(segments[1])/\(segments[2])"
            }
        }
        switch parts.host?.lowercased() {
        case "instagram.com", "www.instagram.com": parts.host = "www.instagram.com"
        case "threads.com", "www.threads.com", "threads.net", "www.threads.net": parts.host = "www.threads.net"
        default: return false
        }
        parts.query = nil; parts.fragment = nil
        parts.path = "/" + parts.path.split(separator: "/").joined(separator: "/")
        return parts.url == requested.canonicalURL
    }

    nonisolated private static let metaTagRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]{0,32768}>"#,
        options: .caseInsensitive
    )
    nonisolated private static let metaAttrRegex = try! NSRegularExpression(
        pattern: #"\b(property|content)\s*=\s*(["'])(.*?)\2"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    nonisolated private static let htmlEntityRegex = try! NSRegularExpression(
        pattern: #"&(amp|quot|apos|lt|gt|#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7});"#
    )
    nonisolated private static let namedEntities: [String: String] = [
        "amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">"
    ]

    nonisolated static func previewURL(html: String, source: LiveSourcePostURL) -> URL? {
        guard html.utf8.count <= 1_500_000 else { return nil }
        let tags = Self.metaTagRegex
        let attributes = Self.metaAttrRegex
        func unescape(_ value: String) -> String {
            let entities = Self.htmlEntityRegex
            let result = NSMutableString(string: value)
            for match in entities.matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed() {
                guard let range = Range(match.range(at: 1), in: value) else { continue }
                let entity = String(value[range])
                if let replacement = Self.namedEntities[entity] { result.replaceCharacters(in: match.range, with: replacement) }
                else {
                    let hexadecimal = entity.lowercased().hasPrefix("#x")
                    let digits = entity.dropFirst(hexadecimal ? 2 : 1)
                    if let number = UInt32(digits, radix: hexadecimal ? 16 : 10), number >= 32,
                       let scalar = UnicodeScalar(number) {
                        result.replaceCharacters(in: match.range, with: String(scalar))
                    }
                }
            }
            return result as String
        }
        // Only actual head metadata; comments/scripts can contain unrelated examples.
        let cleaned = html.replacingOccurrences(of: #"(?is)<!--.*?-->|<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>"#,
                                                with: "", options: .regularExpression)
        guard let headRange = cleaned.range(of: #"(?is)<head\b[^>]*>.*?</head\s*>"#, options: .regularExpression) else { return nil }
        let head = String(cleaned[headRange])
        var originals: [URL] = []
        var pictures: [URL] = []
        for match in tags.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            guard let range = Range(match.range, in: head) else { continue }
            let tag = String(head[range]); var values: [String: String] = [:]
            for attribute in attributes.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
                guard let key = Range(attribute.range(at: 1), in: tag),
                      let value = Range(attribute.range(at: 3), in: tag) else { continue }
                values[String(tag[key]).lowercased()] = unescape(String(tag[value]))
            }
            if values["property"] == "og:url" {
                guard let raw = values["content"], let url = URL(string: raw), samePost(url, as: source) else { return nil }
                originals.append(url)
            }
            if values["property"] == "og:image", let raw = values["content"], raw.utf8.count <= 8192,
               let url = URL(string: raw) { pictures.append(url) }
        }
        guard !originals.isEmpty else { return nil }
        return pictures.first(where: LiveSocialPreviewRedirectPolicy.isAllowedCDNImageURL)
    }

    func image(for source: LiveSourcePostURL) async -> UIImage? {
        guard LiveSourcePostURL.parse(source.originalURL) == source else { return nil }
        let key = source.canonicalURL.absoluteString as NSString
        if let hit = cache.object(forKey: key), hit.expiry > Date() { return hit.image }
        // Persistent SHA-256 disk cache hit off @MainActor: instant across app restarts & Mainland China VPN-off switches.
        if let diskImage = await CachedImageStore.shared.cachedDiskImageAsync(for: source.canonicalURL) {
            let cost = (diskImage.cgImage?.bytesPerRow ?? 0) * (diskImage.cgImage?.height ?? 0)
            cache.setObject(Entry(diskImage), forKey: key, cost: cost)
            return diskImage
        }
        let deadline = Date().addingTimeInterval(12)
        while active >= 4 {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return nil }
            guard Date() < deadline else { return nil }
        }
        guard !Task.isCancelled else { return nil }
        if let hit = cache.object(forKey: key), hit.expiry > Date() { return hit.image }
        active += 1
        defer { active -= 1 }
        let reader = LiveSocialPreviewReader()
        do {
            let bytes = try await withTaskCancellationHandler {
                try await reader.read(source)
            } onCancel: { Task { @MainActor in reader.cancel() } }
            guard !Task.isCancelled, let bytes,
                  let result = await Task.detached(priority: .utility, operation: { () -> UIImage? in
                      guard let cg = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                            let image = CGImageSourceCreateThumbnailAtIndex(cg, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 960] as CFDictionary) else { return nil }
                      return UIImage(cgImage: image)
                  }).value else { return nil }
            let cost = (result.cgImage?.bytesPerRow ?? 0) * (result.cgImage?.height ?? 0)
            cache.setObject(Entry(result), forKey: key, cost: cost)
            CachedImageStore.shared.persistImage(result, rawData: bytes, for: source.canonicalURL)
            return result
        } catch { return nil }
    }
}

/// Pure SSRF-safe redirect & final-URL policy for public social post previews.
/// Allows up to 3 validated HTTPS canonical redirects (e.g. `threads.net` ↔ `threads.com`,
/// `instagram.com` → `www.instagram.com`, or CDN edge redirects) while strictly blocking
/// private IPs, non-HTTPS schemes, credentials, custom ports, login pages, and cross-host SSRF.
enum LiveSocialPreviewRedirectPolicy {
    nonisolated static let maxRedirects = 3

    nonisolated static func isPublicHTTPSHost(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil,
              let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let labels = host.split(separator: ".")
        var ipv4 = in_addr()
        guard labels.count >= 2, !host.contains(":"), !host.contains("["),
              host.withCString({ inet_aton($0, &ipv4) }) == 0,
              !["localhost", "local", "internal", "lan", "home", "test", "invalid"]
                .contains(String(labels.last ?? "")) else { return false }
        return true
    }

    nonisolated static func isAllowedCDNImageURL(_ url: URL) -> Bool {
        guard isPublicHTTPSHost(url), let host = url.host?.lowercased() else { return false }
        return host.hasSuffix(".cdninstagram.com") || host.hasSuffix(".fbcdn.net")
    }

    nonisolated static func validatedRedirectTarget(
        _ target: URL?,
        redirectCount: Int,
        for source: LiveSourcePostURL,
        image: Bool
    ) -> URL? {
        guard redirectCount < maxRedirects, let target, isPublicHTTPSHost(target) else { return nil }
        return isValidFinalURL(target, for: source, image: image) ? target : nil
    }

    nonisolated static func isValidFinalURL(
        _ finalURL: URL?,
        for source: LiveSourcePostURL,
        image: Bool
    ) -> Bool {
        guard let finalURL, isPublicHTTPSHost(finalURL) else { return false }
        if image { return isAllowedCDNImageURL(finalURL) }
        return LiveSocialPreviewStore.samePost(finalURL, as: source)
    }
}

@MainActor
private final class LiveSocialPreviewReader {
    private static let previewURLCache = URLCache(
        memoryCapacity: 8 * 1_024 * 1_024,
        diskCapacity: 32 * 1_024 * 1_024,
        diskPath: "savvy-social-preview-cache"
    )
    private var session: URLSession?

    func read(_ source: LiveSourcePostURL) async throws -> Data? {
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = Self.previewURLCache
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 3.5
        configuration.timeoutIntervalForResource = 5.0
        let session = URLSession(configuration: configuration)
        self.session = session
        defer { session.invalidateAndCancel(); self.session = nil }
        let html = try await LiveSocialPreviewTransport.data(source.originalURL, source: source, session: session,
            maximum: 1_500_000, image: false)
        guard let text = String(data: html, encoding: .utf8),
              let image = LiveSocialPreviewStore.previewURL(html: text, source: source) else { return nil }
        try Task.checkCancellation()
        return try await LiveSocialPreviewTransport.data(image, source: source, session: session,
            maximum: 8 * 1_024 * 1_024, image: true)
    }
    func cancel() { session?.invalidateAndCancel(); session = nil }
}

/// Public originals and their declared CDN image only. No cookies, credentials,
/// private API, or login bypass; follows up to 3 validated HTTPS canonical redirects.
private final class LiveSocialPreviewTransport: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let source: LiveSourcePostURL
    private let image: Bool
    private let lock = NSLock()
    private var redirectCount = 0

    init(source: LiveSourcePostURL, image: Bool) {
        self.source = source
        self.image = image
    }

    @concurrent nonisolated static func data(
        _ url: URL,
        source: LiveSourcePostURL,
        session: URLSession,
        maximum: Int,
        image: Bool
    ) async throws -> Data {
        var request = URLRequest(url: url); request.httpShouldHandleCookies = false
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue(image ? "image/*" : "text/html", forHTTPHeaderField: "Accept")
        let delegate = LiveSocialPreviewTransport(source: source, image: image)
        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              LiveSocialPreviewRedirectPolicy.isValidFinalURL(http.url, for: source, image: image),
              http.expectedContentLength <= maximum,
              image ? http.mimeType?.hasPrefix("image/") == true : http.mimeType == "text/html" else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximum else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        lock.lock()
        let currentCount = redirectCount
        let target = LiveSocialPreviewRedirectPolicy.validatedRedirectTarget(
            request.url,
            redirectCount: currentCount,
            for: source,
            image: image
        )
        if target != nil { redirectCount = currentCount + 1 }
        lock.unlock()

        guard let target else {
            completionHandler(nil)
            return
        }
        var sanitized = URLRequest(url: target)
        sanitized.httpShouldHandleCookies = false
        sanitized.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        sanitized.setValue(image ? "image/*" : "text/html", forHTTPHeaderField: "Accept")
        completionHandler(sanitized)
    }
}
#endif
