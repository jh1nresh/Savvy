import CoreLocation
import XCTest
@testable import SAVE

private final class PhotoOCREmptyGooglePlacesService: GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        []
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        throw GooglePlacesError.noResults
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        nil
    }
}

private final class PhotoOCREmptyPublicSearchService: PublicSourceSearchServiceProtocol {
    func search(query: String) async throws -> [PublicSourceSearchResult] {
        []
    }
}

private final class PhotoOCRSemanticAnalyzerStub: SocialSemanticAnalyzing {
    var calls: [(caption: String, ocrText: String?)] = []
    var response: (String, String?) -> SocialSemanticResult

    init(_ response: @escaping (String, String?) -> SocialSemanticResult) {
        self.response = response
    }

    func analyze(caption: String, ocrText: String?) async -> SocialSemanticResult {
        calls.append((caption, ocrText))
        return response(caption, ocrText)
    }
}

final class PhotoOCRPlaceExtractionTests: XCTestCase {
    private let ericScreenshotText = """
    ray_eat_food 和其他人都說讚
    huhgry — Circum- —
    .
    真的是無懈可擊！
    不可能等了一年一枝封神，這是我今年三刷最愛的饗宴！

    Chef Leo把華人對味道的記憶拆解，從宋代蟹釀橙、蔥油麵
    條一路吃到夜市沙茶沙爹滷鮑魚麵，把台灣小吃昇華到下一個
    層次。

    主食是鑊氣超棒的蟹黃炊飯，龍肚還有鮑魚、和牛臉頰的宮保
    三吃，講真的每道都非常優秀，台北饗宴的全能高光。

    如果你也想要一場完美饗宴，這家是Circum-，分享給你。

    午間套餐 NT$2,880 / 套
    晚間套餐 NT$4,980 / 套
    .
    鹹檸檬 / 魚子醬 / 馬鈴薯
    海膽 / 湯葉 / 花雕酒
    鳳魚 / 薏米 / 九層塔
    魚翅 / 柴魚 / 土雞蛋
    柑橘 / 昆布 / 老母雞
    圓豬 / 黃酸菜 / 酸菜心
    龍蝦 / 瑤柱 / 蛋黃
    A4和牛 / 鮑魚 / 二荊條
    水梨 / 蜂蜜 / 羅漢果
    白鳳豆 / 丁香 / 陳皮
    黑芝麻 / 白芝麻 / 松子

    餐點：4.8/5
    環境：4.6/5
    服務：4.6/5
    整體：4.6/5
    """

    private var ericScreenshotWithSplitLineRatings: String {
        ericScreenshotText
            .replacingOccurrences(of: "餐點：4.8/5", with: "餐點：\n4.8/5")
            .replacingOccurrences(of: "環境：4.6/5", with: "環境：\n4.6/5")
    }

    @MainActor
    func testEricScreenshotCleanAndSplitRatingOCRExtractsCircumNotLunchMenuPrice() {
        let parser = SocialPlaceParser()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: PhotoOCREmptyGooglePlacesService(),
            publicSourceSearchService: PhotoOCREmptyPublicSearchService(),
            captionVenueExtractor: nil
        )

