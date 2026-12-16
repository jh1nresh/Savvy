import Foundation

enum SaveMemoryState: String, Codable, CaseIterable {
    case sourceOnly = "source_only"
    case reviewCandidate = "review_candidate"
    case confirmedPlace = "confirmed_place"

    var displayName: String {
        switch self {
        case .sourceOnly: return "Source only"
        case .reviewCandidate: return "Review candidate"
        case .confirmedPlace: return "Confirmed place"
        }
    }
}

struct SaveMemoryRecord: Identifiable, Codable, Hashable {
    var id: UUID
    var state: SaveMemoryState
    var sourceURL: String?
    var sourceText: String?
    var title: String
    var placeName: String?
    var address: String?
    var evidence: [String]
    var evidenceDiagnostic: SocialPlaceEvidenceDiagnostic?
    var placeHighlights: [String]
    var recommendedItems: [RecommendedItem]
    var vibeTags: [String]
    var accessNotes: [String]
    var sourceHandle: String?
    var latitude: Double?
    var longitude: Double?
    var category: PlaceCategory?
    var status: PlaceStatus?
    var rating: Double?
    var createdAt: Date
    var semanticSource: SemanticSourceIdentity?
    var googlePlaceId: String?
    var coordinateSystem: PlaceCoordinateSystem?
    var locationProvider: PlaceMatchProvider?
    var providerPlaceId: String?
    var providerMapUrl: String?
    var sourceImageUrl: String?
    var businessPhotoUrls: [String]?
    var mergedPlaceIDs: [UUID]?
    var ownerSubject: String?
    // Parked candidates and explicit local review decisions retain their full context.
    var parkedReviewCandidate: PlaceReviewCandidate? = nil
    // Structured hours/booking/visit/source metadata preserved across local vault round-trips.
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil
    var enrichedAt: Date? = nil
    var visitedAt: Date? = nil
    var mergedSources: [PlaceSourceRecord]? = nil

