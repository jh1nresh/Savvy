import Foundation

/// Normalized raw input captured from an iOS Action Extension `NSExtensionContext`.
nonisolated struct QuickSaveCapturedInput: Equatable, Sendable {
    var urlString: String?
    var title: String?
    var text: String?
    var ocrLines: [String]

    init(
        urlString: String? = nil,
        title: String? = nil,
        text: String? = nil,
        ocrLines: [String] = []
    ) {
        self.urlString = urlString
        self.title = title
        self.text = text
        self.ocrLines = ocrLines
    }
}

/// Wire-compatible source-only candidate written into `pending-review-candidates.json`
/// for automatic drain by `PendingPlaceImportService` + `MapViewModel` when Savvy opens.
/// Never auto-confirms a Map Stamp (`isSourceOnly` is always `true`).
nonisolated struct QuickSaveQueueItem: Codable, Equatable, Sendable {
    var ownerSubject: String?
    var candidateName: String
    var address: String
    var category: String
    var sourceURL: String?
    var sourceText: String?
    var evidence: [String]
    var confidence: Double
    var missingInfo: [String]
    var savedAt: Date
    var isSourceOnly: Bool
    var reviewState: String
}

nonisolated enum QuickSaveError: Error, Equatable, Sendable {
    case emptyContent
    case sessionChanged
    case storageUnavailable
    case corruptedQueue
    case coordinationFailed
    case writeFailed
}