        for sample in [ericScreenshotText, ericScreenshotWithSplitLineRatings] {
            let analysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
                sourceURL: "",
                resolvedURL: "",
                sharedTitle: nil,
                sharedText: sample,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            ))
            XCTAssertEqual(analysis.placesFound.map(\.displayName), ["Circum-"])

            let candidates = service.reviewCandidatesOrSourceOnly(fromEvidenceText: sample, sourceURL: "")
            XCTAssertEqual(candidates.map(\.candidateName), ["Circum-"])
            for candidate in candidates {
                XCTAssertFalse(candidate.candidateName.contains("午間套餐"))
                XCTAssertFalse(candidate.candidateName.contains("2,880"))
                XCTAssertFalse(candidate.candidateName.contains("鹹檸檬"))
                XCTAssertFalse(candidate.candidateName.contains("8/5"))
                XCTAssertFalse(candidate.candidateName.contains("6/5"))
            }
        }
    }

    /// Parameterized matrix invariant: every combination of currency symbol/code,
    /// ASCII/fullwidth comma & digits, decimal, or per-unit suffix must be
    /// classified as menu/price and rejected as a venue name.
    @MainActor
    func testPriceAndMenuRejectionMatrixInvariant() {
        let currencies = ["$", "＄", "NT$", "NT＄", "NTD ", "TWD ", "¥", "￥", "€", "£", "USD ", "JPY ", "KRW ", "HKD "]
        let amounts = ["85", "350", "1,200", "2,880", "2，880", "12,000", "２，８８０", "18.50"]
        for currency in currencies {
            for amount in amounts {
                let sample = "\(currency)\(amount)"
                XCTAssertTrue(
                    SocialPlaceEvidenceScorer.looksLikeMenuOrPriceLine(sample),
                    "Price sample must be flagged: \(sample)"
                )
                XCTAssertFalse(
                    SocialPlaceEvidenceScorer.isUsableCandidateName(sample),
                    "Price sample must not be usable venue name: \(sample)"
                )
            }
        }

        let suffixes = ["/ 套", "／套", "/ 人", "／人", "/ 份", "/ 位", "/ set", "/ person", "/ pax"]
        for suffix in suffixes {
            let sample = "1,500 \(suffix)"
            XCTAssertTrue(
                SocialPlaceEvidenceScorer.looksLikeMenuOrPriceLine(sample),
                "Per-unit suffix must be flagged: \(sample)"
            )
            XCTAssertFalse(
                SocialPlaceEvidenceScorer.isUsableCandidateName(sample),
                "Per-unit suffix must not be usable venue name: \(sample)"
            )
        }

        let namedOffers = [
            "午間套餐 NT$2,880",
            "午間套餐 NT＄2，880",
            "午間套餐 NT$2,880 / 套",
            "晚間套餐 NT$4,980 / 套",
            "2,880元",
            "2，880元",
            "12,000円",
            "雙人套餐",
            "低消 $300",
            "商業午餐 480",
            "Tasting menu $185",
            "Set menu NT$1,680 / set",
            "價位menu"
        ]
        for line in namedOffers {
            XCTAssertTrue(SocialPlaceEvidenceScorer.looksLikeMenuOrPriceLine(line), "Expected menu/price rejection: \(line)")
            XCTAssertFalse(SocialPlaceEvidenceScorer.isUsableCandidateName(line), "Expected unusable name: \(line)")
        }
    }

    /// Real-world Taiwan & global venues containing numbers, colons, hyphens,
    /// decimals, or substrings like "NT" / "Menu" must remain valid candidates.
    @MainActor
    func testRealWorldNumericAndPunctuatedVenuesAreNeverFalselyRejected() {
        let validVenues = [
            "Circum-",
            "50嵐",
            "85度C",
            "1010湘",
            "22:02 火鍋。樂活",
            "Studio 4.5",
            "A5和牛燒肉",
            "Bar Nine",
            "MINT 20",
            "Menuet Cafe",
            "八和和牛燒肉專門店",
            "Simple Kaffa",
            "Café de Flore",
            "牛喜壽喜燒",
            "初泰 Pikul"
        ]
        for venue in validVenues {
            XCTAssertFalse(
                SocialPlaceEvidenceScorer.looksLikeMenuOrPriceLine(venue),
                "Valid venue must not be flagged as menu/price: \(venue)"
            )
            XCTAssertFalse(
                SocialPlaceEvidenceScorer.looksLikeReviewMetricLine(venue),
                "Valid venue must not be flagged as review metric: \(venue)"
            )
            XCTAssertTrue(
                SocialPlaceEvidenceScorer.isUsableCandidateName(venue),
                "Valid venue must remain usable: \(venue)"
            )
        }
    }

    /// Parameterized matrix invariant: decimal/star/fraction ratings never pass
    /// `isUsableCandidateName` or trigger `numberedCandidates`, while genuine
    /// numbered venue lists remain intact.
    @MainActor
    func testReviewMetricsAndDecimalRatingsMatrixInvariant() {
        let metricLines = [
            "餐點：4.8/5",
            "餐點：4.8 / 5.0",
            "環境：4.6/5",
            "服務：4.6/5",
            "整體：4.6/5",
            "4.8/5",
            "4.8 / 5",
            "4.8 / 5.0",
            "4.8★",
            "⭐4.8",
            "4.8分",
            "9.5/10"
        ]
        for metric in metricLines {
            XCTAssertTrue(
                SocialPlaceEvidenceScorer.looksLikeReviewMetricLine(metric),
                "Review metric must be flagged: \(metric)"
            )
            XCTAssertFalse(
                SocialPlaceEvidenceScorer.isUsableCandidateName(metric),
                "Review metric must not be usable candidate name: \(metric)"
            )
        }

        for nonLetter in ["8/5", "6/5", "1234", "4.8", "---"] {
            XCTAssertFalse(
                SocialPlaceEvidenceScorer.isUsableCandidateName(nonLetter),
                "Non-letter token must not be usable candidate name: \(nonLetter)"
            )
        }

        let parser = SocialPlaceParser()
        let decimalOnly = "4.8/5\n4.6 / 5.0\n9.5/10\n4.8分\n⭐4.8"
        let decimalAnalysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
            sourceURL: "",
            resolvedURL: "",
            sharedTitle: nil,
            sharedText: decimalOnly,
            metadataTitle: nil,
            metadataDescription: nil,
            ocrLines: []
        ))
        XCTAssertTrue(decimalAnalysis.placesFound.isEmpty)

        let numberedList = """
        1. Simple Kaffa
        2. 興波咖啡
        3) Studio 4.5
        """
        let listAnalysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
            sourceURL: "",
            resolvedURL: "",
            sharedTitle: nil,
            sharedText: numberedList,
            metadataTitle: nil,
            metadataDescription: nil,
            ocrLines: []
        ))
        XCTAssertEqual(listAnalysis.placesFound.map(\.displayName), ["Simple Kaffa", "興波咖啡", "Studio 4.5"])
    }

    @MainActor
    func testSlashPrefixSkipsPricesUnitsAndMultiSlashIngredientsBeforeAddress() {
        let cases: [(caption: String, expected: String)] = [
            (
                """
                午間套餐 NT$2,880 / 套
                鹹檸檬 / 魚子醬 / 馬鈴薯
                Circum- / 台北晶華
                台北市中山區中山北路二段39巷3號
                """,
                "Circum-"
            ),
            (
                """
                午間套餐 NT＄2，880／套
                鹹檸檬／魚子醬／馬鈴薯
                Bar Nine / Taipei
                台北市大安區仁愛路四段100號
                """,
                "Bar Nine"
            ),
            (
                """
                牛寓 / 以下餐點及價位
                台北市大安區仁愛路四段100號
                """,
                "牛寓"
            ),
            (
                """
                YAKINIKU 37west NY / 吟コース / ¥24000(税込)
                東京都港区六本木1-2-3號
                """,
                "YAKINIKU 37west NY"
            )
        ]
        let parser = SocialPlaceParser()
        for entry in cases {
            let analysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
                sourceURL: "",
                resolvedURL: "",
                sharedTitle: nil,
                sharedText: entry.caption,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            ))
            XCTAssertEqual(analysis.placesFound.first?.displayName, entry.expected)
        }
    }

    @MainActor
    func testChineseIntroAndDashHeaderBoundaryCasesAndFalsePositiveGuards() {
        let parser = SocialPlaceParser()

        let nonVenueProse = """
        foodie — Taipei —
        這家是我今年最愛的餐廳，超級推薦！
        這家是預約制無菜單料理。
        午間套餐 NT$2,880 / 套
        鹹檸檬 / 魚子醬 / 馬鈴薯
        """
        let proseAnalysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
            sourceURL: "",
            resolvedURL: "",
            sharedTitle: nil,
            sharedText: nonVenueProse,
            metadataTitle: nil,
            metadataDescription: nil,
            ocrLines: []
        ))
        XCTAssertTrue(proseAnalysis.placesFound.isEmpty, "Unexpected candidates: \(proseAnalysis.placesFound.map(\.displayName))")

        let introMatrix: [(text: String, expected: [String])] = [
            ("這家是Circum-、那家是Logy，分享給你。", ["Circum-", "Logy"]),
            ("這家是Circum-✨\n午間套餐 NT$2,880 / 套", ["Circum-"]),
            ("這家是Circum-（台北晶華）", ["Circum-"]),
            ("huhgry — Circum- —\n午間套餐 NT$2,880 / 套", ["Circum-"]),
            ("huhgry – Circum- –", ["Circum-"]),
            ("huhgry - Circum- -", ["Circum-"]),
            ("@huhgry — Circum- —", ["Circum-"])
        ]
        for item in introMatrix {
            let analysis = parser.analyze(evidence: SocialPlaceSourceEvidence(
                sourceURL: "",
                resolvedURL: "",
                sharedTitle: nil,
                sharedText: item.text,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            ))
            XCTAssertEqual(
                analysis.placesFound.map(\.displayName),
                item.expected,
                "Unexpected extraction for: \(item.text)"
            )
        }
    }

    @MainActor
    func testPhotoOCRSharedTextRoutesThroughSemanticAnalyzerWithOfflineFallback() async {
        let semanticStub = PhotoOCRSemanticAnalyzerStub { caption, _ in
            guard caption.contains("Circum-") else {
                return SocialSemanticResult(status: "no_place_evidence", venues: [], reason: nil)
            }
            return SocialSemanticResult(
                status: "ready",
                venues: [
                    SocialSemanticVenue(
                        name: SocialSemanticField(value: "Circum-", quote: "這家是Circum-", source: "caption"),
                        branch: nil,
                        address: nil,
                        transport: nil,
                        mapStatus: "unverified",
                        matches: []
                    )
                ],
                reason: nil
            )
        }
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: PhotoOCREmptyGooglePlacesService(),
            publicSourceSearchService: PhotoOCREmptyPublicSearchService(),
            captionVenueExtractor: nil,
            socialSemanticAnalyzer: semanticStub
        )

        let semanticCandidates = await service.reviewCandidates(fromSharedText: ericScreenshotWithSplitLineRatings)
        XCTAssertEqual(semanticStub.calls.count, 1)
        XCTAssertEqual(semanticCandidates.map(\.candidateName), ["Circum-"])
        XCTAssertFalse(semanticCandidates.first?.evidence.contains("Source URL: ") ?? true)

        // Short single-line place name queries skip the LLM round-trip.
        let shortQuery = await service.reviewCandidates(fromSharedText: "八和和牛")
        XCTAssertEqual(semanticStub.calls.count, 1)
        XCTAssertEqual(shortQuery.first?.candidateName, "八和和牛")

        // Offline / analysis_pending falls back cleanly to the hardened deterministic parser.
        let offlineStub = PhotoOCRSemanticAnalyzerStub { _, _ in .pending }
        let offlineService = SocialLinkReviewCandidateService(
            googlePlacesService: PhotoOCREmptyGooglePlacesService(),
            publicSourceSearchService: PhotoOCREmptyPublicSearchService(),
            captionVenueExtractor: nil,
            socialSemanticAnalyzer: offlineStub
        )
        let fallbackCandidates = await offlineService.reviewCandidates(fromSharedText: ericScreenshotWithSplitLineRatings)
        XCTAssertEqual(offlineStub.calls.count, 1)
        XCTAssertEqual(fallbackCandidates.map(\.candidateName), ["Circum-"])
    }
}