    init(
        id: UUID = UUID(),
        state: SaveMemoryState,
        sourceURL: String? = nil,
        sourceText: String? = nil,
        title: String,
        placeName: String? = nil,
        address: String? = nil,
        evidence: [String] = [],
        evidenceDiagnostic: SocialPlaceEvidenceDiagnostic? = nil,
        placeHighlights: [String] = [],
        recommendedItems: [RecommendedItem] = [],
        vibeTags: [String] = [],
        accessNotes: [String] = [],
        sourceHandle: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        category: PlaceCategory? = nil,
        status: PlaceStatus? = nil,
        rating: Double? = nil,
        createdAt: Date = Date(),
        googlePlaceId: String? = nil,
        coordinateSystem: PlaceCoordinateSystem? = nil,
        locationProvider: PlaceMatchProvider? = nil,
        providerPlaceId: String? = nil,
        providerMapUrl: String? = nil,
        sourceImageUrl: String? = nil,
        businessPhotoUrls: [String]? = nil,
        mergedPlaceIDs: [UUID]? = nil,
        semanticSource: SemanticSourceIdentity? = nil,
        ownerSubject: String? = nil,
        openingHours: String? = nil,
        weekdayHours: [String]? = nil,
        openingPeriods: [SavePlaceOpeningPeriod]? = nil,
        reservable: Bool? = nil,
        bookingUrl: String? = nil,
        bookingProvider: String? = nil,
        hoursRefreshedAt: Date? = nil,
        enrichedAt: Date? = nil,
        visitedAt: Date? = nil,
        mergedSources: [PlaceSourceRecord]? = nil
    ) {
        self.id = id
        self.state = state
        self.sourceURL = sourceURL
        self.sourceText = sourceText
        self.title = title
        self.placeName = placeName
        self.address = address
        self.evidence = evidence
        self.evidenceDiagnostic = evidenceDiagnostic
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence, sourceURL: sourceURL)
        self.placeHighlights = placeHighlights.isEmpty ? extracted.placeHighlights : placeHighlights
        self.recommendedItems = recommendedItems.isEmpty ? extracted.recommendedItems : recommendedItems
        self.vibeTags = vibeTags.isEmpty ? extracted.vibeTags : vibeTags
        self.accessNotes = accessNotes.isEmpty ? extracted.accessNotes : accessNotes
        self.sourceHandle = SaveSourceHandle.stored(sourceHandle) ?? extracted.sourceHandle
        self.latitude = latitude
        self.longitude = longitude
        self.category = category
        self.status = status
        self.rating = rating
        self.createdAt = createdAt
        self.semanticSource = semanticSource
        self.googlePlaceId = googlePlaceId
        self.coordinateSystem = coordinateSystem
        self.locationProvider = locationProvider
        self.providerPlaceId = providerPlaceId
        self.providerMapUrl = providerMapUrl
        self.sourceImageUrl = GooglePlacesPhotoURL.persistableString(sourceImageUrl)
        self.businessPhotoUrls = GooglePlacesPhotoURL.persistableStrings(businessPhotoUrls)
        self.mergedPlaceIDs = mergedPlaceIDs
        self.ownerSubject = ownerSubject
        self.openingHours = openingHours
        self.weekdayHours = weekdayHours
        self.openingPeriods = openingPeriods
        self.reservable = reservable
        self.bookingUrl = bookingUrl
        self.bookingProvider = bookingProvider
        self.hoursRefreshedAt = hoursRefreshedAt
        self.enrichedAt = enrichedAt
        self.visitedAt = visitedAt
        self.mergedSources = mergedSources
    }

    nonisolated var displayTitle: String {
        if let placeName, !placeName.isEmpty { return placeName }
        if !title.isEmpty { return title }
        return sourceURL ?? "Untitled source"
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case state
        case sourceURL
        case sourceText
        case title
        case placeName
        case address
        case evidence
        case evidenceDiagnostic
        case placeHighlights
        case recommendedItems
        case vibeTags
        case accessNotes
        case sourceHandle
        case latitude
        case longitude
        case category
        case status
        case rating
        case createdAt
        case semanticSource
        case googlePlaceId
        case coordinateSystem
        case locationProvider
        case providerPlaceId
        case providerMapUrl
        case sourceImageUrl
        case businessPhotoUrls
        case mergedPlaceIDs
        case ownerSubject
        case parkedReviewCandidate
        case openingHours
        case weekdayHours
        case openingPeriods
        case reservable
        case bookingUrl
        case bookingProvider
        case hoursRefreshedAt
        case enrichedAt
        case visitedAt
        case mergedSources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        mergedPlaceIDs = try container.decodeIfPresent([UUID].self, forKey: .mergedPlaceIDs)
        state = try container.decode(SaveMemoryState.self, forKey: .state)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        sourceText = try container.decodeIfPresent(String.self, forKey: .sourceText)
        title = try container.decode(String.self, forKey: .title)
        placeName = try container.decodeIfPresent(String.self, forKey: .placeName)
        address = try container.decodeIfPresent(String.self, forKey: .address)
        evidence = try container.decodeIfPresent([String].self, forKey: .evidence) ?? []
        evidenceDiagnostic = try container.decodeIfPresent(SocialPlaceEvidenceDiagnostic.self, forKey: .evidenceDiagnostic)
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence + [sourceText ?? ""], sourceURL: sourceURL)
        placeHighlights = try container.decodeIfPresent([String].self, forKey: .placeHighlights) ?? extracted.placeHighlights
        recommendedItems = try container.decodeIfPresent([RecommendedItem].self, forKey: .recommendedItems) ?? extracted.recommendedItems
        vibeTags = try container.decodeIfPresent([String].self, forKey: .vibeTags) ?? extracted.vibeTags
        accessNotes = try container.decodeIfPresent([String].self, forKey: .accessNotes) ?? extracted.accessNotes
        sourceHandle = SaveSourceHandle.stored(
            try container.decodeIfPresent(String.self, forKey: .sourceHandle)
        ) ?? extracted.sourceHandle
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        category = try container.decodeIfPresent(PlaceCategory.self, forKey: .category)
        status = try container.decodeIfPresent(PlaceStatus.self, forKey: .status)
        rating = try container.decodeIfPresent(Double.self, forKey: .rating)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        semanticSource = try container.decodeIfPresent(SemanticSourceIdentity.self, forKey: .semanticSource)
        googlePlaceId = try container.decodeIfPresent(String.self, forKey: .googlePlaceId)
        coordinateSystem = try container.decodeIfPresent(PlaceCoordinateSystem.self, forKey: .coordinateSystem)
        locationProvider = try container.decodeIfPresent(PlaceMatchProvider.self, forKey: .locationProvider)
        providerPlaceId = try container.decodeIfPresent(String.self, forKey: .providerPlaceId)
        providerMapUrl = try container.decodeIfPresent(String.self, forKey: .providerMapUrl)
        sourceImageUrl = GooglePlacesPhotoURL.persistableString(
            try container.decodeIfPresent(String.self, forKey: .sourceImageUrl)
        )
        businessPhotoUrls = GooglePlacesPhotoURL.persistableStrings(
            try container.decodeIfPresent([String].self, forKey: .businessPhotoUrls)
        )
        ownerSubject = try container.decodeIfPresent(String.self, forKey: .ownerSubject)
        parkedReviewCandidate = try container.decodeIfPresent(PlaceReviewCandidate.self, forKey: .parkedReviewCandidate)
        openingHours = try container.decodeIfPresent(String.self, forKey: .openingHours)
        weekdayHours = try container.decodeIfPresent([String].self, forKey: .weekdayHours)
        openingPeriods = try container.decodeIfPresent([SavePlaceOpeningPeriod].self, forKey: .openingPeriods)
        reservable = try container.decodeIfPresent(Bool.self, forKey: .reservable)
        bookingUrl = try container.decodeIfPresent(String.self, forKey: .bookingUrl)
        bookingProvider = try container.decodeIfPresent(String.self, forKey: .bookingProvider)
        hoursRefreshedAt = try container.decodeIfPresent(Date.self, forKey: .hoursRefreshedAt)
        enrichedAt = try container.decodeIfPresent(Date.self, forKey: .enrichedAt)
        visitedAt = try container.decodeIfPresent(Date.self, forKey: .visitedAt)
        mergedSources = try container.decodeIfPresent([PlaceSourceRecord].self, forKey: .mergedSources)
    }
}
