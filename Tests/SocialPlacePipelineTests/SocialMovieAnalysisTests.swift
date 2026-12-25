import AVFoundation
import UIKit
import XCTest
@testable import SAVE

@MainActor
final class SocialMovieAnalysisTests: XCTestCase {
    typealias Movie = SocialMovieAnalysis

    func testSamplingCoversBothEndsAndRejectsUnboundedDurations() throws {
        for duration in [0.05, 0.9, 1, 1.5, 12, 26.496, 89.99, 90] {
            let times = try Movie.sampleTimes(duration: duration)
            XCTAssertTrue((1...8).contains(times.count))
            XCTAssertEqual(times, Array(Set(times)).sorted())
            XCTAssertTrue(times.allSatisfy { 0 < $0 && $0 < duration })
            XCTAssertLessThanOrEqual(try XCTUnwrap(times.first), 0.75)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(times.last), duration - 0.751)
        }
        for duration in [-1.0, 0, 90.1, .nan, .infinity] {
            XCTAssertThrowsError(try Movie.sampleTimes(duration: duration))
        }
    }

    func testMultipleVenuesDoNotInheritAnotherScenesStreet() {
        let street = "台北市中正區忠孝東路二段27號"
        let branch = "台北市信義區市府路45號"
        let hits = Movie.candidates(in: [
            .init(seconds: 0, lines: ["MUST VISIT", "查看所有留宫", "View Profile", "Restaurant"]),
            .init(seconds: 2, lines: ["興波咖啡"]),
            .init(seconds: 4, lines: ["台北市大安區和平東路三段60號"]),
            .init(seconds: 5, lines: ["興波咖啡", street]),
            .init(seconds: 6, lines: ["興波咖啡", street]),
            .init(seconds: 7, lines: ["興波咖啡", branch]),
            .init(seconds: 8, lines: ["興波咖啡"]),
            .init(seconds: 9, lines: ["這次來到「螺螄福 雙連店」，試了螺螄粉。"])
        ])
        XCTAssertEqual(hits.map(\.place.name), ["興波咖啡", "興波咖啡", "螺螄福 雙連店"])
        XCTAssertEqual(hits.map(\.place.address), [street, branch, ""])
        XCTAssertEqual(hits.map(\.seconds), [5, 7, 9])
    }

    func testRepeatedLandmarkAndUnknownFrames() {
        let noName = Movie.Frame(seconds: 1, lines: ["MICHELIN GUIDE", "NT$800", "新增留言"])
        XCTAssertTrue(Movie.candidates(in: [noName, noName]).isEmpty)
        let last = Movie.Frame(seconds: 8, lines: ["台北 101"])
        XCTAssertEqual(Movie.candidates(in: [noName, last, .init(seconds: 10, lines: ["台北101"])]).count, 1)
    }

    func testCompressedCaptionRequiresSameFrameCorroboration() {
        let title = "Dining at the world-famous Din Tai Fung, inside Taipei 101."
        let hit = Movie.Frame(seconds: 4, lines: [title, "#dintaifung #taipei101"])
        let branch = Movie.Frame(seconds: 8, lines: ["｜詹記麻辣火鍋一敦南店|", "#美食＃詹記#麻辣火鍋＃火鍋"])
        XCTAssertEqual(Movie.candidates(in: [hit, branch]).map(\.place.name), ["Din Tai Fung", "詹記麻辣火鍋 敦南店"])
        XCTAssertTrue(Movie.candidates(in: [
            .init(seconds: 1, lines: [title, "#dintaifung101"]),
            .init(seconds: 2, lines: ["#dintaifung"]),
            .init(seconds: 3, lines: ["MICHELIN GUIDE", "Restaurant", "View Profile", "MUST VISIT"])
        ]).isEmpty)
    }

    func testDiningSubtitleIsNotAnotherVenueAndCannotBorrowAnotherFramesTag() {
        for (line, name, tag) in [("Dining at Maple Bakery.", "Maple Bakery", "#maplebakery"),
                                  ("Breakfast at Blue Bottle Coffee.", "Blue Bottle Coffee", "#bluebottlecoffee")] {
            let hits = Movie.candidates(in: [.init(seconds: 2, lines: [line, tag])])
            XCTAssertEqual(hits.map(\.place.name), [name])
            XCTAssertTrue(Movie.candidates(in: [
                .init(seconds: 0, lines: [line]), .init(seconds: 1, lines: [tag])
            ]).isEmpty)
        }
    }

    func testReviewCategoryStaysWithTheNamedVenue() throws {
        for name in ["永和世界豆漿大王", "星野拉面", "劉家牛肉麵"] {
            let place = try XCTUnwrap(SocialOCRCandidateHeuristics.editableVisualCandidates(from: [name]).first)
            XCTAssertEqual(place.reviewCategory(fallback: "attraction"), "food")
        }
        let hits = Movie.candidates(in: [
            .init(seconds: 0, lines: ["Dining at Din Tai Fung.", "#dintaifung", "台北 101"]),
            .init(seconds: 1, lines: ["來到「螺螄福 雙連店」，點了螺螄粉。", "半岛酒店"])
        ])
        for (name, fallback, expected) in [
            ("Din Tai Fung", "attraction", "food"), ("螺螄福 雙連店", "attraction", "food"),
            ("台北 101", "food", "attraction"), ("半岛酒店", "stay", "stay")
        ] {
            let match = try XCTUnwrap(hits.first { $0.place.name == name })
            XCTAssertEqual(match.place.reviewCategory(fallback: fallback), expected)
        }
    }

    func testAdjacentAndCoverDescriptorsDeriveCategoryWithoutLeakingAcrossVenues() throws {
        let descriptorCases: [(lines: [String], name: String, descriptor: String, expectedCategory: String)] = [
            (["TULA", "Restaurant"], "TULA", "Restaurant", "food"),
            (["Restaurant", "TULA"], "TULA", "Restaurant", "food"),
            (["TULA", "Bistro"], "TULA", "Bistro", "food"),
            (["TULA", "Tula Basque"], "TULA", "Tula Basque", "food"),
            (["FUGLEN", "SPECIALTY COFFEE"], "FUGLEN", "SPECIALTY COFFEE", "cafe"),
            (["ONIBUS", "Cafe & Roastery"], "ONIBUS", "Cafe & Roastery", "cafe"),
            (["SPEAKEASY", "Cocktail Bar"], "SPEAKEASY", "Cocktail Bar", "bar"),
            (["RAON", "Hotel"], "RAON", "Hotel", "stay"),
            (["TULA", "Museum"], "TULA", "Museum", "attraction"),
            (["MUST VISIT", "Din Tai Fung", "101 Taipei", "Michelin Star Restaurant"], "Din Tai Fung", "Michelin Star Restaurant", "food"),
            (["📍TULA", "TULA", "Restaurant"], "TULA", "Restaurant", "food")
        ]
        for entry in descriptorCases {
            let place = try XCTUnwrap(
                SocialOCRCandidateHeuristics.editableVisualCandidates(from: entry.lines).first,
                "Expected candidate for \(entry.lines)"
            )
            XCTAssertEqual(place.name, entry.name)
            XCTAssertTrue(place.categoryContext.contains(entry.descriptor), "\(entry.lines) -> \(place.categoryContext)")
            XCTAssertEqual(place.reviewCategory(fallback: "attraction"), entry.expectedCategory, "\(entry.lines)")
        }

        // Scoped evidence invariant: a descriptor for one venue must never leak onto another venue in the same frame.
        let multi = SocialOCRCandidateHeuristics.editableVisualCandidates(from: ["TULA", "Restaurant", "台北 101", "半島酒店"])
        XCTAssertEqual(multi.map(\.name), ["TULA", "台北 101", "半島酒店"])
        XCTAssertEqual(multi[0].reviewCategory(fallback: "attraction"), "food")
        XCTAssertFalse(multi[1].categoryContext.contains("Restaurant"))
        XCTAssertEqual(multi[1].reviewCategory(fallback: "food"), "attraction")
        XCTAssertFalse(multi[2].categoryContext.contains("Restaurant"))
        XCTAssertEqual(multi[2].reviewCategory(fallback: "stay"), "stay")

        // Multi-frame invariant: merging an address frame with a descriptor frame preserves both in either order.
        let street = "台北市信義區市府路45號"
        for frames in [
            [Movie.Frame(seconds: 1, lines: ["TULA", "Restaurant"]), Movie.Frame(seconds: 4, lines: ["TULA", street])],
            [Movie.Frame(seconds: 1, lines: ["TULA", street]), Movie.Frame(seconds: 4, lines: ["TULA", "Restaurant"])]
        ] {
            let hits = Movie.candidates(in: frames)
            XCTAssertEqual(hits.map(\.place.name), ["TULA"])
            XCTAssertEqual(hits.map(\.place.address), [street])
            XCTAssertEqual(hits.first?.place.reviewCategory(fallback: "attraction"), "food")
        }
    }

    func testTitleAndStreetMustBeAdjacentWithoutSocialControls() {
        let street = "台北市信義區市府路45號"
        let us = "6640 Washington St, Yountville, CA 94599"
        for (name, address) in [("The French Laundry", us), ("陳記蚵仔麵線", street), ("Sushi Saito", street)] {
            let hits = SocialOCRCandidateHeuristics.editableVisualCandidates(from: [name, address])
            XCTAssertEqual(hits.map(\.name), [name])
            XCTAssertEqual(hits.map(\.address), [address])
        }
        for pair in [[street, us], ["Sushi Saito", "Follow", street], ["查看所有留言", street],
                     ["View Profile", us], ["Recommended For You", us], ["Weekly Special", us],
                     ["MENU", "Coffee & Brunch"], ["MUST VISIT", "Coffee & Brunch"]] {
            XCTAssertTrue(SocialOCRCandidateHeuristics.editableVisualCandidates(from: pair).isEmpty, "\(pair)")
        }
    }

    func testMixedListKeepsEachStreetAndDiningCaptionInOrder() {
        let first = "6640 Washington St, Yountville, CA 94599"
        let second = "123 Main Street, New York, NY 10001"
        let tw = "台北市信義區市府路45號"
        let cases = [("The French Laundry", first, "Blue Bottle Coffee", second),
                     ("興波咖啡", "台北市中正區忠孝東路二段27號", "Sushi Saito", tw)]
        for (a, aStreet, b, bStreet) in cases {
            let hits = SocialOCRCandidateHeuristics.editableVisualCandidates(from: [a, aStreet, b, bStreet])
            XCTAssertEqual(hits.map(\.name), [a, b])
            XCTAssertEqual(hits.map(\.address), [aStreet, bStreet])
        }
        let hits = SocialOCRCandidateHeuristics.editableVisualCandidates(from:
            ["TULA", "Coffee & Brunch", "Blue Bottle Coffee", "TULA", tw])
        XCTAssertEqual(hits.map(\.name), ["TULA", "Blue Bottle Coffee"])
        XCTAssertEqual(hits.first?.address, tw)
        XCTAssertEqual(hits.first?.reviewCategory(fallback: "attraction"), "food")
    }

    func testLabeledAndPlainAddressesAgreeWithoutCombiningDifferentBranches() {
        let a = "台北市中正區忠孝東路二段27號", b = "台北市信義區市府路45號"
        let us = "123 Main Street, New York, NY 10001"
        for (name, street) in [("興波咖啡", a), ("Sushi Saito", b), ("Blue Bottle Coffee", us)] {
            for prefix in ["📍 ", "地址：", "營業地址｜", "📌 地址：", "• ", "营业地址: "] {
                let hits = SocialOCRCandidateHeuristics.editableVisualCandidates(from:
                    [name, prefix + street, name, street])
                XCTAssertEqual(hits.map(\.name), [name], "\(prefix)\(street)")
                XCTAssertEqual(hits.map(\.address), [street])
            }
        }
        let two = Movie.candidates(in: [.init(seconds: 1, lines:
            ["興波咖啡", "地址：" + a, "興波咖啡", "📍 " + b])])
        XCTAssertEqual(two.map(\.place.address), [a, b])
    }

    func testSharedImageFallbackPreservesExplicitHotelsAndPairedBrands() {
        for pair in [["箱根ゲストハウス", "温泉まで徒歩5分"], ["부산 호텔 라온", "해운대 근처"],
                     ["TULA", "Tula Basque"], ["TULA", "Coffee & Brunch"], ["高雄洲際酒店", "早餐吃到下午 2:30"]] {
            XCTAssertEqual(SocialOCRCandidateHeuristics.editableVisualCandidates(from: pair).map(\.name), [pair[0]])
        }
        for pair in [["View Profile", "Restaurant"], ["MUST VISIT", "Coffee"], ["登入", "OXCUR"]] {
            XCTAssertTrue(SocialOCRCandidateHeuristics.editableVisualCandidates(from: pair).isEmpty)
        }
    }

    // Exercise the real decoder and item provider with a generated
    // silent two-scene movie. No social media, network or test login needed.
    func testLocalFileIncludesAnEndCardMissingFromItsFirstFrame() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("end-card.mp4")
        try await writeEndCard(source)
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: source))
        let movie = try await Movie.load(provider)
        XCTAssertNotEqual(movie.url, source)
        let frames = try await Movie.frames(in: movie)
        XCTAssertGreaterThanOrEqual(frames.count, 2)
        XCTAssertTrue(Movie.candidates(in: [try XCTUnwrap(frames.first)]).isEmpty)
        let hits = Movie.candidates(in: frames)
        XCTAssertEqual(hits.map(\.place.name), ["Maple Bakery"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(hits.first?.seconds), 1)
    }

    private func writeEndCard(_ target: URL) async throws {
        let width = 720, height = 360
        let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
            ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        for i in 0..<8 {
            while !input.isReadyForMoreMediaData && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(15))
            }
            guard input.isReadyForMoreMediaData else { throw Movie.Failure.unreadable }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            let pixel = try XCTUnwrap(buffer)
            try drawTitleCard(pixel, text: i >= 4 ? "Maple Bakery" : "")
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: 4)))
        }
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private func drawTitleCard(_ pixel: CVPixelBuffer, text: String) throws {
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel)
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format))
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        (text as NSString).draw(at: CGPoint(x: 95, y: 135), withAttributes: [
            .font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.black
        ])
    }

    func testRejectsURLPlaylistSymlinkAndOversizeBeforeDecoding() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("not-a-movie.mp4")
        let link = dir.appendingPathComponent("link.mov")
        let web = try XCTUnwrap(URL(string: "https://example.com/movie.mov"))
        XCTAssertThrowsError(try Movie.TemporaryMovie(copying: web))
        try Data("#EXTM3U\nhttps://example.com/video.ts".utf8).write(to: url)
        XCTAssertThrowsError(try Movie.TemporaryMovie(copying: url))
        try Data("0000ftypqt  ".utf8).write(to: url)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try Movie.TemporaryMovie(copying: link))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(Movie.maxBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try Movie.TemporaryMovie(copying: url))
    }

    func testCorruptMovieAndCancellationProduceNoCandidatesAndReleaseCopy() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("broken.mp4")
        try Data("0000ftypinvalid".utf8).write(to: source)
        var copy: Movie.TemporaryMovie? = try .init(copying: source)
        let url = try XCTUnwrap(copy?.url)
        XCTAssertNotEqual(url, source)
        do {
            _ = try await Movie.frames(in: XCTUnwrap(copy))
            XCTFail("Corrupt movie decoded")
        } catch {}
        let canceled = Task { @MainActor in try await Movie.frames(in: XCTUnwrap(copy)) }
        canceled.cancel()
        do {
            _ = try await canceled.value
            XCTFail("Canceled extraction succeeded")
        } catch is CancellationError {}
        copy = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }
}