@MainActor
final class ScreenshotPlaceExtractionTests: XCTestCase {
    private func analyze(_ lines: [String]) -> [PendingReviewCandidate] {
        ScreenshotPromptCaptureClient.localCandidates(lines, note: "weekend", ownerSubject: "test-owner")
    }

    func testVenueSurvivesSocialChromeAndKeepsItsCategory() {
        let noise = ["登入", "查看個人檔案", "開啟 Instagram", "追蹤", "1,001 個讚"]
        for (name, category) in [
            ("南機場夜市", "attraction"), ("台北101", "attraction"),
            ("詹記麻辣火鍋", "food"), ("興波咖啡", "cafe"), ("Blue Bottle Coffee", "cafe"),
            ("故宫博物院", "attraction")
        ] {
            for offset in 0...noise.count {
                var lines = noise
                lines.insert(name, at: offset)
                let found = analyze(lines)
                XCTAssertEqual(found.map(\.candidateName), [name])
                XCTAssertEqual(found.first?.category, category)
                XCTAssertEqual(found.first?.ownerSubject, "test-owner")
                XCTAssertNil(found.first?.latitude)
            }
        }
    }

    func testReelAndRedNoteKeepBranchAndStreet() {
        let reel = ["原始音訊", "這次來到「螺螄福 雙連店」，點了經典螺螄粉", "9/1~9/30", "新增留言"]
        XCTAssertEqual(analyze(reel).map(\.candidateName), ["螺螄福 雙連店"])
        let cover = ["MUST VISIT", "Din Tai Fung", "101 Taipei", "Michelin Star Restaurant", "在 Instagram 觀看"]
        XCTAssertEqual(analyze(cover).map(\.candidateName), ["Din Tai Fung"])
        let address = "上海市黄浦区进贤路130号"
        let places = analyze(["关注", "店名：兰心餐厅（进贤路店）", "地址：\(address)", "人均 ¥88", "收藏"])
        XCTAssertEqual(places.map(\.candidateName), ["兰心餐厅（进贤路店）"])
        XCTAssertEqual(places.first?.address, address)
    }