nonisolated enum QuickSaveActionQueue {
    static let maxTitleLength = 120
    static let maxTextLength = 8_000
    static let maxOCRLines = 80

    private static let trailingUnconditionalProsePunctuation = CharacterSet(
        charactersIn: ".,;:!?\"'」』】）》〉。，、；：！？"
    )
    private static let balancedClosingDelimiters: [(open: Character, close: Character)] = [
        ("(", ")"),
        ("[", "]"),
        ("{", "}"),
        ("<", ">"),
    ]

    /// Validates an explicit `http`/`https` URL string with a dotted host and no embedded credentials.
    /// Explicit attachment URLs keep meaningful trailing characters (such as Wikipedia parentheses);
    /// set `trimTrailingProsePunctuation` only when extracting a URL embedded in freeform prose.
    static func normalizedHTTPURL(
        from raw: String?,
        trimTrailingProsePunctuation: Bool = false
    ) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        if trimTrailingProsePunctuation {
            value = strippingTrailingProsePunctuation(from: value)
        }
        guard !value.isEmpty,
              value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil else {
            return nil
        }
        let hostLabels = host.split(separator: ".", omittingEmptySubsequences: true)
        guard hostLabels.count >= 2 else { return nil }
        components.scheme = scheme
        components.host = host
        return components.url?.absoluteString
    }

    private static func strippingTrailingProsePunctuation(from raw: String) -> String {
        var value = raw
        while let lastChar = value.last {
            if let pair = balancedClosingDelimiters.first(where: { $0.close == lastChar }) {
                let openCount = value.filter { $0 == pair.open }.count
                let closeCount = value.filter { $0 == pair.close }.count
                if closeCount > openCount {
                    value.removeLast()
                    continue
                }
                break
            }
            if lastChar.unicodeScalars.allSatisfy({ trailingUnconditionalProsePunctuation.contains($0) }) {
                value.removeLast()
                continue
            }
            break
        }
        return value
    }

    /// Extracts the first explicit `http://` or `https://` URL from mixed share text.
    /// Rejects bare-domain false positives (e.g. `Mr.Li`, `best.bar`) and non-HTTP schemes.
    static func firstHTTPURL(in rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let nsText = trimmed as NSString
        let range = NSRange(location: 0, length: nsText.length)
        for match in detector.matches(in: trimmed, options: [], range: range) {
            guard match.range.location != NSNotFound,
                  match.range.location + match.range.length <= nsText.length else {
                continue
            }
            let matched = nsText.substring(with: match.range)
            let lower = matched.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
                continue
            }
            if let normalized = normalizedHTTPURL(from: matched, trimTrailingProsePunctuation: true) {
                return normalized
            }
        }
        return nil
    }

    /// Builds a source-only `QuickSaveQueueItem` suitable for `pending-review-candidates.json`.
    static func buildItem(
        from input: QuickSaveCapturedInput,
        ownerSubject: String?,
        now: Date = Date()
    ) throws -> QuickSaveQueueItem {
        let cleanedText = bounded(cleaned(input.text), limit: maxTextLength)
        let cleanedTitle = bounded(cleaned(input.title), limit: maxTitleLength)
        let cleanedOCRLines = deduplicatedOCRLines(input.ocrLines)

        let resolvedURL = normalizedHTTPURL(from: input.urlString)
            ?? cleanedText.flatMap(firstHTTPURL(in:))

        let combinedSourceText: String? = {
            var parts: [String] = []
            if let cleanedText, !cleanedText.isEmpty, cleanedText != resolvedURL {
                parts.append(cleanedText)
            }
            if !cleanedOCRLines.isEmpty {
                let ocrJoined = cleanedOCRLines.joined(separator: "\n")
                if !parts.contains(ocrJoined) {
                    parts.append(ocrJoined)
                }
            }
            let joined = parts.joined(separator: "\n")
            return bounded(cleaned(joined), limit: maxTextLength)
        }()

        let isScreenshotCapture = resolvedURL == nil && !cleanedOCRLines.isEmpty

        guard resolvedURL != nil || combinedSourceText != nil || cleanedTitle != nil else {
            throw QuickSaveError.emptyContent
        }

        let displayName = resolvedDisplayName(
            title: cleanedTitle,
            urlString: resolvedURL,
            text: combinedSourceText
        )

        let evidenceLine = isScreenshotCapture
            ? "Quick-saved screenshot from iOS Share Action; semantic analysis pending"
            : "Quick-saved from iOS Share Action; semantic analysis pending"

        return QuickSaveQueueItem(
            ownerSubject: ownerSubject?.isEmpty == true ? nil : ownerSubject,
            candidateName: displayName,
            address: "",
            category: "other",
            sourceURL: resolvedURL,
            sourceText: combinedSourceText ?? cleanedTitle,
            evidence: [evidenceLine],
            confidence: 0,
            missingInfo: ["Analysis pending", "User confirmation"],
            savedAt: now,
            isSourceOnly: true,
            reviewState: isScreenshotCapture ? "screenshot_source_only" : "analysis_pending"
        )
    }

    /// Losslessly appends `item` to an existing `pending-review-candidates.json` payload
    /// without decoding/re-encoding existing rows (preserving every key written by
    /// `SAVEShareExtension` or the main app). Fails closed on corrupt/non-array JSON.
    static func appending(_ item: QuickSaveQueueItem, to existingData: Data?) throws -> Data {
        let encoder = JSONEncoder()
        let itemData = try encoder.encode(item)
        guard let itemObject = try JSONSerialization.jsonObject(with: itemData) as? [String: Any] else {
            throw QuickSaveError.writeFailed
        }

        var rows: [[String: Any]]
        if let existingData, !existingData.isEmpty {
            let existingObject: Any
            do {
                existingObject = try JSONSerialization.jsonObject(with: existingData)
            } catch {
                throw QuickSaveError.corruptedQueue
            }
            guard let existingRows = existingObject as? [[String: Any]] else {
                throw QuickSaveError.corruptedQueue
            }
            rows = existingRows
        } else {
            rows = []
        }

        rows.append(itemObject)
        do {
            return try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        } catch {
            throw QuickSaveError.writeFailed
        }
    }

    /// Coordinates an atomic append into `fileURL`, re-validating session ownership inside
    /// the `NSFileCoordinator` write block to prevent account-switch races.
    static func enqueue(
        _ item: QuickSaveQueueItem,
        to fileURL: URL,
        fileManager: FileManager = .default,
        validateSession: () throws -> Void
    ) throws {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            throw QuickSaveError.storageUnavailable
        }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var innerError: Error?

        coordinator.coordinate(writingItemAt: fileURL, options: [], error: &coordinationError) { coordinatedURL in
            do {
                try validateSession()
            } catch let quickError as QuickSaveError {
                innerError = quickError
                return
            } catch {
                innerError = QuickSaveError.sessionChanged
                return
            }
            do {
                let existingData = fileManager.fileExists(atPath: coordinatedURL.path)
                    ? try Data(contentsOf: coordinatedURL)
                    : nil
                let nextData = try appending(item, to: existingData)
                try nextData.write(to: coordinatedURL, options: [.atomic])
            } catch let quickError as QuickSaveError {
                innerError = quickError
            } catch {
                innerError = QuickSaveError.writeFailed
            }
        }

        if let innerError {
            throw innerError
        }
        if coordinationError != nil {
            throw QuickSaveError.coordinationFailed
        }
    }

    static func pendingReviewQueueURL(fileManager: FileManager = .default) -> URL? {
        fileManager
            .containerURL(forSecurityApplicationGroupIdentifier: SAVEProductionConfig.appGroupSuiteName)?
            .appendingPathComponent(SAVEProductionConfig.pendingReviewCandidatesFileName)
    }

    // MARK: - Helpers

    private static func cleaned(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func bounded(_ raw: String?, limit: Int) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.count <= limit { return raw }
        return String(raw.prefix(limit))
    }

    private static func deduplicatedOCRLines(_ rawLines: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawLines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if seen.insert(line).inserted {
                result.append(line)
                if result.count >= maxOCRLines { break }
            }
        }
        return result
    }

    private static func resolvedDisplayName(
        title: String?,
        urlString: String?,
        text: String?
    ) -> String {
        if let title, !title.isEmpty, normalizedHTTPURL(from: title) == nil {
            return title
        }
        if let urlString,
           let host = URLComponents(string: urlString)?.host?.lowercased(),
           !host.isEmpty {
            let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if !cleanHost.isEmpty {
                return cleanHost
            }
        }
        if let firstLine = text?
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return bounded(firstLine, limit: maxTitleLength) ?? "Source clue"
        }
        return "Source clue"
    }
}
