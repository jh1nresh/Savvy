import Foundation
import CoreLocation

// MARK: - Place

struct Place: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var googlePlaceId: String?
    var category: PlaceCategory
    var status: PlaceStatus
    var rating: Double?
    var note: String?
    var sourceUrl: String?
    var sourcePlatform: SourcePlatform
    var coordinateSystem: PlaceCoordinateSystem? = nil
    var locationProvider: PlaceMatchProvider? = nil
    var providerPlaceId: String? = nil
    var providerMapUrl: String? = nil
    var sourceImageUrl: String?
    var businessPhotoUrls: [String]? = nil
    var extractedDishes: [String]?
    var priceRange: String?
    var recommender: String?
    var googleRating: Double?
    var googlePriceLevel: Int?
    var openingHours: String?
    var createdAt: Date
    var visibility: PlaceVisibility? = nil
    var socialSignal: PlaceSocialSignal? = nil
    var placeHighlights: [String]? = nil
    var recommendedItems: [RecommendedItem]? = nil
    var vibeTags: [String]? = nil
    var accessNotes: [String]? = nil
    var sourceHandle: String? = nil
    var mergedPlaceIDs: [UUID]? = nil
    /// Extra source lines that must survive a remote reload without being
    /// written into the user-facing `note` shown as "Your saved memory".
    var additionalSourceEvidence: [String]? = nil
    /// Optional server-side city column (`places.city`) preserved across GET/POST/PATCH.
    var city: String? = nil
    /// Structured opening-hours spans persisted in `places.memory_meta` (zero extra Google calls on reload).
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    /// Full weekday opening-hours lines persisted in `places.memory_meta`.
    var weekdayHours: [String]? = nil
    /// Whether Google Places / QuickFacts reported the venue as reservable.
    var reservable: Bool? = nil
    /// Direct booking URL (e.g. inline.app, opentable, tablecheck, resy) persisted in `places.memory_meta`.
    var bookingUrl: String? = nil
    /// Booking provider slug (e.g. `"inline"`, `"opentable"`) persisted in `places.memory_meta`.
    var bookingProvider: String? = nil
    /// Timestamp when structured hours/booking metadata was last refreshed.
    var hoursRefreshedAt: Date? = nil
    /// Timestamp when Google Places enrichment last ran (30-day cooldown persisted in `places.memory_meta`).
    var enrichedAt: Date? = nil
    /// Authoritative user check-in timestamp persisted in `places.memory_meta` (synced across devices).
    var visitedAt: Date? = nil
    /// Structured merged source endorsements beyond the primary `sourceUrl` / `sourceHandle`.
    var mergedSources: [PlaceSourceRecord]? = nil

    var savedIDs: Set<UUID> { Set([id] + (mergedPlaceIDs ?? [])) }

    var savedOpeningPeriods: [SavePlaceOpeningPeriod] { openingPeriods ?? [] }

    var structuredOpeningHours: SavePlaceOpeningHours? {
        guard let openingPeriods, !openingPeriods.isEmpty else { return nil }
        return SavePlaceOpeningHours(periods: openingPeriods)
    }

    func isOpenNow(at date: Date = Date(), calendar: Calendar = .current) -> Bool? {
        structuredOpeningHours?.isOpen(at: date, calendar: calendar)
    }

    func nextClosingLabel(
        at date: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .english
    ) -> String? {
        structuredOpeningHours?.nextClosingLabel(at: date, calendar: calendar, language: language)
    }

    /// Deduplicated structured sources (primary + merged) for UI display and endorsement attribution.
    var allSources: [PlaceSourceRecord] {
        var combined: [PlaceSourceRecord] = []
        let primaryHandle = SaveSourceHandle.displayable(sourceHandle ?? recommender)
        let primaryURL = sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (primaryURL?.isEmpty == false) || primaryHandle != nil || sourcePlatform != .other {
            combined.append(PlaceSourceRecord(
                platform: sourcePlatform,
                sourceUrl: (primaryURL?.isEmpty == false) ? primaryURL : nil,
                handle: primaryHandle,
                savedAt: createdAt
            ))
        }
        if let mergedSources {
            combined.append(contentsOf: mergedSources)
        }
        return Self.deduplicatedSourceRecords(combined)
    }

    /// Distinct endorsement count across creators and source URLs (primary + structured
    /// `mergedSources` + legacy `additionalSourceEvidence`), deduplicating repeated saves
    /// from the same creator or the same normalized URL. Minimum 1 for any saved place.
    var sourceCount: Int {
        // Fast path: 95%+ of stamps have no merged sources or extra evidence lines -> O(1), zero allocations.
        guard (mergedSources?.isEmpty == false) || (additionalSourceEvidence?.isEmpty == false) else {
            return 1
        }
        var seenHandles = Set<String>()
        var seenURLs = Set<String>()
        var count = 0

        func register(handle rawHandle: String?, url rawURL: String?) {
            let handle = SaveSourceHandle.displayable(rawHandle)?.lowercased()
            let normalizedURL = rawURL.flatMap(Self.normalizedSourceIdentityURL)
            guard handle != nil || normalizedURL != nil else { return }
            if let handle, seenHandles.contains(handle) {
                if let normalizedURL { seenURLs.insert(normalizedURL) }
                return
            }
            if let normalizedURL, seenURLs.contains(normalizedURL) {
                if let handle { seenHandles.insert(handle) }
                return
            }
            count += 1
            if let handle { seenHandles.insert(handle) }
            if let normalizedURL { seenURLs.insert(normalizedURL) }
        }

        register(handle: sourceHandle ?? recommender, url: sourceUrl)
        for source in mergedSources ?? [] {
            register(handle: source.handle, url: source.sourceUrl)
        }
        // Account for legacy merges persisted only as evidence lines before structured `sources`.
        for line in savedAdditionalSourceEvidence {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = trimmed.range(of: "Source URL:", options: [.anchored, .caseInsensitive]) {
                let raw = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                register(handle: nil, url: raw)
            } else if let range = trimmed.range(of: "Creator handle:", options: [.anchored, .caseInsensitive]) {
                let raw = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                register(handle: raw, url: nil)
            } else if let range = trimmed.range(of: "Source handle:", options: [.anchored, .caseInsensitive]) {
                let raw = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                register(handle: raw, url: nil)
            }
        }
        return max(1, count)
    }

    func mergingSources(from other: Place) -> Place {
        var merged = self
        let aliases = Array(savedIDs.union(other.savedIDs).subtracting([id])).sorted { $0.uuidString < $1.uuidString }
        merged.mergedPlaceIDs = aliases.isEmpty ? nil : aliases
        // A fresh copy of the same record owns its edits, including cleared notes.
        merged.createdAt = min(createdAt, other.createdAt)
        let primaryURL = sourceUrl ?? other.sourceUrl
        // Same-id remote+local reloads must still union evidence and structured
        // memory. Different-id merges can also lift the other stamp's note
        // lines into additional evidence; same-id keeps `self.note`.
        // Empty arrays are deliberate clears and must not be restored from the
        // other copy; nil means unknown and can take the other side.
        if id == other.id {
            merged.additionalSourceEvidence = Self.mergingExplicitList(
                additionalSourceEvidence,
                other.additionalSourceEvidence
            )?.filter { line in
                guard let primaryURL, !primaryURL.isEmpty else { return true }
                return line != "Source URL: \(primaryURL)"
            }
            merged.placeHighlights = Self.mergingExplicitList(placeHighlights, other.placeHighlights)
            merged.vibeTags = Self.mergingExplicitList(vibeTags, other.vibeTags)
            merged.accessNotes = Self.mergingExplicitList(accessNotes, other.accessNotes)
            merged.recommendedItems = Self.mergingExplicitRecommendedItems(recommendedItems, other.recommendedItems)
            if let items = merged.recommendedItems {
                merged.extractedDishes = items.map(\.name)
            }
        } else {
            let extraEvidence = other.incomingEvidence(excludingNote: note)
            merged.additionalSourceEvidence = (savedAdditionalSourceEvidence + extraEvidence)
                .filter { line in
                    guard let primaryURL, !primaryURL.isEmpty else { return true }
                    return line != "Source URL: \(primaryURL)"
                }
                .removingDuplicates()
                .nilIfEmpty
            merged.placeHighlights = (savedPlaceHighlights + other.savedPlaceHighlights).removingDuplicates().nilIfEmpty
            merged.vibeTags = (savedVibeTags + other.savedVibeTags).removingDuplicates().nilIfEmpty
            merged.accessNotes = (savedAccessNotes + other.savedAccessNotes).removingDuplicates().nilIfEmpty
            merged.recommendedItems = Self.mergingRecommendedItems(savedRecommendedItems, with: other.savedRecommendedItems)
            merged.extractedDishes = merged.savedRecommendedItems.map(\.name).nilIfEmpty
        }
        merged.sourceUrl = sourceUrl ?? other.sourceUrl
        if sourceUrl == nil { merged.sourcePlatform = other.sourcePlatform }
        merged.recommender = recommender ?? other.recommender
        merged.googlePlaceId = googlePlaceId ?? other.googlePlaceId
        merged.sourceImageUrl = sourceImageUrl ?? other.sourceImageUrl
        merged.businessPhotoUrls = (businessPhotoURLStrings + other.businessPhotoURLStrings).removingDuplicates()
        merged.rating = rating ?? other.rating
        merged.googleRating = googleRating ?? other.googleRating
        merged.priceRange = priceRange ?? other.priceRange
        merged.openingHours = openingHours ?? other.openingHours
        merged.city = city ?? other.city

        let otherHoursAreFresher: Bool = {
            switch (hoursRefreshedAt, other.hoursRefreshedAt) {
            case (nil, .some): return true
            case (.some(let lhs), .some(let rhs)): return rhs > lhs
            default: return false
            }
        }()
        let selfHasPeriods = openingPeriods?.isEmpty == false
        let otherHasPeriods = other.openingPeriods?.isEmpty == false
        let tookOtherPeriods = otherHasPeriods && (!selfHasPeriods || otherHoursAreFresher)
        if tookOtherPeriods, let otherPeriods = other.openingPeriods {
            merged.openingPeriods = otherPeriods
        } else {
            merged.openingPeriods = openingPeriods ?? other.openingPeriods
        }
        if let otherWeekdays = other.weekdayHours, !otherWeekdays.isEmpty,
           (weekdayHours?.isEmpty != false || otherHoursAreFresher) {
            merged.weekdayHours = otherWeekdays
            if merged.openingHours == nil || otherHoursAreFresher {
                merged.openingHours = otherWeekdays.joined(separator: "\n")
            }
        } else {
            merged.weekdayHours = weekdayHours ?? other.weekdayHours
        }
        if otherHoursAreFresher, let otherReservable = other.reservable {
            merged.reservable = otherReservable
        } else {
            merged.reservable = reservable ?? other.reservable
        }
        merged.bookingUrl = bookingUrl ?? other.bookingUrl
        merged.bookingProvider = bookingProvider ?? other.bookingProvider
        if tookOtherPeriods {
            merged.hoursRefreshedAt = other.hoursRefreshedAt
        } else if selfHasPeriods {
            merged.hoursRefreshedAt = hoursRefreshedAt
        } else {
            switch (hoursRefreshedAt, other.hoursRefreshedAt) {
            case (.some(let lhs), .some(let rhs)):
                merged.hoursRefreshedAt = max(lhs, rhs)
            default:
                merged.hoursRefreshedAt = hoursRefreshedAt ?? other.hoursRefreshedAt
            }
        }
        if id == other.id {
            merged.visitedAt = visitedAt ?? other.visitedAt
        } else {
            switch (visitedAt, other.visitedAt) {
            case (.some(let lhs), .some(let rhs)):
                merged.visitedAt = max(lhs, rhs)
            default:
                merged.visitedAt = visitedAt ?? other.visitedAt
            }
        }
        switch (enrichedAt, other.enrichedAt) {
        case (.some(let lhs), .some(let rhs)):
            merged.enrichedAt = max(lhs, rhs)
        default:
            merged.enrichedAt = enrichedAt ?? other.enrichedAt
        }
        merged.mergedSources = Self.mergingPlaceSources(primary: self, incoming: other)
        return merged
    }

    /// Keep recipient memory and adopt the server identity so later edits
    /// hit the inserted row instead of a local-only UUID.
    func rekeyed(to newID: UUID) -> Place {
        guard id != newID else { return self }
        var aliases = Set(mergedPlaceIDs ?? [])
        aliases.insert(id)
        aliases.remove(newID)
        return Place(
            id: newID,
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: googlePlaceId,
            category: category,
            status: status,
            rating: rating,
            note: note,
            sourceUrl: sourceUrl,
            sourcePlatform: sourcePlatform,
            coordinateSystem: coordinateSystem,
            locationProvider: locationProvider,
            providerPlaceId: providerPlaceId,
            providerMapUrl: providerMapUrl,
            sourceImageUrl: sourceImageUrl,
            businessPhotoUrls: businessPhotoUrls,
            extractedDishes: extractedDishes,
            priceRange: priceRange,
            recommender: recommender,
            googleRating: googleRating,
            googlePriceLevel: googlePriceLevel,
            openingHours: openingHours,
            createdAt: createdAt,
            visibility: visibility,
            socialSignal: socialSignal,
            placeHighlights: placeHighlights,
            recommendedItems: recommendedItems,
            vibeTags: vibeTags,
            accessNotes: accessNotes,
            sourceHandle: sourceHandle,
            mergedPlaceIDs: aliases.sorted { $0.uuidString < $1.uuidString },
            additionalSourceEvidence: additionalSourceEvidence,
            city: city,
            openingPeriods: openingPeriods,
            weekdayHours: weekdayHours,
            reservable: reservable,
            bookingUrl: bookingUrl,
            bookingProvider: bookingProvider,
            hoursRefreshedAt: hoursRefreshedAt,
            enrichedAt: enrichedAt,
            visitedAt: visitedAt,
            mergedSources: mergedSources
        )
    }

    /// Attach a Review clue to an already-saved stamp. Evidence, extra URLs,
    /// and structured fields go through `mergingSources` so nothing is dropped
    /// before the clue is deleted. Stamp order (`createdAt`) stays put.
    /// A stamp that already has a displayable handle keeps it; a different
    /// clue handle is stored as durable `Creator handle:` evidence instead of
    /// replacing the stamp's attribution. The stamp's user-facing `note` is
    /// left unchanged.
    func attachingReviewClue(_ clue: PlaceReviewCandidate) -> Place {
        var incoming = Place.from(clue)
        let clueHandle = SaveSourceHandle.displayable(incoming.sourceHandle)
            ?? SaveSourceHandle.displayable(incoming.recommender)
            ?? SaveSourceHandle.displayable(clue.sourceHandle)
        incoming.sourceHandle = clueHandle
        incoming.recommender = clueHandle
        var merged = mergingSources(from: incoming)
        merged.createdAt = createdAt
        let stampHandle = SaveSourceHandle.displayable(sourceHandle)
            ?? SaveSourceHandle.displayable(recommender)
        if let stampHandle {
            merged.sourceHandle = SaveSourceHandle.displayable(sourceHandle)
            merged.recommender = SaveSourceHandle.displayable(recommender) ?? stampHandle
            if let clueHandle, clueHandle.caseInsensitiveCompare(stampHandle) != .orderedSame {
                merged = merged.appendingAdditionalEvidence("Creator handle: @\(clueHandle)")
            }
        } else {
            merged.sourceHandle = clueHandle
            merged.recommender = clueHandle
        }
        return merged
    }

    func hasStructuredDetails(unlike previous: Place?) -> Bool {
        savedPlaceHighlights != (previous?.savedPlaceHighlights ?? [])
            || savedVibeTags != (previous?.savedVibeTags ?? [])
            || savedAccessNotes != (previous?.savedAccessNotes ?? [])
            || savedRecommendedItems != (previous?.savedRecommendedItems ?? [])
    }

    func hasAdditionalEvidence(unlike previous: Place?) -> Bool {
        savedAdditionalSourceEvidence != (previous?.savedAdditionalSourceEvidence ?? [])
    }

    private static func mergingRecommendedItems(_ primary: [RecommendedItem], with other: [RecommendedItem]) -> [RecommendedItem] {
        var items = primary
        for item in other {
            if let index = items.firstIndex(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
                if items[index].price == nil { items[index].price = item.price }
            } else {
                items.append(item)
            }
        }
        return items
    }

    /// Same-id reload: nil is unknown, `[]` is a deliberate clear.
    private static func mergingExplicitList(_ primary: [String]?, _ other: [String]?) -> [String]? {
        switch (primary, other) {
        case (nil, nil): return nil
        case (nil, let other): return other
        case (let primary, nil): return primary
        case (let primary?, let other?):
            if primary.isEmpty || other.isEmpty { return [] }
            return (primary + other).removingDuplicates()
        }
    }

    private static func mergingExplicitRecommendedItems(
        _ primary: [RecommendedItem]?,
        _ other: [RecommendedItem]?
    ) -> [RecommendedItem]? {
        switch (primary, other) {
        case (nil, nil): return nil
        case (nil, let other): return other
        case (let primary, nil): return primary
        case (let primary?, let other?):
            if primary.isEmpty || other.isEmpty { return [] }
            return mergingRecommendedItems(primary, with: other)
        }
    }

    /// Wire value for `places.note`. That column is plain user memory
    /// (`placeClaims` analysisSummary and save-rn `mapPlace` read it as text).
    /// Extra clue evidence, highlights, vibe, access, and priced recommended
    /// items live in `places.memory_meta`, not in `note`.
    func wireNoteForPersistence() -> String? {
        userFacingNote
    }

    func memoryMetaForPersistence() -> PlaceMemoryMeta? {
        let hasExplicitFields = additionalSourceEvidence != nil
            || placeHighlights != nil
            || recommendedItems != nil
            || vibeTags != nil
            || accessNotes != nil
            || openingPeriods != nil
            || weekdayHours != nil
            || reservable != nil
            || bookingUrl != nil
            || bookingProvider != nil
            || hoursRefreshedAt != nil
            || enrichedAt != nil
            || visitedAt != nil
            || mergedSources != nil
        guard hasExplicitFields else { return nil }
        let additional = (additionalSourceEvidence ?? []).filter { !Self.isGeneratedEvidenceLine($0) }
        return PlaceMemoryMeta(
            v: 1,
            evidence: additionalSourceEvidence == nil ? nil : additional,
            highlights: placeHighlights,
            recommended: recommendedItems,
            vibe: vibeTags,
            access: accessNotes,
            openingPeriods: openingPeriods,
            weekdayHours: weekdayHours,
            reservable: reservable,
            bookingUrl: bookingUrl,
            bookingProvider: bookingProvider,
            hoursRefreshedAt: hoursRefreshedAt.map(PlaceMetaDateCoder.encode),
            enrichedAt: enrichedAt.map(PlaceMetaDateCoder.encode),
            visitedAt: visitedAt.map(PlaceMetaDateCoder.encode),
            sources: mergedSources
        )
    }

    private static func mergingPlaceSources(primary: Place, incoming: Place) -> [PlaceSourceRecord]? {
        var collected: [PlaceSourceRecord] = primary.mergedSources ?? []
        if let incomingMerged = incoming.mergedSources {
            collected.append(contentsOf: incomingMerged)
        }
        if primary.id != incoming.id {
            let incomingURL = incoming.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
            let incomingHandle = SaveSourceHandle.displayable(incoming.sourceHandle ?? incoming.recommender)
            let primaryURL = primary.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
            let primaryHandle = SaveSourceHandle.displayable(primary.sourceHandle ?? primary.recommender)
            let sameURL = incomingURL.flatMap(normalizedSourceIdentityURL) != nil
                && incomingURL.flatMap(normalizedSourceIdentityURL) == primaryURL.flatMap(normalizedSourceIdentityURL)
            let sameHandle = incomingHandle != nil && primaryHandle != nil
                && incomingHandle!.caseInsensitiveCompare(primaryHandle!) == .orderedSame
            if (incomingURL?.isEmpty == false || incomingHandle != nil) && !(sameURL && (incomingHandle == nil || sameHandle)) {
                collected.append(PlaceSourceRecord(
                    platform: incoming.sourcePlatform,
                    sourceUrl: (incomingURL?.isEmpty == false) ? incomingURL : nil,
                    handle: incomingHandle,
                    savedAt: incoming.createdAt
                ))
            }
        }
        let primaryNormURL = primary.sourceUrl.flatMap(normalizedSourceIdentityURL)
        let primaryLowerHandle = SaveSourceHandle.displayable(primary.sourceHandle ?? primary.recommender)?.lowercased()
        let filtered = deduplicatedSourceRecords(collected).filter { record in
            let recordURL = record.sourceUrl.flatMap(normalizedSourceIdentityURL)
            let recordHandle = SaveSourceHandle.displayable(record.handle)?.lowercased()
            let matchesPrimaryURL = recordURL != nil && recordURL == primaryNormURL
            let matchesPrimaryHandle = recordHandle != nil && recordHandle == primaryLowerHandle
            if matchesPrimaryURL && (recordHandle == nil || matchesPrimaryHandle) {
                return false
            }
            if recordURL == nil && matchesPrimaryHandle {
                return false
            }
            return true
        }
        return filtered.isEmpty ? nil : filtered
    }

    private static func deduplicatedSourceRecords(_ records: [PlaceSourceRecord]) -> [PlaceSourceRecord] {
        var result: [PlaceSourceRecord] = []
        var seenKeys = Set<String>()
        for record in records {
            let normURL = record.sourceUrl.flatMap(normalizedSourceIdentityURL) ?? ""
            let normHandle = SaveSourceHandle.displayable(record.handle)?.lowercased() ?? ""
            guard !normURL.isEmpty || !normHandle.isEmpty || record.platform != .other else { continue }
            let key = "\(record.platform.rawValue)|\(normHandle)|\(normURL)"
            if seenKeys.insert(key).inserted {
                result.append(record)
            }
        }
        return result
    }

    static func normalizedSourceIdentityURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        components.scheme = scheme
        components.host = host
        if let items = components.queryItems {
            let filtered = items.filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_")
                    && !["fbclid", "gclid", "igsh", "igshid", "mc_cid", "mc_eid"].contains(name)
            }
            .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        if components.path.count > 1, components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        return components.url?.absoluteString
    }

    /// User-authored memory only. Leftover `SavvyMemory/1` envelopes written
    /// by earlier builds are decoded so JSON never surfaces as the note.
    var userFacingNote: String? {
        Self.decodedWireNote(note).note
    }

    var durableStructuredEvidence: [String] {
        savedPlaceHighlights.map { "Highlight: \($0)" }
            + savedRecommendedItems.map { "Highlight: Recommended item: \($0.displayText)" }
            + savedVibeTags.map { "Vibe: \($0)" }
            + savedAccessNotes.map { "Access: \($0)" }
    }

    /// Stable venue identity with every original ID retained for old trip stops.
    static func consolidated(_ places: [Place]) -> [Place] {
        guard places.count > 1 else { return places }

        struct ProviderKey: Hashable {
            let provider: PlaceMatchProvider
            let placeID: String
        }

        @inline(__always)
        func trimmedNonEmpty(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let ordered = places.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }

        var result: [Place] = []
        result.reserveCapacity(ordered.count)
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(ordered.count)
        var indicesByProvider: [ProviderKey: [Int]] = [:]
        var indicesByGoogleID: [String: [Int]] = [:]
        var indicesByName: [String: [Int]] = [:]
        indicesByName.reserveCapacity(ordered.count)

        func register(_ place: Place, at index: Int, normalizedName: String) {
            indexByID[place.id] = index
            if let provider = place.locationProvider,
               let providerID = trimmedNonEmpty(place.providerPlaceId) {
                let key = ProviderKey(provider: provider, placeID: providerID)
                if indicesByProvider[key]?.last != index {
                    indicesByProvider[key, default: []].append(index)
                }
            }
            if let googleID = trimmedNonEmpty(place.googlePlaceId) {
                if indicesByGoogleID[googleID]?.last != index {
                    indicesByGoogleID[googleID, default: []].append(index)
                }
            }
            if !normalizedName.isEmpty {
                if indicesByName[normalizedName]?.last != index {
                    indicesByName[normalizedName, default: []].append(index)
                }
            }
        }

        for place in ordered {
            let normalizedName = place.name.normalizedVenueIdentity
            var bestMatch: Int?

            func consider(_ candidateIndex: Int) {
                if let current = bestMatch, candidateIndex >= current { return }
                if result[candidateIndex].matches(place) {
                    bestMatch = candidateIndex
                }
            }

            if let idIndex = indexByID[place.id] {
                consider(idIndex)
            }
            if let provider = place.locationProvider,
               let providerID = trimmedNonEmpty(place.providerPlaceId),
               let bucket = indicesByProvider[ProviderKey(provider: provider, placeID: providerID)] {
                for idx in bucket { consider(idx) }
            }
            if let googleID = trimmedNonEmpty(place.googlePlaceId),
               let bucket = indicesByGoogleID[googleID] {
                for idx in bucket { consider(idx) }
            }
            if !normalizedName.isEmpty,
               let bucket = indicesByName[normalizedName] {
                for idx in bucket { consider(idx) }
            }

            if let index = bestMatch {
                let merged = result[index].mergingSources(from: place)
                result[index] = merged
                register(merged, at: index, normalizedName: merged.name.normalizedVenueIdentity)
            } else {
                let index = result.count
                result.append(place)
                register(place, at: index, normalizedName: normalizedName)
            }
        }

        return result.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var savedRecommendedItems: [RecommendedItem] {
        if let recommendedItems { return recommendedItems }
        return (extractedDishes ?? []).map { RecommendedItem(name: $0, price: nil) }
    }

    var savedPlaceHighlights: [String] { placeHighlights ?? [] }
    var savedVibeTags: [String] { vibeTags ?? [] }
    var savedAccessNotes: [String] { accessNotes ?? [] }
    var savedSourceHandle: String? { sourceHandle ?? recommender }
    var savedAdditionalSourceEvidence: [String] { additionalSourceEvidence ?? [] }

    var noteLines: [String] {
        (note ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func incomingEvidence(excludingNote excludedNote: String?) -> [String] {
        var lines = savedAdditionalSourceEvidence
        lines.append(contentsOf: noteLines)
        if let sourceUrl, !sourceUrl.isEmpty {
            lines.append("Source URL: \(sourceUrl)")
        }
        let excluded = excludedNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty, line != excluded else { return false }
                return !Self.isGeneratedEvidenceLine(line) && !Self.isStructuredEvidenceLine(line)
            }
            .removingDuplicates()
    }

    func appendingAdditionalEvidence(_ line: String) -> Place {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return self }
        var extra = savedAdditionalSourceEvidence
        if extra.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return self
        }
        extra.append(trimmed)
        var copy = self
        copy.additionalSourceEvidence = extra.nilIfEmpty
        return copy
    }

    static func classifiedSourceLines(_ lines: [String]) -> (note: String?, additional: [String]) {
        var noteLines: [String] = []
        var additional: [String] = []
        for raw in lines.flatMap({ $0.components(separatedBy: .newlines) }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix(memoryNoteEnvelopeMarker) { continue }
            if SavvyGeneratedLine.isMarked(line) {
                let unmarked = SavvyGeneratedLine.unmarked(line)
                if isProviderOriginEvidenceLine(unmarked) {
                    additional.append(unmarked)
                }
                continue
            }
            if isPipelineDiagnosticLine(line) || isStructuredEvidenceLine(line) { continue }
            if isProviderOriginEvidenceLine(line) {
                additional.append(line)
                continue
            }
            if isURLEvidenceLine(line) || isDurableReceiptLine(line) {
                additional.append(line)
                continue
            }
            if let evidence = labeledEvidenceValue(line) {
                additional.append(evidence)
                continue
            }
            if let userNote = labeledUserNoteValue(line) {
                noteLines.append(userNote)
                continue
            }
            noteLines.append(line)
        }
        return (
            noteLines.isEmpty ? nil : noteLines.joined(separator: "\n"),
            additional.removingDuplicates()
        )
    }

    static func decodedWireNote(_ raw: String?) -> (
        note: String?,
        additional: [String],
        highlights: SocialPlaceStructuredHighlights
    ) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return (nil, [], .empty)
        }
        if let envelope = decodeMemoryNoteEnvelope(trimmed) {
            let note = envelope.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                (note?.isEmpty == false) ? note : nil,
                envelope.evidence ?? [],
                SocialPlaceStructuredHighlights(
                    placeHighlights: envelope.highlights ?? [],
                    recommendedItems: envelope.recommended ?? [],
                    vibeTags: envelope.vibe ?? [],
                    accessNotes: envelope.access ?? []
                )
            )
        }
        // Never reclassify a multi-line user note. Older labeled-wire
        // dumps stay visible as the user's memory rather than stripping
        // lines that begin with Highlight:/Vibe:/Evidence:/Access:.
        return (trimmed, [], .empty)
    }

    static func isGeneratedEvidenceLine(_ line: String) -> Bool {
        SavvyGeneratedLine.isMarked(line) || isPipelineDiagnosticLine(line)
    }

    static func isPipelineDiagnosticLine(_ line: String) -> Bool {
        pipelineDiagnosticPrefixes.contains { prefix in
            line.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
        }
    }

    static func isProviderOriginEvidenceLine(_ line: String) -> Bool {
        providerOriginEvidencePrefixes.contains { prefix in
            line.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
        }
    }

    static func isStructuredEvidenceLine(_ line: String) -> Bool {
        structuredEvidencePrefixes.contains { prefix in
            line.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
        }
    }

    static func isDurableReceiptLine(_ line: String) -> Bool {
        receiptEvidencePrefixes.contains { prefix in
            line.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
        }
    }

    static func isURLEvidenceLine(_ line: String) -> Bool {
        line.lowercased().hasPrefix("source url:") || line.hasPrefix("http://") || line.hasPrefix("https://")
    }

    private static func labeledEvidenceValue(_ line: String) -> String? {
        guard let range = line.range(of: "Evidence:", options: [.anchored, .caseInsensitive]) else { return nil }
        let value = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func labeledUserNoteValue(_ line: String) -> String? {
        guard let range = line.range(of: "User note:", options: [.anchored, .caseInsensitive]) else { return nil }
        let value = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func decodeMemoryNoteEnvelope(_ raw: String) -> MemoryNoteEnvelope? {
        guard raw.hasPrefix(memoryNoteEnvelopeMarker) else { return nil }
        let json = raw.dropFirst(memoryNoteEnvelopeMarker.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = json.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(MemoryNoteEnvelope.self, from: data),
              envelope.v == memoryNoteEnvelopeVersion else {
            return nil
        }
        return envelope
    }

    private static let memoryNoteEnvelopeMarker = "SavvyMemory/1"
    private static let memoryNoteEnvelopeVersion = 1

    /// Pipeline diagnostics that never become saved memory or Evidence Receipt.
    /// User-authored `Recommender:` / `Analysis method:` / `Verified coordinates`
    /// lines are not in this list; only `SavvyGenerated:` marks app-written copy.
    private static let pipelineDiagnosticPrefixes = [
        "Analysis pipeline:",
        "Evidence tier:",
        "Location clue:",
        "Google Places refined match:",
        "Google Places address:",
        "Google Places coordinates:",
        "Venue name:",
        "Category clue:",
        "Confidence:",
        "Debug:",
        "Diagnostic:",
        "Analysis failed:",
        "Source recovery failed:",
        "Stack trace:",
        "Intent:",
        "Public metadata venue anchor:",
        "Direct Amap map link:",
        "Direct Baidu Maps map link:",
        "Direct Apple Maps map link:",
        "Direct Google Places map link:",
        "Verified address:",
        "Verified WGS84 coordinates:",
        "Verified coordinates:",
        "Amap reference coordinates",
        "Baidu Maps reference coordinates",
    ]

    /// Map-provider lines written at save time. These belong on the Evidence
    /// Receipt, not in “Your saved memory”.
    private static let providerOriginEvidencePrefixes = [
        "Google Places result",
        "Google Places match",
        "Apple Maps result",
        "Apple Maps POI",
        "Amap result",
        "Baidu Maps result",
        "Search:",
        "Distance:",
        "External reviews:",
        "Google rating:",
        "Coordinate system:",
        "POI:",
        "Price:",
        "Hours:",
        "Address:",
    ]

    /// Evidence Receipt lines (DESIGN.md) kept in `additionalSourceEvidence`.
    private static let receiptEvidencePrefixes = [
        "Creator handle:",
        "Source handle:",
        "Address clue:",
    ]

    private static let structuredEvidencePrefixes = [
        "Highlight:",
        "Vibe:",
        "Access:",
    ]

    private struct MemoryNoteEnvelope: Codable {
        var v: Int
        var note: String?
        var evidence: [String]?
        var highlights: [String]?
        var recommended: [RecommendedItem]?
        var vibe: [String]?
        var access: [String]?
    }

    var coordinate: CLLocationCoordinate2D {
        mapKitCoordinate
    }

    var wgs84Coordinate: CLLocationCoordinate2D {
        let converted = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: latitude,
            longitude: longitude,
            coordinateSystem: resolvedCoordinateSystem.rawValue
        )
        return CLLocationCoordinate2D(latitude: converted.latitude, longitude: converted.longitude)
    }

    var mapKitCoordinate: CLLocationCoordinate2D {
        let projected = ChinaCoordinateTransform.mapKitCoordinate(
            latitude: latitude,
            longitude: longitude,
            coordinateSystem: resolvedCoordinateSystem.rawValue
        )
        return CLLocationCoordinate2D(latitude: projected.latitude, longitude: projected.longitude)
    }

    var resolvedCoordinateSystem: PlaceCoordinateSystem {
        coordinateSystem ?? .wgs84
    }

    var hasValidCoordinate: Bool {
        latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
            (latitude != 0 || longitude != 0)
    }

    var hasWGS84Coordinate: Bool {
        hasValidCoordinate && resolvedCoordinateSystem == .wgs84
    }

    var isMapKitMappable: Bool {
        hasValidCoordinate && Self.supportsMapProjection(resolvedCoordinateSystem, provider: locationProvider)
    }

    static func supportsMapProjection(_ system: PlaceCoordinateSystem, provider locationProvider: PlaceMatchProvider?) -> Bool {
        switch system {
        case .wgs84:
            return true
        case .gcj02:
            return locationProvider == .amap
        case .bd09:
            return locationProvider == .baidu
        }
    }

    var providerMapDestinationURL: URL? {
        Self.validAmapMapURL(from: providerMapUrl)
    }

    /// Backend `providerCoordinateFieldError` requires GCJ-02 + amap + POI
    /// id + `https://uri.amap.com/...`. Parking may omit the optional URL;
    /// synthesize the same marker form China resolution already emits.
    var confirmableProviderMapUrl: String? {
        if let url = providerMapDestinationURL {
            return url.absoluteString
        }
        guard locationProvider == .amap,
              resolvedCoordinateSystem == .gcj02,
              let providerID = providerPlaceId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !providerID.isEmpty,
              hasValidCoordinate else {
            return nil
        }
        return Self.synthesizedAmapMarkerURL(
            name: name,
            latitude: latitude,
            longitude: longitude
        )?.absoluteString
    }

    static func validAmapMapURL(from rawValue: String?) -> URL? {
        guard let rawValue = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawValue.isEmpty,
              let url = URL(string: rawValue),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "uri.amap.com" else {
            return nil
        }
        return url
    }

    static func synthesizedAmapMarkerURL(
        name: String,
        latitude: Double,
        longitude: Double
    ) -> URL? {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              latitude != 0 || longitude != 0 else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "uri.amap.com"
        components.path = "/marker"
        components.queryItems = [
            URLQueryItem(name: "position", value: "\(longitude),\(latitude)"),
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "src", value: "save"),
            URLQueryItem(name: "callnative", value: "1"),
        ]
        return components.url
    }

    var sourceEvidence: [String] {
        var evidence: [String] = []
        if let sourceUrl = sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sourceUrl.isEmpty {
            evidence.append("Source URL: \(sourceUrl)")
        }
        if let recommender = recommender?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recommender.isEmpty {
            evidence.append("Recommender: \(recommender)")
        }
        evidence += savedAdditionalSourceEvidence
        evidence += noteLines
        return evidence.removingDuplicates()
    }

    var primarySourceURL: URL? {
        if let sourceUrl = normalizedSourceURL(from: sourceUrl) {
            return sourceUrl
        }
        return sourceEvidence
            .flatMap(Self.urls)
            .first
    }

    var publicShareSourceURL: URL? {
        ShareRoutePayloadSanitizer.publicURL(from: primarySourceURL?.absoluteString)
    }

    var shareSubject: String {
        "Savvy Map Stamp: \(name)"
    }

    var saveShareURL: URL? {
        SharedPlaceData.from(place: self).toURL()
    }

    var shareText: String {
        var lines = [
            "Savvy Map Stamp",
            name,
            address,
            "Category: \(category.displayName)",
            "Status: \(status.memoryCardLabel)"
        ]

        if let rating = googleRating ?? rating {
            lines.append("Rating: \(String(format: "%.1f", rating))")
        }
        if let priceRange, !priceRange.isEmpty {
            lines.append("Price: \(priceRange)")
        }
        if let recommender, !recommender.isEmpty {
            lines.append("Recommended by: \(recommender)")
        }
        if let sourceURL = publicShareSourceURL {
            lines.append("Source: \(sourceURL.absoluteString)")
        }
        if let saveShareURL {
            lines.append("Open in Savvy: \(saveShareURL.absoluteString)")
        }
        return lines.joined(separator: "\n")
    }

    var shareMessage: String {
        var parts = [address, category.displayName]
        if let rating = googleRating ?? rating {
            parts.append(String(format: "%.1f stars", rating))
        }
        return parts.joined(separator: " · ")
    }

    var shareAreaLabel: String {
        if let resolved = SaveAddressLocality.resolve(address)?.label, !resolved.isEmpty {
            return resolved
        }
        let parts = address
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !SaveAddressLocality.isStandalonePostcodeToken($0) }
        if parts.count >= 2 { return parts[parts.count - 2] }
        return parts.first ?? ""
    }

    var appleMapsURL: URL? {
        guard isMapKitMappable else { return nil }
        let target = mapKitCoordinate
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: name),
            URLQueryItem(name: "ll", value: "\(target.latitude),\(target.longitude)")
        ]
        return components?.url
    }

    func matchesMapFeature(title: String, coordinate: CLLocationCoordinate2D) -> Bool {
        guard isMapKitMappable else { return false }
        let target = mapKitCoordinate
        let distance = CLLocation(latitude: target.latitude, longitude: target.longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        guard distance < 120 else { return false }

        let featureName = SavePlaceScriptNormalizer.convertSimplifiedToTraditional(title).normalizedMapMatchText
        let placeName = SavePlaceScriptNormalizer.convertSimplifiedToTraditional(name).normalizedMapMatchText
        let sameName = !featureName.isEmpty &&
            (featureName == placeName ||
             featureName.contains(placeName) ||
             placeName.contains(featureName))

        return sameName || distance < 20
    }

    var businessPhotoURLStrings: [String] {
        var values = businessPhotoUrls ?? []
        if let sourceImageUrl {
            values.append(sourceImageUrl)
        }
        return values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { GooglePlacesPhotoURL.isDisplayable($0) }
            .removingDuplicates()
    }

    var businessLookupName: String {
        name
            .replacingOccurrences(of: #"[（(].*?[）)]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedSourceURL(from rawValue: String?) -> URL? {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return nil }

        if let url = URL(string: raw), url.scheme != nil {
            return url
        }

        return URL(string: "https://\(raw)")
    }

    private static func urls(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector
            .matches(in: text, options: [], range: range)
            .compactMap(\.url)
            .filter { url in
                guard let scheme = url.scheme?.lowercased() else { return false }
                return scheme == "http" || scheme == "https"
            }
    }
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}

private extension Array where Element == String {
    func removingDuplicates() -> [String] {
        var seen: Set<String> = []
        return filter { seen.insert($0).inserted }
    }
}

private extension String {
    var normalizedMapMatchText: String {
        folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - Enums

enum PlaceCategory: String, Codable, CaseIterable, Hashable {
    case food, cafe, bar, attraction, stay, shopping

    /// Clip journal snapshot stores a string; restore the confirmed category.
    static func fromClipSnapshot(_ raw: String?) -> PlaceCategory {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = PlaceCategory(rawValue: value.lowercased()) {
            return exact
        }
        let lower = value.lowercased()
        if lower.contains("cafe") || lower.contains("coffee") || lower.contains("咖啡") { return .cafe }
        if lower.contains("bar") || lower.contains("酒") { return .bar }
        if lower.contains("stay") || lower.contains("hotel") || lower.contains("宿") { return .stay }
        if lower.contains("shop") || lower.contains("購") { return .shopping }
        if lower.contains("attraction") || lower.contains("museum") || lower.contains("景") { return .attraction }
        return .food
    }

    var displayName: String {
        switch self {
        case .food: return "Food"
        case .cafe: return "Cafe"
        case .bar: return "Bar"
        case .attraction: return "Attraction"
        case .stay: return "Stay"
        case .shopping: return "Shopping"
        }
    }

    func displayName(language: AppLanguage) -> String {
        switch self {
        case .food:
            return language.localized(
                english: "Food",
                traditionalChinese: "美食",
                simplifiedChinese: "美食",
                japanese: "グルメ",
                korean: "맛집"
            )
        case .cafe:
            return language.localized(
                english: "Cafe",
                traditionalChinese: "咖啡",
                simplifiedChinese: "咖啡",
                japanese: "カフェ",
                korean: "카페"
            )
        case .bar:
            return language.localized(
                english: "Bar",
                traditionalChinese: "酒吧",
                simplifiedChinese: "酒吧",
                japanese: "バー",
                korean: "바"
            )
        case .attraction:
            return language.localized(
                english: "Attraction",
                traditionalChinese: "景點",
                simplifiedChinese: "景点",
                japanese: "スポット",
                korean: "명소"
            )
        case .stay:
            return language.localized(
                english: "Stay",
                traditionalChinese: "住宿",
                simplifiedChinese: "住宿",
                japanese: "宿泊",
                korean: "숙소"
            )
        case .shopping:
            return language.localized(
                english: "Shopping",
                traditionalChinese: "購物",
                simplifiedChinese: "购物",
                japanese: "ショッピング",
                korean: "쇼핑"
            )
        }
    }

    /// Short punchy label arched along the top rim of focused die-cut map POI stickers.
    func mapStickerLabel(language: AppLanguage) -> String {
        switch self {
        case .food:
            return language.localized(
                english: "Food",
                traditionalChinese: "美食",
                simplifiedChinese: "美食",
                japanese: "グルメ",
                korean: "맛집"
            )
        case .cafe:
            return language.localized(
                english: "Cafe",
                traditionalChinese: "咖啡",
                simplifiedChinese: "咖啡",
                japanese: "カフェ",
                korean: "카페"
            )
        case .bar:
            return language.localized(
                english: "Bar",
                traditionalChinese: "酒吧",
                simplifiedChinese: "酒吧",
                japanese: "バー",
                korean: "바"
            )
        case .attraction:
            return language.localized(
                english: "Sight",
                traditionalChinese: "景點",
                simplifiedChinese: "景点",
                japanese: "観光",
                korean: "명소"
            )
        case .stay:
            return language.localized(
                english: "Stay",
                traditionalChinese: "住宿",
                simplifiedChinese: "住宿",
                japanese: "宿泊",
                korean: "숙소"
            )
        case .shopping:
            return language.localized(
                english: "Shop",
                traditionalChinese: "購物",
                simplifiedChinese: "购物",
                japanese: "お店",
                korean: "쇼핑"
            )
        }
    }

    var iconName: String {
        switch self {
        case .food: return "fork.knife"
        case .cafe: return "cup.and.saucer.fill"
        case .bar: return "wineglass.fill"
        case .attraction: return "star.fill"
        case .stay: return "bed.double.fill"
        case .shopping: return "bag.fill"
        }
    }
}

extension Place {
    private struct StickerSubtypeRule {
        let allowedCategories: Set<PlaceCategory>
        let keywords: [String]
        let english: String
        let traditionalChinese: String
        let simplifiedChinese: String
        let japanese: String
        let korean: String

        func label(language: AppLanguage) -> String {
            language.localized(
                english: english,
                traditionalChinese: traditionalChinese,
                simplifiedChinese: simplifiedChinese,
                japanese: japanese,
                korean: korean
            )
        }
    }

    private static let foodAndCafe: Set<PlaceCategory> = [.food, .cafe]
    private static let foodAndBar: Set<PlaceCategory> = [.food, .bar]
    private static let foodOnly: Set<PlaceCategory> = [.food]
    private static let barOnly: Set<PlaceCategory> = [.bar]
    private static let shoppingOnly: Set<PlaceCategory> = [.shopping]
    private static let attractionOnly: Set<PlaceCategory> = [.attraction]
    private static let stayOnly: Set<PlaceCategory> = [.stay]

    private static let explicitCoffeeKeywords: Set<String> = [
        "coffee", "espresso", "latte", "cafe", "roastery", "roaster", "cappuccino", "americano"
    ]
    private static let explicitCoffeeCJKTerms: [String] = ["咖啡", "珈琲", "手沖", "手冲", "烘豆"]

    private static let stickerSubtypeRules: [StickerSubtypeRule] = [
        // Food — specific dishes & cuisines (strictly scoped so `.food` never collides with Attraction/Shopping/Stay)
        .init(allowedCategories: foodOnly, keywords: ["牛肉麵", "牛肉面", "beef noodle"], english: "Noodles", traditionalChinese: "牛肉麵", simplifiedChinese: "牛肉面", japanese: "牛肉麺", korean: "우육면"),
        .init(allowedCategories: foodOnly, keywords: ["拉麵", "拉面", "沾麵", "沾面", "つけ麺", "つけめん", "ramen", "tsukemen", "豚骨", "雞白湯", "鸡白汤"], english: "Ramen", traditionalChinese: "拉麵", simplifiedChinese: "拉面", japanese: "ラーメン", korean: "라멘"),
        .init(allowedCategories: foodOnly, keywords: ["小籠包", "小笼包", "飲茶", "饮茶", "港式", "港點", "港点", "dim sum", "dumpling", "水餃", "水饺", "煎餃", "煎饺", "鍋貼", "锅贴"], english: "Dim Sum", traditionalChinese: "點心", simplifiedChinese: "点心", japanese: "点心", korean: "딤섬"),
        .init(allowedCategories: foodOnly, keywords: ["壽司", "寿司", "sushi", "omakase", "板前", "無菜單日料", "刺身", "海鮮丼", "海鲜丼", "生魚片", "生鱼片"], english: "Sushi", traditionalChinese: "壽司", simplifiedChinese: "寿司", japanese: "寿司", korean: "스시"),
        .init(allowedCategories: foodOnly, keywords: ["燒肉", "烧肉", "烤肉", "yakiniku", "和牛", "wagyu", "串燒", "串烧", "yakitori", "燒鳥", "烧鸟", "bbq", "barbecue"], english: "Yakiniku", traditionalChinese: "燒肉", simplifiedChinese: "烧肉", japanese: "焼肉", korean: "야키니쿠"),
        .init(allowedCategories: foodAndBar, keywords: ["居酒屋", "izakaya", "深夜食堂", "關東煮", "关东煮", "oden"], english: "Izakaya", traditionalChinese: "居酒屋", simplifiedChinese: "居酒屋", japanese: "居酒屋", korean: "이자카야"),
        .init(allowedCategories: foodOnly, keywords: ["火鍋", "火锅", "麻辣鍋", "麻辣锅", "涮涮鍋", "涮涮锅", "壽喜燒", "寿喜烧", "陶鍋", "陶锅", "雞湯", "鸡汤", "薑母鴨", "羊肉爐", "hotpot", "hot pot", "shabu", "sukiyaki"], english: "Hotpot", traditionalChinese: "火鍋", simplifiedChinese: "火锅", japanese: "鍋", korean: "훠궈"),
        .init(allowedCategories: foodOnly, keywords: ["海鮮", "海鲜", "木桶魚", "螃蟹", "生蠔", "龍蝦", "seafood"], english: "Seafood", traditionalChinese: "海鮮", simplifiedChinese: "海鲜", japanese: "海鮮", korean: "해산물"),
        .init(allowedCategories: foodAndCafe, keywords: ["早午餐", "brunch", "班尼迪克", "舒芙蕾鬆餅", "pancake", "waffle"], english: "Brunch", traditionalChinese: "早午餐", simplifiedChinese: "早午餐", japanese: "ブランチ", korean: "브런치"),
        .init(allowedCategories: foodAndCafe, keywords: ["豆漿", "豆浆", "蛋餅", "蛋饼", "飯糰", "饭团", "燒餅", "烧饼", "早餐", "早點", "早点", "breakfast"], english: "Breakfast", traditionalChinese: "早餐", simplifiedChinese: "早餐", japanese: "朝食", korean: "아침"),
        .init(allowedCategories: foodOnly, keywords: ["滷肉飯", "卤肉饭", "魯肉飯", "炒飯", "炒饭", "胡椒餅", "胡椒饼", "鹹酥雞", "咸酥鸡", "鹽酥雞", "盐酥鸡", "蚵仔煎", "麵線", "面线", "肉圓", "肉圆", "刈包", "割包", "雞排", "鸡排", "臭豆腐", "滷味", "卤味", "夜市", "小吃", "street food"], english: "Street", traditionalChinese: "小吃", simplifiedChinese: "小吃", japanese: "屋台", korean: "로컬"),
        .init(allowedCategories: foodAndCafe, keywords: ["烘焙", "麵包", "面包", "可頌", "可颂", "貝果", "贝果", "肉桂捲", "肉桂卷", "司康", "scone", "bagel", "croissant", "bakery", "boulangerie", "bakehouse", "bread"], english: "Bakery", traditionalChinese: "烘焙", simplifiedChinese: "烘焙", japanese: "パン", korean: "베이커리"),
        .init(allowedCategories: foodAndCafe, keywords: ["甜點", "甜点", "甜品", "豆花", "雪花冰", "刨冰", "冰淇淋", "gelato", "ice cream", "蛋糕", "cake", "布丁", "pudding", "泡芙", "舒芙蕾", "souffle", "千層", "可麗餅", "crepe", "patisserie", "dessert"], english: "Dessert", traditionalChinese: "甜點", simplifiedChinese: "甜点", japanese: "スイーツ", korean: "디저트"),
        .init(allowedCategories: foodAndBar, keywords: ["餐酒館", "餐酒馆", "小酒館", "小酒馆", "餐酒", "bistro", "gastropub", "tapas", "自然酒"], english: "Bistro", traditionalChinese: "餐酒館", simplifiedChinese: "餐酒馆", japanese: "ビストロ", korean: "비스트로"),
        .init(allowedCategories: foodOnly, keywords: ["披薩", "披萨", "比薩", "pizza", "pizzeria"], english: "Pizza", traditionalChinese: "披薩", simplifiedChinese: "披萨", japanese: "ピザ", korean: "피자"),
        .init(allowedCategories: foodOnly, keywords: ["義大利麵", "意大利面", "義式", "意式", "pasta", "trattoria", "osteria", "italian", "risotto"], english: "Italian", traditionalChinese: "義式", simplifiedChinese: "意式", japanese: "イタリアン", korean: "이탈리안"),
        .init(allowedCategories: foodOnly, keywords: ["牛排", "鐵板燒", "铁板烧", "steak", "steakhouse", "teppanyaki", "炸豬排", "炸猪排", "tonkatsu"], english: "Steak", traditionalChinese: "牛排", simplifiedChinese: "牛排", japanese: "ステーキ", korean: "스테이크"),
        .init(allowedCategories: foodOnly, keywords: ["法式", "法餐", "french", "brasserie", "fine dining"], english: "French", traditionalChinese: "法餐", simplifiedChinese: "法餐", japanese: "フレンチ", korean: "프렌치"),
        .init(allowedCategories: foodOnly, keywords: ["韓式", "韩式", "韓料", "韩料", "部隊鍋", "部队锅", "拌飯", "拌饭", "烤頂鷄", "烤頂雞", "korean", "bibimbap"], english: "Korean", traditionalChinese: "韓式", simplifiedChinese: "韩式", japanese: "韓国料理", korean: "한식"),
        .init(allowedCategories: foodOnly, keywords: ["泰式", "泰菜", "泰北", "越式", "越南", "河粉", "pho", "thai", "叻沙", "laksa", "南洋"], english: "Thai", traditionalChinese: "南洋", simplifiedChinese: "南洋", japanese: "エスニック", korean: "아시안"),
        .init(allowedCategories: foodOnly, keywords: ["漢堡", "汉堡", "burger", "三明治", "sandwich", "熱狗", "热狗"], english: "Burger", traditionalChinese: "漢堡", simplifiedChinese: "汉堡", japanese: "バーガー", korean: "버거"),
        .init(allowedCategories: foodOnly, keywords: ["咖哩", "咖喱", "curry"], english: "Curry", traditionalChinese: "咖哩", simplifiedChinese: "咖喱", japanese: "カレー", korean: "카레"),
        .init(allowedCategories: foodOnly, keywords: ["台菜", "熱炒", "热炒", "辦桌", "私廚", "私厨"], english: "Local", traditionalChinese: "台菜", simplifiedChinese: "台菜", japanese: "台湾料理", korean: "대만식"),
        .init(allowedCategories: foodOnly, keywords: ["螺螄粉", "螺蛳粉", "烏龍麵", "乌冬", "蕎麥麵", "荞麦面", "麵館", "面馆", "麵店", "面店", "乾麵", "干面", "意麵", "陽春麵", "米粉", "udon", "soba", "noodle"], english: "Noodles", traditionalChinese: "麵食", simplifiedChinese: "面食", japanese: "麺", korean: "면요리"),

        // Cafe & Tea (explicit coffee venues prefer Roaster/Cafe over Tea)
        .init(allowedCategories: foodAndCafe, keywords: ["手沖", "手冲", "烘豆", "自家烘焙", "pour over", "roastery", "roaster"], english: "Roaster", traditionalChinese: "手沖", simplifiedChinese: "手冲", japanese: "焙煎", korean: "로스터리"),
        .init(allowedCategories: foodAndCafe, keywords: ["抹茶", "matcha"], english: "Matcha", traditionalChinese: "抹茶", simplifiedChinese: "抹茶", japanese: "抹茶", korean: "말차"),
        .init(allowedCategories: foodAndCafe, keywords: ["茶館", "茶馆", "茶行", "茶屋", "茶室", "泡茶", "烏龍茶", "珍珠奶茶", "珍奶", "手搖", "boba", "teahouse", "tea house", "tea room", "tea"], english: "Tea", traditionalChinese: "茶館", simplifiedChinese: "茶馆", japanese: "お茶", korean: "티하우스"),

        // Bars & Nightlife
        .init(allowedCategories: barOnly, keywords: ["水煙", "水烟", "shisha", "hookah"], english: "Shisha", traditionalChinese: "水煙", simplifiedChinese: "水烟", japanese: "シーシャ", korean: "시샤"),
        .init(allowedCategories: barOnly, keywords: ["調酒", "调酒", "cocktail", "speakeasy", "draft land"], english: "Cocktail", traditionalChinese: "調酒", simplifiedChinese: "调酒", japanese: "カクテル", korean: "칵테일"),
        .init(allowedCategories: foodAndBar, keywords: ["精釀", "精酿", "啤酒", "craft beer", "brewery", "taproom", "pub"], english: "Beer", traditionalChinese: "精釀", simplifiedChinese: "精酿", japanese: "クラフト", korean: "맥주"),
        .init(allowedCategories: foodAndBar, keywords: ["清酒", "sake", "葡萄酒", "紅酒", "wine bar", "wine"], english: "Wine", traditionalChinese: "品酒", simplifiedChinese: "品酒", japanese: "ワイン", korean: "와인"),

        // Shopping (strictly scoped to `.shopping` so restaurants like `雅痞書店` never misclassify as Bookshop)
        .init(allowedCategories: shoppingOnly, keywords: ["選物", "选物", "選品", "选品", "select shop", "concept store"], english: "Select", traditionalChinese: "選物", simplifiedChinese: "选物", japanese: "セレクト", korean: "편집샵"),
        .init(allowedCategories: shoppingOnly, keywords: ["書店", "书店", "誠品", "诚品", "bookstore", "bookshop", "books"], english: "Books", traditionalChinese: "書店", simplifiedChinese: "书店", japanese: "本屋", korean: "서점"),
        .init(allowedCategories: shoppingOnly, keywords: ["古著", "古着", "二手", "vintage", "thrift"], english: "Vintage", traditionalChinese: "古著", simplifiedChinese: "古着", japanese: "古着", korean: "빈티지"),
        .init(allowedCategories: shoppingOnly, keywords: ["黑膠", "黑胶", "唱片", "vinyl", "record"], english: "Vinyl", traditionalChinese: "唱片", simplifiedChinese: "唱片", japanese: "レコード", korean: "바이닐"),
        .init(allowedCategories: shoppingOnly, keywords: ["香氛", "香水", "眼鏡", "眼镜", "eyewear", "gentle monster", "服飾", "服饰", "潮流", "sneaker", "boutique", "fashion", "perfume"], english: "Fashion", traditionalChinese: "潮流", simplifiedChinese: "潮流", japanese: "ファッション", korean: "패션"),
        .init(allowedCategories: shoppingOnly, keywords: ["伴手禮", "伴手礼", "鳳梨酥", "凤梨酥", "太陽餅", "牛軋糖", "souvenir", "gift"], english: "Gifts", traditionalChinese: "伴手禮", simplifiedChinese: "伴手礼", japanese: "お土産", korean: "기념품"),
        .init(allowedCategories: shoppingOnly, keywords: ["市集", "市場", "市场", "market"], english: "Market", traditionalChinese: "市集", simplifiedChinese: "市集", japanese: "市場", korean: "마켓"),

        // Attractions & Culture (strictly scoped to `.attraction`; no single-char `"寺"`/`"廟"` traps)
        .init(allowedCategories: attractionOnly, keywords: ["美術館", "美术馆", "博物館", "博物馆", "藝廊", "艺廊", "畫廊", "画廊", "museum", "gallery"], english: "Museum", traditionalChinese: "美術館", simplifiedChinese: "美术馆", japanese: "美術館", korean: "미술관"),
        .init(allowedCategories: attractionOnly, keywords: ["展覽", "展览", "文創", "文创", "園區", "园区", "1914", "松菸", "exhibition"], english: "Exhibit", traditionalChinese: "展覽", simplifiedChinese: "展览", japanese: "展示", korean: "전시"),
        .init(allowedCategories: attractionOnly, keywords: ["老街", "大稻埕", "九份", "古蹟", "古迹", "神社", "寺廟", "寺庙", "古寺", "廟宇", "庙宇", "大樓", "大楼", "shrine", "temple"], english: "Historic", traditionalChinese: "老街", simplifiedChinese: "老街", japanese: "名所", korean: "고궁"),
        .init(allowedCategories: attractionOnly, keywords: ["夜景", "觀景台", "观景台", "展望台", "observatory", "viewpoint", "rooftop"], english: "View", traditionalChinese: "夜景", simplifiedChinese: "夜景", japanese: "展望", korean: "전망"),
        .init(allowedCategories: attractionOnly, keywords: ["公園", "公园", "植物園", "花園", "海灘", "沙灘", "步道", "park", "garden", "beach", "trail"], english: "Park", traditionalChinese: "公園", simplifiedChinese: "公园", japanese: "公園", korean: "공원"),

        // Stay & Lifestyle (strictly scoped to `.stay` / `.shopping`)
        .init(allowedCategories: Set([.stay, .shopping]), keywords: ["理髮", "理发", "髮廊", "发廊", "barber", "salon", "spa", "按摩", "massage"], english: "Barber", traditionalChinese: "理容", simplifiedChinese: "理容", japanese: "サロン", korean: "살롱"),
        .init(allowedCategories: stayOnly, keywords: ["溫泉", "温泉", "onsen", "ryokan"], english: "Onsen", traditionalChinese: "溫泉", simplifiedChinese: "温泉", japanese: "温泉", korean: "온천"),
        .init(allowedCategories: stayOnly, keywords: ["民宿", "青旅", "旅宿", "hostel", "guesthouse", "bnb"], english: "Inn", traditionalChinese: "民宿", simplifiedChinese: "民宿", japanese: "宿", korean: "숙소"),
        .init(allowedCategories: stayOnly, keywords: ["飯店", "饭店", "酒店", "hotel", "resort"], english: "Hotel", traditionalChinese: "飯店", simplifiedChinese: "饭店", japanese: "ホテル", korean: "호텔")
    ]

    private struct StickerSubtypeIndex {
        struct CJKEntry {
            let tailScalars: [UInt32]
            let ruleIndex: Int
        }

        let rules: [StickerSubtypeRule]
        let asciiWordToRules: [String: [Int]]
        let asciiBigramToRules: [String: [Int]]
        let cjkByFirstScalar: [UInt32: [CJKEntry]]

        init(rules: [StickerSubtypeRule]) {
            self.rules = rules
            var words: [String: [Int]] = [:]
            var bigrams: [String: [Int]] = [:]
            var cjk: [UInt32: [CJKEntry]] = [:]

            for (ruleIndex, rule) in rules.enumerated() {
                for rawKeyword in rule.keywords {
                    let isASCII = rawKeyword.utf8.allSatisfy { $0 < 0x80 }
                    if isASCII {
                        let lowered = rawKeyword.lowercased()
                        if lowered.utf8.contains(0x20) {
                            bigrams[lowered, default: []].append(ruleIndex)
                        } else {
                            words[lowered, default: []].append(ruleIndex)
                        }
                    } else {
                        let scalars = rawKeyword.unicodeScalars.map(\.value)
                        guard let first = scalars.first else { continue }
                        cjk[first, default: []].append(
                            CJKEntry(tailScalars: Array(scalars.dropFirst()), ruleIndex: ruleIndex)
                        )
                    }
                }
            }

            self.asciiWordToRules = words
            self.asciiBigramToRules = bigrams
            self.cjkByFirstScalar = cjk
        }

        @inline(__always)
        private static func isASCIIWordByte(_ byte: UInt8) -> Bool {
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
        }

        @inline(__always)
        private static func foldASCIILower(_ byte: UInt8) -> UInt8 {
            (byte >= 0x41 && byte <= 0x5A) ? (byte &+ 32) : byte
        }

        func bestRuleIndex(
            in text: String,
            for category: PlaceCategory,
            suppressTeaRule: Bool = false
        ) -> Int? {
            guard !text.isEmpty else { return nil }
            var best = Int.max
            var hasNonASCII = false

            @inline(__always)
            func consider(_ ruleIdx: Int) {
                guard ruleIdx < best else { return }
                let rule = rules[ruleIdx]
                guard rule.allowedCategories.contains(category) else { return }
                if suppressTeaRule && rule.english == "Tea" { return }
                best = ruleIdx
            }

            // Single-pass UTF-8 ASCII word & space-separated bigram scan (zero Foundation ICU calls).
            var currentWordBytes: [UInt8] = []
            currentWordBytes.reserveCapacity(16)
            var previousWord: String?
            var separatorWasSingleSpace = false
            var spaceCountSincePrevWord = 0

            @inline(__always)
            func flushWord() {
                guard !currentWordBytes.isEmpty else { return }
                let word = String(decoding: currentWordBytes, as: UTF8.self)
                currentWordBytes.removeAll(keepingCapacity: true)
                if let indices = asciiWordToRules[word] {
                    for idx in indices { consider(idx) }
                }
                if separatorWasSingleSpace, let prev = previousWord {
                    let bigram = "\(prev) \(word)"
                    if let indices = asciiBigramToRules[bigram] {
                        for idx in indices { consider(idx) }
                    }
                }
                previousWord = word
                separatorWasSingleSpace = false
                spaceCountSincePrevWord = 0
            }

            for byte in text.utf8 {
                if byte >= 0x80 {
                    hasNonASCII = true
                    flushWord()
                    previousWord = nil
                    spaceCountSincePrevWord = 2
                } else if Self.isASCIIWordByte(byte) {
                    if currentWordBytes.isEmpty {
                        separatorWasSingleSpace = (spaceCountSincePrevWord == 1)
                    }
                    currentWordBytes.append(Self.foldASCIILower(byte))
                } else {
                    flushWord()
                    if byte == 0x20 {
                        spaceCountSincePrevWord += 1
                    } else {
                        previousWord = nil
                        spaceCountSincePrevWord = 2
                    }
                }
            }
            flushWord()

            if hasNonASCII && best > 0 {
                let scalars = text.unicodeScalars
                var idx = scalars.startIndex
                while idx < scalars.endIndex {
                    let val = scalars[idx].value
                    if val >= 0x80, let entries = cjkByFirstScalar[val] {
                        for entry in entries {
                            if entry.ruleIndex >= best { break }
                            let rule = rules[entry.ruleIndex]
                            guard rule.allowedCategories.contains(category) else { continue }
                            if suppressTeaRule && rule.english == "Tea" { continue }
                            var cursor = scalars.index(after: idx)
                            var matched = true
                            for expected in entry.tailScalars {
                                guard cursor < scalars.endIndex, scalars[cursor].value == expected else {
                                    matched = false
                                    break
                                }
                                cursor = scalars.index(after: cursor)
                            }
                            if matched {
                                best = entry.ruleIndex
                                break
                            }
                        }
                        if best == 0 { break }
                    }
                    idx = scalars.index(after: idx)
                }
            }

            return best == Int.max ? nil : best
        }

        static func hasExplicitCoffeeCue(in text: String) -> Bool {
            guard !text.isEmpty else { return false }
            var currentWordBytes: [UInt8] = []
            currentWordBytes.reserveCapacity(16)
            var hasNonASCII = false
            for byte in text.utf8 {
                if byte >= 0x80 {
                    hasNonASCII = true
                    if !currentWordBytes.isEmpty {
                        let w = String(decoding: currentWordBytes, as: UTF8.self)
                        if Place.explicitCoffeeKeywords.contains(w) { return true }
                        currentWordBytes.removeAll(keepingCapacity: true)
                    }
                } else if isASCIIWordByte(byte) {
                    currentWordBytes.append(foldASCIILower(byte))
                } else if !currentWordBytes.isEmpty {
                    let w = String(decoding: currentWordBytes, as: UTF8.self)
                    if Place.explicitCoffeeKeywords.contains(w) { return true }
                    currentWordBytes.removeAll(keepingCapacity: true)
                }
            }
            if !currentWordBytes.isEmpty {
                let w = String(decoding: currentWordBytes, as: UTF8.self)
                if Place.explicitCoffeeKeywords.contains(w) { return true }
            }
            if hasNonASCII {
                for term in Place.explicitCoffeeCJKTerms where text.contains(term) {
                    return true
                }
            }
            return false
        }
    }

    private static let stickerSubtypeIndex = StickerSubtypeIndex(rules: stickerSubtypeRules)

    /// Resolves a specific, local-savvy arched sticker label (e.g. `拉麵`, `牛肉麵`, `手沖`, `選物`, `調酒`, `甜點`)
    /// strictly constrained by `place.category` so venues never misclassify across primary categories.
    func mapStickerLabel(language: AppLanguage) -> String {
        let isExplicitCoffeeShop = category == .cafe && StickerSubtypeIndex.hasExplicitCoffeeCue(in: name)
        if let ruleIndex = Self.stickerSubtypeIndex.bestRuleIndex(
            in: name,
            for: category,
            suppressTeaRule: isExplicitCoffeeShop
        ) {
            return Self.stickerSubtypeRules[ruleIndex].label(language: language)
        }
        var bestSecondary = Int.max
        if let vibes = vibeTags {
            for tag in vibes {
                if let idx = Self.stickerSubtypeIndex.bestRuleIndex(
                    in: tag,
                    for: category,
                    suppressTeaRule: isExplicitCoffeeShop
                ), idx < bestSecondary {
                    if isExplicitCoffeeShop && Self.stickerSubtypeRules[idx].english != "Roaster" && Self.stickerSubtypeRules[idx].english != "Matcha" {
                        continue
                    }
                    bestSecondary = idx
                    if bestSecondary == 0 { break }
                }
            }
        }
        if bestSecondary > 0, let dishes = extractedDishes {
            for dish in dishes {
                if let idx = Self.stickerSubtypeIndex.bestRuleIndex(
                    in: dish,
                    for: category,
                    suppressTeaRule: isExplicitCoffeeShop
                ), idx < bestSecondary {
                    if isExplicitCoffeeShop && Self.stickerSubtypeRules[idx].english != "Roaster" && Self.stickerSubtypeRules[idx].english != "Matcha" {
                        continue
                    }
                    bestSecondary = idx
                    if bestSecondary == 0 { break }
                }
            }
        }
        if bestSecondary > 0, let recs = recommendedItems {
            for rec in recs {
                if let idx = Self.stickerSubtypeIndex.bestRuleIndex(
                    in: rec.name,
                    for: category,
                    suppressTeaRule: isExplicitCoffeeShop
                ), idx < bestSecondary {
                    if isExplicitCoffeeShop && Self.stickerSubtypeRules[idx].english != "Roaster" && Self.stickerSubtypeRules[idx].english != "Matcha" {
                        continue
                    }
                    bestSecondary = idx
                    if bestSecondary == 0 { break }
                }
            }
        }
        if bestSecondary < Self.stickerSubtypeRules.count {
            return Self.stickerSubtypeRules[bestSecondary].label(language: language)
        }
        return category.mapStickerLabel(language: language)
    }
}

enum PlaceStatus: String, Codable, Hashable {
    case wantToGo, visited

    var displayName: String {
        switch self {
        case .wantToGo: return "Want to Go"
        case .visited: return "Visited"
        }
    }

    var memoryCardLabel: String {
        switch self {
        case .wantToGo: return "Map Stamp"
        case .visited: return "Visited"
        }
    }

    func memoryCardLabel(language: AppLanguage) -> String {
        switch self {
        case .wantToGo:
            return language.localized(
                english: "Map Stamp",
                traditionalChinese: "地圖章",
                simplifiedChinese: "地图章",
                japanese: "マップスタンプ",
                korean: "맵 스탬프"
            )
        case .visited:
            return language.localized(
                english: "Visited",
                traditionalChinese: "去過",
                simplifiedChinese: "去过",
                japanese: "訪問済み",
                korean: "방문함"
            )
        }
    }

    /// Map Stamp substate shown on the Memory Card. Not a `SaveMemoryBadge` case.
    func visitIntentLabel(language: AppLanguage) -> String {
        switch self {
        case .wantToGo:
            return language.localized(
                english: "Want to try",
                traditionalChinese: "想找時間去",
                simplifiedChinese: "想找时间去",
                japanese: "行ってみたい",
                korean: "가보고 싶음"
            )
        case .visited:
            return language.localized(
                english: "Visited",
                traditionalChinese: "去過",
                simplifiedChinese: "去过",
                japanese: "訪問済み",
                korean: "방문함"
            )
        }
    }

    func visitIntentAccessibilityIdentifier() -> String {
        switch self {
        case .wantToGo:
            return "drawer.saved.wantToGo"
        case .visited:
            return "drawer.saved.visited"
        }
    }
}

enum SourcePlatform: String, Codable, CaseIterable, Hashable {
    case instagram, threads, tiktok, xiaohongshu, douyin, dianping, meituan, googleMaps, amap, baidu, other
    case appleMaps = "apple_maps"
    case taobaoInstantCommerce = "taobao_instant_commerce"

    var displayName: String {
        switch self {
        case .instagram: return "Instagram"
        case .threads: return "Threads"
        case .tiktok: return "TikTok"
        case .xiaohongshu: return "Xiaohongshu"
        case .douyin: return "Douyin"
        case .dianping: return "Dianping"
        case .meituan: return "Meituan"
        case .taobaoInstantCommerce: return "Taobao Instant Commerce"
        case .googleMaps: return "Google Maps"
        case .appleMaps: return "Apple Maps"
        case .amap: return "Amap"
        case .baidu: return "Baidu Maps"
        case .other: return "Other"
        }
    }
}

// MARK: - Mock Data

extension Place {
    static let mock = Place(
        id: UUID(),
        name: "Tartine Bakery",
        address: "600 Guerrero St, San Francisco, CA",
        latitude: 37.7614,
        longitude: -122.4241,
        googlePlaceId: "ChIJAQAAMal-j4ARm6sMODkLP28",
        category: .cafe,
        status: .wantToGo,
        rating: 4.5,
        note: "Must try the morning bun!",
        sourceUrl: "https://instagram.com/p/example",
        sourcePlatform: .instagram,
        sourceImageUrl: nil,
        extractedDishes: ["Morning Bun", "Country Bread"],
        priceRange: "$$",
        recommender: "@foodie_friend",
        googleRating: 4.6,
        googlePriceLevel: 2,
        openingHours: "Mon-Sun 8:00 AM - 5:00 PM",
        createdAt: Date(),
        visibility: .privateMemory,
        socialSignal: nil
    )

    static let mockList: [Place] = [
        .mock,
        Place(
            id: UUID(),
            name: "Ramen Nagi",
            address: "541 Valencia St, San Francisco, CA",
            latitude: 37.7642,
            longitude: -122.4214,
            category: .food,
            status: .visited,
            rating: 4.8,
            note: "Black King ramen is incredible",
            sourcePlatform: .threads,
            extractedDishes: ["Black King Ramen"],
            priceRange: "$$",
            googleRating: 4.5,
            createdAt: Date().addingTimeInterval(-86400),
            visibility: .privateMemory,
            socialSignal: nil
        ),
        Place(
            id: UUID(),
            name: "The Interval",
            address: "2 Marina Blvd, San Francisco, CA",
            latitude: 37.8064,
            longitude: -122.4090,
            category: .bar,
            status: .wantToGo,
            sourcePlatform: .other,
            priceRange: "$$$",
            googleRating: 4.3,
            createdAt: Date().addingTimeInterval(-172800),
            visibility: .privateMemory,
            socialSignal: nil
        ),
    ]

    static func socialSignalSeeds(near _: [Place]) -> [Place] {
        // Real social signals must come from follows/referrals/trending data, not demo seeds.
        []
    }
}

/// Resilient ISO-8601 date coding for `places.memory_meta` JSONB so timestamps
/// stay identical regardless of `JSONEncoder`/`JSONDecoder` date strategies.
nonisolated enum PlaceMetaDateCoder {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let wholeSecondFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func encode(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.string(from: date)
    }

    static func decode(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.date(from: trimmed) ?? wholeSecondFormatter.date(from: trimmed)
    }
}

struct PlaceSourceRecord: Codable, Equatable, Hashable, Sendable {
    var platform: SourcePlatform
    var sourceUrl: String?
    var handle: String?
    var savedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case platform, sourceUrl, handle, savedAt
    }

    init(
        platform: SourcePlatform,
        sourceUrl: String? = nil,
        handle: String? = nil,
        savedAt: Date? = nil
    ) {
        self.platform = platform
        self.sourceUrl = sourceUrl
        self.handle = handle
        self.savedAt = savedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        platform = try container.decodeIfPresent(SourcePlatform.self, forKey: .platform) ?? .other
        sourceUrl = try container.decodeIfPresent(String.self, forKey: .sourceUrl)
        handle = try container.decodeIfPresent(String.self, forKey: .handle)
        if let rawISO = try? container.decodeIfPresent(String.self, forKey: .savedAt) {
            savedAt = PlaceMetaDateCoder.decode(rawISO)
        } else if let seconds = try? container.decodeIfPresent(Double.self, forKey: .savedAt) {
            savedAt = Date(timeIntervalSinceReferenceDate: seconds)
        } else {
            savedAt = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(platform, forKey: .platform)
        try container.encodeIfPresent(sourceUrl, forKey: .sourceUrl)
        try container.encodeIfPresent(handle, forKey: .handle)
        try container.encodeIfPresent(savedAt.map(PlaceMetaDateCoder.encode), forKey: .savedAt)
    }
}

struct PlaceMemoryMeta: Codable, Equatable, Hashable {
    var v: Int = 1
    var evidence: [String]?
    var highlights: [String]?
    var recommended: [RecommendedItem]?
    var vibe: [String]?
    var access: [String]?
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    var weekdayHours: [String]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: String? = nil
    var enrichedAt: String? = nil
    var visitedAt: String? = nil
    var sources: [PlaceSourceRecord]? = nil

    static let cleared = PlaceMemoryMeta(
        v: 1,
        evidence: [],
        highlights: [],
        recommended: [],
        vibe: [],
        access: []
    )

    var parsedHoursRefreshedAt: Date? {
        PlaceMetaDateCoder.decode(hoursRefreshedAt)
    }

    var parsedEnrichedAt: Date? {
        PlaceMetaDateCoder.decode(enrichedAt)
    }

    var parsedVisitedAt: Date? {
        PlaceMetaDateCoder.decode(visitedAt)
    }

    var isEmpty: Bool {
        (evidence ?? []).isEmpty
            && (highlights ?? []).isEmpty
            && (recommended ?? []).isEmpty
            && (vibe ?? []).isEmpty
            && (access ?? []).isEmpty
            && (openingPeriods ?? []).isEmpty
            && (weekdayHours ?? []).isEmpty
            && reservable == nil
            && (bookingUrl?.isEmpty ?? true)
            && (bookingProvider?.isEmpty ?? true)
            && (hoursRefreshedAt?.isEmpty ?? true)
            && (enrichedAt?.isEmpty ?? true)
            && (visitedAt?.isEmpty ?? true)
            && (sources ?? []).isEmpty
    }

    func jsonObject() throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}

/// Origin marker for lines Savvy itself wrote. User-authored memory is never
/// prefixed with this; display and share strip only marked lines, not labels
/// such as `Recommender:` that a person typed.
enum SavvyGeneratedLine {
    static let marker = "SavvyGenerated:"

    static func marking(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if isMarked(trimmed) { return trimmed }
        return "\(marker) \(trimmed)"
    }

    static func isMarked(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: marker, options: [.caseInsensitive, .anchored]) != nil
    }

    static func unmarked(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: marker, options: [.caseInsensitive, .anchored]) else {
            return trimmed
        }
        return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Array where Element == Place {
    var indexedBySavedID: [UUID: Place] {
        Dictionary(flatMap { place in place.savedIDs.map { ($0, place) } }, uniquingKeysWith: { first, _ in first })
    }

    var indexedBySavedIDString: [String: Place] {
        Dictionary(indexedBySavedID.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { first, _ in first })
    }
}