    func testRedNoteTagsAndRedactedVenue() {
        XCTAssertEqual(analyze(["关注", "去半岛酒店上了个厕所", "吧！#半岛酒店"]).map(\.candidateName), ["半岛酒店"])
        XCTAssertEqual(analyze(["遊客好多", "照顧好小朋友 ＃香港大學 #HKU"]).map(\.candidateName), ["香港大學"])
        XCTAssertTrue(analyze(["避雷香港", "冰室", "很多人排队"]).isEmpty)
        XCTAssertTrue(analyze(["•••", "追蹤", "個人檔案"]).isEmpty)
    }

    func testListPreservesBothVenuesWithTheirOwnAddresses() {
        let lines = ["📍詹記麻辣火鍋 敦南店", "台北市大安區和平東路三段60號", "📍興波咖啡", "台北市中正區忠孝東路二段27號"]
        let places = analyze(lines)
        XCTAssertEqual(places.map(\.candidateName), ["詹記麻辣火鍋 敦南店", "興波咖啡"])
        XCTAssertEqual(places.map(\.address), [lines[1], lines[3]])
        XCTAssertEqual(analyze(["走訪「南機場夜市」和「九份老街」"]).map(\.candidateName), ["南機場夜市", "九份老街"])
        XCTAssertEqual(analyze(["• 目前踩點：平溪十分老街", "台北牛肉麵"]).map(\.candidateName), ["平溪十分老街"])
        for prefix in ["2、", "#2 ", "2. ", "② "] {
            let places = analyze(["詹記麻辣火鍋 敦南店", "\(prefix)詹記麻辣火鍋 新莊店"])
            XCTAssertEqual(places.map(\.candidateName), ["詹記麻辣火鍋 敦南店", "詹記麻辣火鍋 新莊店"])
        }
        XCTAssertEqual(analyze(["1、南機場夜市", "2、饒河街觀光夜市"]).map(\.candidateName), ["南機場夜市", "饒河街觀光夜市"])
    }

