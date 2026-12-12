import CryptoKit
import Darwin
import ImageIO
import SwiftUI

/// Pure, testable China Zero-VPN host classification & media proxy URL policy.
nonisolated enum LiveChinaImageProxyPolicy {
    static let chinaNativeFastSuffixes: [String] = [
        "amap.com",
        "autonavi.com",
        "xhscdn.com",
        "xiaohongshu.com",
        "qpic.cn",
        "gtimg.cn",
        "alicdn.com",
        "bdstatic.com",
        "meituan.net",
        "dpfile.com",
    ]

    static let typicallyBlockedInChinaSuffixes: [String] = [
        "googleusercontent.com",
        "ggpht.com",
        "places.googleapis.com",
        "maps.googleapis.com",
        "cdninstagram.com",
        "fbcdn.net",
        "twimg.com",
        "wikimedia.org",
        "pinimg.com",
        "tiktokcdn.com",
        "tiktokcdn-us.com",
    ]

    static let googlePhotoHostSuffixes: [String] = [
        "googleusercontent.com",
        "ggpht.com",
        "places.googleapis.com",
        "maps.googleapis.com",
    ]

    private static let blockedTLDs: Set<String> = [
        "localhost", "local", "internal", "lan", "home", "test", "invalid",
    ]

    static func normalizedHost(_ url: URL) -> String? {
        guard let raw = url.host?.lowercased(), !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func hostMatches(_ host: String, suffixes: [String]) -> Bool {
        suffixes.contains { suffix in
            host == suffix || host.hasSuffix("." + suffix)
        }
    }

    static func isChinaNativeFastHost(_ url: URL) -> Bool {
        guard let host = normalizedHost(url) else { return false }
        return hostMatches(host, suffixes: chinaNativeFastSuffixes)
    }

    static func isTypicallyBlockedInMainlandChina(_ url: URL) -> Bool {
        guard let host = normalizedHost(url) else { return false }
        return hostMatches(host, suffixes: typicallyBlockedInChinaSuffixes)
    }

    static func isGooglePhotoHost(_ url: URL) -> Bool {
        guard let host = normalizedHost(url) else { return false }
        return hostMatches(host, suffixes: googlePhotoHostSuffixes)
    }

    static func isRailwayPhotoProxyPath(_ url: URL) -> Bool {
        url.path.lowercased().split(separator: "/") == ["v0", "places", "photo"]
    }

    static func isRailwayMediaProxyPath(_ url: URL) -> Bool {
        url.path.lowercased().split(separator: "/") == ["v0", "places", "media"]
    }

    static func isOwnAPIOrigin(_ url: URL, apiBaseURL: String?) -> Bool {
        guard let apiBaseURL,
              let base = URL(string: apiBaseURL),
              let baseScheme = base.scheme?.lowercased(),
              let baseHost = normalizedHost(base),
              let targetScheme = url.scheme?.lowercased(),
              let targetHost = normalizedHost(url),
              url.user == nil, url.password == nil else { return false }
        let basePort = base.port ?? (baseScheme == "https" ? 443 : 80)
        let targetPort = url.port ?? (targetScheme == "https" ? 443 : 80)
        return baseScheme == targetScheme && baseHost == targetHost && basePort == targetPort
    }

    /// Extracts the inner `url` query parameter from a `/v0/places/media?url=...` proxy URL.
    static func unwrappedMediaProxyTarget(from url: URL) -> URL? {
        guard isRailwayMediaProxyPath(url),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let raw = items.first(where: { $0.name == "url" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    /// True if `url` is a Google photo host, a `/v0/places/photo` proxy URL, or a `/v0/places/media`
    /// proxy URL wrapping a Google host (or missing/malformed target). Used by Apple MapKit G6 gates.
    static func isGoogleOrGoogleWrappedProxyURL(_ url: URL) -> Bool {
        if isGooglePhotoHost(url) || isRailwayPhotoProxyPath(url) {
            return true
        }
        if isRailwayMediaProxyPath(url) {
            guard let target = unwrappedMediaProxyTarget(from: url) else { return true }
            if isGooglePhotoHost(target) || isRailwayPhotoProxyPath(target) || isRailwayMediaProxyPath(target) {
                return true
            }
            if let host = normalizedHost(target) {
                let labels = host.split(separator: ".")
                if labels.contains("google")
                    || labels.contains("googleapis")
                    || labels.contains("googleusercontent")
                    || labels.contains("gstatic")
                    || labels.contains("ggpht")
                    || host == "goo.gl" || host.hasSuffix(".goo.gl")
                    || host == "g.co" || host.hasSuffix(".g.co") {
                    return true
                }
            }
        }
        return false
    }

    /// Validates that `url` is a public external HTTPS URL safe to forward to `/v0/places/media?url=...`.
    static func isEligibleForMediaProxy(_ url: URL, apiBaseURL: String?) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = normalizedHost(url) else { return false }
        // Never double-proxy our own API origin or existing proxy paths.
        if isOwnAPIOrigin(url, apiBaseURL: apiBaseURL)
            || isRailwayPhotoProxyPath(url)
            || isRailwayMediaProxyPath(url) {
            return false
        }
        let labels = host.split(separator: ".")
        var ipv4 = in_addr()
        guard labels.count >= 2,
              !host.contains(":"),
              !host.contains("["),
              host.withCString({ inet_aton($0, &ipv4) }) == 0,
              !blockedTLDs.contains(String(labels.last ?? "")) else {
            return false
        }
        return true
    }

    /// Builds `<apiBaseURL>/v0/places/media?url=<encoded>` for eligible public HTTPS image URLs.
    static func mediaProxyURL(
        for targetURL: URL,
        apiBaseURL: String?
    ) -> URL? {
        guard let apiBaseURL = apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiBaseURL.isEmpty,
              isEligibleForMediaProxy(targetURL, apiBaseURL: apiBaseURL),
              var components = URLComponents(string: apiBaseURL) else { return nil }
        components.path = "/v0/places/media"
        components.queryItems = [URLQueryItem(name: "url", value: targetURL.absoluteString)]
        return components.url
    }
}

/// Session-scoped 5-minute failover cooldown tracker for Mainland China blocked hosts.
/// When a blocked-host direct fetch times out/fails, subsequent blocked-host URLs skip
/// the 2.5s direct wait and route straight to Railway `/v0/places/media` for 5 minutes.
nonisolated final class LiveChinaProxyFailoverState: @unchecked Sendable {
    static let cooldownDuration: TimeInterval = 300

    private let lock = NSLock()
    private var _preferMediaProxyUntil: Date?

    var preferMediaProxyUntil: Date? {
        lock.lock()
        defer { lock.unlock() }
        return _preferMediaProxyUntil
    }

    func shouldPreferProxyImmediately(for url: URL, now: Date = Date()) -> Bool {
        guard LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url) else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let until = _preferMediaProxyUntil else { return false }
        if until > now { return true }
        _preferMediaProxyUntil = nil
        return false
    }

    func recordDirectFailure(for url: URL, now: Date = Date()) {
        guard LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url) else { return }
        lock.lock()
        _preferMediaProxyUntil = now.addingTimeInterval(Self.cooldownDuration)
        lock.unlock()
    }

    func recordDirectSuccess(for url: URL) {
        guard LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url) else { return }
        lock.lock()
        _preferMediaProxyUntil = nil
        lock.unlock()
    }

    func reset() {
        lock.lock()
        _preferMediaProxyUntil = nil
        lock.unlock()
    }
}

