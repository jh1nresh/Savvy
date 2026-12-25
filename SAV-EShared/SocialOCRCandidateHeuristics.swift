import Foundation

struct SocialOCRCandidateResult {
    var name: String
    var confidence: Double
    var supportingLines: [String] = []
    var address: String = ""
    var hasDiningEvidence = false
}

enum SocialOCRCandidateHeuristics {
    static func candidate(from lines: [String]) -> SocialOCRCandidateResult? {
        let cleanedLines = lines
            .map(cleanLine)
            .filter(isUsableLine)

        if let pairedBrand = bestPairedBrand(in: cleanedLines) {
            return pairedBrand
        }

        if let cjkVenue = cleanedLines.first(where: looksLikeCJKVenueName) {
            return SocialOCRCandidateResult(name: cjkVenue, confidence: 0.48, supportingLines: [cjkVenue])
        }

        if let cafeLine = cleanedLines.first(where: { line in
            line.range(of: #"(?i)\b(coffee|cafe|bakery|bistro|restaurant|bar|tea)\b"#, options: .regularExpression) != nil &&
            !SocialPlaceEvidenceScorer.isRejectedTitle(line)
        }) {
            return SocialOCRCandidateResult(name: cafeLine, confidence: 0.46, supportingLines: [cafeLine])
        }

        if let uppercaseBrand = cleanedLines.first(where: { line in
            line.range(of: #"^[A-Z][A-Z0-9 &'._-]{2,30}$"#, options: .regularExpression) != nil &&
            !SocialPlaceEvidenceScorer.isRejectedTitle(line)
        }) {
            return SocialOCRCandidateResult(name: uppercaseBrand, confidence: 0.42, supportingLines: [uppercaseBrand])
        }

        return nil
    }

    private static func bestPairedBrand(in lines: [String]) -> SocialOCRCandidateResult? {
        guard lines.count > 1 else { return nil }
        for index in lines.indices {
            let line = lines[index]
            guard line.range(of: #"^[A-Z][A-Z0-9 &'._-]{2,30}$"#, options: .regularExpression) != nil,
                  !SocialPlaceEvidenceScorer.isRejectedTitle(line) else { continue }
            let neighbors = [index - 1, index + 1]
                .filter { lines.indices.contains($0) }
                .map { lines[$0] }
            if neighbors.contains(where: looksLikeVenueDescriptor) {
                return SocialOCRCandidateResult(name: line, confidence: 0.5, supportingLines: [line] + neighbors)
            }
        }
        return nil
    }

    private static func looksLikeVenueDescriptor(_ value: String) -> Bool {
        value.range(of: #"(?i)\b(coffee|cafe|bakery|bistro|restaurant|bar|tea|brunch|basque|dessert)\b"#, options: .regularExpression) != nil
    }

    private static func looksLikeCJKVenueName(_ value: String) -> Bool {
        let cjkScriptPattern = #"[\p{Han}\u3040-\u30FF\uAC00-\uD7AF]"#
        let stayKeywordPattern = #"\b(hotel|resort|inn|guest ?house|ryokan|motel)\b|酒店|飯店|饭店|旅館|旅馆|旅店|旅宿|民宿|客棧|客栈|度假村|ホテル|ゲストハウス|료칸|호텔|리조트|모텔|여관|여인숙|게스트하우스"#
        guard !SocialPlaceEvidenceScorer.isRejectedTitle(value) else { return false }
        guard value.range(of: cjkScriptPattern, options: .regularExpression) != nil else { return false }
        guard value.range(of: stayKeywordPattern, options: [.regularExpression, .caseInsensitive]) != nil else { return false }

        let rejectedFragments = [
            #"\d{1,2}:\d{2}"#,
            #"早餐|午餐|晚餐|吃到|泳池|海景|浴缸|退房|入住|不用早起|推薦|攻略|必住|開箱"#
        ]
        return !rejectedFragments.contains { pattern in
            value.range(of: pattern, options: .regularExpression) != nil
        }
    }

    private nonisolated static let invisibleFormatters: Set<UnicodeScalar> = [
        "\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{2060}", "\u{00AD}",
    ]

    nonisolated static func strippingInvisibleFormatters(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: { invisibleFormatters.contains($0) }) else {
            return value
        }
        return String(String.UnicodeScalarView(value.unicodeScalars.filter { !invisibleFormatters.contains($0) }))
    }

    private static func cleanLine(_ value: String) -> String {
        strippingInvisibleFormatters(value)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”.,:;! "))
    }

    private static func isUsableLine(_ value: String) -> Bool {
        value.count >= 2 &&
            value.count <= 60 &&
            !SocialPlaceEvidenceScorer.looksLikeContactLine(value)
    }
}

// A frame mixes captions, titles and social UI. Only text with a venue
// signal gets into Review. It never supplies coordinates or a user decision.
extension SocialOCRCandidateHeuristics {
    static let listPrefix = #"^\s*(?:[#＃]\s*\d{1,2}(?=\D|$)|\d{1,2}[、.．)）]|[①-⑳]|第\s*[一二三四五六七八九十兩两\d]+\s*[家間间站店]\s*[:：]?)\s*"#

    static func containsAddress(_ line: String) -> Bool {
        // Date hashtags look like house numbers. An appended transit
        // hint must not hide a street address on the very same line.
        let evidence = line.replacingOccurrences(
            of: #"[#＃](?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])(?=\s|[#＃]|$)"#,
            with: " ", options: .regularExpression
        )
        return SocialPlaceEvidenceScorer.looksLikeAddressLine(evidence)
            || evidence.matchesVisual(#"[路街巷弄道段][\p{Han}\d\s－-]{0,24}\d\s*[號号]"#)
    }

    static func visualCandidates(from rawLines: [String]) -> [SocialOCRCandidateResult] {
        visualCandidates(from: rawLines, editable: false)
    }

    private static func visualCandidates(from rawLines: [String], editable: Bool) -> [SocialOCRCandidateResult] {
        let lines = rawLines.prefix(80).map {
            cleanLine(String($0.prefix(320))).replacingOccurrences(of: listPrefix, with: "", options: .regularExpression)
        }.filter { !$0.isEmpty }
        var found: [SocialOCRCandidateResult] = []
        func append(_ name: String, address: String = "", supporting: [String] = [], dining: Bool = false) {
            guard isVisualName(name) else { return }
            if let i = found.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame &&
                ($0.address.isEmpty || address.isEmpty || $0.address == address) }) {
                if !address.isEmpty { found[i].address = address }
                if dining { found[i].hasDiningEvidence = true }
                for line in supporting where !found[i].supportingLines.contains(line) {
                    found[i].supportingLines.append(line)
                }
                return
            }
            guard found.count < 10 else { return }
            found.append(SocialOCRCandidateResult(name: name, confidence: address.isEmpty ? 0.48 : 0.65,
                                                  supportingLines: [name] + supporting, address: address, hasDiningEvidence: dining))
        }

        var caption: [String] = []
        for (i, line) in lines.enumerated() where !isInterfaceText(line) {
            caption.append(line)
            let label = #"^(?:[📍📌●◎•]|(?:店名|餐廳名稱|餐厅名称|景點|景点)\s*[:：｜|])\s*"#
            var name = line.replacingOccurrences(of: label, with: "", options: .regularExpression)
            let labeled = name != line && !line.matchesVisual(#"^[●◎•]"#)
            let quoted = line.matches(of: #/「[^「」\n]{2,38}」|《[^《》\n]{2,38}》/#)
                .map { String($0.output.dropFirst().dropLast()) }.filter { hasVenueSuffix($0) }
            if quoted.count > 1 {
                for title in quoted { append(title) }
                continue
            } else if let title = quoted.first {
                name = title
            }
            name = name.replacingOccurrences(of: #"^(?:目前踩點|目前踩点|打卡地點|打卡地点)\s*[:：]\s*"#, with: "", options: .regularExpression)
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: " |｜"))
            // Reel covers often put a location between the title and a
            // descriptor. A descriptor alone is never a restaurant name.
            let coverDescriptor = name.matchesVisual(#"^[A-Z][a-z]+(?: [A-Z][a-z]+){1,4}$"#)
                ? lines.dropFirst(i + 1).prefix(2).first(where: isVisualDescriptor)
                : nil
            let pairedDescriptor = name.matchesVisual(#"^[\p{Lu}][\p{Lu}\d &'.-]{2,30}$"#)
                ? [i - 1, i + 1].filter { lines.indices.contains($0) }.map { lines[$0] }.first(where: isBrandDescriptor)
                : nil
            // Both an explicit title and a title identified by its adjacent
            // street must use the same normalized address and deduplication.
            let next = lines.indices.contains(i + 1) ? lines[i + 1] : ""
            let address = next.replacingOccurrences(of: #"^(?:[📍📌●◎•]|(?:營業|营业)?地址\s*[:：｜|]?)\s*"#,
                                                      with: "", options: .regularExpression)
            let street = containsAddress(address) ? address : ""
            let pair = editable && supportsAdjacentTitle(name, street: street, next: next)
            let descriptor = coverDescriptor ?? pairedDescriptor
            guard labeled || descriptor != nil || hasVenueSuffix(name) || pair else { continue }
            // OCR often reads the dash in a title as 一, and the left
            // border as l. Require a separately visible brand to repair it.
            if let stem = found.firstIndex(where: { $0.address.isEmpty && $0.name.count >= 3 &&
                !$0.name.hasSuffix("店") && name.contains($0.name) }),
               let range = name.range(of: found[stem].name),
               String(name[..<range.lowerBound]).matchesVisual(#"^[|lI｜]?$"#) {
                let tail = String(name[range.upperBound...])
                if tail.matchesVisual(#"^[一—｜|– -]\s*[\p{Han}A-Za-z0-9]{1,8}店[|｜]?$"#) {
                    let expanded = found[stem].name + " " + tail.dropFirst().trimmingCharacters(in: .whitespaces)
                    guard isVisualName(expanded) else { continue }
                    found.remove(at: stem)
                    name = expanded
                }
            }
            append(name, address: street, supporting: descriptor.map { [$0] } ?? [], dining: pair && street.isEmpty)
        }

        // Reuse Share's numbered list and prose extraction, but require a
        // visible anchor so a sentence near an address isn't treated as a name.
        let drafts = SocialPlaceParser().parse(evidence: SocialPlaceSourceEvidence(
            sourceURL: "", resolvedURL: nil, sharedTitle: nil, sharedText: caption.joined(separator: "\n"),
            metadataTitle: nil, metadataDescription: nil, ocrLines: []
        ))
        for draft in drafts {
            let name = draft.displayName
            guard !found.contains(where: { $0.name.contains(name) || name.contains($0.name) }),
                  caption.contains(where: { $0.contains(name) && $0.matchesVisual(#"(?:[📍📌]|^店名|^#?\d+[.、]|這家是|这家是|來到|来到|^.*[—–] )"#) }) else { continue }
            append(name, address: draft.locationClues.first(where: containsAddress) ?? "")
        }

        // RedNote posts can carry a name only in a tag. Don't turn every
        // topic tag on a named post into another branch.
        if found.isEmpty {
            for line in lines where line.contains("#") || line.contains("＃") {
                let parts = line.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "#" || $0 == "＃" })
                for part in parts.dropFirst().prefix(10) {
                    guard let tag = part.split(whereSeparator: \.isWhitespace).first.map(String.init),
                          hasVenueSuffix(tag) else { continue }
                    append(tag)
                }
            }
        }
        // A geotag, a caption title and a street block may repeat one
        // brand. Only coalesce when they all contain the same standalone
        // name and exactly one street. Never collapse two named branches.
        let addressed = found.filter { !$0.address.isEmpty }
        if addressed.count == 1, found.count > 1,
           let stem = found.min(by: { $0.name.count < $1.name.count })?.name, stem.count >= 4,
           addressed[0].name.count > stem.count, addressed[0].name.hasSuffix(stem),
           found.allSatisfy({ $0.name == stem || $0.name == addressed[0].name ||
               ($0.name.hasPrefix(stem) && $0.name.hasSuffix("店") && $0.name.contains(String(addressed[0].name.dropLast(stem.count)))) }),
           found.filter({ $0.name.hasSuffix("店") || $0.name.hasSuffix("店）") }).count <= 1 {
            return addressed
        }
        return found
    }

    private static func hasVenueSuffix(_ name: String) -> Bool {
        let venue = #"咖啡[館馆廳厅店]?|火[鍋锅]|餐[廳厅]|茶[樓楼]|冰室|豆[漿浆]大王|牛肉[麵面]|拉[麵面]|酒店|[飯饭]店|旅[館馆店宿]|民宿|客[棧栈]|度假村|店"#
        let landmark = #"夜市|老街|博物[館馆院]|美[術术][館馆]|公[園园]|[觀观]景台|[宮宫]|寺|廟|大[學学]|古[鎮镇]|廣場|广场"#
        return name.matchesVisual(#"[\p{Han}].*(?:"# + venue + "|" + landmark + #")(?:[（(][^()（）]+[）)])?$|^[台臺]北\s*101$"#)
            || name.matchesVisual(#"(?i)^[\p{L}\d][\p{L}\d '&.-]+ (?:coffee|café|cafe|bakery|bistro|restaurant|bar|hotel|museum|park)$"#)
            || isCJKLodgingName(name)
    }

    private static func isCJKLodgingName(_ name: String) -> Bool {
        guard looksLikeCJKVenueName(name) else { return false }
        // Japanese, Korean, and CJK+English lodging names often place the stay
        // keyword before or inside the brand (e.g. "부산 호텔 라온", "ホテル日航大阪").
        // Han-only lodging names require a suffix match above so Chinese prose
        // mentioning a hotel is not promoted as a venue name.
        return name.matchesVisual(#"[\u3040-\u30FF\uAC00-\uD7AF]|(?i)\b(?:hotel|resort|inn|guest ?house|ryokan|motel)\b"#)
    }

    private static func isInterfaceText(_ line: String) -> Bool {
        line.matchesVisual(#"(?i)使用條款|使用条款|隱私政策|隐私政策|追蹤|关注|[個个]讚|評論|留言|instagram|安全验证|打开\s*app|^(?:查看|顯示所有|显示所有|新增留|[@#＃])|https?://"#)
            || line.matchesVisual(#"(?i)^(?:view (?:profile|all|more)|(?:see|watch|read|show|learn) more|open app|log in|sign up|follow|original audio)\b"#)
            || line.matchesVisual(#"(?i)^(?:reels?|shorts?|stor(?:y|ies)|explore|profile|posts?|saved?|share|more|sponsored|advertisement|link in bio)$"#)
    }

    private static func isVisualDescriptor(_ value: String) -> Bool {
        value.matchesVisual(#"(?i)^(?:(?:michelin|star|starred|best|specialty|coffee|fine|dining|cocktail|wine|rooftop|craft|artisan) )*(restaurant|cafe|café|coffee|bar|bakery|bistro|brunch|roastery|hotel|museum)$"#)
    }

    private static func isBrandDescriptor(_ value: String) -> Bool {
        isVisualDescriptor(value) || (
            !hasVenueSuffix(value) &&
            looksLikeVenueDescriptor(value) &&
            value.count <= 40 &&
            !isInterfaceText(value) &&
            !SocialPlaceEvidenceScorer.looksLikeMenuOrPriceLine(value) &&
            !SocialPlaceEvidenceScorer.looksLikeContactLine(value) &&
            !value.matchesVisual(#"[!?！？]"#)
        )
    }

    private static func isVisualName(_ name: String) -> Bool {
        (2...48).contains(name.count) && name.filter(\.isLetter).count >= 2 &&
            !isVisualDescriptor(name) && !isInterfaceText(name) &&
            !name.matchesVisual(#"(?i)[@#＃_!?！？。。，、$￥¥:：/／]|^address-only|^must (visit|try)|^(?:café|cafe) latte|^(?:michelin guide|guide|best|new|hot|top \d+)$"#) &&
            !name.matchesVisual(#"^(?:台北|台灣|台湾|臺北|臺灣)?(?:牛肉[麵面]|拉[麵面]|麻辣火[鍋锅]|咖啡|老街)$"#) &&
            !name.matchesVisual(#"必吃|推薦|推荐|攻略|附近|這家|这家|分享|一起|很多|這間|这间|收藏|打卡|好吃|探店|怎麼|怎么|추천|근처|おすすめ|周辺|予約|朝食"#) &&
            !name.matchesVisual(#"^(?:我|你|去|喝|吃|找|到|在|來|来|逛|這|这|今天)|^(?:酒店|[飯饭]店|旅[館馆店宿]|民宿|客[棧栈]|度假村|ホテル|ゲストハウス|료칸|호텔|리조트|모텔|여관|여인숙|게스트하우스|餐厅|餐廳|咖啡店|冰室|夜市|公園|公园|大學|大学|茶餐廳|茶餐厅)$"#) &&
            !SocialPlaceEvidenceScorer.isRejectedTitle(name)
    }
}

private extension String {
    func matchesVisual(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}

extension SocialOCRCandidateResult {
    var categoryContext: String {
        supportingLines.isEmpty ? name : supportingLines.joined(separator: " ")
    }

    func reviewCategory(fallback: String) -> String {
        if isLandmark { return "attraction" }
        let foodTitle = name.matchesVisual(#"(?:豆[漿浆]大王|牛肉[麵面]|拉[麵面]|茶[樓楼]|冰室)$"#)
        if (hasDiningEvidence || foodTitle) && fallback == "attraction" { return "food" }
        if fallback == "attraction", let descriptor = descriptorCategory { return descriptor }
        return fallback
    }

    private var descriptorCategory: String? {
        let context = supportingLines.dropFirst().joined(separator: " ")
            .folding(options: .diacriticInsensitive, locale: .current).lowercased()
        guard !context.isEmpty else { return nil }
        if context.range(of: #"\b(?:coffee|cafe|tea|roastery)\b"#, options: .regularExpression) != nil { return "cafe" }
        if context.range(of: #"\b(?:bar|cocktail)\b"#, options: .regularExpression) != nil { return "bar" }
        if context.range(of: #"\b(?:hotel|resort|inn|guest ?house|ryokan|motel|stay)\b"#, options: .regularExpression) != nil { return "stay" }
        if context.range(of: #"\b(?:restaurant|bakery|bistro|brunch|basque|dessert|dining|food)\b"#, options: .regularExpression) != nil { return "food" }
        return nil
    }

    var isLandmark: Bool {
        name.matchesVisual(#"夜市|老街|大[學学]|博物[館馆院]|公[園园]|美[術术][館馆]|[觀观]景台|^[台臺]北\s*101$"#)
    }
}

// Supplemental evidence for the editable Share preview only. It cannot
// grant the screenshot shortcut permission to offer a pin.
extension SocialOCRCandidateHeuristics {
    static func editableVisualCandidates(from raw: [String]) -> [SocialOCRCandidateResult] {
        let lines = raw.prefix(80).map { String($0.prefix(320)) }
        let tags = lines.map { line in
            line.matches(of: #/[#＃]([\p{L}\d]+)/#).map { $0.output.1.lowercased() }
        }.filter { !$0.isEmpty }
        // Titles in compressed footage sometimes lose their geotag. Only
        // split a possible dash in a boxed title when tags repeat the brand.
        let titles = lines.map { line -> String in
            guard let match = line.wholeMatch(of: #/[|｜lI1]([\p{Han}]{4,18})一([\p{Han}A-Za-z0-9]{2,7}店)[|｜]/#),
                  hasVenueSuffix(String(match.1)),
                  tags.contains(where: { $0.joined().contains(match.1) })
            else { return line }
            return "\(match.1) \(match.2)"
        }
        // A sentence ending in "Bakery" can look like a standalone sign.
        // Keep its position so removing it cannot make two clues adjacent.
        let visible = titles.map {
            if $0.matchesVisual(#"(?i)^\s*(?:dining|breakfast|brunch|lunch|dinner|eating)\s+at\b"#) { return "@" }
            return $0.replacingOccurrences(of: #"^\s*[📍📌●◎•]\s*(?=(?:營業|营业)?地址)"#, with: "", options: .regularExpression)
        }
        var found = visualCandidates(from: visible, editable: true)
        for i in found.indices where !found[i].hasDiningEvidence {
            let name = found[i].name
            found[i].hasDiningEvidence = lines.contains { line in
                guard let end = line.range(of: "「\(name)」")?.upperBound else { return false }
                return String(line[end...].prefix(12)).matchesVisual(#"^[，,、\s]*(?:點了|点了|必點|必点|吃了)"#)
            }
        }
        // Require the actual title in the caption and a corroborating tag.
        for line in lines where found.count < 10 {
            guard let match = line.firstMatch(of: #/\b(?i:dining|breakfast|brunch|lunch|dinner|eating) at (?:the )?(?:world-famous |famous )?([A-Z][A-Za-z'-]+(?: [A-Z][A-Za-z'-]+){1,4})(?=[,.!]|$)/#) else { continue }
            let name = String(match.1)
            let key = name.lowercased().replacingOccurrences(of: " ", with: "")
            guard isVisualName(name), tags.contains(where: { $0.contains(key) }) else { continue }
            if let index = found.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                found[index].hasDiningEvidence = true
            } else {
                found.append(SocialOCRCandidateResult(name: name, confidence: 0.48, supportingLines: [name],
                                                      hasDiningEvidence: true))
            }
        }
        if found.isEmpty, let fallback = candidate(from: visible), isVisualName(fallback.name),
           looksLikeCJKVenueName(fallback.name) || fallback.supportingLines.dropFirst().contains(where: {
               $0.localizedCaseInsensitiveContains(fallback.name)
           }) {
            found.append(fallback)
        }
        return found
    }

    private static func supportsAdjacentTitle(_ name: String, street: String, next: String) -> Bool {
        guard !next.isEmpty,
              !name.matchesVisual(#"(?i)^(?:save|menu|more|best|like|next|share|about|photos|reviews|directions|view|open|see|show|follow|weekly|recommended|top|new|the best)\b|^(?:查看更多|看更多|開啟|打開|更多|登入|登录|熱門|热门)"#)
        else { return false }
        let wordmark = name.matchesVisual(#"^[A-Z]{3,18}$"#)
        if street.isEmpty {
            return wordmark && next.matchesVisual(#"(?i)^(coffee|cafe|bakery) (?:and|&) (brunch|tea|dessert|bakery)$"#)
        }
        let title = name.matchesVisual(#"^(?:\p{Han}{3,16}|[A-Z][\p{L}'-]+(?: [A-Z][\p{L}'-]+){1,5})$"#)
        return (wordmark || title) && street.contains(where: \.isNumber)
    }
}