    func testOneBrandMayRepeatButDistinctBranchesMustNotMerge() {
        let street = "新北市永和路二段284號"
        let brand = ["世界豆漿大王一永和豆漿永和原創店", "•世界豆漿大王", "永和世界豆漿大王", "●\(street)"]
        XCTAssertEqual(analyze(brand).map(\.address), [street])
        let duplicateTitle = ["詹記麻辣火鍋", "l詹記麻辣火鍋一敦南店"]
        XCTAssertEqual(analyze(duplicateTitle).map(\.candidateName), ["詹記麻辣火鍋 敦南店"])
        XCTAssertEqual(analyze(["詹記麻辣火鍋", "｜詹記麻辣火鍋一敦南店|"]).map(\.candidateName), ["詹記麻辣火鍋 敦南店"])
        XCTAssertEqual(analyze(["COFFEE", "《Moonshine 信義A11店》"]).map(\.candidateName), ["Moonshine 信義A11店"])
        XCTAssertEqual(analyze(["陽光森林咖啡", "陽光森林咖啡博物館", street]).count, 2)
        let list = ["詹記麻辣火鍋", "詹記麻辣火鍋 敦南店", "台北市大安區和平東路三段60號", "詹記麻辣火鍋 新莊店"]
        XCTAssertTrue(Set(analyze(list).map(\.candidateName)).isSuperset(of: [list[1], list[3]]))
    }

    func testPreservesCJKLodgingAndPairedBrandDescriptorPatterns() {
        let cases: [(lines: [String], expected: [String], expectedCategory: String?)] = [
            (["高雄洲際酒店", "早餐吃到下午 2:30", "高空無邊際泳池", "亞灣海景"], ["高雄洲際酒店"], "stay"),
            (["箱根ゲストハウス", "温泉まで徒歩5分", "Hakone travel notes"], ["箱根ゲストハウス"], nil),
            (["부산 호텔 라온", "해운대 근처", "rooftop view"], ["부산 호텔 라온"], nil),
            (["호텔 신라", "rooftop lounge"], ["호텔 신라"], nil),
            (["ホテル日航大阪", "心斎橋駅直結"], ["ホテル日航大阪"], nil),
            (["台北君悅飯店", "信義區"], ["台北君悅飯店"], "stay"),
            (["台北 W Hotel", "信義區"], ["台北 W Hotel"], "stay"),
            (["FUGLEN", "SPECIALTY COFFEE"], ["FUGLEN"], "cafe"),
            (["SPECIALTY COFFEE", "FUGLEN"], ["FUGLEN"], "cafe"),
            (["台南爆漿巴斯克", "TULA COFFEE", "Tula Basque", "不要說你吃過巴斯克蛋糕"], ["TULA COFFEE"], "cafe"),
            (["TULA", "Tula Basque"], ["TULA"], nil),
            (["ONIBUS", "Cafe & Roastery"], ["ONIBUS"], "cafe"),
            (["KITSUNÉ", "SPECIALTY COFFEE"], ["KITSUNÉ"], "cafe"),
            (["DAY 1", "Blue Bottle Coffee"], ["Blue Bottle Coffee"], "cafe")
        ]
        for entry in cases {
            let found = analyze(entry.lines)
            XCTAssertEqual(found.map(\.candidateName), entry.expected, "Unexpected extraction for \(entry.lines)")
            if let expectedCategory = entry.expectedCategory {
                XCTAssertEqual(found.first?.category, expectedCategory, "Unexpected category for \(entry.lines)")
            }
        }
    }