/// Persistent on-disk image cache (`Caches/SavvyImageCache/<sha256>`) with ~120 MB LRU cap
/// and `isExcludedFromBackup = true` so loaded photos survive app restarts & VPN-off switches at 0ms.
/// Explicitly `nonisolated` so `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` never runs disk I/O
/// or LRU directory scans on `@MainActor`.
nonisolated final class SavvyPersistentDiskImageCache: @unchecked Sendable {
    static let defaultMaxBytes = 120 * 1_024 * 1_024
    static let maxSingleFileBytes = 8 * 1_024 * 1_024

    let directoryURL: URL
    let maxBytes: Int
    private let queue = DispatchQueue(label: "com.savvy.diskImageCache", qos: .utility)

    init(directoryURL: URL? = nil, maxBytes: Int = SavvyPersistentDiskImageCache.defaultMaxBytes) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.directoryURL = caches.appendingPathComponent("SavvyImageCache", isDirectory: true)
        }
        self.maxBytes = max(1_024, maxBytes)
        let dir = self.directoryURL
        queue.async {
            Self.ensureDirectory(dir)
        }
    }

    static func sha256Hex(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func fileURL(forKey key: String) -> URL {
        directoryURL.appendingPathComponent(Self.sha256Hex(for: key), isDirectory: false)
    }

    func data(forKey key: String) -> Data? {
        queue.sync {
            readLocked(forKey: key)
        }
    }

    /// Reads cached bytes asynchronously on the background `.utility` queue (never blocks `@MainActor`).
    func loadData(forKey key: String) async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.readLocked(forKey: key))
            }
        }
    }

    func store(_ data: Data, forKey key: String) {
        guard !data.isEmpty, data.count <= Self.maxSingleFileBytes else { return }
        queue.sync {
            writeLocked(data, forKey: key)
        }
    }

    /// Persists bytes and runs LRU eviction asynchronously on the background `.utility` queue
    /// so atomic writes and full-directory scans never hitch `@MainActor` frames.
    func storeAsync(_ data: Data, forKey key: String) {
        guard !data.isEmpty, data.count <= Self.maxSingleFileBytes else { return }
        queue.async {
            self.writeLocked(data, forKey: key)
        }
    }

    func removeAll() {
        queue.sync {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else { return }
            for item in items {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func readLocked(forKey key: String) -> Data? {
        let target = fileURL(forKey: key)
        guard let data = try? Data(contentsOf: target), !data.isEmpty else { return nil }
        // Touch mtime for LRU ordering
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        return data
    }

    private func writeLocked(_ data: Data, forKey key: String) {
        Self.ensureDirectory(directoryURL)
        var target = fileURL(forKey: key)
        do {
            try data.write(to: target, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
            evictIfNeededLocked()
        } catch {
            // Best-effort disk cache; memory cache still serves current session.
        }
    }

    private func evictIfNeededLocked() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return
        }
        struct FileEntry {
            let url: URL
            let size: Int
            let modifiedAt: Date
        }
        var total = 0
        var entries: [FileEntry] = []
        entries.reserveCapacity(urls.count)
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let size = vals.fileSize ?? 0
            let mod = vals.contentModificationDate ?? .distantPast
            total += size
            entries.append(FileEntry(url: url, size: size, modifiedAt: mod))
        }
        guard total > maxBytes else { return }
        let targetBytes = Int(Double(maxBytes) * 0.85)
        for entry in entries.sorted(by: { $0.modifiedAt < $1.modifiedAt }) {
            guard total > targetBytes else { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private static func ensureDirectory(_ url: URL) {
        var dir = url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
    }
}

/// Bounded in-memory cache for bundled and local-file `UIImage` assets so SwiftUI `body`
/// never synchronously re-decodes PNG/JPEG files on every layout or scroll evaluation.
@MainActor
enum SavvyLocalImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1_024 * 1_024
        return cache
    }()

    static func bundledImage(
        named filename: String,
        subdirectory: String? = "BundledVenuePhotos",
        bundle: Bundle = .main
    ) -> UIImage? {
        let key = "bundle:\(subdirectory ?? ""):\(filename)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let resolvedURL: URL? = {
            if let url = bundle.url(forResource: filename, withExtension: nil, subdirectory: subdirectory) {
                return url
            }
            let stem = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            guard !ext.isEmpty else { return nil }
            return bundle.url(forResource: stem, withExtension: ext)
        }()
        guard let url = resolvedURL,
              let image = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        store(image, forKey: key)
        return image
    }

    /// Immutable bundled file URL lookup (zero stat calls after first load).
    static func immutableFileImage(at url: URL) -> UIImage? {
        guard url.isFileURL else { return nil }
        let key = "immutable:\(url.path)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        store(image, forKey: key)
        return image
    }

    /// Mutable user-owned file URL lookup (invalidates automatically if mtime/size changes).
    static func mutableFileImage(at url: URL) -> UIImage? {
        guard url.isFileURL else { return nil }
        let path = url.path
        let stamp: String = {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let modDate = attrs[.modificationDate] as? Date else {
                return ""
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return "#\(Int64(modDate.timeIntervalSince1970)):\(size)"
        }()
        let key = "mutable:\(path)\(stamp)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let image = UIImage(contentsOfFile: path) else { return nil }
        store(image, forKey: key)
        return image
    }

    private static func store(_ image: UIImage, forKey key: NSString) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: key, cost: max(1, cost))
    }
}

