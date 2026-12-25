import AppIntents
import SwiftUI

/// A proposed pin lives only for this invocation. Persist the Review item
/// before asking, then re-read it after the system confirmation suspension.
enum ScreenshotMapConfirmation {
    /// A model or the caption parser can miss a second branch or an address
    /// on a nonadjacent line. Keep the evidence in Review in either case.
    static func supportsConfirmation(_ record: SaveMemoryRecord, lines: [String]) -> Bool {
        guard let name = record.placeName, !lines.isEmpty, lines.count < 80 else { return false }
        let visible = SocialOCRCandidateHeuristics.visualCandidates(from: lines)
        guard visible.count == 1, exactKey(visible[0].name) == exactKey(name) else { return false }
        let address = exactKey(record.address ?? "")
        let key = exactKey(name).filter { $0.isLetter || $0.isNumber }
        let boxed = exactKey(name.replacingOccurrences(of: " ", with: "一"))
        for line in lines {
            guard line.count <= 320,
                  line.range(of: SocialOCRCandidateHeuristics.listPrefix, options: .regularExpression) == nil else { return false }
            let prefix = #"^\s*(?:[📍📌●◎•]\s*)?(?:營業|营业)?地址\s*[:：｜|]?\s*"#
            let street = line.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
            if street != line || SocialOCRCandidateHeuristics.containsAddress(line) {
                guard !address.isEmpty, exactKey(street) == address else { return false }
            } else if line.contains("店") {
                // Examine every branch ending, including within hashtags and
                // captions that the visual parser does not treat as names.
                let residual = exactKey(line).filter { $0.isLetter || $0.isNumber }
                    .replacingOccurrences(of: key, with: " ")
                    .replacingOccurrences(of: boxed, with: " ")
                guard residual.range(of: #"(?:\p{Han}{2}|[a-z\d]{2})店|店(?![\p{L}\d])"#, options: .regularExpression) == nil else { return false }
            }
        }
        return true
    }

    static func proposedPin(for candidate: PlaceReviewCandidate, matches: [CanonicalPlaceRecord]) -> PlaceReviewCandidate? {
        guard candidate.status == "review", !candidate.isUnplacedInbox else { return nil }
        let key = exactKey(candidate.name)
        let street = exactKey(candidate.address)
        guard key.count >= 3 else { return nil }
        let possible = matches.filter { record in
            guard let address = record.address, !address.isEmpty else { return false }
            // The discovery index deliberately removes parentheticals. Here
            // they can contain a branch, so require a stricter second pass.
            let sameName = exactKey(record.canonicalName) == key
            if !street.isEmpty {
                guard exactKey(address) == street else { return false }
                return sameName || (record.aliases ?? []).contains { exactKey($0) == key }
            }
            let landmark = ["attraction", "night_market", "park", "museum"].contains(record.category)
            let branch = candidate.name.range(of: #"[（( ·-][\p{Han}A-Za-z0-9]{1,12}店[）)]?$"#, options: .regularExpression) != nil
            return sameName && (landmark || branch)
        }
        guard possible.count == 1, let record = possible.first,
              record.coordPrecision == "rooftop", let address = record.address else { return nil }
        var pin = candidate
        pin.name = record.canonicalName
        pin.address = address
        pin.latitude = record.canonicalWgs84.lat
        pin.longitude = record.canonicalWgs84.lng
        pin.googlePlaceId = record.externalRefs.googlePlaceId
        guard pin.hasReliableCoordinates else { return nil }
        return pin
    }

    private static func exactKey(_ value: String) -> String {
        let folded = SocialOCRCandidateHeuristics.strippingInvisibleFormatters(value)
            .precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "臺", with: "台").lowercased()
        return (folded.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? folded)
            .filter { !$0.isWhitespace && $0 != "(" && $0 != ")" }
    }

    static func run(
        record: SaveMemoryRecord,
        snapshot: SaveActiveOwnerSnapshot,
        vault: SaveLocalVaultService = .shared,
        store: CanonicalSocialConsensusStore = .shared,
        confirm: (PlaceReviewCandidate) async throws -> Void
    ) async throws -> Place? {
        guard record.state == .reviewCandidate, record.ownerSubject == snapshot.ownerSubject else { return nil }
        await store.waitForBundledSnapshot()
        let auth = PrivyAuthService.shared
        try auth.revalidateActiveOwner(snapshot)
        guard snapshot.ownerSubject == auth.currentUserId else { return nil }
        let owner = snapshot.ownerSubject
        func readBack() throws -> PlaceReviewCandidate? {
            try vault.reviewCandidates(belongingTo: owner).first { $0.id == record.id }
        }
        guard let original = try readBack(),
              original.ownerSubject == owner, original.name == record.placeName, original.address == (record.address ?? ""),
              let pin = proposedPin(for: original, matches: store.screenshotMatches(named: original.name)) else { return nil }
        try Task.checkCancellation()
        try await confirm(pin)
        try Task.checkCancellation()
        try auth.revalidateActiveOwner(snapshot)

        // Only fetch the caller's saved places. A full map load would also
        // import unrelated pending shares from a background shortcut.
        let remote: [Place]
        if let owner {
            remote = try await SupabaseService.shared.fetchPlaces(for: owner)
        } else {
            remote = []
        }
        try Task.checkCancellation()
        try auth.revalidateActiveOwner(snapshot)
        guard auth.currentUserId == owner, try readBack() == original else {
            throw SaveLocalVaultError.invalidLocalReviewDecision
        }
        let local = try vault.confirmedPlaces(belongingTo: owner)
        let map = MapViewModel(
            saveLocalVaultService: vault,
            entitlementResolvedProvider: { owner == nil || SaveEntitlementStore.shared.hasAuthoritativeSavedPlaceTier },
            usesRemotePersistence: owner != nil
        )
        map.places = Place.consolidated(remote + local)
        return try await map.saveReviewCandidateAsPlace(pin)
    }
}

@available(iOS 18, *)
extension SaveScreenshotIntent {
    func askToSave(_ pin: PlaceReviewCandidate, language: AppLanguage) async throws {
        let save = language.localized(english: "Save to map", traditionalChinese: "收藏到地圖",
                                      simplifiedChinese: "收藏到地图", japanese: "地図に保存", korean: "지도에 저장")
        let later = language.localized(english: "Not now", traditionalChinese: "稍後再說",
                                       simplifiedChinese: "暂不收藏", japanese: "あとで", korean: "나중에")
        let action = ConfirmationActionName.custom(
            acceptLabel: LocalizedStringResource(stringLiteral: save), acceptAlternatives: [],
            denyLabel: LocalizedStringResource(stringLiteral: later), denyAlternatives: []
        )
        try await requestConfirmation(actionName: action) {
            ScreenshotPinLabel(name: pin.name, address: pin.address, saved: false)
        }
    }
}

struct ScreenshotPinLabel: View {
    let name: String
    let address: String
    let saved: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: saved ? "checkmark.circle.fill" : "mappin.and.ellipse")
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).font(.headline)
                Text(verbatim: address).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }
}