    func testNoVenueFramesNeverPromoteUIOrMenuText() {
        for lines in [
            ["MUST VISIT", "REELS", "原始音訊", "NT$ 350", "查看個人檔案"],
            ["小红书", "当前内容仅支持在小红书 APP 内查看", "打开 APP 查看"],
            ["安全验证", "AI生成", "拖动箭头完成拼图", "• 换一换", "问题反馈"],
            ["• ning.example12", "•a山", "•Q山", "1,000個讚"],
            ["查看所有留宫", "查看所有留宮", "新增留言", "MICHELIN GUIDE"],
            ["View Profile", "Restaurant"], ["See More", "Coffee"], ["Watch More", "Restaurant"],
            ["IG", "FOOD", "Michelin Star Restaurant", "分享", "收藏", "登入"],
            ["@foodie.cafe", "coffeeeee.sharing_• 追蹤", "必吃美食推薦", "追蹤更多咖啡店"],
            ["午間套餐 NT$2,880 / 套", "喝咖啡", "冰拿鐵 $120", "Café Latte"],
            ["REELS", "SPECIALTY COFFEE"],
            ["MICHELIN GUIDE", "Michelin Star Restaurant"],
            ["BEST", "SPECIALTY COFFEE"],
            ["BIG SALE", "Coffee $5"],
            ["호텔"], ["ホテル"], ["飯店"], ["民宿"], ["ゲストハウス"],
            ["부산 호텔 추천"], ["호텔 근처 맛집"], ["ホテルおすすめ"], ["ホテルの朝食"],
            ["住在半島酒店超級棒"]
        ] {
            XCTAssertTrue(analyze(lines).isEmpty, "\(lines)")
        }
    }

    func testLocalCandidatesRetainBoundedOCRContextAlongsideUserNote() {
        let address = "地址：台北市信義區市府路45號"
        let lines = ["詹記麻辣火鍋 敦南店", "營業時間 10:00-21:00", address]
        let withNote = ScreenshotPromptCaptureClient.localCandidates(lines, note: "  Weekend dinner  ", ownerSubject: "test-owner")
        XCTAssertEqual(withNote.map(\.candidateName), ["詹記麻辣火鍋 敦南店"])
        XCTAssertEqual(withNote.first?.address, "")
        let sourceText = withNote.first?.sourceText ?? ""
        XCTAssertTrue(sourceText.contains("Weekend dinner"))
        XCTAssertTrue(sourceText.contains("營業時間 10:00-21:00"))
        XCTAssertTrue(sourceText.contains(address))
        XCTAssertTrue(withNote.first?.evidence.contains("User note: Weekend dinner") == true)

        let trailingAddress = "台北市大安區和平東路三段60號1樓"
        var longLines = (0..<10).map { "Caption line \($0) " + String(repeating: "a", count: 220) }
        longLines[0] = "詹記麻辣火鍋 敦南店"
        longLines.append(trailingAddress)
        let bounded = ScreenshotPromptCaptureClient.localCandidates(longLines, note: "", ownerSubject: nil)
        XCTAssertEqual(bounded.map(\.candidateName), ["詹記麻辣火鍋 敦南店"])
        let boundedText = bounded.first?.sourceText ?? ""
        XCTAssertTrue(boundedText.contains(trailingAddress), "Address past line 8 must survive truncation")
        XCTAssertLessThanOrEqual(boundedText.count, 1_200)
        XCTAssertFalse(bounded.first?.evidence.contains(where: { $0.hasPrefix("User note:") }) ?? true)
    }
}

@MainActor
final class ScreenshotMapConfirmationTests: XCTestCase {
    private let snapshot = SaveActiveOwnerSnapshot(ownerSubject: nil)

    private func withVault(_ block: (SaveLocalVaultService) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let auth = PrivyAuthService.shared
        let previous = auth.authState
        auth.authState = .unauthenticated
        defer { auth.authState = previous }
        try await block(SaveLocalVaultService(overrideVaultURL: file))
    }

    private func queue(_ vault: SaveLocalVaultService, _ name: String = "南機場夜市") throws -> SaveMemoryRecord {
        let candidate = try XCTUnwrap(ScreenshotPromptCaptureClient.localCandidates([name], note: "", ownerSubject: nil).first)
        return try vault.saveReviewCandidate(candidate)
    }