/// Drop-in replacement for `AsyncImage` that keeps decoded images in an
/// in-memory `NSCache` + persistent disk cache (`Caches/SavvyImageCache`) with
/// automatic Mainland China zero-VPN failover via authenticated Railway `/v0/places/media`.
struct CachedAsyncImage<Content: View>: View {
    private let url: URL?
    private let content: (AsyncImagePhase) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: AsyncImagePhase
    @State private var loadedURL: URL?

    init(
        url: URL?,
        @ViewBuilder content: @escaping (AsyncImagePhase) -> Content
    ) {
        self.url = url
        self.content = content
        if let url, let cached = CachedImageStore.shared.image(for: url) {
            _phase = State(initialValue: .success(Image(uiImage: cached)))
            _loadedURL = State(initialValue: url)
        } else {
            _phase = State(initialValue: .empty)
            _loadedURL = State(initialValue: nil)
        }
    }

    var body: some View {
        content(displayPhase)
            .task(id: url) {
                await load()
            }
    }

    /// Drop a previous URL's decoded image the moment this view is asked to
    /// paint a different URL, while serving warm memory-cache hits synchronously
    /// on frame 0 so LazyVGrid scroll-in and cell reuse never flicker.
    private var displayPhase: AsyncImagePhase {
        let resolved = CachedAsyncImageDisplay.phase(
            requestedURL: url,
            loadedURL: loadedURL,
            loadedPhase: phase
        )
        if case .empty = resolved,
           let url,
           let cached = CachedImageStore.shared.image(for: url) {
            return .success(Image(uiImage: cached))
        }
        return resolved
    }

