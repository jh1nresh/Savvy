import AVFoundation
import Foundation
import UniformTypeIdentifiers
import Vision

/// Only the user-supplied local file is decoded. A shared web link takes a
/// separate path and cannot be passed to AVFoundation here.
nonisolated enum SocialMovieAnalysis {
    static let maxBytes = 96 * 1024 * 1024
    static let maxSeconds = 90.0
    static let maxFrames = 8

    enum Failure: Error {
        case unsupported, tooLong, tooLarge, unreadable
    }

    struct Frame: Sendable {
        let seconds: Double
        let lines: [String]
    }

    struct Detection {
        let seconds: Double
        let place: SocialOCRCandidateResult
    }

    /// The provider's file is valid only inside its completion handler.
    /// Lifetime ownership also covers late results after cancellation/timeout.
    final class TemporaryMovie: Sendable {
        let url: URL

        init(copying source: URL) throws {
            guard source.isFileURL, (source.host ?? "").isEmpty || source.host == "localhost",
                  ["mp4", "mov", "m4v"].contains(source.pathExtension.lowercased()) else { throw Failure.unsupported }
            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size >= 12 else { throw Failure.unreadable }
            guard size <= maxBytes else { throw Failure.tooLarge }
            // Reject playlists, HTML and renamed non-movies before decoding.
            let handle = try FileHandle(forReadingFrom: source)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 12) ?? Data()
            let atom = String(decoding: header.dropFirst(4).prefix(4), as: UTF8.self)
            guard ["ftyp", "moov", "mdat", "wide", "free"].contains(atom) else { throw Failure.unsupported }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(source.pathExtension)
            do {
                try FileManager.default.copyItem(at: source, to: target)
                let copy = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                guard copy.isRegularFile == true, copy.isSymbolicLink != true, copy.fileSize == size else {
                    throw Failure.unreadable
                }
            } catch {
                try? FileManager.default.removeItem(at: target)
                throw error
            }
            url = target
        }

        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @MainActor
    static func load(_ provider: NSItemProvider) async throws -> TemporaryMovie {
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true })
        else { throw Failure.unsupported }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? Failure.unreadable)
                    return
                }
                continuation.resume(with: Result { try TemporaryMovie(copying: url) })
            }
        }
    }

    static func sampleTimes(duration: Double) throws -> [Double] {
        guard duration.isFinite, duration > 0 else { throw Failure.unreadable }
        guard duration <= maxSeconds else { throw Failure.tooLong }
        let count = min(maxFrames, Int(ceil(duration)))
        if count == 1 { return [duration / 2] }
        // Include brief title and end cards even in longer clips.
        let inset = min(0.75, duration / Double(count) / 2)
        let stride = (duration - inset * 2) / Double(count - 1)
        return (0..<count).map { inset + Double($0) * stride }
    }

    static func frames(in movie: TemporaryMovie) async throws -> [Frame] {
        defer { withExtendedLifetime(movie) {} }
        try Task.checkCancellation()
        let asset = AVURLAsset(url: movie.url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let seconds = try await asset.load(.duration).seconds
        let times = try sampleTimes(duration: seconds)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let size = try await track.load(.naturalSize)
        guard size.width > 0, size.height > 0, max(size.width, size.height) <= 4096,
              size.width * size.height <= 4096 * 2304 else { throw Failure.unsupported }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1440, height: 1440)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.12, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        var result: [Frame] = []
        for time in times {
            try Task.checkCancellation()
            let target = CMTime(seconds: time, preferredTimescale: 600)
            guard let sample = try? await generator.image(at: target),
                  (0...seconds).contains(sample.actualTime.seconds) else { continue }
            try Task.checkCancellation()
            // Do not retain decoded images or mix evidence from successive scenes.
            if let lines = autoreleasepool(invoking: { recognize(sample.image) }) {
                result.append(Frame(seconds: sample.actualTime.seconds, lines: lines))
            }
        }
        try Task.checkCancellation()
        guard !result.isEmpty else { throw Failure.unreadable }
        return result
    }

    static func recognize(_ image: CGImage) -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "ja-JP", "ko-KR", "en-US"]
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return (request.results ?? []).prefix(80).compactMap { $0.topCandidates(1).first?.string }
        } catch { return nil }
    }

    @MainActor
    static func candidates(in frames: [Frame]) -> [Detection] {
        func key(_ text: String) -> String {
            SocialOCRCandidateHeuristics.strippingInvisibleFormatters(text)
                .precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
        }
        func merged(_ target: SocialOCRCandidateResult, with source: SocialOCRCandidateResult) -> SocialOCRCandidateResult {
            var combined = target
            if source.hasDiningEvidence { combined.hasDiningEvidence = true }
            for line in source.supportingLines where !combined.supportingLines.contains(line) {
                combined.supportingLines.append(line)
            }
            return combined
        }
        var results: [Detection] = []
        for frame in frames.prefix(maxFrames) {
            for match in SocialOCRCandidateHeuristics.editableVisualCandidates(from: frame.lines) {
                let sameName = results.indices.filter { key(results[$0].place.name) == key(match.name) }
                if !sameName.isEmpty {
                    if match.address.isEmpty {
                        if sameName.count == 1 {
                            let existing = results[sameName[0]]
                            results[sameName[0]] = Detection(seconds: existing.seconds, place: merged(existing.place, with: match))
                        }
                        continue
                    }
                    if let exact = sameName.first(where: { key(results[$0].place.address) == key(match.address) }) {
                        let existing = results[exact]
                        results[exact] = Detection(seconds: existing.seconds, place: merged(existing.place, with: match))
                        continue
                    }
                    if let index = sameName.first(where: { results[$0].place.address.isEmpty }) {
                        results[index] = Detection(seconds: frame.seconds, place: merged(match, with: results[index].place))
                        continue
                    }
                }
                if results.count < 10 { results.append(Detection(seconds: frame.seconds, place: match)) }
            }
        }
        return results
    }
}