    func testCancelThenSaveAndReplayUsesTheDisplayedPinOnlyOnce() async throws {
        try await withVault { vault in
            let item = try queue(vault)
            var shown: PlaceReviewCandidate?
            do {
                _ = try await ScreenshotMapConfirmation.run(record: item, snapshot: snapshot, vault: vault) {
                    shown = $0
                    XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
                    throw CancellationError()
                }
                XCTFail("A cancelled prompt must not save")
            } catch is CancellationError {}
            let pin = try XCTUnwrap(shown)
            XCTAssertTrue(pin.hasReliableCoordinates)
            XCTAssertFalse(pin.address.isEmpty)
            XCTAssertEqual(try vault.reviewCandidates().map(\.id), [item.id])
            XCTAssertTrue(try vault.confirmedPlaces().isEmpty)

            for attempt in 0..<2 {
                let record = try queue(vault)
                if attempt == 0 { XCTAssertEqual(record.id, item.id, "Retry after Not now must reuse Review") }
                XCTAssertEqual(try vault.reviewCandidates().count, 1)
                let saved = try await ScreenshotMapConfirmation.run(record: record, snapshot: snapshot, vault: vault) { current in
                    XCTAssertEqual(current.name, pin.name)
                    XCTAssertEqual(current.address, pin.address)
                    XCTAssertEqual(current.latitude, pin.latitude)
                }
                XCTAssertEqual(saved?.name, pin.name)
                XCTAssertEqual(saved?.address, pin.address)
                XCTAssertEqual(saved?.longitude, pin.longitude)
                XCTAssertEqual(try vault.confirmedPlaces().count, 1)
            }
            let replay = try await ScreenshotMapConfirmation.run(record: item, snapshot: snapshot, vault: vault) { _ in
                XCTFail("A resolved item cannot be replayed")
            }
            XCTAssertNil(replay)
            XCTAssertTrue(try vault.reviewCandidates().isEmpty)
        }
    }

    func testOnlyIdenticalPendingScreenshotEvidenceIsReused() async throws {
        try await withVault { vault in
            let item = try queue(vault)
            for (owner, note, name) in [(nil as String?, "Dinner", "南機場夜市"), ("owner2", "", "南機場夜市"),
                                        (nil, "", "詹記麻辣火鍋 敦南店"), (nil, "", "詹記麻辣火鍋 新莊店")] {
                let different = try XCTUnwrap(ScreenshotPromptCaptureClient.localCandidates([name], note: note, ownerSubject: owner).first)
                XCTAssertNotEqual(try vault.saveReviewCandidate(different).id, item.id)
            }
            XCTAssertEqual(try queue(vault).id, item.id)
            XCTAssertEqual(try vault.reviewCandidates().count, 5)
        }
    }

    func testOwnerAndEvidenceMustSurviveTheSuspension() async throws {
        try await withVault { vault in
            let item = try queue(vault)
            let wrong = try await ScreenshotMapConfirmation.run(
                record: item, snapshot: SaveActiveOwnerSnapshot(ownerSubject: "other"), vault: vault
            ) { _ in XCTFail("Wrong owner") }
            XCTAssertNil(wrong)
            do {
                _ = try await ScreenshotMapConfirmation.run(record: item, snapshot: snapshot, vault: vault) { _ in
                    PrivyAuthService.shared.authState = .authenticated(userId: "different-test-owner")
                }
                XCTFail("A switched account must not receive the pin")
            } catch SaveActiveOwnerError.ownerChanged {}
            PrivyAuthService.shared.authState = .unauthenticated
            XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
            do {
                _ = try await ScreenshotMapConfirmation.run(record: item, snapshot: snapshot, vault: vault) { _ in
                    try vault.removeReviewCandidate(item.id, ownerSubject: nil)
                }
                XCTFail("Removed clue was confirmed")
            } catch SaveLocalVaultError.invalidLocalReviewDecision {}
            XCTAssertTrue(try vault.confirmedPlaces().isEmpty)
        }
    }

    func testOverLimitConfirmationStaysInReview() async throws {
        try await withVault { vault in
            let item = try queue(vault)
            let candidate = try XCTUnwrap(vault.reviewCandidates().first)
            let limit = SavePlaceLimitHandoff.effectiveFreePlaceLimit()
            for i in 0..<limit {
                var place = Place.from(candidate, refinedMatch: nil)
                place.name = "Test venue \(i)"
                place.address = "Test Street \(i)"
                place.latitude = 24 + Double(i) / 100
                place.longitude = 121
                place.googlePlaceId = "test-\(i)"
                _ = try vault.saveConfirmedPlace(place, ownerSubject: nil)
            }
            XCTAssertEqual(try vault.confirmedPlaces().count, limit)
            do {
                _ = try await ScreenshotMapConfirmation.run(record: item, snapshot: snapshot, vault: vault) { _ in }
                XCTFail("A confirmation cannot bypass the guest cap")
            } catch SavePlaceLimitError.parkedInUnplacedInbox {}
            XCTAssertEqual(try vault.confirmedPlaces().count, limit)
            XCTAssertEqual(try vault.reviewCandidates().filter(\.isUnplacedInbox).map(\.id), [item.id])
        }
    }