    private func load() async {
        guard let url else {
            loadedURL = nil
            phase = .empty
            return
        }

        if let cached = CachedImageStore.shared.image(for: url) {
            if loadedURL != url {
                loadedURL = url
                phase = .success(Image(uiImage: cached))
            } else if case .success = phase {
                return
            } else {
                phase = .success(Image(uiImage: cached))
            }
            return
        }

        loadedURL = url
        phase = .empty

        do {
            let image = try await CachedImageStore.shared.loadImage(for: url)
            guard !Task.isCancelled else { return }
            loadedURL = url
            if reduceMotion {
                phase = .success(Image(uiImage: image))
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    phase = .success(Image(uiImage: image))
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            loadedURL = url
            phase = .failure(error)
        }
    }
}

enum CachedAsyncImageDisplay {
    static func phase(
        requestedURL: URL?,
        loadedURL: URL?,
        loadedPhase: AsyncImagePhase
    ) -> AsyncImagePhase {
        requestedURL == loadedURL ? loadedPhase : .empty
    }
}

/// Shared image cache backed by an in-memory `NSCache` + persistent SHA-256 disk cache
/// (`Caches/SavvyImageCache`) with smart Mainland China zero-VPN failover to Railway `/v0/places/media`.
final class CachedImageStore {
    static let shared = CachedImageStore()

    private static let blockedHostDirectTimeout: TimeInterval = 2.5
    private static let standardDirectTimeout: TimeInterval = 6.0
    private static let proxyFetchTimeout: TimeInterval = 10.0
    private static let maximumDownloadBytes = 8 * 1_024 * 1_024

    private let memoryCache = NSCache<NSURL, UIImage>()
    let diskCache = SavvyPersistentDiskImageCache()
    let failoverState = LiveChinaProxyFailoverState()
    private let session: URLSession
    private let sensitiveSession: URLSession

    private init() {
        memoryCache.countLimit = 240
        memoryCache.totalCostLimit = 64 * 1_024 * 1_024
        session = URLSession(configuration: .default)
        let sensitiveConfiguration = URLSessionConfiguration.ephemeral
        sensitiveConfiguration.urlCache = nil
        sensitiveConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sensitiveSession = URLSession(configuration: sensitiveConfiguration)
    }

    func image(for url: URL) -> UIImage? {
        let cacheURL = GooglePlacesPhotoURL.persistableURL(url)
        guard !GooglePlacesPhotoURL.isGooglePlacesPhotoURL(cacheURL) || GoogleMapsPlatformAvailability.isAllowed() else { return nil }
        return memoryCache.object(forKey: cacheURL as NSURL)
    }

    /// Seed a decoded fixture so harness / view tests can render a Google
    /// thumb without hitting Places. Does not change persist policy.
    func store(_ image: UIImage, for url: URL) {
        memoryCache.setObject(image, forKey: GooglePlacesPhotoURL.persistableURL(url) as NSURL)
    }

    /// Reads an image from the persistent disk cache off `@MainActor` and warms memory cache.
    func cachedDiskImageAsync(for url: URL) async -> UIImage? {
        let cacheURL = GooglePlacesPhotoURL.persistableURL(url)
        if let mem = memoryCache.object(forKey: cacheURL as NSURL) { return mem }
        guard let image = await loadAndDecodeFromDisk(forKey: cacheURL.absoluteString) else { return nil }
        storeInMemory(image, for: cacheURL)
        return image
    }

    /// Reads an image from the persistent disk cache and warms memory cache (synchronous convenience).
    func cachedDiskImage(for url: URL) -> UIImage? {
        let cacheURL = GooglePlacesPhotoURL.persistableURL(url)
        if let mem = memoryCache.object(forKey: cacheURL as NSURL) { return mem }
        guard let data = diskCache.data(forKey: cacheURL.absoluteString),
              let image = Self.decodeImage(from: data) else { return nil }
        storeInMemory(image, for: cacheURL)
        return image
    }

    /// Persists validated image bytes to disk asynchronously (off `@MainActor`) and decoded UIImage to memory.
    func persistImage(_ image: UIImage, rawData: Data, for url: URL) {
        let cacheURL = GooglePlacesPhotoURL.persistableURL(url)
        storeInMemory(image, for: cacheURL)
        if !GooglePlacesPhotoURL.isGooglePlacesPhotoURL(cacheURL) {
            diskCache.storeAsync(rawData, forKey: cacheURL.absoluteString)
        }
    }

    private func loadAndDecodeFromDisk(forKey key: String) async -> UIImage? {
        let cache = diskCache
        return await Task.detached(priority: .utility) {
            guard let data = await cache.loadData(forKey: key) else { return nil }
            return Self.decodeImage(from: data)
        }.value
    }