    func testConflictingStreetAndPartialListsCanOnlyGoToReview() async throws {
        try await withVault { vault in
            let name = "詹記麻辣火鍋 敦南店"
            let different = "地址：台北市信義區市府路45號"
            let tagged = [name, "#美食#火鍋#20201117"]
            let candidate = try XCTUnwrap(ScreenshotPromptCaptureClient.localCandidates(tagged, note: "", ownerSubject: nil).first)
            XCTAssertEqual(candidate.address, "")
            var record = try vault.saveReviewCandidate(candidate)
            let delayedAddressLines = [name, "營業時間 10:00-21:00", different]
            let delayedCandidate = try XCTUnwrap(
                ScreenshotPromptCaptureClient.localCandidates(delayedAddressLines, note: "Check branch", ownerSubject: nil).first
            )
            let delayedRecord = try vault.saveReviewCandidate(delayedCandidate)
            XCTAssertFalse(ScreenshotMapConfirmation.supportsConfirmation(delayedRecord, lines: delayedAddressLines))
            let persistedReview = try XCTUnwrap(vault.reviewCandidates().first { $0.id == delayedRecord.id })
            XCTAssertTrue(
                persistedReview.evidence.contains { $0.contains(different) },
                "Review candidate must retain non-adjacent address when confirmation is withheld"
            )
            XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name]))
            XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: tagged))
            XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, "V美國牛五花$420点店定", "一店面裝潢走復古風"]))
            XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, "#詹記麻辣火鍋敦南店", "捷運台北101站 2號出口"]))
            for format in ["📍%@ #台北美食", "#台北美食 %@", "#%@", "%@／咖啡", "分享「%@」"] {
                let same = String(format: format, name)
                let other = String(format: format, "詹記麻辣火鍋 新莊店")
                XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, same]), same)
                XCTAssertFalse(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, other]), other)
            }
            for lines in [[name, "營業時間 10:00-21:00", different], [different, name],
                          [name, "台北市信義區市府路45號（捷運台北101站）"], [name, "第二家：詹記麻辣火鍋 新莊店"],
                          [name, "新莊店 / 中山店"], [name, "#詹記麻辣火鍋新莊店"],
                          [name, "#詹記麻辣火鍋 新莊店外觀"],
                          [name, "#美食#20201117 台北市信義區市府路45號"], [name, "②"],
                          [name, "2、未知"], [name, "#2 詹記麻辣火鍋 新莊店"], ["南機場夜市"]] {
                XCTAssertFalse(ScreenshotMapConfirmation.supportsConfirmation(record, lines: lines))
            }
            let address = "台北市大安區和平東路三段60號1樓"
            record.address = address
            XCTAssertTrue(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, address]))
            XCTAssertFalse(ScreenshotMapConfirmation.supportsConfirmation(record, lines: [name, address, different]))
        }
    }

    func testNoPinForBrandOnlyWrongAddressOrMultipleCatalogHits() async throws {
        try await withVault { vault in
            let store = CanonicalSocialConsensusStore.shared
            await store.waitForBundledSnapshot()
            let item = try queue(vault, "詹記麻辣火鍋 敦南店")
            var candidate = try XCTUnwrap(vault.reviewCandidates().first { $0.id == item.id })
            let matches = store.screenshotMatches(named: candidate.name)
            let pin = try XCTUnwrap(ScreenshotMapConfirmation.proposedPin(for: candidate, matches: matches))
            XCTAssertEqual(pin.name, candidate.name)
            XCTAssertNil(ScreenshotMapConfirmation.proposedPin(for: candidate, matches: matches + matches))
            candidate.address = "台北市信義區市府路45號"
            XCTAssertNil(ScreenshotMapConfirmation.proposedPin(for: candidate, matches: matches))
            candidate.address = ""
            candidate.name = "詹記麻辣火鍋"
            XCTAssertNil(ScreenshotMapConfirmation.proposedPin(for: candidate, matches: store.screenshotMatches(named: candidate.name)))
            candidate.name = "詹記麻辣火鍋（新莊店）"
            XCTAssertNil(ScreenshotMapConfirmation.proposedPin(for: candidate, matches: matches))
        }
    }
}