    func loadImage(for url: URL) async throws -> UIImage {
        let cacheURL = GooglePlacesPhotoURL.persistableURL(url)
        let isGooglePlacesPhoto = GooglePlacesPhotoURL.isGooglePlacesPhotoURL(cacheURL)
        if isGooglePlacesPhoto && !GoogleMapsPlatformAvailability.isAllowed() {
            throw URLError(.networkConnectionLost)
        }
        if let cached = memoryCache.object(forKey: cacheURL as NSURL) { return cached }

        // 1. Persistent disk cache check off @MainActor (zero main-thread I/O or decode hitch)
        if !isGooglePlacesPhoto,
           let diskImage = await loadAndDecodeFromDisk(forKey: cacheURL.absoluteString) {
            storeInMemory(diskImage, for: cacheURL)
            return diskImage
        }

        let apiBaseURL = SAVEProductionConfig.resolvedAPIBaseURL()

        // 2. Own Railway API origin (`/v0/places/photo` or `/v0/places/media`): fetch directly with auth, NEVER re-proxy
        if LiveChinaImageProxyPolicy.isOwnAPIOrigin(cacheURL, apiBaseURL: apiBaseURL),
           LiveChinaImageProxyPolicy.isRailwayPhotoProxyPath(cacheURL) || LiveChinaImageProxyPolicy.isRailwayMediaProxyPath(cacheURL) {
            let (image, data) = try await fetchAuthenticatedRailwayImage(from: cacheURL)
            persistImage(image, rawData: data, for: cacheURL)
            return image
        }

        // 3. Google Places ref URLs (`places.googleapis.com` / `maps.googleapis.com`):
        //    route directly to authenticated Railway `/v0/places/photo?ref=...` first (zero 60s GFW hang).
        if isGooglePlacesPhoto,
           let railwayPhotoURL = Self.googlePlaceRefProxyURL(for: cacheURL, apiBaseURL: apiBaseURL) {
            if let (image, _) = try? await fetchAuthenticatedRailwayImage(from: railwayPhotoURL) {
                if !GoogleMapsPlatformAvailability.isAllowed() {
                    throw URLError(.networkConnectionLost)
                }
                storeInMemory(image, for: cacheURL)
                return image
            }
        }

        // 4. China-native fast hosts (AMap / XHS / WeChat / Meituan): always direct fetch.
        if LiveChinaImageProxyPolicy.isChinaNativeFastHost(cacheURL) {
            let (image, data) = try await fetchDirectImage(
                for: cacheURL,
                isGooglePlacesPhoto: false,
                timeout: Self.standardDirectTimeout
            )
            persistImage(image, rawData: data, for: cacheURL)
            return image
        }

        // 5. Typically blocked hosts in Mainland China (Instagram, Facebook, Google lh3, Wikimedia, Twitter, Pinterest, TikTok):
        //    skip direct wait during active 5-min cooldown, else try fast 2.5s direct fetch then trip cooldown & proxy!
        if LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(cacheURL) {
            if failoverState.shouldPreferProxyImmediately(for: cacheURL),
               let proxyURL = LiveChinaImageProxyPolicy.mediaProxyURL(for: cacheURL, apiBaseURL: apiBaseURL) {
                let (image, data) = try await fetchAuthenticatedRailwayImage(from: proxyURL)
                if isGooglePlacesPhoto && !GoogleMapsPlatformAvailability.isAllowed() {
                    throw URLError(.networkConnectionLost)
                }
                persistImage(image, rawData: data, for: cacheURL)
                return image
            }

            do {
                let (image, data) = try await fetchDirectImage(
                    for: cacheURL,
                    isGooglePlacesPhoto: isGooglePlacesPhoto,
                    timeout: Self.blockedHostDirectTimeout
                )
                failoverState.recordDirectSuccess(for: cacheURL)
                persistImage(image, rawData: data, for: cacheURL)
                return image
            } catch {
                guard !Task.isCancelled else { throw error }
                failoverState.recordDirectFailure(for: cacheURL)
                if let proxyURL = LiveChinaImageProxyPolicy.mediaProxyURL(for: cacheURL, apiBaseURL: apiBaseURL) {
                    let (image, data) = try await fetchAuthenticatedRailwayImage(from: proxyURL)
                    if isGooglePlacesPhoto && !GoogleMapsPlatformAvailability.isAllowed() {
                        throw URLError(.networkConnectionLost)
                    }
                    persistImage(image, rawData: data, for: cacheURL)
                    return image
                }
                throw error
            }
        }

        // 6. All other external HTTPS URLs: direct fetch first, retry once via Railway `/v0/places/media` on failure.
        do {
            let (image, data) = try await fetchDirectImage(
                for: cacheURL,
                isGooglePlacesPhoto: isGooglePlacesPhoto,
                timeout: Self.standardDirectTimeout
            )
            persistImage(image, rawData: data, for: cacheURL)
            return image
        } catch {
            guard !Task.isCancelled else { throw error }
            if let proxyURL = LiveChinaImageProxyPolicy.mediaProxyURL(for: cacheURL, apiBaseURL: apiBaseURL) {
                let (image, data) = try await fetchAuthenticatedRailwayImage(from: proxyURL)
                persistImage(image, rawData: data, for: cacheURL)
                return image
            }
            throw error
        }
    }

    private func fetchDirectImage(
        for cacheURL: URL,
        isGooglePlacesPhoto: Bool,
        timeout: TimeInterval
    ) async throws -> (UIImage, Data) {
        guard var request = GooglePlacesService.shared.authorizedPhotoRequest(for: cacheURL) else {
            throw URLError(.userAuthenticationRequired)
        }
        request.timeoutInterval = timeout
        request.cachePolicy = isGooglePlacesPhoto ? .reloadIgnoringLocalCacheData : .returnCacheDataElseLoad
        let requestSession = isGooglePlacesPhoto ? sensitiveSession : session
        let (data, response) = try await requestSession.data(for: request)
        if isGooglePlacesPhoto && !GoogleMapsPlatformAvailability.isAllowed() {
            throw URLError(.networkConnectionLost)
        }
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard data.count <= Self.maximumDownloadBytes,
              let image = await Task.detached(priority: .utility, operation: { Self.decodeImage(from: data) }).value else {
            throw URLError(.cannotDecodeContentData)
        }
        return (image, data)
    }

    private func fetchAuthenticatedRailwayImage(from proxyURL: URL) async throws -> (UIImage, Data) {
        guard let headers = await Self.railwayAuthHeaders() else {
            throw URLError(.userAuthenticationRequired)
        }
        var request = URLRequest(url: proxyURL)
        request.httpMethod = "GET"
        request.timeoutInterval = Self.proxyFetchTimeout
        request.cachePolicy = .returnCacheDataElseLoad
        request.setValue("image/avif,image/webp,image/jpeg,image/png,image/*;q=0.8", forHTTPHeaderField: "Accept")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard data.count <= Self.maximumDownloadBytes,
              let image = await Task.detached(priority: .utility, operation: { Self.decodeImage(from: data) }).value else {
            throw URLError(.cannotDecodeContentData)
        }
        return (image, data)
    }

    @MainActor
    private static func railwayAuthHeaders() async -> [String: String]? {
        if let token = try? await PrivyAuthService.shared.accessToken(),
           !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ["Authorization": "Bearer \(token)"]
        }
        if let guest = PrivyAuthService.shared.demoGuestToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !guest.isEmpty {
            return ["X-SAVE-Guest-Token": guest]
        }
        return nil
    }

    private static func googlePlaceRefProxyURL(for url: URL, apiBaseURL: String?) -> URL? {
        guard let apiBaseURL = apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiBaseURL.isEmpty,
              let host = LiveChinaImageProxyPolicy.normalizedHost(url),
              url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil else { return nil }
        let ref: String?
        if host == "places.googleapis.com" {
            let path = url.path
            if path.hasPrefix("/v1/"), path.hasSuffix("/media") {
                let start = path.index(path.startIndex, offsetBy: 4)
                let end = path.index(path.endIndex, offsetBy: -6)
                ref = start < end ? String(path[start..<end]) : nil
            } else {
                ref = nil
            }
        } else if host == "maps.googleapis.com",
                  url.path == "/maps/api/place/photo",
                  let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "photo_reference" || $0.name == "photoreference" })?.value,
                  !raw.isEmpty {
            ref = "legacy:\(raw)"
        } else {
            ref = nil
        }
        guard let validRef = ref,
              var components = URLComponents(string: apiBaseURL) else { return nil }
        components.path = "/v0/places/photo"
        components.queryItems = [
            URLQueryItem(name: "ref", value: validRef),
            URLQueryItem(name: "maxWidth", value: "800")
        ]
        return components.url
    }

    private func storeInMemory(_ image: UIImage, for cacheURL: URL) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        memoryCache.setObject(image, forKey: cacheURL as NSURL, cost: cost)
    }

    private nonisolated static func decodeImage(from data: Data) -> UIImage? {
        guard !data.isEmpty else { return nil }
        if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
           let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: 1_280
           ] as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}
