#if SAVVY_MAIN_APP
import Combine
import MapKit
import SwiftUI
import UIKit

/// Native feature selection and custom annotation buttons intentionally use separate paths.
@MainActor
struct LiveInteractiveMapSurface: View {
    @Binding var position: MapCameraPosition
    let pins: [LiveMapPlace]
    let isInteractive: Bool
    let routes: [MKRoute]
    let activePinID: String?
    let friends: [LiveFriendMapPlace]
    let friendVisits: Bool
    let onTapBackground: (() -> Void)?
    let publicVenues: [LivePublicDiscoveryVenue]
    let consensusStore: CanonicalSocialConsensusStore?
    let consensusRevision: UInt64
    let heatZones: [LiveMapHeatZone]
    let trendingSpotlights: [LiveMapTrendingSpotlight]
    let savedVenueKeys: Set<LivePublicDiscoveryVenueKey>
    let ownerSubject: String
    let sessionGeneration: Int
    let onSelect: (LiveMapPlace) -> Void
    let onSelectMapFeature: ((LiveMapPlace) -> String?)?
    let onCameraSettled: (MapCamera, MKCoordinateRegion) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedFeatureAnnotation: MKMapFeatureAnnotation?
    @State private var selectedFeaturePinID: String?
    @State private var featureDeselectSerial = 0
    @State private var visibleSpan: MKCoordinateSpan
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var itemRequest: MKMapItemRequest?
    @State private var requestTask: Task<Void, Never>?
    @State private var revision = 0
    @State private var isLoading = false
    @State private var hasError = false
    @State private var isMounted = false
    @State private var pinGroupSelection: LiveExplorePinGroup?
    @State private var spiderfiedGroupID: String?
    @State private var spiderfiedAnchorSpan: MKCoordinateSpan?
    @State private var quickScope: LiveMapQuickScope
    private let quickScopeBinding: Binding<LiveMapQuickScope>?
    let showsQuickScopeFilter: Bool
    let quickScopeBottomInset: CGFloat?
    let showsFriendsScope: Bool
    let isFriendsScopeActive: Bool
    let onToggleFriendsScope: (() -> Void)?
    @StateObject private var pinImageStore = LiveMapPinImageStore()
    @ObservedObject private var hiddenPhotos = LiveHiddenPlacePhotoStore.shared
    @ObservedObject private var photoRelevance = LivePlacePhotoRelevanceEvaluator.shared

    static func renderableGroupID(group: LiveExplorePinGroup, epoch: Int, visualVersion: Int) -> String {
        let members = group.pins.map(\.id).sorted().joined(separator: ",")
        return "\(epoch):\(String(describing: group.origin)):\(group.pins.count):\(members):v\(visualVersion)"
    }

    private static let coverExpiryFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let coverExpiryFallbackFormatter = ISO8601DateFormatter()

    static func buildCanonicalCoverURLByPlaceID(
        pins: [LiveMapPlace],
        consensusStore: CanonicalSocialConsensusStore?,
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"])
    ) -> [UUID: URL] {
        guard !pins.isEmpty, let consensusStore, !consensusStore.places.isEmpty else { return [:] }
        var result: [UUID: URL] = [:]
        for pin in pins where result[pin.place.id] == nil {
            guard let resolved = consensusStore.resolve(for: pin.place),
                  let url = resolved.place.resolvedCoverImageURL(apiBaseURL: apiBaseURL),
                  LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL) else {
                continue
            }
            result[pin.place.id] = url
        }
        return result
    }

    static func buildPublicCoverURLByPlaceID(
        pins: [LiveMapPlace],
        publicVenues: [LivePublicDiscoveryVenue],
        consensusStore: CanonicalSocialConsensusStore? = nil,
        now: Date = Date(),
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"])
    ) -> [UUID: URL] {
        guard !pins.isEmpty else { return [:] }

        var result: [UUID: URL] = [:]

        if !publicVenues.isEmpty {
            func safeCoverURL(for venue: LivePublicDiscoveryVenue) -> URL? {
                for post in venue.postsByHighlight {
                    guard let cover = post.cover else { continue }
                    if let expiry = Self.coverExpiryFormatter.date(from: cover.expiresAt)
                        ?? Self.coverExpiryFallbackFormatter.date(from: cover.expiresAt),
                       expiry <= now {
                        continue
                    }
                    let candidate = LivePublicDiscoveryCover.validatedURL(cover.url, platform: post.platform)
                        ?? URL(string: cover.url)
                    if let url = candidate,
                       LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL) {
                        return url
                    }
                }
                return nil
            }

            func normalizedName(_ raw: String) -> String {
                raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }

            var coverByPublicPinID: [String: URL] = [:]
            var coverByVenueKey: [LivePublicDiscoveryVenueKey: URL] = [:]
            var coverByNormalizedName: [String: [(coord: CLLocationCoordinate2D, url: URL)]] = [:]

            for venue in publicVenues {
                guard let url = safeCoverURL(for: venue) else { continue }
                coverByPublicPinID["public:\(venue.id)"] = url
                if let key = LivePublicDiscoveryVenueKey(provider: venue.place.provider, id: venue.place.providerPlaceID) {
                    coverByVenueKey[key] = url
                }
                let name = normalizedName(venue.place.name)
                if !name.isEmpty {
                    let wgs = venue.place.wgs84Coordinate
                    let coord = CLLocationCoordinate2D(latitude: wgs.latitude, longitude: wgs.longitude)
                    coverByNormalizedName[name, default: []].append((coord: coord, url: url))
                }
            }

            if !coverByPublicPinID.isEmpty {
                for pin in pins {
                    if let direct = coverByPublicPinID[pin.id] {
                        result[pin.place.id] = direct
                        continue
                    }
                    if let key = LivePublicDiscoveryVenueKey(savedPlace: pin.place),
                       let byKey = coverByVenueKey[key] {
                        result[pin.place.id] = byKey
                        continue
                    }
                    let name = normalizedName(pin.place.name)
                    if !name.isEmpty, let candidates = coverByNormalizedName[name] {
                        let pinLocation = CLLocation(latitude: pin.coordinate.latitude, longitude: pin.coordinate.longitude)
                        if let matched = candidates.first(where: { candidate in
                            let candidateLocation = CLLocation(latitude: candidate.coord.latitude, longitude: candidate.coord.longitude)
                            return pinLocation.distance(from: candidateLocation) < 150.0
                        }) {
                            result[pin.place.id] = matched.url
                        }
                    }
                }
            }
        }

        if let consensusStore, !consensusStore.places.isEmpty {
            let remaining = pins.filter { result[$0.place.id] == nil }
            if !remaining.isEmpty {
                let canonicalCovers = buildCanonicalCoverURLByPlaceID(
                    pins: remaining,
                    consensusStore: consensusStore,
                    apiBaseURL: apiBaseURL
                )
                for (placeID, url) in canonicalCovers where result[placeID] == nil {
                    result[placeID] = url
                }
            }
        }

        return result
    }

    init(position: Binding<MapCameraPosition>, pins: [LiveMapPlace], routes: [MKRoute], isInteractive: Bool = true,
         activePinID: String?, friends: [LiveFriendMapPlace] = [], publicVenues: [LivePublicDiscoveryVenue] = [],
         consensusStore: CanonicalSocialConsensusStore? = nil,
         consensusRevision: UInt64 = 0,
         heatZones: [LiveMapHeatZone] = [],
         trendingSpotlights: [LiveMapTrendingSpotlight] = [],
         savedVenueKeys: Set<LivePublicDiscoveryVenueKey> = [],
         ownerSubject: String, sessionGeneration: Int,
         pinImageStore: LiveMapPinImageStore? = nil,
         quickScope: Binding<LiveMapQuickScope>? = nil,
         initialQuickScope: LiveMapQuickScope = .all,
         showsQuickScopeFilter: Bool = false,
         quickScopeBottomInset: CGFloat? = nil,
         showsFriendsScope: Bool = false,
         isFriendsScopeActive: Bool = false,
         onToggleFriendsScope: (() -> Void)? = nil,
         friendVisits: Bool = false,
         onTapBackground: (() -> Void)? = nil,
         onSelect: @escaping (LiveMapPlace) -> Void,
         onSelectMapFeature: ((LiveMapPlace) -> String?)? = nil,
         onCameraSettled: @escaping (MapCamera, MKCoordinateRegion) -> Void) {
        _position = position
        self.pins = pins
        self.isInteractive = isInteractive
        self.routes = routes
        self.activePinID = activePinID
        self.friends = friends
        self.friendVisits = friendVisits
        self.onTapBackground = onTapBackground
        self.publicVenues = publicVenues
        self.consensusStore = consensusStore
        self.consensusRevision = consensusRevision
        self.heatZones = heatZones
        self.trendingSpotlights = trendingSpotlights
        self.savedVenueKeys = savedVenueKeys
        self.ownerSubject = ownerSubject
        self.sessionGeneration = sessionGeneration
        self.quickScopeBinding = quickScope
        self.showsQuickScopeFilter = showsQuickScopeFilter
        self.quickScopeBottomInset = quickScopeBottomInset
        self.showsFriendsScope = showsFriendsScope
        self.isFriendsScopeActive = isFriendsScopeActive
        self.onToggleFriendsScope = onToggleFriendsScope
        self.onSelect = onSelect
        self.onSelectMapFeature = onSelectMapFeature
        self.onCameraSettled = onCameraSettled
        _quickScope = State(initialValue: quickScope?.wrappedValue ?? initialQuickScope)
        _pinImageStore = StateObject(wrappedValue: pinImageStore ?? LiveMapPinImageStore())
        _visibleSpan = State(initialValue: position.wrappedValue.region?.span
            ?? MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07))
        _visibleRegion = State(initialValue: position.wrappedValue.region)
    }

    static let detailLabelMaxLatitudeDelta: CLLocationDegrees = 0.015
    static let clusteringSpanMultiplier: Double = 1.08
    static let heatZoneMinOverviewLatitudeDelta: CLLocationDegrees = 0.022
    static let heatZoneZoomSpan: CLLocationDegrees = 0.009
    /// Portrait iPhones fit longitude across the narrow screen width (~2.17:1),
    /// expanding square spans vertically by ~1.8x-2.17x. Keeping requested
    /// longitudeDelta <= 45% of target latitudeDelta prevents MapKit from
    /// inflating a zoom-in region back above overview thresholds.
    static let portraitZoomLongitudeRatio: Double = 0.45
    private static let minProgrammaticZoomLatitudeDelta: CLLocationDegrees = 0.0001
    private static let minProgrammaticZoomLongitudeDelta: CLLocationDegrees = 0.00005

    static func heatZoneZoomRegion(
        for zone: LiveMapHeatZone,
        currentSpan: MKCoordinateSpan
    ) -> MKCoordinateRegion {
        let curLat = (currentSpan.latitudeDelta.isFinite && currentSpan.latitudeDelta > 0)
            ? min(currentSpan.latitudeDelta, 180.0)
            : 0.07
        let curLon = (currentSpan.longitudeDelta.isFinite && currentSpan.longitudeDelta > 0)
            ? min(currentSpan.longitudeDelta, 360.0)
            : 0.07
        let targetLat = min(Self.heatZoneZoomSpan, max(Self.minProgrammaticZoomLatitudeDelta, curLat * 0.45))
        let targetLon = min(
            targetLat * Self.portraitZoomLongitudeRatio,
            max(Self.minProgrammaticZoomLongitudeDelta, curLon * 0.45)
        )
        return MKCoordinateRegion(
            center: zone.center,
            span: MKCoordinateSpan(latitudeDelta: targetLat, longitudeDelta: targetLon)
        )
    }

    static func clusterZoomRegion(
        for group: LiveExplorePinGroup,
        currentSpan: MKCoordinateSpan
    ) -> MKCoordinateRegion? {
        guard let raw = group.zoomRegion(currentSpan: currentSpan) else { return nil }
        let curLat = min(currentSpan.latitudeDelta, 180.0)
        let maxPortraitLon = max(Self.minProgrammaticZoomLongitudeDelta, curLat * Self.portraitZoomLongitudeRatio * 0.65)
        let targetLon = min(raw.span.longitudeDelta, maxPortraitLon)
        return MKCoordinateRegion(
            center: raw.center,
            span: MKCoordinateSpan(latitudeDelta: raw.span.latitudeDelta, longitudeDelta: targetLon)
        )
    }

    static func shouldShowHeatZoneOverlay(visibleSpan: MKCoordinateSpan) -> Bool {
        guard visibleSpan.latitudeDelta.isFinite, visibleSpan.latitudeDelta > 0 else { return false }
        return visibleSpan.latitudeDelta > heatZoneMinOverviewLatitudeDelta
    }

    static func shouldShowPinLabel(visibleSpan: MKCoordinateSpan, isActive: Bool) -> Bool {
        if isActive { return true }
        guard visibleSpan.latitudeDelta.isFinite, visibleSpan.latitudeDelta > 0 else { return false }
        return visibleSpan.latitudeDelta <= detailLabelMaxLatitudeDelta
    }

    static func clusteringSpan(for visibleSpan: MKCoordinateSpan) -> MKCoordinateSpan {
        let lat = visibleSpan.latitudeDelta.isFinite && visibleSpan.latitudeDelta > 0 ? visibleSpan.latitudeDelta : 0.07
        let lon = visibleSpan.longitudeDelta.isFinite && visibleSpan.longitudeDelta > 0 ? visibleSpan.longitudeDelta : 0.07
        return MKCoordinateSpan(
            latitudeDelta: min(lat * clusteringSpanMultiplier, 180.0),
            longitudeDelta: min(lon * clusteringSpanMultiplier, 360.0)
        )
    }

    enum FeatureSelectionAction: Equatable, Sendable {
        case keep
        case clearSelection
        case invalidate
    }

    /// Never display a noisy loading popup while `MKMapItemRequest` resolves silently in the background;
    /// surface the status card only when an actual resolution error occurs.
    static func shouldShowRequestStatusOverlay(isLoading: Bool, hasError: Bool) -> Bool {
        _ = isLoading
        return hasError
    }

    /// Pause viewport photo prefetching while a modal place detail sheet covers the map so
    /// `RenderablePinGroup.id` (`:v0 -> :v1`) never mutates behind a presenting/dismissing modal.
    static func shouldPrefetchPinImages(activePinID: String?) -> Bool {
        activePinID == nil
    }

    /// Coordinates Apple Maps native `selectedFeature` lifecycle with `activePinID`:
    /// - Sheet dismissed (`activePinID == nil`): clear `selectedFeature` so the native POI returns cleanly.
    /// - Sheet open for the tapped native POI (`activePinID == selectedFeaturePinID`): keep native POI selected (zero flash).
    /// - Switched to a saved/other pin or POI was just saved (`activePinID != selectedFeaturePinID`): invalidate cleanly.
    static func featureSelectionAction(
        forActivePinID activePinID: String?,
        selectedFeaturePinID: String?,
        hasSelectedFeature: Bool,
        isLoadingFeature: Bool
    ) -> FeatureSelectionAction {
        guard let activePinID else {
            if !isLoadingFeature && (hasSelectedFeature || selectedFeaturePinID != nil) {
                return .clearSelection
            }
            return .keep
        }
        if activePinID == selectedFeaturePinID {
            return .keep
        }
        return .invalidate
    }

    static func shouldPreserveFeatureSelectionOnPinsChange(
        activePinID: String?,
        selectedFeaturePinID: String?,
        isLoadingFeature: Bool = false
    ) -> Bool {
        if isLoadingFeature { return true }
        guard let activePinID, let selectedFeaturePinID else { return false }
        return activePinID == selectedFeaturePinID
    }

    /// Opening the detail sheet for the tapped Apple Maps POI flips `isInteractive` (`mapCanSelect`) from
    /// `true -> false`. Preserve `selectedFeature` during THAT sheet presentation so Apple Maps finishes its
    /// native pin-pop animation smoothly; still invalidate when leaving the map or opening Search (`activePinID == nil`).
    static func shouldPreserveFeatureSelectionWhenDisabled(
        activePinID: String?,
        selectedFeaturePinID: String?,
        isLoadingFeature: Bool = false
    ) -> Bool {
        _ = isLoadingFeature
        guard let activePinID, let selectedFeaturePinID else { return false }
        return activePinID == selectedFeaturePinID
    }

    /// Excludes non-saved discovery pins that duplicate an active trending spotlight so each
    /// spotlight venue renders exactly once (as its Rose-Coral flame marker, never underneath
    /// a second overlapping ordinary discovery annotation).
    static func excludingSpotlightDuplicates(
        from pins: [LiveMapPlace],
        spotlights: [LiveMapTrendingSpotlight]
    ) -> [LiveMapPlace] {
        guard !spotlights.isEmpty else { return pins }
        let spotlightPinIDs = Set(spotlights.map(\.pin.id))
        let spotlightVenueKeys = Set(spotlights.compactMap { LivePublicDiscoveryVenueKey(savedPlace: $0.pin.place) })
        var spotlightCoordsByName: [String: [CLLocationCoordinate2D]] = [:]
        spotlightCoordsByName.reserveCapacity(spotlights.count)
        for spotlight in spotlights {
            let key = CanonicalSocialConsensusStore.normalizedMatchKey(spotlight.pin.place.name)
            if !key.isEmpty {
                spotlightCoordsByName[key, default: []].append(spotlight.coordinate)
            }
        }
        return pins.filter { pin in
            // Only deduplicate ordinary public discovery pins; always preserve saved, search,
            // shared, and pending review: candidate projections so confirmation taps still work.
            guard pin.origin == .publicPost else { return true }
            if spotlightPinIDs.contains(pin.id) { return false }
            if let key = LivePublicDiscoveryVenueKey(savedPlace: pin.place), spotlightVenueKeys.contains(key) {
                return false
            }
            let nameKey = CanonicalSocialConsensusStore.normalizedMatchKey(pin.place.name)
            if !nameKey.isEmpty, let coords = spotlightCoordsByName[nameKey] {
                let loc = CLLocation(latitude: pin.coordinate.latitude, longitude: pin.coordinate.longitude)
                if coords.contains(where: { loc.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) <= 120.0 }) {
                    return false
                }
            }
            return true
        }
    }

    var body: some View {
        let friendsByPinID = Dictionary(uniqueKeysWithValues: LiveFriendMapPlace.groupedByVenue(friends).compactMap { group in
            group.first.map { ($0.pin.id, group) }
        })
        let publicByPinID = Dictionary(uniqueKeysWithValues: publicVenues.map { ("public:\($0.id)", $0) })
        let now = Date()
        let topicPins = Set(publicByPinID.compactMap { id, venue in
            venue.recentTopicAccountCount(at: now).map { _ in id }
        })
        let showingFriends = !friends.isEmpty
        let effectiveQuickScope = Self.effectiveQuickScope(activeQuickScope, showingFriends: showingFriends)
        let activeSpotlights = effectiveQuickScope == .wantToGo ? [] : trendingSpotlights
        let filteredPins = Self.excludingSpotlightDuplicates(
            from: effectiveQuickScope.filter(pins: pins, heatZones: heatZones, topicPinIDs: topicPins),
            spotlights: activeSpotlights
        )
        let visiblePinIDs = Set(filteredPins.map(\.id))
        let visibleHeatZones = effectiveQuickScope.filterHeatZones(heatZones, visiblePinIDs: visiblePinIDs)
        let showHeatOverlay = !visibleHeatZones.isEmpty && Self.shouldShowHeatZoneOverlay(visibleSpan: visibleSpan)
        let rawGroups = LiveExplorePinGroup.group(filteredPins, span: Self.clusteringSpan(for: visibleSpan))
        let visibleGroups = showHeatOverlay
            ? rawGroups.filter { !LiveMapHeatZoneEngine.shouldSuppressClusterPill(group: $0, heatZones: visibleHeatZones) }
            : rawGroups
        let activeSpiderfiedGroup: LiveExplorePinGroup? = {
            guard let id = spiderfiedGroupID else { return nil }
            return visibleGroups.first { $0.id == id && $0.pins.count >= 2 && $0.pins.count <= LiveMapSpiderfyLayout.maxSpiderfyPins }
        }()
        let spiderfiedPins: [LiveMapSpiderfyLayout.SpiderfiedPin] = activeSpiderfiedGroup.map {
            LiveMapSpiderfyLayout.fanOut(group: $0, visibleSpan: spiderfiedAnchorSpan ?? visibleSpan)
        } ?? []
        let spiderfySpokes: [(CLLocationCoordinate2D, CLLocationCoordinate2D)] = spiderfiedPins.map {
            ($0.anchorCoordinate, $0.displayCoordinate)
        }
        let nonSpiderfiedGroups = activeSpiderfiedGroup.map { target in
            visibleGroups.filter { $0.id != target.id }
        } ?? visibleGroups
        var clusterPhotoSelections: [String: (primary: LiveMapPlace?, secondary: LiveMapPlace?)] = [:]
        clusterPhotoSelections.reserveCapacity(nonSpiderfiedGroups.count)
        for group in nonSpiderfiedGroups where group.pins.count > 1 {
            clusterPhotoSelections[group.id] = Self.clusterPhotoSelection(for: group) { pinImageStore.visual(for: $0) }
        }
        let basePrefetchCandidates = Self.selectPhotoPrefetchCandidates(
            from: nonSpiderfiedGroups,
            visibleRegion: visibleRegion,
            precomputedSelections: clusterPhotoSelections
        ) {
            pinImageStore.visual(for: $0)
        }
        let prefetchCandidates = spiderfiedPins.isEmpty
            ? basePrefetchCandidates
            : (spiderfiedPins.map(\.pin) + basePrefetchCandidates)
        let viewportPrefetchPins = LiveMapPinImageStore.selectViewportPins(
            from: prefetchCandidates,
            visibleRegion: visibleRegion
        )
        let publicCoverURLByPlaceID = Self.buildPublicCoverURLByPlaceID(
            pins: viewportPrefetchPins,
            publicVenues: publicVenues,
            consensusStore: consensusStore,
            now: now
        )
        let prefetchState = Self.shouldPrefetchPinImages(activePinID: activePinID) ? "ready" : "paused"
        let prefetchTaskID = "\(prefetchState):\(ownerSubject):\(sessionGeneration):\(effectiveQuickScope.rawValue):\(consensusRevision):\(hiddenPhotos.revision):\(photoRelevance.offTopicRevision):\(publicCoverURLByPlaceID.count):"
            + viewportPrefetchPins.map(\.id).joined(separator: "|")
        let hotPlaceIDs: Set<String> = visibleHeatZones.reduce(into: Set<String>()) { $0.formUnion($1.hotPlaceIDs) }
        let showPinHeatBadge = !visibleHeatZones.isEmpty && !showHeatOverlay
        let singleDescriptors = buildSinglePinDescriptors(
            from: nonSpiderfiedGroups,
            spiderfiedPins: spiderfiedPins,
            friendsByPinID: friendsByPinID,
            publicByPinID: publicByPinID,
            topicPins: topicPins,
            hotPlaceIDs: hotPlaceIDs,
            showPinHeatBadge: showPinHeatBadge
        )
        let groupDescriptors = buildGroupDescriptors(
            from: nonSpiderfiedGroups,
            precomputedSelections: clusterPhotoSelections,
            topicPins: topicPins
        )
        let heatZoneDescriptors = showHeatOverlay ? buildHeatZoneDescriptors(from: visibleHeatZones) : []
        let spotlightDescriptors = buildTrendingSpotlightDescriptors(from: activeSpotlights)

        return LiveLoupeMapRepresentable(
                position: $position,
                singlePins: singleDescriptors,
                groupedPins: groupDescriptors,
                heatZonePills: heatZoneDescriptors,
                heatZoneCircles: showHeatOverlay ? visibleHeatZones : [],
                trendingSpotlights: spotlightDescriptors,
                spiderfySpokes: spiderfySpokes,
                routes: routes,
                activePinID: activePinID,
                isInteractive: isInteractive,
                isCurrentMap: sessionIsCurrent && scenePhase == .active,
                reduceMotion: reduceMotion,
                featureDeselectSerial: featureDeselectSerial,
                onSelectPin: { pin in
                    select(pin)
                },
                onSelectGroup: { group in
                    handleGroupSelection(group)
                },
                onSelectHeatZone: { zone in
                    handleHeatZoneTap(zone)
                },
                onSelectFeatureAnnotation: { feature in
                    spiderfiedGroupID = nil
                    spiderfiedAnchorSpan = nil
                    selectedFeatureAnnotation = feature
                    resolve(feature)
                },
                onDeselectFeatureAnnotation: {
                    selectedFeatureAnnotation = nil
                    selectedFeaturePinID = nil
                    cancelRequest(clearSelection: false)
                },
                onTapEmptyMap: (spiderfiedGroupID == nil && onTapBackground == nil && friends.isEmpty) ? nil : {
                    onTapBackground?()
                    if spiderfiedGroupID != nil {
                        spiderfiedGroupID = nil
                        spiderfiedAnchorSpan = nil
                    }
                },
                onCameraSettled: { mapCamera, region in
                    guard isMounted else { return }
                    if let anchor = spiderfiedAnchorSpan {
                        let ratio = abs(region.span.latitudeDelta - anchor.latitudeDelta) / max(anchor.latitudeDelta, 1e-6)
                        if ratio > 0.35 {
                            spiderfiedGroupID = nil
                            spiderfiedAnchorSpan = nil
                        }
                    }
                    visibleSpan = region.span
                    visibleRegion = region
                    guard isInteractive, sessionIsCurrent else { return }
                    onCameraSettled(mapCamera, region)
                }
            )
            .preferredColorScheme(.light)
            .environment(\.colorScheme, .light)
        .task(id: prefetchTaskID) {
            guard sessionIsCurrent, Self.shouldPrefetchPinImages(activePinID: activePinID) else { return }
            await pinImageStore.prefetch(pins: viewportPrefetchPins, publicCoverURLs: publicCoverURLByPlaceID)
        }
        .onChange(of: activeSpiderfiedGroup?.id) { _, activeID in
            if activeID == nil && spiderfiedGroupID != nil {
                spiderfiedGroupID = nil
                spiderfiedAnchorSpan = nil
            }
        }
        .onChange(of: position) { _, next in
            if let region = next.region {
                visibleSpan = region.span
                visibleRegion = region
            }
        }
        .onChange(of: activePinID) { _, id in
            switch Self.featureSelectionAction(
                forActivePinID: id,
                selectedFeaturePinID: selectedFeaturePinID,
                hasSelectedFeature: selectedFeatureAnnotation != nil,
                isLoadingFeature: isLoading
            ) {
            case .keep:
                break
            case .clearSelection:
                cancelRequest(clearSelection: true)
            case .invalidate:
                invalidateInteraction()
            }
        }
        .onChange(of: pins.map(\.id)) { _, _ in
            if !Self.shouldPreserveFeatureSelectionOnPinsChange(
                activePinID: activePinID,
                selectedFeaturePinID: selectedFeaturePinID,
                isLoadingFeature: isLoading
            ) {
                invalidateInteraction()
            }
        }
        .onChange(of: effectiveQuickScope) { _, _ in
            invalidateInteraction()
        }
        .onChange(of: isInteractive) { _, enabled in
            if !enabled && !Self.shouldPreserveFeatureSelectionWhenDisabled(
                activePinID: activePinID,
                selectedFeaturePinID: selectedFeaturePinID,
                isLoadingFeature: isLoading
            ) {
                invalidateInteraction()
            }
        }
        .onChange(of: ownerSubject) { _, _ in
            invalidateInteraction()
            pinImageStore.reset()
        }
        .onChange(of: "\(sessionGeneration):\(hiddenPhotos.revision):\(photoRelevance.offTopicRevision)") { _, _ in
            invalidateInteraction()
            pinImageStore.reset()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { invalidateInteraction() }
        }
        .onReceive(Publishers.CombineLatest(PrivyAuthService.shared.$authState,
                                           PrivyAuthService.shared.$sessionGeneration)) { state, generation in
#if targetEnvironment(simulator)
            if usesIsolatedVenueFixture { return }
#endif
            // Published values arrive before the singleton's stored values are updated.
            guard case .authenticated(let owner) = state,
                  owner == ownerSubject, generation == sessionGeneration else {
                invalidateInteraction()
                return
            }
        }
        .onAppear { isMounted = true }
        .onDisappear {
            isMounted = false
            invalidateInteraction()
            pinImageStore.cancelAll()
        }
        .confirmationDialog(copy("Choose a place", "選擇地點", "选择地点", "場所を選択", "장소 선택"), isPresented: pinGroupPresented,
                            titleVisibility: .visible, presenting: pinGroupSelection) { group in
            ForEach(group.pins) { option in
                Button(group.selectionTitle(for: option)) {
                    guard let current = pins.first(where: { $0.id == option.id }),
                          current.coordinate.latitude == option.coordinate.latitude,
                          current.coordinate.longitude == option.coordinate.longitude else { return }
                    select(current)
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if showsQuickScopeFilter && (!pins.isEmpty || !heatZones.isEmpty || showsFriendsScope) {
                quickScopeBar
                    .padding(.leading, 16)
                    .padding(.bottom, resolvedQuickScopeBottomInset)
            }
        }
        .overlay { requestStatus }
        .preferredColorScheme(.light)
        .accessibilityIdentifier("live.map")
    }

    private func zoom(to nextRegion: MKCoordinateRegion, duration: Double) {
        visibleSpan = nextRegion.span
        visibleRegion = nextRegion
        withAnimation(reduceMotion ? nil : .easeOut(duration: duration)) {
            position = .region(nextRegion)
        }
    }

    private func handleHeatZoneTap(_ zone: LiveMapHeatZone) {
        guard isMounted, isInteractive, sessionIsCurrent else { return }
        SaveHaptics.tap()
        spiderfiedGroupID = nil
        spiderfiedAnchorSpan = nil
        cancelRequest(clearSelection: true)
        let nextRegion = Self.heatZoneZoomRegion(for: zone, currentSpan: visibleSpan)
        zoom(to: nextRegion, duration: 0.28)
    }

    private func handleGroupSelection(_ group: LiveExplorePinGroup) {
        guard isMounted, isInteractive, sessionIsCurrent else { return }
        SaveHaptics.tap()
        cancelRequest(clearSelection: true)
        let nextRegion = Self.clusterZoomRegion(for: group, currentSpan: visibleSpan)
        if LiveMapSpiderfyLayout.canSpiderfy(
            group: group,
            visibleSpan: visibleSpan,
            canZoomCloser: nextRegion != nil
        ) {
            if spiderfiedGroupID == group.id {
                spiderfiedGroupID = nil
                spiderfiedAnchorSpan = nil
            } else {
                spiderfiedGroupID = group.id
                spiderfiedAnchorSpan = visibleSpan
            }
        } else if let nextRegion {
            spiderfiedGroupID = nil
            spiderfiedAnchorSpan = nil
            zoom(to: nextRegion, duration: 0.24)
        } else {
            spiderfiedGroupID = nil
            spiderfiedAnchorSpan = nil
            pinGroupSelection = group
        }
    }

    private func buildSinglePinDescriptors(
        from groups: [LiveExplorePinGroup],
        spiderfiedPins: [LiveMapSpiderfyLayout.SpiderfiedPin] = [],
        friendsByPinID: [String: [LiveFriendMapPlace]],
        publicByPinID: [String: LivePublicDiscoveryVenue],
        topicPins: Set<String>,
        hotPlaceIDs: Set<String>,
        showPinHeatBadge: Bool
    ) -> [LiveLoupeSinglePinDescriptor] {
        var entries: [(pin: LiveMapPlace, coordinate: CLLocationCoordinate2D)] = []
        entries.reserveCapacity(groups.count + spiderfiedPins.count)
        for group in groups where group.pins.count == 1 {
            entries.append((group.pins[0], group.center))
        }
        for spiderfied in spiderfiedPins {
            entries.append((spiderfied.pin, spiderfied.displayCoordinate))
        }
        var result: [LiveLoupeSinglePinDescriptor] = []
        result.reserveCapacity(entries.count)
        for (pin, displayCoordinate) in entries {
            let isActive = activePinID == pin.id || (pin.friendPostID != nil && pin.friendPostID == activePinID)
            let isSaved = isSavedByOwner(pin)
            let friends = friendsByPinID[pin.friendPostID ?? pin.id] ?? []
            let publicVenue = publicByPinID[pin.id]
            let isRecentTopic = topicPins.contains(pin.id)
            let isHotSpot = showPinHeatBadge && hotPlaceIDs.contains(pin.id)
            let showsDetails = Self.shouldShowPinLabel(visibleSpan: visibleSpan, isActive: isActive)
            let visual = pinImageStore.visual(for: pin)
            let priority: Int = {
                switch pin.origin {
                case .saved: return 4
                case .publicPost: return isRecentTopic ? 3 : 2
                case .shared: return 2
                case .search: return 1
                }
            }()
            let subtitle: String? = {
                if let publicVenue {
                    var seen = Set<String>()
                    let platforms = publicVenue.posts.map { $0.platform.lowercased() }.filter { seen.insert($0).inserted }
                    let badges = platforms.prefix(2).map { LiveExploreSourceFilter.shortBadge(for: $0, language: language.language) }
                    let summary = platforms.count > 2 ? badges.joined(separator: " · ") + " +\(platforms.count - 2)" : badges.joined(separator: " · ")
                    if !summary.isEmpty {
                        return isSaved
                            ? "\(summary) · \(copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨"))"
                            : "\(summary) · \(copy("Public", "公開分享", "公开分享", "公開", "공개"))"
                    }
                } else if let firstFriend = friends.first {
                    let overflow = friends.count > 1 ? " +\(friends.count - 1)" : ""
                    return firstFriend.mapByline(language.language, visits: friendVisits) + overflow
                }
                return nil
            }()
            let a11yLabel: String = {
                if friends.isEmpty {
                    let sourceTitle: String = {
                        switch pin.origin {
                        case .saved:
                            return copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨")
                        case .search:
                            return isSaved
                                ? copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨")
                                : copy("Search result · not saved", "搜尋結果候選", "搜索结果候选", "検索結果・未保存", "검색 결과 · 미저장")
                        case .shared:
                            let base = pin.sourceLabel == "朋友已分享"
                                ? copy("Shared by friends", "朋友已分享", "朋友已分享", "友だちの共有", "친구가 공유함")
                                : copy("Group candidate", "隊伍候選", "同行候选", "グループ候補", "그룹 후보")
                            return isSaved ? "\(base) · \(copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨"))" : base
                        case .publicPost:
                            return isSaved
                                ? copy("Public post · Saved", "公開貼文 · 已收藏", "公开帖子 · 已收藏", "公開投稿・保存済み", "공개 게시물 · 저장됨")
                                : copy("Public post · not saved", "公開貼文 · 尚未收藏", "公开帖子 · 尚未收藏", "公開投稿・未保存", "공개 게시물 · 미저장")
                        }
                    }()
                    return "\(pin.place.name), \(sourceTitle)"
                }
                let friendSummary = friends.map { $0.statusTitle(language.language) }.joined(separator: ", ")
                return isSaved
                    ? "\(pin.place.name), \(friendSummary), \(copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨"))"
                    : "\(pin.place.name), \(friendSummary)"
            }()
            let isVisited = isSaved && pin.place.status == .visited
            let endorsementSourceCount = pin.origin == .saved ? pin.place.sourceCount : 1
            let hasVerifiedBooking = pin.place.verifiedBookingURL != nil
            var a11yTraitsSummary: [String] = []
            if isRecentTopic || isHotSpot {
                a11yTraitsSummary.append(copy("Trending on social", "社群熱議", "社群热议", "SNSで話題", "SNS 화제"))
            }
            if isVisited {
                a11yTraitsSummary.append(copy("Visited", "已去過", "已去过", "訪問済み", "방문함"))
            }
            if endorsementSourceCount >= 2 {
                a11yTraitsSummary.append(copy("\(endorsementSourceCount) sources", "\(endorsementSourceCount) 個來源", "\(endorsementSourceCount) 个来源", "\(endorsementSourceCount) 件のソース", "\(endorsementSourceCount)개 출처"))
            }
            if hasVerifiedBooking {
                a11yTraitsSummary.append(copy("Bookable", "可訂位", "可预订", "予約可", "예약 가능"))
            }
            result.append(LiveLoupeSinglePinDescriptor(
                id: "pin:\(pin.id)",
                pin: pin,
                coordinate: displayCoordinate,
                visual: visual,
                categoryIconName: pin.place.category.iconName,
                categoryStickerLabel: friends.isEmpty ? pin.place.mapStickerLabel(language: language.language) : "",
                showsDetails: showsDetails || !friends.isEmpty,
                isActive: isActive,
                isSaved: isSaved,
                showsBookmarkBadge: isSaved && pin.origin != .saved,
                publicPostCount: publicVenue?.posts.count,
                isRecentTopic: isRecentTopic,
                isHotSpot: isHotSpot,
                isVisited: isVisited,
                endorsementSourceCount: endorsementSourceCount,
                hasVerifiedBooking: hasVerifiedBooking,
                subtitle: subtitle,
                priority: priority,
                accessibilityID: "live.map.pin.\(pin.id)",
                accessibilityLabel: a11yLabel,
                accessibilityValue: a11yTraitsSummary.joined(separator: " · ")
            ))
        }
        // MapKit can hide even the only recommendation beside a photo cluster.
        // Reserve one near the center, yielding to a save or search pin in the same space.
        if !friendsByPinID.isEmpty, let region = visibleRegion {
            func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
                let dx = abs(a.longitude - b.longitude)
                return hypot(min(dx, 360 - dx) / max(region.span.longitudeDelta, 1e-7),
                             2 * (a.latitude - b.latitude) / max(region.span.latitudeDelta, 1e-7))
            }
            let candidates = result.indices.filter { result[$0].pin.id.hasPrefix("post:") }
            if let i = candidates.min(by: { distance(result[$0].coordinate, region.center) < distance(result[$1].coordinate, region.center) }) {
                let spot = result[i].coordinate
                result[i].prioritizeFriend = !groups.contains {
                    ($0.hasSavedPlace || $0.origin == .search) && distance(spot, $0.center) < 0.14
                }
            }
        }
        return result
    }

    /// Zero-allocation O(k) deterministic top-2 selection for a cluster's editorial photo-stack sprite.
    /// Prefers pins with an already-loaded map-safe visual, then bundled / verified business /
    /// saved source images (`LiveMapPinPhotoSource`), tie-broken by pin ID so covers never flicker.
    /// Fast-paths past `LiveMapPinPhotoSource.resolve` once two loaded visuals already beat unloaded pins.
    static func clusterPhotoSelection(
        for group: LiveExplorePinGroup,
        visualFor: (LiveMapPlace) -> LiveMapPinImageStore.LoadedPinVisual?
    ) -> (primary: LiveMapPlace?, secondary: LiveMapPlace?) {
        guard !group.pins.isEmpty else { return (nil, nil) }
        typealias Rank = (Int, Int, Int, String)
        func computeRank(_ pin: LiveMapPlace, hasLoaded: Int) -> Rank {
            let sourceRank: Int = {
                switch LiveMapPinPhotoSource.resolve(pin.place) {
                case .bundled: return 0
                case .verifiedBusiness: return 1
                case .savedSourceImage: return 2
                case .lookAroundEligible: return pin.publicSourceURL != nil ? 2 : 3
                case .categoryIcon: return pin.publicSourceURL != nil ? 2 : 4
                }
            }()
            let isSaved = pin.origin == .saved ? 0 : 1
            return (hasLoaded, sourceRank, isSaved, pin.id)
        }

        var best1Pin: LiveMapPlace?
        var best1Rank: Rank?
        var best2Pin: LiveMapPlace?
        var best2Rank: Rank?

        for pin in group.pins {
            let hasLoaded = visualFor(pin) != nil ? 0 : 1
            // Fast path: once both top-2 slots hold loaded visuals, any unloaded pin can never displace them.
            if hasLoaded == 1, let r2 = best2Rank, r2.0 == 0 {
                continue
            }
            let rank = computeRank(pin, hasLoaded: hasLoaded)
            if let r1 = best1Rank {
                if rank < r1 {
                    best2Pin = best1Pin
                    best2Rank = r1
                    best1Pin = pin
                    best1Rank = rank
                } else if best2Rank == nil || rank < best2Rank! {
                    best2Pin = pin
                    best2Rank = rank
                }
            } else {
                best1Pin = pin
                best1Rank = rank
            }
        }
        return (best1Pin, best2Pin)
    }

    /// Collects single pins plus the primary lead pin of each cluster so city-overview photo-stack
    /// clusters prefetch map-safe imagery without starving single pins. Scopes to the padded
    /// `visibleRegion` before applying `maxBudget` so off-screen cities never starve secondary
    /// back-card imagery in the active viewport.
    static func selectPhotoPrefetchCandidates(
        from groups: [LiveExplorePinGroup],
        visibleRegion: MKCoordinateRegion? = nil,
        precomputedSelections: [String: (primary: LiveMapPlace?, secondary: LiveMapPlace?)]? = nil,
        visualFor: (LiveMapPlace) -> LiveMapPinImageStore.LoadedPinVisual?,
        maxBudget: Int = LiveMapPinImageStore.maxPrefetchPins
    ) -> [LiveMapPlace] {
        guard maxBudget > 0, !groups.isEmpty else { return [] }
        let regionFilter: ((CLLocationCoordinate2D) -> Bool)? = {
            guard let region = visibleRegion,
                  region.center.latitude.isFinite, region.center.longitude.isFinite,
                  region.span.latitudeDelta.isFinite, region.span.latitudeDelta > 0,
                  region.span.longitudeDelta.isFinite, region.span.longitudeDelta > 0 else {
                return nil
            }
            let halfLat = (region.span.latitudeDelta * 0.5) * 1.25
            let halfLon = (region.span.longitudeDelta * 0.5) * 1.25
            let centerLat = region.center.latitude
            let centerLon = region.center.longitude
            return { coord in
                guard coord.latitude.isFinite, coord.longitude.isFinite else { return false }
                let diffLon = abs(coord.longitude - centerLon)
                let dLon = min(diffLon, 360.0 - diffLon)
                return abs(coord.latitude - centerLat) <= halfLat && dLon <= halfLon
            }
        }()

        var primaryPass: [LiveMapPlace] = []
        var secondaryBackups: [LiveMapPlace] = []
        primaryPass.reserveCapacity(groups.count)
        for group in groups {
            if group.pins.count == 1, let only = group.pins.first {
                if regionFilter?(only.coordinate) ?? true {
                    primaryPass.append(only)
                }
            } else {
                let pair = precomputedSelections?[group.id] ?? clusterPhotoSelection(for: group, visualFor: visualFor)
                if let lead = pair.primary, (regionFilter?(lead.coordinate) ?? true) {
                    primaryPass.append(lead)
                }
                if let second = pair.secondary, (regionFilter?(second.coordinate) ?? true) {
                    secondaryBackups.append(second)
                }
            }
        }
        guard primaryPass.count < maxBudget, !secondaryBackups.isEmpty else {
            return primaryPass
        }
        var seen = Set(primaryPass.map(\.place.id))
        var result = primaryPass
        for candidate in secondaryBackups where result.count < maxBudget {
            if seen.insert(candidate.place.id).inserted {
                result.append(candidate)
            }
        }
        return result
    }

    private func buildGroupDescriptors(
        from groups: [LiveExplorePinGroup],
        precomputedSelections: [String: (primary: LiveMapPlace?, secondary: LiveMapPlace?)],
        topicPins: Set<String>
    ) -> [LiveLoupeGroupDescriptor] {
        var result: [LiveLoupeGroupDescriptor] = []
        for group in groups where group.pins.count > 1 {
            let hasRecentTopic = group.pins.contains { topicPins.contains($0.id) }
            let symbolName: String = {
                switch group.origin {
                case .publicPost: return hasRecentTopic ? "flame.fill" : "text.bubble.fill"
                case .saved: return group.hasVisitedPlace ? "checkmark.circle.fill" : "bookmark.fill"
                case .shared: return "person.2.fill"
                case .search: return "magnifyingglass"
                }
            }()
            let prominent = hasRecentTopic || group.origin == .saved
            let photoPins = precomputedSelections[group.id] ?? Self.clusterPhotoSelection(for: group) { pinImageStore.visual(for: $0) }
            let primaryVisual = photoPins.primary.flatMap { pinImageStore.visual(for: $0) }
            let secondaryVisual = primaryVisual != nil ? photoPins.secondary.flatMap { pinImageStore.visual(for: $0) } : nil
            let clusterLabel: String = {
                switch group.origin {
                case .saved:
                    return copy("\(group.pins.count) saved places in this area", "這一帶有 \(group.pins.count) 個已收藏地點", "这一带有 \(group.pins.count) 个已收藏地点", "このエリアに保存済みの場所が \(group.pins.count) 件", "이 지역에 저장된 장소 \(group.pins.count)곳")
                case .shared:
                    return copy("\(group.pins.count) shared places in this area", "這一帶有 \(group.pins.count) 個共同分享地點", "这一带有 \(group.pins.count) 个共享地点", "このエリアに共有された場所が \(group.pins.count) 件", "이 지역에 공유된 장소 \(group.pins.count)곳")
                case .search:
                    return copy("\(group.pins.count) search candidates in this area", "這一帶有 \(group.pins.count) 個搜尋候選地點", "这一带有 \(group.pins.count) 个搜索候选地点", "このエリアに検索候補が \(group.pins.count) 件", "이 지역에 검색 후보 \(group.pins.count)곳")
                case .publicPost:
                    return copy("\(group.pins.count) places in this area", "這一帶有 \(group.pins.count) 個地點", "这一带有 \(group.pins.count) 个地点", "このエリアに場所が \(group.pins.count) 件", "이 지역에 장소 \(group.pins.count)곳")
                }
            }()
            let hint = Self.clusterZoomRegion(for: group, currentSpan: visibleSpan) != nil
                ? copy("Zooms in to expand cluster", "放大地圖以展開地點群組", "放大地图以展开地点群组", "マップを拡大してグループを展開", "지도를 확대하여 그룹 펼치기")
                : copy("Shows places at this spot", "查看這個位置的地點清單", "查看此位置的地点列表", "この場所のスポット一覧を表示", "이 위치의 장소 목록 보기")
            result.append(LiveLoupeGroupDescriptor(
                id: "group:\(group.id)",
                group: group,
                coordinate: group.center,
                symbolName: symbolName,
                count: group.pins.count,
                prominent: prominent,
                hasRecentTopic: hasRecentTopic,
                primaryVisual: primaryVisual,
                primaryVisualPinID: primaryVisual != nil ? photoPins.primary?.id : nil,
                secondaryVisual: secondaryVisual,
                secondaryVisualPinID: secondaryVisual != nil ? photoPins.secondary?.id : nil,
                accessibilityID: "live.map.pin.group.\(group.id)",
                accessibilityLabel: clusterLabel,
                accessibilityValue: hasRecentTopic ? copy("Includes a recent topic", "包含近期話題店", "包含近期热门店", "最近の話題店を含む", "최근 화제 장소 포함") : "",
                accessibilityHint: hint
            ))
        }
        return result
    }

    private func buildTrendingSpotlightDescriptors(
        from spotlights: [LiveMapTrendingSpotlight]
    ) -> [LiveLoupeTrendingSpotlightDescriptor] {
        let showsDetailsAtRest = Self.shouldShowPinLabel(visibleSpan: visibleSpan, isActive: false)
        return spotlights.map { item in
            let isActive = activePinID == item.pin.id
            let countHint = copy(
                "\(item.discussionCount) social posts across \(item.platformCount) platforms",
                "跨 \(item.platformCount) 個平台共 \(item.discussionCount) 則討論",
                "跨 \(item.platformCount) 个平台共 \(item.discussionCount) 条讨论",
                "\(item.platformCount)つのSNSで\(item.discussionCount)件の話題",
                "\(item.platformCount)개 플랫폼 \(item.discussionCount)건 화제"
            )
            return LiveLoupeTrendingSpotlightDescriptor(
                id: item.id,
                spotlight: item,
                coordinate: item.coordinate,
                label: item.label,
                discussionCount: item.discussionCount,
                showsDetails: showsDetailsAtRest || isActive,
                isActive: isActive,
                accessibilityID: "live.map.trendingSpotlight.\(item.id)",
                accessibilityLabel: "\(item.label), \(countHint)",
                accessibilityHint: copy("Opens social consensus and quick save", "查看社群熱議共識並一鍵收藏", "查看社群热议共识并一键收藏", "SNSの評判を表示して保存", "SNS 후기 보기 및 저장")
            )
        }
    }

    private func buildHeatZoneDescriptors(from zones: [LiveMapHeatZone]) -> [LiveLoupeHeatZoneDescriptor] {
        zones.map { zone in
            LiveLoupeHeatZoneDescriptor(
                id: "heat:\(zone.id)",
                zone: zone,
                coordinate: zone.center,
                label: zone.label,
                discussionCount: zone.discussionCount,
                accessibilityID: "live.map.heatZone.\(zone.id)",
                accessibilityLabel: "\(zone.label), \(zone.subtitle(language: language.language)), \(zone.discussionCount)",
                accessibilityHint: copy("Zooms into this hot area", "放大查看這個熱門區域", "放大查看此热门区域", "この人気エリアにズームイン", "이 인기 지역 확대")
            )
        }
    }

    private var resolvedQuickScopeBottomInset: CGFloat {
        if let quickScopeBottomInset { return quickScopeBottomInset }
        let safeBottom: CGFloat = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.bottom ?? 0
        return safeBottom > 0 ? safeBottom + 78 : 26
    }

    private var activeQuickScope: LiveMapQuickScope {
        quickScopeBinding?.wrappedValue ?? quickScope
    }

    static func effectiveQuickScope(
        _ scope: LiveMapQuickScope,
        showingFriends: Bool
    ) -> LiveMapQuickScope {
        showingFriends ? .all : scope
    }

    private var quickScopeBar: some View {
        let displayedScope = Self.effectiveQuickScope(activeQuickScope, showingFriends: !friends.isEmpty)
        let scopeAnimation: Animation? = reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
        return HStack(spacing: 2) {
            ForEach(LiveMapQuickScope.allCases) { scope in
                let selected = !isFriendsScopeActive && displayedScope == scope
                Button {
                    guard !selected else { return }
                    SaveHaptics.select()
                    withAnimation(scopeAnimation) {
                        if isFriendsScopeActive {
                            onToggleFriendsScope?()
                        }
                        if let quickScopeBinding {
                            quickScopeBinding.wrappedValue = scope
                        } else {
                            quickScope = scope
                        }
                    }
                } label: {
                    Text(scope.title(language: language.language))
                        .font(.caption.weight(selected ? .bold : .semibold))
                        .lineLimit(1)
                        .foregroundStyle(selected ? Color.white : EditsPalette.ink.opacity(0.78))
                        .padding(.horizontal, 9)
                        .frame(minHeight: 36)
                        .background(selected ? EditsPalette.ink : Color.clear, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("live.map.quickScope.\(scope.rawValue)")
            }

            if showsFriendsScope, let onToggleFriendsScope {
                Button {
                    SaveHaptics.select()
                    withAnimation(scopeAnimation) {
                        onToggleFriendsScope()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "person.2.fill")
                            .font(.caption2.weight(.semibold))
                        Text(copy("Friends", "朋友", "朋友", "友だち", "친구"))
                            .font(.caption.weight(isFriendsScopeActive ? .bold : .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isFriendsScopeActive ? Color.white : EditsPalette.ink.opacity(0.78))
                    .padding(.horizontal, 9)
                    .frame(minHeight: 36)
                    .background(isFriendsScopeActive ? EditsPalette.ink : Color.clear, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: isFriendsScopeActive)
                .accessibilityAddTraits(isFriendsScopeActive ? .isSelected : [])
                .accessibilityIdentifier("live.map.quickScope.friends")
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 44)
        .modifier(MoseyLiquidGlassSurface(shape: Capsule()))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.map.quickScopeBar")
    }

    private var pinGroupPresented: Binding<Bool> {
        Binding(get: { pinGroupSelection != nil }, set: { if !$0 { pinGroupSelection = nil } })
    }

    private func invalidateInteraction() {
        pinGroupSelection = nil
        spiderfiedGroupID = nil
        spiderfiedAnchorSpan = nil
        cancelRequest(clearSelection: true)
    }

    private func isSavedByOwner(_ pin: LiveMapPlace) -> Bool {
        pin.origin == .saved || LivePublicDiscoveryVenueKey(savedPlace: pin.place).map(savedVenueKeys.contains) == true
    }

    private func select(_ pin: LiveMapPlace) {
        guard isMounted, isInteractive, sessionIsCurrent else { return }
        invalidateInteraction()
        onSelect(pin)
    }

#if targetEnvironment(simulator)
    private var usesIsolatedVenueFixture: Bool {
        LivePlanningReviewFixture.reviewedVenuePostsAreCurrent
            && LivePlanningReviewFixture.shared.isCurrent
            && LivePlanningReviewFixture.shared.ownerSubject == ownerSubject
            && LivePlanningReviewFixture.shared.sessionGeneration == sessionGeneration
    }
#endif

    private var sessionIsCurrent: Bool {
#if targetEnvironment(simulator)
        if usesIsolatedVenueFixture { return true }
#endif
        let auth = PrivyAuthService.shared
        guard case .authenticated(let owner) = auth.authState else { return false }
        return owner == ownerSubject && auth.sessionGeneration == sessionGeneration
    }

    private func resolve(_ feature: MKMapFeatureAnnotation) {
        cancelRequest(clearSelection: false)
        selectedFeaturePinID = nil
        guard isMounted, isInteractive, sessionIsCurrent else {
            selectedFeatureAnnotation = nil
            featureDeselectSerial &+= 1
            return
        }
        let ticket = revision
        let request = MKMapItemRequest(mapFeatureAnnotation: feature)
        itemRequest = request
        isLoading = true
        requestTask = Task { @MainActor in
            do {
                let item = try await request.mapItem
                try Task.checkCancellation()
                guard ticket == revision, isMounted, isInteractive, sessionIsCurrent,
                      selectedFeatureAnnotation === feature else { return }
                guard let pin = LiveMapPlace.search(item) else {
                    itemRequest = nil; requestTask = nil; isLoading = false; hasError = true
                    return
                }
                itemRequest = nil; requestTask = nil; isLoading = false
                // Keep Apple's native POI selected cleanly while LivePlaceDetail is open (zero color-switch flash);
                // store the exact resolved pin ID returned by parent (including already-saved projections) so
                // `.onChange(of: activePinID)` and `.onChange(of: isInteractive)` preserve selection until sheet dismissal.
                if let onSelectMapFeature {
                    if let resolvedID = onSelectMapFeature(pin) {
                        selectedFeaturePinID = resolvedID
                    } else {
                        selectedFeatureAnnotation = nil
                        selectedFeaturePinID = nil
                        featureDeselectSerial &+= 1
                    }
                } else {
                    selectedFeaturePinID = pin.id
                    onSelect(pin)
                }
            } catch {
                guard !Task.isCancelled, ticket == revision, isMounted, isInteractive,
                      sessionIsCurrent, selectedFeatureAnnotation === feature else { return }
                itemRequest = nil; requestTask = nil; isLoading = false; hasError = true
            }
        }
    }

    private func cancelRequest(clearSelection: Bool) {
        revision &+= 1
        itemRequest?.cancel(); itemRequest = nil
        requestTask?.cancel(); requestTask = nil
        isLoading = false; hasError = false
        if clearSelection {
            if selectedFeatureAnnotation != nil {
                featureDeselectSerial &+= 1
            }
            selectedFeatureAnnotation = nil
            selectedFeaturePinID = nil
        }
    }

    @ViewBuilder private var requestStatus: some View {
        if Self.shouldShowRequestStatusOverlay(isLoading: isLoading, hasError: hasError) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.saveError)
                    Text(copy("This place could not be opened. Try again.", "暫時無法取得這個地點，請重試。", "暂时无法获取该地点，请重试。", "この場所を開けませんでした。もう一度お試しください。", "이 장소를 열지 못했어요. 다시 시도해 주세요."))
                        .foregroundStyle(EditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if let feature = selectedFeatureAnnotation {
                        Button {
                            SaveHaptics.tap()
                            resolve(feature)
                        } label: {
                            Text(copy("Retry", "重試", "重试", "再試行", "다시 시도"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(EditsPalette.ink, in: Capsule())
                        }
                        .savvyPressFeedback(prominent: true)
                        .accessibilityIdentifier("live.map.poi.retry")
                    }
                    Button {
                        SaveHaptics.tap()
                        cancelRequest(clearSelection: true)
                    } label: {
                        Text(copy("Cancel", "取消", "取消", "キャンセル", "취소"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(EditsPalette.card, in: Capsule())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.map.poi.cancel")
                }
            }
            .font(.subheadline)
            .foregroundStyle(EditsPalette.ink)
            .tint(EditsPalette.ink)
            .padding(16).frame(maxWidth: 300, alignment: .leading)
            .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(16).accessibilityIdentifier("live.map.poi.status")
        }
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

@MainActor
private struct LiveInteractivePinButton: View {
    let pin: LiveMapPlace
    let pinVisual: LiveMapPinImageStore.LoadedPinVisual?
    let showsDetails: Bool
    let isActive: Bool
    let isSaved: Bool
    let friends: [LiveFriendMapPlace]
    let publicVenue: LivePublicDiscoveryVenue?
    let isRecentTopic: Bool
    let isHotSpot: Bool
    let ownerSubject: String
    let sessionGeneration: Int
    let onTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @State private var tapSequence = 0
    private static let selectionSpring = Spring(response: 0.36, dampingRatio: 0.64)
    private static let photoDiameter: CGFloat = 40
    private static let activePhotoDiameter: CGFloat = 54
    private static let compactIconDiameter: CGFloat = 30
    private static let activeIconDiameter: CGFloat = 42

    var body: some View {
        Button {
            SaveHaptics.select()
            tapSequence &+= 1
            onTap()
        } label: {
            if reduceMotion {
                artwork
            } else {
                // Triggered only by this pin's click, never a repeating timeline/camera effect.
                artwork.phaseAnimator([0.0, -1.0, 0.6, 0.0], trigger: tapSequence) { view, phase in
                    view.scaleEffect(1 + abs(phase) * 0.08, anchor: .bottom)
                        .rotationEffect(.degrees(phase * 5), anchor: .bottom)
                } animation: { _ in .spring(Self.selectionSpring) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(isRecentTopic
                            ? language.localized(
                                english: "Recent topic",
                                traditionalChinese: "近期話題",
                                simplifiedChinese: "近期热门",
                                japanese: "最近の話題",
                                korean: "최근 화제"
                            ) : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("live.map.pin.\(pin.id)")
    }

    private var accessibilityTitle: String {
        if friends.isEmpty {
            return "\(pin.place.name), \(sourceTitle)"
        }
        let friendSummary = friends.map { $0.statusTitle(language.language) }.joined(separator: ", ")
        if isSaved {
            return "\(pin.place.name), \(friendSummary), \(language.localized(english: "Saved", traditionalChinese: "已收藏", simplifiedChinese: "已收藏", japanese: "保存済み", korean: "저장됨"))"
        }
        return "\(pin.place.name), \(friendSummary)"
    }

    private var showsOwnedBookmarkBadge: Bool {
        isSaved && pin.origin != .saved
    }

    private var savedBookmarkBadge: some View {
        Image(systemName: "bookmark.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(4)
            .background(EditsPalette.ink, in: Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }

    private var hotSpotMicroBadge: some View {
        Image(systemName: "flame.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color(red: 1.0, green: 90.0 / 255.0, blue: 121.0 / 255.0))
            .frame(width: 15, height: 15)
            .background(EditsPalette.ink, in: Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }

    /// Plan 1 Apple MapKit legal photo pin (100% Google G6 compliant, prefetched at Map viewport level):
    /// 1) Verified non-Google business photo / canonical cover / hydrated AMap photo
    /// 2) User's saved post/social cover (`sourceImageUrl`, distinct rounded-square + `link` badge)
    /// 3) Sleek `30×30pt` (`42×42pt` active) `#111111` monochrome category circle (Apple Look Around disabled).
    private var smartPinCircle: some View {
        LiveMapPinPhoto(
            category: pin.place.category,
            visual: pinVisual,
            isActive: isActive,
            showsBookmarkBadge: showsOwnedBookmarkBadge,
            reduceMotion: reduceMotion,
            photoDiameter: Self.photoDiameter,
            activePhotoDiameter: Self.activePhotoDiameter,
            compactIconDiameter: Self.compactIconDiameter,
            activeIconDiameter: Self.activeIconDiameter,
            selectionSpring: Self.selectionSpring
        )
        .overlay(alignment: .topLeading) {
            if isHotSpot {
                hotSpotMicroBadge.offset(x: -2, y: -2)
            }
        }
    }

    private var pinNamePill: some View {
        Text(pin.place.name)
            .font(.caption2.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.large)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: 112)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
    }

    private func publicVenueDetailPill(for publicVenue: LivePublicDiscoveryVenue) -> some View {
        VStack(spacing: 2) {
            Text(pin.place.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            if let platformSummary = publicPlatformSummary(for: publicVenue) {
                Text(isSaved
                     ? "\(platformSummary) · \(language.localized(english: "Saved", traditionalChinese: "已收藏", simplifiedChinese: "已收藏", japanese: "保存済み", korean: "저장됨"))"
                     : "\(platformSummary) · \(language.localized(english: "Public", traditionalChinese: "公開分享", simplifiedChinese: "公开分享", japanese: "公開", korean: "공개"))")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(1)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(maxWidth: 112)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
    }

    private var artwork: some View {
        VStack(spacing: showsDetails ? 4 : 0) {
            if let publicVenue {
                if let pinVisual {
                    let diameter = isActive ? Self.activePhotoDiameter : Self.photoDiameter
                    ZStack(alignment: .bottomTrailing) {
                        Image(uiImage: pinVisual.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: diameter, height: diameter)
                            .clipped()
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: isActive ? 3.0 : 2.5))
                            .shadow(color: .black.opacity(isActive ? 0.24 : 0.18), radius: isActive ? 8 : 5, y: 2)
                        HStack(spacing: 2) {
                            if isRecentTopic { Image(systemName: "flame.fill") }
                            Text(publicVenue.posts.count, format: .number).monospacedDigit()
                        }
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(EditsPalette.ink, in: Capsule())
                        .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 4, y: 2)
                    }
                    .overlay(alignment: .topTrailing) {
                        if showsOwnedBookmarkBadge { savedBookmarkBadge.offset(x: 3, y: -3) }
                    }
                    .overlay(alignment: .topLeading) {
                        if isHotSpot { hotSpotMicroBadge.offset(x: -2, y: -2) }
                    }
                    if showsDetails {
                        publicVenueDetailPill(for: publicVenue)
                    }
                } else if showsDetails {
                    ZStack(alignment: .bottomTrailing) {
                        if let post = publicVenue.posts.first(where: { $0.cover != nil }) {
                            LivePublicPostCover(post: post, ownerSubject: ownerSubject, sessionGeneration: sessionGeneration)
                                .frame(width: Self.photoDiameter, height: Self.photoDiameter).clipped().clipShape(Circle())
                        } else {
                            Image(systemName: "text.bubble.fill").foregroundStyle(Color.white)
                                .frame(width: Self.compactIconDiameter, height: Self.compactIconDiameter)
                                .background(EditsPalette.ink, in: Circle())
                        }
                        HStack(spacing: 2) {
                            if isRecentTopic { Image(systemName: "flame.fill") }
                            Text(publicVenue.posts.count, format: .number).monospacedDigit()
                        }
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white).padding(4).background(EditsPalette.ink, in: Circle())
                    }
                    .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                    .overlay(alignment: .topTrailing) {
                        if showsOwnedBookmarkBadge { savedBookmarkBadge.offset(x: 3, y: -3) }
                    }
                    publicVenueDetailPill(for: publicVenue)
                } else {
                    ZStack(alignment: .bottom) {
                        Image(systemName: isRecentTopic ? "flame.fill" : "text.bubble.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isRecentTopic ? Color.white : EditsPalette.ink)
                            .frame(width: 30, height: 30)
                            .background(isRecentTopic ? EditsPalette.ink : Color.white.opacity(0.96), in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .overlay(alignment: .topTrailing) {
                                if showsOwnedBookmarkBadge { savedBookmarkBadge.offset(x: 3, y: -3) }
                            }
                        if let primaryPlatform = primaryPublicPlatformBadge(for: publicVenue) {
                            Text(primaryPlatform)
                                .font(.system(size: 8, weight: .semibold))
                                .lineLimit(1)
                                .foregroundStyle(EditsPalette.ink)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.96), in: Capsule())
                                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                                .offset(y: 9)
                        }
                    }
                    .padding(.bottom, 10)
                }
            } else if !friends.isEmpty {
                smartPinCircle
                ForEach(Array(friends.prefix(2))) { friend in
                    LiveFriendPinBadge(friend: friend)
                }
                if friends.count > 2 {
                    Text(language.localized(
                        english: "+\(friends.count - 2) more",
                        traditionalChinese: "另有 \(friends.count - 2) 人",
                        simplifiedChinese: "另有 \(friends.count - 2) 人",
                        japanese: "他 \(friends.count - 2) 人",
                        korean: "외 \(friends.count - 2)명"
                    ))
                        .font(.caption2).foregroundStyle(EditsPalette.muted)
                }
                pinNamePill
            } else if showsDetails {
                smartPinCircle
                pinNamePill
            } else {
                smartPinCircle
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, 6)
        .frame(width: showsDetails || !friends.isEmpty ? 128 : 48, alignment: .bottom)
        .frame(minHeight: 44, alignment: .bottom)
        .foregroundStyle(EditsPalette.ink).contentShape(Rectangle())
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
    }

    private var sourceTitle: String {
        switch pin.origin {
        case .saved:
            return language.localized(
                english: "Saved",
                traditionalChinese: "已收藏",
                simplifiedChinese: "已收藏",
                japanese: "保存済み",
                korean: "저장됨"
            )
        case .search:
            return isSaved
                ? language.localized(
                    english: "Saved",
                    traditionalChinese: "已收藏",
                    simplifiedChinese: "已收藏",
                    japanese: "保存済み",
                    korean: "저장됨"
                )
                : language.localized(
                    english: "Search result · not saved",
                    traditionalChinese: "搜尋結果候選",
                    simplifiedChinese: "搜索结果候选",
                    japanese: "検索結果・未保存",
                    korean: "검색 결과 · 미저장"
                )
        case .shared:
            let base = pin.sourceLabel == "朋友已分享"
                ? language.localized(
                    english: "Shared by friends",
                    traditionalChinese: "朋友已分享",
                    simplifiedChinese: "朋友已分享",
                    japanese: "友だちの共有",
                    korean: "친구가 공유함"
                )
                : language.localized(
                    english: "Group candidate",
                    traditionalChinese: "隊伍候選",
                    simplifiedChinese: "同行候选",
                    japanese: "グループ候補",
                    korean: "그룹 후보"
                )
            return isSaved
                ? "\(base) · \(language.localized(english: "Saved", traditionalChinese: "已收藏", simplifiedChinese: "已收藏", japanese: "保存済み", korean: "저장됨"))"
                : base
        case .publicPost:
            return isSaved
                ? language.localized(
                    english: "Public post · Saved",
                    traditionalChinese: "公開貼文 · 已收藏",
                    simplifiedChinese: "公开帖子 · 已收藏",
                    japanese: "公開投稿・保存済み",
                    korean: "공개 게시물 · 저장됨"
                )
                : language.localized(
                    english: "Public post · not saved",
                    traditionalChinese: "公開貼文 · 尚未收藏",
                    simplifiedChinese: "公开帖子 · 尚未收藏",
                    japanese: "公開投稿・未保存",
                    korean: "공개 게시물 · 미저장"
                )
        }
    }

    private func orderedPublicPlatforms(for venue: LivePublicDiscoveryVenue) -> [String] {
        var seen = Set<String>()
        return venue.posts.map { $0.platform.lowercased() }.filter { seen.insert($0).inserted }
    }

    private func primaryPublicPlatformBadge(for venue: LivePublicDiscoveryVenue) -> String? {
        guard let first = orderedPublicPlatforms(for: venue).first else { return nil }
        return LiveExploreSourceFilter.shortBadge(for: first, language: language.language)
    }

    private func publicPlatformSummary(for venue: LivePublicDiscoveryVenue) -> String? {
        let platforms = orderedPublicPlatforms(for: venue)
        guard !platforms.isEmpty else { return nil }
        let labels = platforms.prefix(2).map { LiveExploreSourceFilter.shortBadge(for: $0, language: language.language) }
        if platforms.count > 2 {
            return labels.joined(separator: " · ") + " +\(platforms.count - 2)"
        }
        return labels.joined(separator: " · ")
    }
}

// MARK: - Native MKMapView Time Loupe Engine

/// Pure radial proximity physics for Time Loupe pin scaling.
/// Guaranteed monotonic non-increasing in distance, C1-smoothstepped at center & perimeter,
/// and clamped to `[minOuterScale, peakScale]` (or fixed `1.0` under Reduce Motion).
nonisolated enum LiveMapLoupePhysics {
    struct Evaluation: Equatable, Sendable {
        let scale: CGFloat
        let focusWeight: CGFloat
    }

    static let basePhotoDiameter: CGFloat = 40
    static let compactIconDiameter: CGFloat = 30
    static let peakScale: CGFloat = 1.46
    static let minOuterScale: CGFloat = 0.86
    static let defaultRadiusFraction: CGFloat = 0.34
    static let minLoupeRadius: CGFloat = 88
    static let maxLoupeRadius: CGFloat = 164

    static func radius(for bounds: CGSize) -> CGFloat {
        let shortSide = min(bounds.width, bounds.height)
        guard shortSide.isFinite, shortSide > 0 else { return 120 }
        return min(maxLoupeRadius, max(minLoupeRadius, shortSide * defaultRadiusFraction))
    }

    static func evaluate(
        distance: CGFloat,
        radius: CGFloat,
        reduceMotion: Bool
    ) -> Evaluation {
        guard !reduceMotion, radius.isFinite, radius > 0 else {
            return Evaluation(scale: 1.0, focusWeight: 0)
        }
        guard distance.isFinite else {
            return Evaluation(scale: minOuterScale, focusWeight: 0)
        }
        let d = max(0, distance)
        let t = max(0, min(1, 1 - d / radius))
        let w = t * t * (3 - 2 * t)
        let scale = minOuterScale + (peakScale - minOuterScale) * w
        return Evaluation(scale: scale, focusWeight: w)
    }
}

/// Deterministic center-focus selector with hysteresis to prevent oscillation when two pins straddle center.
nonisolated enum LiveMapLoupeFocusResolver {
    struct Candidate: Equatable, Sendable {
        let id: String
        let distance: CGFloat
        let priority: Int
    }

    static func resolve(
        candidates: [Candidate],
        currentFocusedID: String?,
        activationRadius: CGFloat = 56,
        releaseRadius: CGFloat = 74,
        hysteresisMargin: CGFloat = 12
    ) -> String? {
        guard activationRadius.isFinite, activationRadius > 0 else { return nil }
        let effectiveRelease = max(activationRadius, releaseRadius.isFinite ? releaseRadius : activationRadius)
        let margin = max(0, hysteresisMargin.isFinite ? hysteresisMargin : 0)

        var currentCandidate: Candidate?
        var nearestCandidate: Candidate?

        for candidate in candidates {
            guard candidate.distance.isFinite, candidate.distance >= 0 else { continue }
            if candidate.id == currentFocusedID, candidate.distance <= effectiveRelease {
                currentCandidate = candidate
            }
            if candidate.distance <= activationRadius {
                if let best = nearestCandidate {
                    let closer = candidate.distance < best.distance - 0.5
                    let tiedBetterPriority = abs(candidate.distance - best.distance) <= 0.5
                        && (candidate.priority > best.priority
                            || (candidate.priority == best.priority && candidate.id < best.id))
                    if closer || tiedBetterPriority {
                        nearestCandidate = candidate
                    }
                } else {
                    nearestCandidate = candidate
                }
            }
        }

        if let current = currentCandidate {
            if let nearest = nearestCandidate,
               nearest.id != current.id,
               nearest.distance + margin < current.distance {
                return nearest.id
            }
            return current.id
        }
        return nearestCandidate?.id
    }
}

/// O(N) incremental annotation diff so MKMapView never tears down unchanged pins during pan/zoom refreshes.
nonisolated enum LiveMapAnnotationDiff {
    struct Record: Equatable, Sendable {
        let id: String
        let latitude: Double
        let longitude: Double
        let visualSignature: Int
    }

    struct Plan: Equatable, Sendable {
        let removeIDs: [String]
        let addIDs: [String]
        let updateIDs: [String]
    }

    static func compute(existing: [Record], desired: [Record]) -> Plan {
        var existingByID: [String: Record] = [:]
        existingByID.reserveCapacity(existing.count)
        for item in existing {
            existingByID[item.id] = item
        }

        var seenDesired = Set<String>()
        seenDesired.reserveCapacity(desired.count)
        var addIDs: [String] = []
        var updateIDs: [String] = []

        for item in desired {
            guard seenDesired.insert(item.id).inserted else { continue }
            guard let old = existingByID[item.id] else {
                addIDs.append(item.id)
                continue
            }
            if old.latitude != item.latitude
                || old.longitude != item.longitude
                || old.visualSignature != item.visualSignature {
                updateIDs.append(item.id)
            }
        }

        var removeIDs: [String] = []
        for item in existing where !seenDesired.contains(item.id) {
            removeIDs.append(item.id)
        }
        return Plan(removeIDs: removeIDs, addIDs: addIDs, updateIDs: updateIDs)
    }
}

struct LiveLoupeSinglePinDescriptor {
    let id: String
    let pin: LiveMapPlace
    let coordinate: CLLocationCoordinate2D
    let visual: LiveMapPinImageStore.LoadedPinVisual?
    let categoryIconName: String
    var categoryStickerLabel: String = ""
    var prioritizeFriend = false
    var isFriend: Bool { pin.friendPostID != nil || pin.id.hasPrefix("post:") }
    let showsDetails: Bool
    let isActive: Bool
    let isSaved: Bool
    let showsBookmarkBadge: Bool
    let publicPostCount: Int?
    let isRecentTopic: Bool
    let isHotSpot: Bool
    let isVisited: Bool
    let endorsementSourceCount: Int
    let hasVerifiedBooking: Bool
    let subtitle: String?
    let priority: Int
    let accessibilityID: String
    let accessibilityLabel: String
    let accessibilityValue: String

    var showsMultiSourceBadge: Bool {
        endorsementSourceCount >= 2 && publicPostCount == nil
    }

    var multiSourceBadgeLabel: String? {
        guard showsMultiSourceBadge else { return nil }
        return endorsementSourceCount > 99 ? "99+" : "\(endorsementSourceCount)"
    }

    var visualSignature: Int {
        var hasher = Hasher()
        hasher.combine(pin.place.name)
        hasher.combine(pin.friendPostID)
        hasher.combine(prioritizeFriend)
        hasher.combine(accessibilityLabel)
        hasher.combine(visual?.version ?? -1)
        hasher.combine(visual?.isPostPreview ?? false)
        hasher.combine(categoryIconName)
        hasher.combine(categoryStickerLabel)
        hasher.combine(showsDetails)
        hasher.combine(isActive)
        hasher.combine(showsBookmarkBadge)
        hasher.combine(publicPostCount ?? -1)
        hasher.combine(isRecentTopic)
        hasher.combine(isHotSpot)
        hasher.combine(isVisited)
        hasher.combine(endorsementSourceCount)
        hasher.combine(hasVerifiedBooking)
        hasher.combine(subtitle)
        return hasher.finalize()
    }

    func renderCacheKey(scale: CGFloat) -> String {
        let s = Int(LiveLoupePinRenderer.clampedScale(scale))
        let isPostPreview = visual?.isPostPreview ?? false
        return "pin|\(id)|\(visual?.version ?? -1)|\(isPostPreview ? 1 : 0)|\(categoryIconName)|\(isActive ? 1 : 0)|\(showsBookmarkBadge ? 1 : 0)|\(publicPostCount ?? -1)|\(isRecentTopic ? 1 : 0)|\(isHotSpot ? 1 : 0)|\(isVisited ? 1 : 0)|\(endorsementSourceCount)|\(hasVerifiedBooking ? 1 : 0)|\(s)"
    }

    func stickerCacheKey(scale: CGFloat) -> String {
        "stk|\(categoryStickerLabel)|\(renderCacheKey(scale: scale))"
    }

    static func makeForSavedPin(
        _ pin: LiveMapPlace,
        visual: LiveMapPinImageStore.LoadedPinVisual? = nil,
        showsDetails: Bool = false,
        isActive: Bool = false,
        isHotSpot: Bool = false
    ) -> Self {
        let isSaved = pin.origin == .saved
        let isVisited = isSaved && pin.place.status == .visited
        let endorsementCount = isSaved ? pin.place.sourceCount : 1
        let hasBooking = pin.place.verifiedBookingURL != nil
        return Self(
            id: "pin:\(pin.id)",
            pin: pin,
            coordinate: pin.coordinate,
            visual: visual,
            categoryIconName: pin.place.category.iconName,
            categoryStickerLabel: pin.place.mapStickerLabel(language: .english),
            showsDetails: showsDetails,
            isActive: isActive,
            isSaved: isSaved,
            showsBookmarkBadge: false,
            publicPostCount: nil,
            isRecentTopic: false,
            isHotSpot: isHotSpot,
            isVisited: isVisited,
            endorsementSourceCount: endorsementCount,
            hasVerifiedBooking: hasBooking,
            subtitle: nil,
            priority: isSaved ? 4 : 1,
            accessibilityID: "live.map.pin.\(pin.id)",
            accessibilityLabel: pin.place.name,
            accessibilityValue: ""
        )
    }
}

struct LiveLoupeGroupDescriptor {
    let id: String
    let group: LiveExplorePinGroup
    let coordinate: CLLocationCoordinate2D
    let symbolName: String
    let count: Int
    let prominent: Bool
    var hasRecentTopic: Bool = false
    var primaryVisual: LiveMapPinImageStore.LoadedPinVisual? = nil
    var primaryVisualPinID: String? = nil
    var secondaryVisual: LiveMapPinImageStore.LoadedPinVisual? = nil
    var secondaryVisualPinID: String? = nil
    let accessibilityID: String
    let accessibilityLabel: String
    let accessibilityValue: String
    let accessibilityHint: String

    var visualSignature: Int {
        var hasher = Hasher()
        hasher.combine(symbolName)
        hasher.combine(count)
        hasher.combine(prominent)
        hasher.combine(hasRecentTopic)
        hasher.combine(primaryVisualPinID)
        hasher.combine(primaryVisual?.version ?? -1)
        hasher.combine(secondaryVisualPinID)
        hasher.combine(secondaryVisual?.version ?? -1)
        hasher.combine(accessibilityValue)
        return hasher.finalize()
    }

    func renderCacheKey(scale: CGFloat) -> String {
        let s = Int(LiveLoupePinRenderer.clampedScale(scale))
        let safeCount = max(1, count)
        return "grpstack|\(primaryVisualPinID ?? "none")|\(primaryVisual?.version ?? -1)|\(secondaryVisualPinID ?? "none")|\(secondaryVisual?.version ?? -1)|\(safeCount)|\(hasRecentTopic ? 1 : 0)|\(s)"
    }
}

struct LiveLoupeHeatZoneDescriptor {
    let id: String
    let zone: LiveMapHeatZone
    let coordinate: CLLocationCoordinate2D
    let label: String
    let discussionCount: Int
    let accessibilityID: String
    let accessibilityLabel: String
    let accessibilityHint: String

    var visualSignature: Int {
        var hasher = Hasher()
        hasher.combine(label)
        hasher.combine(discussionCount)
        return hasher.finalize()
    }
}

struct LiveLoupeTrendingSpotlightDescriptor {
    let id: String
    let spotlight: LiveMapTrendingSpotlight
    let coordinate: CLLocationCoordinate2D
    let label: String
    let discussionCount: Int
    let showsDetails: Bool
    let isActive: Bool
    let accessibilityID: String
    let accessibilityLabel: String
    let accessibilityHint: String

    var visualSignature: Int {
        var hasher = Hasher()
        hasher.combine(label)
        hasher.combine(discussionCount)
        hasher.combine(showsDetails)
        hasher.combine(isActive)
        return hasher.finalize()
    }
}

final class LiveLoupeSinglePinAnnotation: NSObject, MKAnnotation {
    let id: String
    nonisolated(unsafe) var descriptor: LiveLoupeSinglePinDescriptor
    @objc nonisolated(unsafe) dynamic var coordinate: CLLocationCoordinate2D
    nonisolated var title: String? { descriptor.pin.place.name }

    nonisolated init(descriptor: LiveLoupeSinglePinDescriptor) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.coordinate = descriptor.coordinate
        super.init()
    }
}

final class LiveLoupeGroupAnnotation: NSObject, MKAnnotation {
    let id: String
    nonisolated(unsafe) var descriptor: LiveLoupeGroupDescriptor
    @objc nonisolated(unsafe) dynamic var coordinate: CLLocationCoordinate2D
    nonisolated var title: String? { "\(descriptor.count)" }

    nonisolated init(descriptor: LiveLoupeGroupDescriptor) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.coordinate = descriptor.coordinate
        super.init()
    }
}

final class LiveLoupeHeatZoneAnnotation: NSObject, MKAnnotation {
    let id: String
    nonisolated(unsafe) var descriptor: LiveLoupeHeatZoneDescriptor
    @objc nonisolated(unsafe) dynamic var coordinate: CLLocationCoordinate2D
    nonisolated var title: String? { descriptor.label }

    nonisolated init(descriptor: LiveLoupeHeatZoneDescriptor) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.coordinate = descriptor.coordinate
        super.init()
    }
}

final class LiveLoupeTrendingSpotlightAnnotation: NSObject, MKAnnotation {
    let id: String
    nonisolated(unsafe) var descriptor: LiveLoupeTrendingSpotlightDescriptor
    @objc nonisolated(unsafe) dynamic var coordinate: CLLocationCoordinate2D
    nonisolated var title: String? { descriptor.label }

    nonisolated init(descriptor: LiveLoupeTrendingSpotlightDescriptor) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.coordinate = descriptor.coordinate
        super.init()
    }
}

/// Pre-decoded single-texture renderer for circular photo pins, rounded-square post previews,
/// monochrome category badges, cluster pills, and heat-zone pills.
/// Every returned `UIImage` passes through `preparingForDisplay()` and is cached in `NSCache`
/// so reused `MKAnnotationView` cells blit in O(1) with zero offscreen passes.
@MainActor
final class LiveLoupePinRenderer {
    static let shared = LiveLoupePinRenderer()

    private let cache = NSCache<NSString, UIImage>()
    private let inkColor = UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
    private let flameCoral = UIColor(red: 1.0, green: 90 / 255, blue: 121 / 255, alpha: 1)

    private init() {
        cache.countLimit = 260
        cache.totalCostLimit = 28 * 1024 * 1024
    }

    func cachedSinglePinSprite(for descriptor: LiveLoupeSinglePinDescriptor, scale: CGFloat) -> UIImage? {
        cache.object(forKey: descriptor.renderCacheKey(scale: scale) as NSString)
    }

    struct RenderedSprite {
        let image: UIImage
        let coreRect: CGRect
        let cornerRadius: CGFloat
    }

    nonisolated static func clampedScale(_ scale: CGFloat) -> CGFloat {
        (scale.isFinite && scale > 0) ? min(max(scale, 2.0), 4.0) : 2.0
    }

    func singlePinSprite(for descriptor: LiveLoupeSinglePinDescriptor, scale: CGFloat) -> RenderedSprite {
        let s = Self.clampedScale(scale)
        let canvasSize = CGSize(width: 52, height: 52)
        let hasPhoto = descriptor.visual != nil
        let isPostPreview = descriptor.visual?.isPostPreview ?? false
        let coreDiameter: CGFloat = hasPhoto
            ? LiveMapLoupePhysics.basePhotoDiameter
            : LiveMapLoupePhysics.compactIconDiameter
        let coreRect = CGRect(
            x: (canvasSize.width - coreDiameter) / 2,
            y: (canvasSize.height - coreDiameter) / 2,
            width: coreDiameter,
            height: coreDiameter
        )
        let cornerRadius: CGFloat = isPostPreview ? 11 : coreDiameter / 2

        let cacheKey = descriptor.renderCacheKey(scale: s)

        if let hit = cache.object(forKey: cacheKey as NSString) {
            return RenderedSprite(image: hit, coreRect: coreRect, cornerRadius: cornerRadius)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let borderColor = descriptor.isActive ? inkColor : UIColor.white
            let borderWidth: CGFloat = descriptor.isActive ? 3.0 : 2.5

            if descriptor.isVisited && !descriptor.isActive {
                // Crisp monochrome visited stamp ring framing the white border so visited pins light up cleanly.
                let ringRect = coreRect.insetBy(dx: -1.75, dy: -1.75)
                let ringRadius = cornerRadius + 1.75
                cg.setStrokeColor(inkColor.cgColor)
                cg.setLineWidth(1.5)
                cg.addPath(UIBezierPath(roundedRect: ringRect, cornerRadius: ringRadius).cgPath)
                cg.strokePath()
            }

            if let visual = descriptor.visual {
                let outerPath = UIBezierPath(roundedRect: coreRect, cornerRadius: cornerRadius)
                cg.setFillColor(borderColor.cgColor)
                cg.addPath(outerPath.cgPath)
                cg.fillPath()

                let insetRect = coreRect.insetBy(dx: borderWidth, dy: borderWidth)
                let innerRadius = max(0, cornerRadius - borderWidth)
                let clipPath = UIBezierPath(roundedRect: insetRect, cornerRadius: innerRadius)
                cg.saveGState()
                cg.addPath(clipPath.cgPath)
                cg.clip()

                drawAspectFill(visual.image, in: insetRect)
                cg.restoreGState()

                cg.setStrokeColor(UIColor.black.withAlphaComponent(0.10).cgColor)
                cg.setLineWidth(0.5)
                cg.addPath(UIBezierPath(roundedRect: coreRect.insetBy(dx: 0.25, dy: 0.25), cornerRadius: cornerRadius).cgPath)
                cg.strokePath()

                if isPostPreview && !descriptor.showsMultiSourceBadge {
                    drawMicroBadge(
                        symbol: "link",
                        tint: .white,
                        fill: inkColor,
                        center: CGPoint(x: coreRect.maxX - 3, y: coreRect.maxY - 3),
                        diameter: 15,
                        cg: cg
                    )
                }
            } else if descriptor.publicPostCount != nil {
                let bgColor = descriptor.isRecentTopic ? inkColor : UIColor.white.withAlphaComponent(0.96)
                let fgColor = descriptor.isRecentTopic ? UIColor.white : inkColor
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: coreRect)
                cg.setFillColor(bgColor.cgColor)
                cg.fillEllipse(in: coreRect.insetBy(dx: 2, dy: 2))
                drawSymbol(
                    descriptor.isRecentTopic ? "flame.fill" : "text.bubble.fill",
                    pointSize: 13,
                    weight: .semibold,
                    color: fgColor,
                    in: coreRect
                )
            } else {
                // Sleek 30pt monochrome #111111 category circle matching LiveMapPinPhoto.compactIconCircle
                cg.setFillColor(borderColor.cgColor)
                cg.fillEllipse(in: coreRect)
                cg.setFillColor(inkColor.cgColor)
                cg.fillEllipse(in: coreRect.insetBy(dx: 2, dy: 2))
                drawSymbol(
                    descriptor.categoryIconName,
                    pointSize: 13,
                    weight: .semibold,
                    color: .white,
                    in: coreRect
                )
            }

            if descriptor.showsBookmarkBadge {
                drawMicroBadge(
                    symbol: "bookmark.fill",
                    tint: .white,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.maxX - 2, y: coreRect.minY + 2),
                    diameter: 16,
                    cg: cg
                )
            } else if descriptor.isVisited {
                drawMicroBadge(
                    symbol: "checkmark",
                    tint: .white,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.maxX - 2, y: coreRect.minY + 2),
                    diameter: 15,
                    cg: cg
                )
            }

            if descriptor.isHotSpot {
                drawMicroBadge(
                    symbol: "flame.fill",
                    tint: flameCoral,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.minX + 2, y: coreRect.minY + 2),
                    diameter: 15,
                    cg: cg
                )
            }

            if descriptor.hasVerifiedBooking {
                drawInvertedMonochromeMicroBadge(
                    symbol: "calendar",
                    center: CGPoint(x: coreRect.minX + 2, y: coreRect.maxY - 2),
                    diameter: 14,
                    cg: cg
                )
            }

            if let count = descriptor.publicPostCount, count > 0, descriptor.visual != nil {
                drawPublicPostCountPill(
                    count: count,
                    isRecentTopic: descriptor.isRecentTopic,
                    anchor: CGPoint(x: coreRect.maxX + 2, y: coreRect.maxY - 2),
                    canvasWidth: canvasSize.width,
                    cg: cg
                )
            } else if let label = descriptor.multiSourceBadgeLabel {
                drawMultiSourceCountPill(
                    label: label,
                    anchor: CGPoint(x: coreRect.maxX + 2, y: coreRect.maxY - 2),
                    canvasWidth: canvasSize.width,
                    cg: cg
                )
            }
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return RenderedSprite(image: prepared, coreRect: coreRect, cornerRadius: cornerRadius)
    }

    /// Die-cut vinyl sticker POI sprite: arched bold category header hugging the top dome,
    /// unified thick white sticker outline, circular venue photo, and a soft teardrop pointer tip.
    /// Photo center sits at `(42, 46)` inside the `84×80` canvas so crossfading with the compact
    /// `52×52` coin (`center (26, 26)`) produces zero subpixel position shift at 120Hz.
    func singlePinStickerSprite(for descriptor: LiveLoupeSinglePinDescriptor, scale: CGFloat) -> RenderedSprite {
        let s = Self.clampedScale(scale)
        let canvasSize = CGSize(width: 84, height: 80)
        let hasPhoto = descriptor.visual != nil
        let isPostPreview = descriptor.visual?.isPostPreview ?? false
        let coreDiameter: CGFloat = hasPhoto
            ? LiveMapLoupePhysics.basePhotoDiameter
            : LiveMapLoupePhysics.compactIconDiameter
        let center = CGPoint(x: 42, y: 46)
        let coreRect = CGRect(
            x: center.x - coreDiameter / 2,
            y: center.y - coreDiameter / 2,
            width: coreDiameter,
            height: coreDiameter
        )
        let cornerRadius: CGFloat = isPostPreview ? 11 : coreDiameter / 2
        let cacheKey = descriptor.stickerCacheKey(scale: s)

        if let hit = cache.object(forKey: cacheKey as NSString) {
            return RenderedSprite(image: hit, coreRect: coreRect, cornerRadius: cornerRadius)
        }

        let labelText = descriptor.categoryStickerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let outerBackingRect = coreRect.insetBy(dx: -1.0, dy: -1.0)
            let outerBackingRadius = cornerRadius + 1.0

            // 1. Unified pure-white die-cut sticker silhouette: teardrop tip + circle + arched text halo.
            drawTeardropPointerTip(
                anchorX: center.x,
                circleBottomY: outerBackingRect.maxY,
                fill: .white,
                cg: cg
            )
            cg.setFillColor(UIColor.white.cgColor)
            cg.addPath(UIBezierPath(roundedRect: outerBackingRect, cornerRadius: outerBackingRadius).cgPath)
            cg.fillPath()

            if !labelText.isEmpty {
                drawArchedStickerText(
                    labelText,
                    center: center,
                    arcRadius: coreDiameter / 2 + 2.2,
                    isWhiteHaloPass: true,
                    cg: cg
                )
            }

            // 2. Crisp active ink ring (when tapped) or clean inner venue photo / monochrome category icon.
            let borderWidth: CGFloat = descriptor.isActive ? 3.0 : 2.5
            if descriptor.isActive {
                cg.setFillColor(inkColor.cgColor)
                cg.addPath(UIBezierPath(roundedRect: coreRect, cornerRadius: cornerRadius).cgPath)
                cg.fillPath()
            }

            if let visual = descriptor.visual {
                let insetRect = coreRect.insetBy(dx: borderWidth, dy: borderWidth)
                let innerRadius = max(0, cornerRadius - borderWidth)
                let clipPath = UIBezierPath(roundedRect: insetRect, cornerRadius: innerRadius)
                cg.saveGState()
                cg.addPath(clipPath.cgPath)
                cg.clip()
                drawAspectFill(visual.image, in: insetRect)
                cg.restoreGState()

                cg.setStrokeColor(UIColor.black.withAlphaComponent(0.08).cgColor)
                cg.setLineWidth(0.5)
                cg.addPath(UIBezierPath(roundedRect: insetRect, cornerRadius: innerRadius).cgPath)
                cg.strokePath()
            } else if descriptor.publicPostCount != nil {
                let bgColor = descriptor.isRecentTopic ? inkColor : UIColor.white.withAlphaComponent(0.96)
                let fgColor = descriptor.isRecentTopic ? UIColor.white : inkColor
                cg.setFillColor(bgColor.cgColor)
                cg.fillEllipse(in: coreRect.insetBy(dx: 2, dy: 2))
                drawSymbol(
                    descriptor.isRecentTopic ? "flame.fill" : "text.bubble.fill",
                    pointSize: 13,
                    weight: .semibold,
                    color: fgColor,
                    in: coreRect
                )
            } else {
                cg.setFillColor(inkColor.cgColor)
                cg.fillEllipse(in: coreRect.insetBy(dx: 2, dy: 2))
                drawSymbol(
                    descriptor.categoryIconName,
                    pointSize: 13,
                    weight: .semibold,
                    color: .white,
                    in: coreRect
                )
            }

            // 3. Bold monochrome ink arched category text sitting cleanly on top of the white curved crown.
            if !labelText.isEmpty {
                drawArchedStickerText(
                    labelText,
                    center: center,
                    arcRadius: coreDiameter / 2 + 2.2,
                    isWhiteHaloPass: false,
                    cg: cg
                )
            }

            // 4. Compact micro-badges tucked at lower-left/right corners, clear of the arched header.
            if descriptor.showsBookmarkBadge {
                drawMicroBadge(
                    symbol: "bookmark.fill",
                    tint: .white,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.maxX - 1, y: coreRect.maxY - 6),
                    diameter: 15,
                    cg: cg
                )
            } else if descriptor.isVisited {
                drawMicroBadge(
                    symbol: "checkmark",
                    tint: .white,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.maxX - 1, y: coreRect.maxY - 6),
                    diameter: 14,
                    cg: cg
                )
            }
            if descriptor.isHotSpot {
                drawMicroBadge(
                    symbol: "flame.fill",
                    tint: flameCoral,
                    fill: inkColor,
                    center: CGPoint(x: coreRect.minX + 1, y: coreRect.maxY - 6),
                    diameter: 15,
                    cg: cg
                )
            }
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return RenderedSprite(image: prepared, coreRect: coreRect, cornerRadius: cornerRadius)
    }

    private func drawTeardropPointerTip(
        anchorX: CGFloat,
        circleBottomY: CGFloat,
        fill: UIColor,
        cg: CGContext
    ) {
        let tipPath = UIBezierPath()
        let topY = circleBottomY - 2.6
        let tipY = circleBottomY + 5.6
        tipPath.move(to: CGPoint(x: anchorX - 6.0, y: topY))
        tipPath.addQuadCurve(
            to: CGPoint(x: anchorX, y: tipY),
            controlPoint: CGPoint(x: anchorX - 2.4, y: circleBottomY + 2.8)
        )
        tipPath.addQuadCurve(
            to: CGPoint(x: anchorX + 6.0, y: topY),
            controlPoint: CGPoint(x: anchorX + 2.4, y: circleBottomY + 2.8)
        )
        tipPath.close()
        cg.setFillColor(fill.cgColor)
        cg.addPath(tipPath.cgPath)
        cg.fillPath()
    }

    /// Renders bold SF Pro characters along the top circular dome of a die-cut sticker pin.
    /// Pass 1 (`isWhiteHaloPass = true`) strokes a rounded white halo that fuses with the circular rim;
    /// Pass 2 (`isWhiteHaloPass = false`) fills crisp `#111111` ink glyphs directly on top.
    private func drawArchedStickerText(
        _ text: String,
        center: CGPoint,
        arcRadius: CGFloat,
        isWhiteHaloPass: Bool,
        cg: CGContext
    ) {
        let chars = Array(text)
        guard !chars.isEmpty, arcRadius.isFinite, arcRadius > 4 else { return }
        let charCount = chars.count
        let fontSize: CGFloat = charCount <= 4 ? 12.0 : (charCount <= 7 ? 10.8 : 9.6)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let measureAttrs: [NSAttributedString.Key: Any] = [.font: font]
        let isCJK = chars.contains { ch in
            ch.unicodeScalars.contains { $0.value >= 0x2E80 }
        }
        let extraTracking: CGFloat = isCJK ? 1.1 : 0.35

        var widths: [CGFloat] = []
        widths.reserveCapacity(charCount)
        var totalWidth: CGFloat = 0
        for ch in chars {
            let s = String(ch) as NSString
            let w = max(2.0, s.size(withAttributes: measureAttrs).width)
            widths.append(w)
            totalWidth += w + extraTracking
        }
        totalWidth = max(1, totalWidth - extraTracking)

        let rawSpanAngle = totalWidth / arcRadius
        let maxSpanAngle: CGFloat = 1.92
        let angleScale = rawSpanAngle > maxSpanAngle ? (maxSpanAngle / rawSpanAngle) : 1.0
        let totalAngle = rawSpanAngle * angleScale
        var cursorAngle = -CGFloat.pi / 2 - totalAngle / 2

        let drawAttrs: [NSAttributedString.Key: Any] = isWhiteHaloPass
            ? [
                .font: font,
                .foregroundColor: UIColor.white,
                .strokeColor: UIColor.white,
                .strokeWidth: -62.0
            ]
            : [
                .font: font,
                .foregroundColor: inkColor
            ]

        cg.saveGState()
        cg.setLineJoin(.round)
        cg.setLineCap(.round)
        for (idx, ch) in chars.enumerated() {
            let glyphStr = String(ch) as NSString
            let glyphSize = glyphStr.size(withAttributes: measureAttrs)
            let advance = widths[idx] + (idx < charCount - 1 ? extraTracking : 0)
            let glyphAngle = (widths[idx] / arcRadius) * angleScale
            let stepAngle = (advance / arcRadius) * angleScale
            let midAngle = cursorAngle + glyphAngle / 2

            let x = center.x + arcRadius * cos(midAngle)
            let y = center.y + arcRadius * sin(midAngle)

            cg.saveGState()
            cg.translateBy(x: x, y: y)
            cg.rotate(by: midAngle + CGFloat.pi / 2)
            glyphStr.draw(
                at: CGPoint(x: -glyphSize.width / 2, y: -glyphSize.height * 0.72),
                withAttributes: drawAttrs
            )
            cg.restoreGState()
            cursorAngle += stepAngle
        }
        cg.restoreGState()
    }

    func groupClusterSprite(for descriptor: LiveLoupeGroupDescriptor, scale: CGFloat) -> RenderedSprite {
        guard let primaryVisual = descriptor.primaryVisual else {
            let pill = groupPillImage(
                symbolName: descriptor.symbolName,
                count: descriptor.count,
                prominent: descriptor.prominent,
                scale: scale
            )
            return RenderedSprite(
                image: pill,
                coreRect: CGRect(origin: .zero, size: pill.size),
                cornerRadius: pill.size.height / 2
            )
        }

        let s = Self.clampedScale(scale)
        let canvasSize = CGSize(width: 58, height: 58)
        let coreDiameter: CGFloat = LiveMapLoupePhysics.basePhotoDiameter
        let coreRect = CGRect(x: 6, y: 8, width: coreDiameter, height: coreDiameter)
        let cornerRadius = coreDiameter / 2
        let cacheKey = descriptor.renderCacheKey(scale: s)

        if let hit = cache.object(forKey: cacheKey as NSString) {
            return RenderedSprite(image: hit, coreRect: coreRect, cornerRadius: cornerRadius)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let hairlineColor = UIColor.black.withAlphaComponent(0.10).cgColor

            // 0. Die-cut white teardrop pointer tip below primary coin for visual cohesion with sticker pins.
            drawTeardropPointerTip(
                anchorX: coreRect.midX,
                circleBottomY: coreRect.maxY,
                fill: .white,
                cg: cg
            )

            // 1. Secondary stacked photo coin peeking out top-right for clear multi-place depth.
            let backRect = CGRect(x: 17, y: 4, width: 35, height: 35)
            let backBorder: CGFloat = 2.0
            cg.setFillColor(UIColor.white.cgColor)
            cg.fillEllipse(in: backRect)

            let backInset = backRect.insetBy(dx: backBorder, dy: backBorder)
            cg.saveGState()
            cg.addEllipse(in: backInset)
            cg.clip()
            if let secondary = descriptor.secondaryVisual {
                drawAspectFill(secondary.image, in: backInset)
                cg.setFillColor(UIColor.black.withAlphaComponent(0.08).cgColor)
                cg.fill(backInset)
            } else {
                cg.setFillColor(UIColor(red: 239 / 255, green: 236 / 255, blue: 232 / 255, alpha: 1).cgColor)
                cg.fill(backInset)
            }
            cg.restoreGState()
            cg.setStrokeColor(hairlineColor)
            cg.setLineWidth(0.5)
            cg.strokeEllipse(in: backRect.insetBy(dx: 0.25, dy: 0.25))

            // 2. Foreground primary venue photo circle matching single photo pins 1:1.
            let frontBorder: CGFloat = 2.5
            cg.setFillColor(UIColor.white.cgColor)
            cg.fillEllipse(in: coreRect)
            let frontInset = coreRect.insetBy(dx: frontBorder, dy: frontBorder)
            cg.saveGState()
            cg.addEllipse(in: frontInset)
            cg.clip()
            drawAspectFill(primaryVisual.image, in: frontInset)
            cg.restoreGState()
            cg.setStrokeColor(hairlineColor)
            cg.setLineWidth(0.5)
            cg.strokeEllipse(in: coreRect.insetBy(dx: 0.25, dy: 0.25))

            // 3. Bottom-right high-contrast monochrome count capsule (with coral flame if trending).
            let safeCount = max(1, descriptor.count)
            let countText = safeCount > 99 ? "99+" : "\(safeCount)"
            let font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
            let textSize = (countText as NSString).size(withAttributes: attrs)
            let flameWidth: CGFloat = descriptor.hasRecentTopic ? 11 : 0
            let pillH: CGFloat = 20
            let pillW = max(22, ceil(textSize.width + flameWidth + 12))
            let pillX = min(canvasSize.width - pillW - 1, coreRect.maxX - pillW + 10)
            let pillY = min(canvasSize.height - pillH - 1, coreRect.maxY - pillH + 4)
            let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)

            cg.setFillColor(inkColor.cgColor)
            cg.addPath(pillPath.cgPath)
            cg.fillPath()
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(1.75)
            cg.addPath(UIBezierPath(roundedRect: pillRect.insetBy(dx: 0.875, dy: 0.875), cornerRadius: pillH / 2).cgPath)
            cg.strokePath()

            let contentW = flameWidth + textSize.width
            var x = pillRect.midX - contentW / 2
            if descriptor.hasRecentTopic {
                drawSymbol(
                    "flame.fill",
                    pointSize: 8.5,
                    weight: .bold,
                    color: flameCoral,
                    in: CGRect(x: x, y: pillRect.midY - 5, width: 9.5, height: 10)
                )
                x += flameWidth
            }
            (countText as NSString).draw(
                at: CGPoint(x: x, y: pillRect.midY - textSize.height / 2),
                withAttributes: attrs
            )
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return RenderedSprite(image: prepared, coreRect: coreRect, cornerRadius: cornerRadius)
    }

    private func drawAspectFill(_ image: UIImage, in rect: CGRect) {
        let srcSize = image.size
        guard srcSize.width.isFinite, srcSize.height.isFinite,
              srcSize.width > 0, srcSize.height > 0,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        let fillScale = max(rect.width / srcSize.width, rect.height / srcSize.height)
        let drawW = srcSize.width * fillScale
        let drawH = srcSize.height * fillScale
        image.draw(in: CGRect(
            x: rect.midX - drawW / 2,
            y: rect.midY - drawH / 2,
            width: drawW,
            height: drawH
        ))
    }

    func groupPillImage(symbolName: String, count: Int, prominent: Bool, scale: CGFloat) -> UIImage {
        let s = Self.clampedScale(scale)
        let safeCount = max(1, count)
        let cacheKey = "grp|\(symbolName)|\(safeCount)|\(prominent ? 1 : 0)|\(Int(s))"
        if let hit = cache.object(forKey: cacheKey as NSString) { return hit }

        let countText = (safeCount > 99 ? "99+" : "\(safeCount)") as NSString
        let font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        let textColor = prominent ? UIColor.white : inkColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let textSize = countText.size(withAttributes: attrs)
        let width = max(48, ceil(textSize.width) + 34)
        let height: CGFloat = 32
        let size = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: height / 2)
            cg.setFillColor((prominent ? inkColor : UIColor.white.withAlphaComponent(0.96)).cgColor)
            cg.addPath(path.cgPath)
            cg.fillPath()

            let borderWidth: CGFloat = prominent ? 2.0 : 0.75
            let borderColor = prominent ? UIColor.white : UIColor.black.withAlphaComponent(0.10)
            cg.setStrokeColor(borderColor.cgColor)
            cg.setLineWidth(borderWidth)
            cg.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2), cornerRadius: height / 2).cgPath)
            cg.strokePath()

            let totalW = 13 + 4 + textSize.width
            let startX = (width - totalW) / 2
            drawSymbol(
                symbolName,
                pointSize: 11,
                weight: .semibold,
                color: textColor,
                in: CGRect(x: startX, y: (height - 13) / 2, width: 13, height: 13)
            )
            countText.draw(
                at: CGPoint(x: startX + 17, y: (height - textSize.height) / 2),
                withAttributes: attrs
            )
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return prepared
    }

    func heatZonePillImage(label: String, discussionCount: Int, scale: CGFloat) -> UIImage {
        let s = Self.clampedScale(scale)
        let cacheKey = "heat|\(label)|\(discussionCount)|\(Int(s))"
        if let hit = cache.object(forKey: cacheKey as NSString) { return hit }

        let labelFont = UIFont.systemFont(ofSize: 12, weight: .bold)
        let countFont = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        let labelStr = "\(label) · " as NSString
        let countStr = "\(discussionCount)" as NSString
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: UIColor.white]
        let countAttrs: [NSAttributedString.Key: Any] = [.font: countFont, .foregroundColor: UIColor.white]
        let labelSize = labelStr.size(withAttributes: labelAttrs)
        let countSize = countStr.size(withAttributes: countAttrs)
        let width = min(210, ceil(14 + 5 + labelSize.width + countSize.width + 22))
        let height: CGFloat = 30
        let size = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: height / 2)
            cg.setFillColor(inkColor.cgColor)
            cg.addPath(path.cgPath)
            cg.fillPath()
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(1.5)
            cg.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: height / 2).cgPath)
            cg.strokePath()

            var x: CGFloat = 11
            drawSymbol("flame.fill", pointSize: 11, weight: .bold, color: flameCoral, in: CGRect(x: x, y: (height - 13) / 2, width: 13, height: 13))
            x += 17
            let maxLabelW = max(24, width - x - countSize.width - 11)
            labelStr.draw(
                in: CGRect(x: x, y: (height - labelSize.height) / 2, width: maxLabelW, height: labelSize.height),
                withAttributes: labelAttrs
            )
            x += min(labelSize.width, maxLabelW)
            countStr.draw(at: CGPoint(x: x, y: (height - countSize.height) / 2), withAttributes: countAttrs)
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return prepared
    }

    /// Minimal pure-white Rose-Coral flame coin (`28×28pt`) for unsaved cross-platform buzz spots.
    /// Zero photography so ownership stays unmistakably distinct from saved venue photo stickers.
    func trendingSpotlightDotImage(isActive: Bool, scale: CGFloat) -> UIImage {
        let s = Self.clampedScale(scale)
        let cacheKey = "trenddot|\(isActive ? 1 : 0)|\(Int(s))"
        if let hit = cache.object(forKey: cacheKey as NSString) { return hit }

        let size = CGSize(width: 28, height: 28)
        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            cg.setFillColor((isActive ? inkColor : UIColor.white).cgColor)
            cg.fillEllipse(in: rect)
            cg.setStrokeColor((isActive ? UIColor.white : UIColor.black.withAlphaComponent(0.11)).cgColor)
            cg.setLineWidth(isActive ? 1.5 : 0.75)
            cg.strokeEllipse(in: rect.insetBy(dx: isActive ? 0.75 : 0.375, dy: isActive ? 0.75 : 0.375))
            drawSymbol(
                "flame.fill",
                pointSize: 12.5,
                weight: .bold,
                color: flameCoral,
                in: rect
            )
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return prepared
    }

    /// Editorial white expanded pill (`🔥 店名 · 37`) with subtle teardrop tip revealed when a
    /// trending spotlight enters the center loupe zone or at street zoom.
    func trendingSpotlightPillImage(label: String, discussionCount: Int, isActive: Bool, scale: CGFloat) -> UIImage {
        let s = Self.clampedScale(scale)
        let safeCount = max(1, discussionCount)
        let countText = safeCount > 99 ? "99+" : "\(safeCount)"
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLabel = cleanLabel.count > 10 ? String(cleanLabel.prefix(9)) + "…" : cleanLabel
        let cacheKey = "trendpill|\(displayLabel)|\(countText)|\(isActive ? 1 : 0)|\(Int(s))"
        if let hit = cache.object(forKey: cacheKey as NSString) { return hit }

        let labelFont = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        let countFont = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let fgColor = isActive ? UIColor.white : inkColor
        let countColor = isActive ? UIColor.white.withAlphaComponent(0.82) : UIColor(red: 107 / 255, green: 107 / 255, blue: 107 / 255, alpha: 1)
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: fgColor]
        let countAttrs: [NSAttributedString.Key: Any] = [.font: countFont, .foregroundColor: countColor]

        let labelStr = displayLabel as NSString
        let dotCountStr = " · \(countText)" as NSString
        let labelSize = labelStr.size(withAttributes: labelAttrs)
        let countSize = dotCountStr.size(withAttributes: countAttrs)
        let pillH: CGFloat = 30
        let tipH: CGFloat = 6
        let pillW = min(184, max(72, ceil(10 + 14 + 4 + labelSize.width + countSize.width + 11)))
        let size = CGSize(width: pillW, height: pillH + tipH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let pillRect = CGRect(x: 0, y: 0, width: pillW, height: pillH)
            let fill = isActive ? inkColor : UIColor.white
            drawTeardropPointerTip(anchorX: pillRect.midX, circleBottomY: pillRect.maxY, fill: fill, cg: cg)

            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
            cg.setFillColor(fill.cgColor)
            cg.addPath(pillPath.cgPath)
            cg.fillPath()
            cg.setStrokeColor((isActive ? UIColor.white : UIColor.black.withAlphaComponent(0.10)).cgColor)
            cg.setLineWidth(isActive ? 1.5 : 0.75)
            cg.addPath(UIBezierPath(roundedRect: pillRect.insetBy(dx: isActive ? 0.75 : 0.375, dy: isActive ? 0.75 : 0.375), cornerRadius: pillH / 2).cgPath)
            cg.strokePath()

            var x: CGFloat = 10
            drawSymbol("flame.fill", pointSize: 11, weight: .bold, color: flameCoral, in: CGRect(x: x, y: (pillH - 13) / 2, width: 13, height: 13))
            x += 16
            let maxLabelW = max(24, pillW - x - countSize.width - 10)
            labelStr.draw(
                in: CGRect(x: x, y: (pillH - labelSize.height) / 2, width: maxLabelW, height: labelSize.height),
                withAttributes: labelAttrs
            )
            x += min(labelSize.width, maxLabelW)
            dotCountStr.draw(at: CGPoint(x: x, y: (pillH - countSize.height) / 2), withAttributes: countAttrs)
        }
        let prepared = raw.preparingForDisplay() ?? raw
        cache.setObject(prepared, forKey: cacheKey as NSString, cost: pixelCost(prepared))
        return prepared
    }

    private func drawSymbol(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight, color: UIColor, in rect: CGRect) {
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = UIImage(systemName: name, withConfiguration: cfg)?.withTintColor(color, renderingMode: .alwaysOriginal) else {
            return
        }
        let symSize = symbol.size
        symbol.draw(in: CGRect(
            x: rect.midX - symSize.width / 2,
            y: rect.midY - symSize.height / 2,
            width: symSize.width,
            height: symSize.height
        ))
    }

    private func drawMicroBadge(symbol: String, tint: UIColor, fill: UIColor, center: CGPoint, diameter: CGFloat, cg: CGContext) {
        let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        cg.setFillColor(UIColor.white.cgColor)
        cg.fillEllipse(in: rect)
        cg.setFillColor(fill.cgColor)
        cg.fillEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
        drawSymbol(symbol, pointSize: 7.5, weight: .bold, color: tint, in: rect)
    }

    private func drawInvertedMonochromeMicroBadge(symbol: String, center: CGPoint, diameter: CGFloat, cg: CGContext) {
        let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        cg.setFillColor(UIColor.white.cgColor)
        cg.fillEllipse(in: rect)
        cg.setStrokeColor(inkColor.cgColor)
        cg.setLineWidth(1.2)
        cg.strokeEllipse(in: rect.insetBy(dx: 0.6, dy: 0.6))
        drawSymbol(symbol, pointSize: 7.0, weight: .bold, color: inkColor, in: rect)
    }

    private func drawMultiSourceCountPill(label: String, anchor: CGPoint, canvasWidth: CGFloat, cg: CGContext) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: inkColor]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let pillW = max(16, ceil(textSize.width + 8))
        let pillH: CGFloat = 14
        let pillX = min(canvasWidth - pillW - 0.5, anchor.x - pillW)
        let pillY = anchor.y - pillH
        let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
        let path = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
        cg.setFillColor(UIColor.white.withAlphaComponent(0.97).cgColor)
        cg.addPath(path.cgPath)
        cg.fillPath()
        cg.setStrokeColor(inkColor.cgColor)
        cg.setLineWidth(1.1)
        cg.addPath(path.cgPath)
        cg.strokePath()
        (label as NSString).draw(
            at: CGPoint(x: pillRect.midX - textSize.width / 2, y: pillRect.midY - textSize.height / 2),
            withAttributes: attrs
        )
    }

    private func drawPublicPostCountPill(count: Int, isRecentTopic: Bool, anchor: CGPoint, canvasWidth: CGFloat, cg: CGContext) {
        let text = count > 99 ? "99+" : "\(count)"
        let font = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let iconW: CGFloat = isRecentTopic ? 9 : 0
        let pillW = max(16, ceil(textSize.width + iconW + 9))
        let pillH: CGFloat = 15
        let pillX = min(canvasWidth - pillW - 0.5, anchor.x - pillW)
        let pillY = anchor.y - pillH
        let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
        let path = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
        cg.setFillColor(inkColor.cgColor)
        cg.addPath(path.cgPath)
        cg.fillPath()
        cg.setStrokeColor(UIColor.white.cgColor)
        cg.setLineWidth(1.4)
        cg.addPath(path.cgPath)
        cg.strokePath()
        var x = pillRect.minX + 4.5
        if isRecentTopic {
            drawSymbol("flame.fill", pointSize: 7.5, weight: .bold, color: flameCoral, in: CGRect(x: x, y: pillRect.midY - 4.5, width: 8, height: 9))
            x += 9
        }
        (text as NSString).draw(at: CGPoint(x: x, y: pillRect.midY - textSize.height / 2), withAttributes: attrs)
    }

    private func pixelCost(_ image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}

private final class LiveLoupeSinglePinAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "live.loupe.pin"

    private let spriteLayer = CALayer()
    private let stickerLayer = CALayer()
    private let pillLabel = UILabel()
    private var activeSignature: Int?
    private var showsDetailsAtRest = false
    private var lastAppliedScale: CGFloat = 1.0
    private var lastAppliedZPosition: CGFloat = 0
    private var lastAppliedStickerAlpha: Float = 0
    private var lastAppliedLabelAlpha: Float = 0

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setup()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setup()
    }

    private func setup() {
        frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        centerOffset = .zero
        canShowCallout = false
        clipsToBounds = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = [.button]

        spriteLayer.frame = bounds
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.shadowColor = UIColor.black.cgColor
        spriteLayer.shadowOpacity = 0.20
        spriteLayer.shadowRadius = 5
        spriteLayer.shadowOffset = CGSize(width: 0, height: 2)
        layer.addSublayer(spriteLayer)

        // Centered on exact photo center (26, 26) using sticker photo center (42, 46) -> origin (-16, -20).
        stickerLayer.frame = CGRect(x: -16, y: -20, width: 84, height: 80)
        stickerLayer.contentsGravity = .resizeAspect
        stickerLayer.shadowColor = UIColor.black.cgColor
        stickerLayer.shadowOpacity = 0.24
        stickerLayer.shadowRadius = 6
        stickerLayer.shadowOffset = CGSize(width: 0, height: 2.5)
        stickerLayer.opacity = 0
        layer.addSublayer(stickerLayer)

        pillLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        pillLabel.textColor = UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
        pillLabel.backgroundColor = UIColor.white.withAlphaComponent(0.96)
        pillLabel.textAlignment = .center
        pillLabel.lineBreakMode = .byTruncatingTail
        pillLabel.layer.cornerRadius = 9
        pillLabel.layer.masksToBounds = true
        pillLabel.layer.borderWidth = 0.5
        pillLabel.layer.borderColor = UIColor.black.withAlphaComponent(0.08).cgColor
        pillLabel.layer.opacity = 0
        pillLabel.isUserInteractionEnabled = false
        addSubview(pillLabel)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        activeSignature = nil
        showsDetailsAtRest = false
        lastAppliedScale = 1.0
        lastAppliedZPosition = 0
        lastAppliedStickerAlpha = 0
        lastAppliedLabelAlpha = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.zPosition = 0
        spriteLayer.opacity = 1
        stickerLayer.opacity = 0
        pillLabel.layer.opacity = 0
        CATransaction.commit()
    }

    func hitsFriendLabel(_ point: CGPoint) -> Bool {
        !pillLabel.isHidden && !bounds.contains(point) && pillLabel.layer.opacity > 0.5 && pillLabel.frame.contains(point)
    }

    func configure(with descriptor: LiveLoupeSinglePinDescriptor) {
        accessibilityIdentifier = descriptor.accessibilityID
        accessibilityLabel = descriptor.accessibilityLabel
        accessibilityValue = descriptor.accessibilityValue
        accessibilityTraits = descriptor.isActive ? [.button, .selected] : [.button]
        displayPriority = descriptor.isActive || descriptor.pin.origin == .saved || descriptor.prioritizeFriend ? .required : .defaultHigh
        showsDetailsAtRest = descriptor.showsDetails || descriptor.isActive

        guard activeSignature != descriptor.visualSignature else { return }
        activeSignature = descriptor.visualSignature

        let scale = max(traitCollection.displayScale, 2.0)
        let sprite = LiveLoupePinRenderer.shared.singlePinSprite(for: descriptor, scale: scale)
        spriteLayer.contentsScale = scale
        spriteLayer.contents = sprite.image.cgImage
        spriteLayer.shadowOpacity = descriptor.isActive ? 0.26 : 0.19
        spriteLayer.shadowPath = UIBezierPath(
            roundedRect: sprite.coreRect,
            cornerRadius: sprite.cornerRadius
        ).cgPath

        let sticker = LiveLoupePinRenderer.shared.singlePinStickerSprite(for: descriptor, scale: scale)
        stickerLayer.contentsScale = scale
        stickerLayer.contents = sticker.image.cgImage
        stickerLayer.shadowOpacity = descriptor.isActive ? 0.28 : 0.22

        let isFriend = descriptor.isFriend
        let friendLabel = isFriend && !descriptor.isActive ? descriptor.subtitle : nil
        let name = descriptor.pin.place.name
        pillLabel.isHidden = isFriend && descriptor.isActive
        pillLabel.font = .systemFont(ofSize: isFriend ? 12 : 10.5, weight: .semibold)
        pillLabel.numberOfLines = friendLabel == nil ? 1 : 2
        pillLabel.text = friendLabel.map { "\(name.prefix(15))\n\($0)" } ?? "  \(name)  "
        let height: CGFloat = friendLabel == nil ? 18 : 38
        let maxWidth: CGFloat = friendLabel == nil ? 118 : 156
        let fit = pillLabel.sizeThatFits(CGSize(width: maxWidth, height: height))
        let w = min(maxWidth, max(38, ceil(fit.width) + (friendLabel == nil ? 0 : 14)))
        pillLabel.frame = CGRect(x: (bounds.width - w) / 2, y: sprite.coreRect.maxY + 8, width: w, height: height)
        let initialStickerAlpha: Float = showsDetailsAtRest ? 1 : 0
        let initialLabelAlpha: Float = showsDetailsAtRest ? 1 : 0
        stickerLayer.opacity = initialStickerAlpha
        spriteLayer.opacity = initialStickerAlpha >= 0.99 ? 0 : 1
        pillLabel.layer.opacity = initialLabelAlpha
        lastAppliedStickerAlpha = initialStickerAlpha
        lastAppliedLabelAlpha = initialLabelAlpha
    }

    func applyLoupe(scale: CGFloat, focusWeight: CGFloat, zPosition: CGFloat) {
        // Crisp narrow reveal ramp (0.38 -> 0.56) prevents ghostly semi-transparent labels on outer pins
        // while keeping the underlying coin opaque throughout the 120Hz crossfade.
        let targetStickerAlpha: Float = showsDetailsAtRest
            ? 1
            : Float(max(0, min(1, (focusWeight - 0.38) / 0.18)))
        let targetLabelAlpha: Float = showsDetailsAtRest
            ? 1
            : Float(max(0, min(1, (focusWeight - 0.78) / 0.18)))
        if abs(scale - lastAppliedScale) >= 0.002 {
            layer.transform = CATransform3DMakeScale(scale, scale, 1)
            lastAppliedScale = scale
        }
        if abs(zPosition - lastAppliedZPosition) >= 1.0 {
            layer.zPosition = zPosition
            lastAppliedZPosition = zPosition
        }
        if abs(targetStickerAlpha - lastAppliedStickerAlpha) >= 0.01 {
            stickerLayer.opacity = targetStickerAlpha
            spriteLayer.opacity = targetStickerAlpha >= 0.99 ? 0 : 1
            lastAppliedStickerAlpha = targetStickerAlpha
        }
        if abs(targetLabelAlpha - lastAppliedLabelAlpha) >= 0.01 {
            pillLabel.layer.opacity = targetLabelAlpha
            lastAppliedLabelAlpha = targetLabelAlpha
        }
    }
}

private final class LiveLoupeGroupAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "live.loupe.group"

    private let spriteLayer = CALayer()
    private var activeSignature: Int?
    private var lastAppliedScale: CGFloat = 1.0
    private var lastAppliedZPosition: CGFloat = 0

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = [.button]

        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.shadowColor = UIColor.black.cgColor
        spriteLayer.shadowOpacity = 0.16
        spriteLayer.shadowRadius = 6
        spriteLayer.shadowOffset = CGSize(width: 0, height: 2)
        layer.addSublayer(spriteLayer)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        activeSignature = nil
        lastAppliedScale = 1.0
        lastAppliedZPosition = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.zPosition = 0
        CATransaction.commit()
    }

    func configure(with descriptor: LiveLoupeGroupDescriptor) {
        accessibilityIdentifier = descriptor.accessibilityID
        accessibilityLabel = descriptor.accessibilityLabel
        accessibilityValue = descriptor.accessibilityValue
        accessibilityHint = descriptor.accessibilityHint
        displayPriority = descriptor.prominent ? .required : .defaultHigh

        guard activeSignature != descriptor.visualSignature else { return }
        activeSignature = descriptor.visualSignature

        let scale = max(traitCollection.displayScale, 2.0)
        let sprite = LiveLoupePinRenderer.shared.groupClusterSprite(
            for: descriptor,
            scale: scale
        )
        let image = sprite.image
        let hitW = max(44, image.size.width + 6)
        let hitH = max(44, image.size.height + 6)
        bounds = CGRect(x: 0, y: 0, width: hitW, height: hitH)
        let imgRect = CGRect(
            x: (hitW - image.size.width) / 2,
            y: (hitH - image.size.height) / 2,
            width: image.size.width,
            height: image.size.height
        )
        spriteLayer.frame = imgRect
        spriteLayer.contentsScale = scale
        spriteLayer.contents = image.cgImage
        spriteLayer.shadowOpacity = descriptor.primaryVisual != nil ? 0.20 : 0.16
        spriteLayer.shadowPath = UIBezierPath(
            roundedRect: sprite.coreRect,
            cornerRadius: sprite.cornerRadius
        ).cgPath
    }

    func applyLoupe(scale: CGFloat, zPosition: CGFloat) {
        if abs(scale - lastAppliedScale) >= 0.002 {
            layer.transform = CATransform3DMakeScale(scale, scale, 1)
            lastAppliedScale = scale
        }
        if abs(zPosition - lastAppliedZPosition) >= 1.0 {
            layer.zPosition = zPosition
            lastAppliedZPosition = zPosition
        }
    }
}

private final class LiveLoupeHeatZoneAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "live.loupe.heatZone"

    private let spriteLayer = CALayer()
    private var activeSignature: Int?
    private var lastAppliedScale: CGFloat = 1.0
    private var lastAppliedZPosition: CGFloat = 0

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = [.button]

        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.shadowColor = UIColor.black.cgColor
        spriteLayer.shadowOpacity = 0.18
        spriteLayer.shadowRadius = 8
        spriteLayer.shadowOffset = CGSize(width: 0, height: 3)
        layer.addSublayer(spriteLayer)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        activeSignature = nil
        lastAppliedScale = 1.0
        lastAppliedZPosition = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.zPosition = 0
        CATransaction.commit()
    }

    func configure(with descriptor: LiveLoupeHeatZoneDescriptor) {
        accessibilityIdentifier = descriptor.accessibilityID
        accessibilityLabel = descriptor.accessibilityLabel
        accessibilityHint = descriptor.accessibilityHint
        displayPriority = .required

        guard activeSignature != descriptor.visualSignature else { return }
        activeSignature = descriptor.visualSignature

        let scale = max(traitCollection.displayScale, 2.0)
        let image = LiveLoupePinRenderer.shared.heatZonePillImage(
            label: descriptor.label,
            discussionCount: descriptor.discussionCount,
            scale: scale
        )
        let hitW = max(44, image.size.width + 8)
        let hitH = max(44, image.size.height + 14)
        bounds = CGRect(x: 0, y: 0, width: hitW, height: hitH)
        let imgRect = CGRect(
            x: (hitW - image.size.width) / 2,
            y: (hitH - image.size.height) / 2,
            width: image.size.width,
            height: image.size.height
        )
        spriteLayer.frame = imgRect
        spriteLayer.contentsScale = scale
        spriteLayer.contents = image.cgImage
        spriteLayer.shadowPath = UIBezierPath(roundedRect: spriteLayer.bounds, cornerRadius: image.size.height / 2).cgPath
    }
}

private final class LiveLoupeTrendingSpotlightAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "live.loupe.trendingSpotlight"

    private let dotLayer = CALayer()
    private let pillLayer = CALayer()
    private var activeSignature: Int?
    private var showsDetailsAtRest = false
    private var lastAppliedScale: CGFloat = 1.0
    private var lastAppliedZPosition: CGFloat = 0
    private var lastAppliedExpandedAlpha: Float = 0

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setup()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setup()
    }

    private func setup() {
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        centerOffset = .zero
        canShowCallout = false
        clipsToBounds = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = [.button]

        dotLayer.frame = CGRect(x: 8, y: 8, width: 28, height: 28)
        dotLayer.contentsGravity = .resizeAspect
        dotLayer.shadowColor = UIColor.black.cgColor
        dotLayer.shadowOpacity = 0.16
        dotLayer.shadowRadius = 5
        dotLayer.shadowOffset = CGSize(width: 0, height: 2)
        dotLayer.shadowPath = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 28, height: 28)).cgPath
        layer.addSublayer(dotLayer)

        pillLayer.contentsGravity = .resizeAspect
        pillLayer.shadowColor = UIColor.black.cgColor
        pillLayer.shadowOpacity = 0.18
        pillLayer.shadowRadius = 7
        pillLayer.shadowOffset = CGSize(width: 0, height: 2.5)
        pillLayer.opacity = 0
        layer.addSublayer(pillLayer)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        activeSignature = nil
        showsDetailsAtRest = false
        lastAppliedScale = 1.0
        lastAppliedZPosition = 0
        lastAppliedExpandedAlpha = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.zPosition = 0
        dotLayer.opacity = 1
        pillLayer.opacity = 0
        CATransaction.commit()
    }

    func configure(with descriptor: LiveLoupeTrendingSpotlightDescriptor) {
        accessibilityIdentifier = descriptor.accessibilityID
        accessibilityLabel = descriptor.accessibilityLabel
        accessibilityHint = descriptor.accessibilityHint
        accessibilityTraits = descriptor.isActive ? [.button, .selected] : [.button]
        displayPriority = .required
        showsDetailsAtRest = descriptor.showsDetails || descriptor.isActive

        guard activeSignature != descriptor.visualSignature else { return }
        activeSignature = descriptor.visualSignature

        let scale = max(traitCollection.displayScale, 2.0)
        let dotImg = LiveLoupePinRenderer.shared.trendingSpotlightDotImage(
            isActive: descriptor.isActive,
            scale: scale
        )
        dotLayer.contentsScale = scale
        dotLayer.contents = dotImg.cgImage

        let pillImg = LiveLoupePinRenderer.shared.trendingSpotlightPillImage(
            label: descriptor.label,
            discussionCount: descriptor.discussionCount,
            isActive: descriptor.isActive,
            scale: scale
        )
        // Center horizontally on (22, 22) with bottom teardrop tip resting cleanly at y = 26.
        let pw = pillImg.size.width
        let ph = pillImg.size.height
        pillLayer.frame = CGRect(x: (bounds.width - pw) / 2, y: 26 - ph, width: pw, height: ph)
        pillLayer.contentsScale = scale
        pillLayer.contents = pillImg.cgImage

        let initialExpanded: Float = showsDetailsAtRest ? 1 : 0
        pillLayer.opacity = initialExpanded
        dotLayer.opacity = initialExpanded >= 0.99 ? 0 : 1
        lastAppliedExpandedAlpha = initialExpanded
    }

    func applyLoupe(scale: CGFloat, focusWeight: CGFloat, zPosition: CGFloat) {
        let targetExpanded: Float = showsDetailsAtRest
            ? 1
            : Float(max(0, min(1, (focusWeight - 0.36) / 0.18)))
        let clampedScale = min(1.12, max(0.92, scale))
        if abs(clampedScale - lastAppliedScale) >= 0.002 {
            layer.transform = CATransform3DMakeScale(clampedScale, clampedScale, 1)
            lastAppliedScale = clampedScale
        }
        if abs(zPosition - lastAppliedZPosition) >= 1.0 {
            layer.zPosition = zPosition
            lastAppliedZPosition = zPosition
        }
        if abs(targetExpanded - lastAppliedExpandedAlpha) >= 0.01 {
            pillLayer.opacity = targetExpanded
            dotLayer.opacity = targetExpanded >= 0.99 ? 0 : 1
            lastAppliedExpandedAlpha = targetExpanded
        }
    }
}

/// Reconciles external SwiftUI `MapCameraPosition` updates with user-driven `MKMapView`
/// pan/zoom gestures without snap-back loops or dropped re-centering commands.
nonisolated struct LiveMapCameraSyncState: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case ignore
        case apply(animated: Bool)
    }

    private(set) var lastExternalSignature: String?
    private(set) var pendingEchoSignatures: [String] = []
    private(set) var hasAppliedInitialCamera = false
    static let maxPendingEchoes = 8

    mutating func reconcileIncoming(signature: String?) -> Action {
        guard let signature else { return .ignore }
        if signature == lastExternalSignature {
            return .ignore
        }
        if let matchIndex = pendingEchoSignatures.firstIndex(of: signature) {
            pendingEchoSignatures.removeFirst(matchIndex + 1)
            hasAppliedInitialCamera = true
            lastExternalSignature = signature
            return .ignore
        }
        let animated = hasAppliedInitialCamera
        hasAppliedInitialCamera = true
        lastExternalSignature = signature
        pendingEchoSignatures.removeAll(keepingCapacity: true)
        return .apply(animated: animated)
    }

    @discardableResult
    mutating func recordMapSettledEcho(signature: String?, currentBindingSignature: String?) -> Bool {
        guard let signature else { return false }
        guard signature != currentBindingSignature else {
            if let matchIndex = pendingEchoSignatures.firstIndex(of: signature) {
                pendingEchoSignatures.removeFirst(matchIndex + 1)
            }
            lastExternalSignature = signature
            return false
        }
        if pendingEchoSignatures.last != signature {
            pendingEchoSignatures.append(signature)
            if pendingEchoSignatures.count > Self.maxPendingEchoes {
                pendingEchoSignatures.removeFirst(pendingEchoSignatures.count - Self.maxPendingEchoes)
            }
        }
        return true
    }
}

struct LiveLoupeMapRepresentable: UIViewRepresentable {
    @Binding var position: MapCameraPosition
    var singlePins: [LiveLoupeSinglePinDescriptor]
    var groupedPins: [LiveLoupeGroupDescriptor]
    var heatZonePills: [LiveLoupeHeatZoneDescriptor]
    var heatZoneCircles: [LiveMapHeatZone]
    var trendingSpotlights: [LiveLoupeTrendingSpotlightDescriptor] = []
    var spiderfySpokes: [(CLLocationCoordinate2D, CLLocationCoordinate2D)] = []
    var routes: [MKRoute]
    var activePinID: String?
    var isInteractive: Bool
    var isCurrentMap = false
    @ObservedObject private var locationService = LocationService.shared
    var reduceMotion: Bool
    var featureDeselectSerial: Int
    var onSelectPin: (LiveMapPlace) -> Void
    var onSelectGroup: (LiveExplorePinGroup) -> Void
    var onSelectHeatZone: (LiveMapHeatZone) -> Void
    var onSelectFeatureAnnotation: (MKMapFeatureAnnotation) -> Void
    var onDeselectFeatureAnnotation: () -> Void
    var onTapEmptyMap: (() -> Void)? = nil
    var onCameraSettled: (MapCamera, MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    static let preferredEmphasisStyle: MKStandardMapConfiguration.EmphasisStyle = .muted

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: Self.preferredEmphasisStyle)
        config.pointOfInterestFilter = .includingAll
        config.showsTraffic = false
        mapView.preferredConfiguration = config
        mapView.overrideUserInterfaceStyle = .light
        mapView.selectableMapFeatures = [.pointsOfInterest]
        mapView.isPitchEnabled = false
        mapView.isRotateEnabled = false
        mapView.showsCompass = true
        mapView.showsScale = false
        mapView.delegate = context.coordinator

        mapView.register(
            LiveLoupeSinglePinAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: LiveLoupeSinglePinAnnotationView.reuseIdentifier
        )
        mapView.register(
            LiveLoupeGroupAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: LiveLoupeGroupAnnotationView.reuseIdentifier
        )
        mapView.register(
            LiveLoupeHeatZoneAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: LiveLoupeHeatZoneAnnotationView.reuseIdentifier
        )
        mapView.register(
            LiveLoupeTrendingSpotlightAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: LiveLoupeTrendingSpotlightAnnotationView.reuseIdentifier
        )
        let emptyTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleBackgroundTap(_:)))
        emptyTap.cancelsTouchesInView = false
        emptyTap.delegate = context.coordinator
        mapView.addGestureRecognizer(emptyTap)
        context.coordinator.mapView = mapView
        return mapView
    }

    static func shouldShowUserLocation(
        authorization: CLAuthorizationStatus, isCurrentMap: Bool, isInteractive: Bool
    ) -> Bool {
        isCurrentMap && isInteractive &&
            (authorization == .authorizedWhenInUse || authorization == .authorizedAlways)
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.performSwiftUIUpdate {
            context.coordinator.parent = self
            // The arrow moves the camera once. MapKit owns the blue dot without locking the camera.
            let showLocation = Self.shouldShowUserLocation(
                authorization: locationService.mapAuthorization, isCurrentMap: isCurrentMap, isInteractive: isInteractive
            )
            if mapView.showsUserLocation != showLocation {
                mapView.showsUserLocation = showLocation
            }
            context.coordinator.applyCameraIfNeeded(on: mapView)
            context.coordinator.applyFeatureDeselectIfNeeded(on: mapView)
            context.coordinator.applyOverlaysIfNeeded(on: mapView)
            context.coordinator.scheduleAnnotationSync(on: mapView)
        }
    }

    static func dismantleUIView(_ mapView: MKMapView, coordinator: Coordinator) {
        coordinator.cancelDeferredCallbacks()
        mapView.delegate = nil
        mapView.showsUserLocation = false
        coordinator.mapView = nil
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: LiveLoupeMapRepresentable
        weak var mapView: MKMapView?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleBackgroundTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, parent.isInteractive, let mapView, parent.onTapEmptyMap != nil else { return }
            let pt = recognizer.location(in: mapView)
            // MapKit handles the coin. Its visible label extends outside the annotation bounds.
            for ann in mapView.annotations where !(ann is MKUserLocation) {
                guard let view = mapView.view(for: ann), !view.isHidden, view.alpha > 0.5 else { continue }
                if let pin = ann as? LiveLoupeSinglePinAnnotation, pin.descriptor.isFriend,
                   let marker = view as? LiveLoupeSinglePinAnnotationView,
                   marker.hitsFriendLabel(marker.convert(pt, from: mapView)) {
                    parent.onSelectPin(pin.descriptor.pin)
                    return
                }
                if view.convert(view.bounds, to: mapView).insetBy(dx: -6, dy: -6).contains(pt) { return }
            }
            parent.onTapEmptyMap?()
        }

        private var singleAnnotations: [String: LiveLoupeSinglePinAnnotation] = [:]
        private var groupAnnotations: [String: LiveLoupeGroupAnnotation] = [:]
        private var heatZoneAnnotations: [String: LiveLoupeHeatZoneAnnotation] = [:]
        private var trendingSpotlightAnnotations: [String: LiveLoupeTrendingSpotlightAnnotation] = [:]
        private var cameraSync = LiveMapCameraSyncState()
        private var lastFeatureDeselectSerial = 0
        private var lastOverlaySignature: Int?
        private var lastAnnotationsSignature: Int?
        private var activeOverlays: [MKOverlay] = []
        private var isUserInteracting = false
        private var hasPendingAnnotationSync = false
        private var currentFocusedPinID: String?
        private var lastHapticTime: TimeInterval = 0
        private var isUpdatingFromSwiftUI = false
        private var deferredCameraTask: Task<Void, Never>?

        init(parent: LiveLoupeMapRepresentable) {
            self.parent = parent
            self.lastFeatureDeselectSerial = parent.featureDeselectSerial
        }

        func performSwiftUIUpdate(_ body: () -> Void) {
            isUpdatingFromSwiftUI = true
            defer { isUpdatingFromSwiftUI = false }
            body()
        }

        func cancelDeferredCallbacks() {
            deferredCameraTask?.cancel()
            deferredCameraTask = nil
        }

        private func regionSignature(_ r: MKCoordinateRegion) -> String? {
            guard r.center.latitude.isFinite, r.center.longitude.isFinite,
                  r.span.latitudeDelta.isFinite, r.span.longitudeDelta.isFinite,
                  r.span.latitudeDelta > 0, r.span.longitudeDelta > 0 else { return nil }
            return String(format: "r:%.6f,%.6f,%.6f,%.6f",
                          r.center.latitude, r.center.longitude, r.span.latitudeDelta, r.span.longitudeDelta)
        }

        private func cameraSignature(for pos: MapCameraPosition) -> String? {
            if let r = pos.region {
                return regionSignature(r)
            }
            if let c = pos.camera {
                guard c.centerCoordinate.latitude.isFinite, c.centerCoordinate.longitude.isFinite,
                      c.distance.isFinite, c.distance > 0 else { return nil }
                return String(format: "c:%.6f,%.6f,%.1f",
                              c.centerCoordinate.latitude, c.centerCoordinate.longitude, c.distance)
            }
            return nil
        }

        func applyCameraIfNeeded(on mapView: MKMapView) {
            let sig = cameraSignature(for: parent.position)
            guard case .apply(let shouldAnimate) = cameraSync.reconcileIncoming(signature: sig) else { return }
            cancelDeferredCallbacks()
            let animated = shouldAnimate && !parent.reduceMotion
            if let region = parent.position.region {
                let target: MKCoordinateRegion
                if mapView.bounds.width > 0, mapView.bounds.height > 0 {
                    let fitted = mapView.regionThatFits(region)
                    target = (fitted.span.latitudeDelta.isFinite && fitted.span.longitudeDelta.isFinite
                              && fitted.span.latitudeDelta > 0 && fitted.span.longitudeDelta > 0) ? fitted : region
                } else {
                    target = region
                }
                mapView.setRegion(target, animated: animated)
            } else if let cam = parent.position.camera {
                let mkCam = MKMapCamera(
                    lookingAtCenter: cam.centerCoordinate,
                    fromDistance: cam.distance,
                    pitch: 0,
                    heading: 0
                )
                mapView.setCamera(mkCam, animated: animated)
            }
        }

        func applyFeatureDeselectIfNeeded(on mapView: MKMapView) {
            guard parent.featureDeselectSerial != lastFeatureDeselectSerial else { return }
            lastFeatureDeselectSerial = parent.featureDeselectSerial
            for ann in mapView.selectedAnnotations where ann is MKMapFeatureAnnotation {
                mapView.deselectAnnotation(ann, animated: !parent.reduceMotion)
            }
        }

        func applyOverlaysIfNeeded(on mapView: MKMapView) {
            var hasher = Hasher()
            for zone in parent.heatZoneCircles {
                hasher.combine(zone.id)
                hasher.combine(zone.latitude)
                hasher.combine(zone.longitude)
                hasher.combine(zone.radiusMeters)
            }
            for route in parent.routes {
                hasher.combine(route.polyline.pointCount)
                hasher.combine(route.distance)
            }
            hasher.combine(parent.spiderfySpokes.count)
            for (anchor, tip) in parent.spiderfySpokes {
                hasher.combine(anchor.latitude)
                hasher.combine(anchor.longitude)
                hasher.combine(tip.latitude)
                hasher.combine(tip.longitude)
            }
            let signature = hasher.finalize()
            guard signature != lastOverlaySignature else { return }
            lastOverlaySignature = signature

            if !activeOverlays.isEmpty {
                mapView.removeOverlays(activeOverlays)
                activeOverlays.removeAll()
            }
            for zone in parent.heatZoneCircles {
                let outer = MKCircle(center: zone.center, radius: zone.radiusMeters * 1.45)
                outer.title = "heat.outer"
                let inner = MKCircle(center: zone.center, radius: zone.radiusMeters)
                inner.title = "heat.inner"
                activeOverlays.append(outer)
                activeOverlays.append(inner)
            }
            for (anchor, tip) in parent.spiderfySpokes {
                var coords = [anchor, tip]
                let spoke = MKGeodesicPolyline(coordinates: &coords, count: 2)
                spoke.title = "spiderfy.spoke"
                activeOverlays.append(spoke)
            }
            for route in parent.routes where route.polyline.pointCount >= 2 {
                activeOverlays.append(route.polyline)
            }
            if !activeOverlays.isEmpty {
                mapView.addOverlays(activeOverlays, level: .aboveRoads)
            }
        }

        func scheduleAnnotationSync(on mapView: MKMapView) {
            if isUserInteracting {
                hasPendingAnnotationSync = true
                return
            }
            syncAnnotationsNow(on: mapView)
        }

        private func combinedAnnotationsSignature() -> Int {
            var hasher = Hasher()
            hasher.combine(parent.singlePins.count)
            for item in parent.singlePins {
                hasher.combine(item.id)
                hasher.combine(item.coordinate.latitude)
                hasher.combine(item.coordinate.longitude)
                hasher.combine(item.visualSignature)
            }
            hasher.combine(parent.groupedPins.count)
            for item in parent.groupedPins {
                hasher.combine(item.id)
                hasher.combine(item.coordinate.latitude)
                hasher.combine(item.coordinate.longitude)
                hasher.combine(item.visualSignature)
            }
            hasher.combine(parent.heatZonePills.count)
            for item in parent.heatZonePills {
                hasher.combine(item.id)
                hasher.combine(item.coordinate.latitude)
                hasher.combine(item.coordinate.longitude)
                hasher.combine(item.visualSignature)
            }
            hasher.combine(parent.trendingSpotlights.count)
            for item in parent.trendingSpotlights {
                hasher.combine(item.id)
                hasher.combine(item.coordinate.latitude)
                hasher.combine(item.coordinate.longitude)
                hasher.combine(item.visualSignature)
            }
            return hasher.finalize()
        }

        private func syncAnnotationsNow(on mapView: MKMapView) {
            hasPendingAnnotationSync = false
            let signature = combinedAnnotationsSignature()
            if signature == lastAnnotationsSignature {
                updateLoupeTransforms(on: mapView)
                return
            }
            lastAnnotationsSignature = signature

            // 1. Single pins incremental diff
            var singleByID: [String: LiveLoupeSinglePinDescriptor] = [:]
            singleByID.reserveCapacity(parent.singlePins.count)
            for item in parent.singlePins where singleByID[item.id] == nil {
                singleByID[item.id] = item
            }
            let singlePlan = LiveMapAnnotationDiff.compute(
                existing: singleAnnotations.values.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.descriptor.visualSignature)
                },
                desired: parent.singlePins.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.visualSignature)
                }
            )

            // 2. Grouped cluster pins incremental diff
            var groupByID: [String: LiveLoupeGroupDescriptor] = [:]
            groupByID.reserveCapacity(parent.groupedPins.count)
            for item in parent.groupedPins where groupByID[item.id] == nil {
                groupByID[item.id] = item
            }
            let groupPlan = LiveMapAnnotationDiff.compute(
                existing: groupAnnotations.values.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.descriptor.visualSignature)
                },
                desired: parent.groupedPins.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.visualSignature)
                }
            )

            // 3. Heat zone pills incremental diff
            var heatByID: [String: LiveLoupeHeatZoneDescriptor] = [:]
            heatByID.reserveCapacity(parent.heatZonePills.count)
            for item in parent.heatZonePills where heatByID[item.id] == nil {
                heatByID[item.id] = item
            }
            let heatPlan = LiveMapAnnotationDiff.compute(
                existing: heatZoneAnnotations.values.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.descriptor.visualSignature)
                },
                desired: parent.heatZonePills.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.visualSignature)
                }
            )

            // 4. Unsaved cross-platform trending spotlights incremental diff
            var spotlightByID: [String: LiveLoupeTrendingSpotlightDescriptor] = [:]
            spotlightByID.reserveCapacity(parent.trendingSpotlights.count)
            for item in parent.trendingSpotlights where spotlightByID[item.id] == nil {
                spotlightByID[item.id] = item
            }
            let spotlightPlan = LiveMapAnnotationDiff.compute(
                existing: trendingSpotlightAnnotations.values.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.descriptor.visualSignature)
                },
                desired: parent.trendingSpotlights.map {
                    .init(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, visualSignature: $0.visualSignature)
                }
            )

            // Batch removals
            var toRemove: [MKAnnotation] = []
            for id in singlePlan.removeIDs { if let ann = singleAnnotations.removeValue(forKey: id) { toRemove.append(ann) } }
            for id in groupPlan.removeIDs { if let ann = groupAnnotations.removeValue(forKey: id) { toRemove.append(ann) } }
            for id in heatPlan.removeIDs { if let ann = heatZoneAnnotations.removeValue(forKey: id) { toRemove.append(ann) } }
            for id in spotlightPlan.removeIDs { if let ann = trendingSpotlightAnnotations.removeValue(forKey: id) { toRemove.append(ann) } }
            if !toRemove.isEmpty { mapView.removeAnnotations(toRemove) }

            // In-place updates (zero tear-down!)
            for id in singlePlan.updateIDs {
                guard let ann = singleAnnotations[id], let next = singleByID[id] else { continue }
                ann.descriptor = next
                if ann.coordinate.latitude != next.coordinate.latitude || ann.coordinate.longitude != next.coordinate.longitude {
                    ann.coordinate = next.coordinate
                }
                if let view = mapView.view(for: ann) as? LiveLoupeSinglePinAnnotationView {
                    view.configure(with: next)
                }
            }
            for id in groupPlan.updateIDs {
                guard let ann = groupAnnotations[id], let next = groupByID[id] else { continue }
                ann.descriptor = next
                if ann.coordinate.latitude != next.coordinate.latitude || ann.coordinate.longitude != next.coordinate.longitude {
                    ann.coordinate = next.coordinate
                }
                if let view = mapView.view(for: ann) as? LiveLoupeGroupAnnotationView {
                    view.configure(with: next)
                }
            }
            for id in heatPlan.updateIDs {
                guard let ann = heatZoneAnnotations[id], let next = heatByID[id] else { continue }
                ann.descriptor = next
                if ann.coordinate.latitude != next.coordinate.latitude || ann.coordinate.longitude != next.coordinate.longitude {
                    ann.coordinate = next.coordinate
                }
                if let view = mapView.view(for: ann) as? LiveLoupeHeatZoneAnnotationView {
                    view.configure(with: next)
                }
            }
            for id in spotlightPlan.updateIDs {
                guard let ann = trendingSpotlightAnnotations[id], let next = spotlightByID[id] else { continue }
                ann.descriptor = next
                if ann.coordinate.latitude != next.coordinate.latitude || ann.coordinate.longitude != next.coordinate.longitude {
                    ann.coordinate = next.coordinate
                }
                if let view = mapView.view(for: ann) as? LiveLoupeTrendingSpotlightAnnotationView {
                    view.configure(with: next)
                }
            }

            // Batch additions
            var toAdd: [MKAnnotation] = []
            for id in singlePlan.addIDs {
                guard let next = singleByID[id] else { continue }
                let ann = LiveLoupeSinglePinAnnotation(descriptor: next)
                singleAnnotations[id] = ann
                toAdd.append(ann)
            }
            for id in groupPlan.addIDs {
                guard let next = groupByID[id] else { continue }
                let ann = LiveLoupeGroupAnnotation(descriptor: next)
                groupAnnotations[id] = ann
                toAdd.append(ann)
            }
            for id in heatPlan.addIDs {
                guard let next = heatByID[id] else { continue }
                let ann = LiveLoupeHeatZoneAnnotation(descriptor: next)
                heatZoneAnnotations[id] = ann
                toAdd.append(ann)
            }
            for id in spotlightPlan.addIDs {
                guard let next = spotlightByID[id] else { continue }
                let ann = LiveLoupeTrendingSpotlightAnnotation(descriptor: next)
                trendingSpotlightAnnotations[id] = ann
                toAdd.append(ann)
            }
            if !toAdd.isEmpty { mapView.addAnnotations(toAdd) }

            updateLoupeTransforms(on: mapView)
        }

        /// Runs at native 60/120Hz directly on visible CALayers inside a disabled-action CATransaction.
        /// Never mutates SwiftUI state during pan/zoom gestures.
        private func updateLoupeTransforms(on mapView: MKMapView) {
            let bounds = mapView.bounds
            guard bounds.width > 0, bounds.height > 0 else { return }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = LiveMapLoupePhysics.radius(for: bounds.size)
            let disableLoupe = parent.reduceMotion || parent.activePinID != nil

            let visible = mapView.annotations(in: mapView.visibleMapRect)
            var candidates: [LiveMapLoupeFocusResolver.Candidate] = []
            if !disableLoupe {
                candidates.reserveCapacity(visible.count)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for item in visible {
                if let pinAnn = item as? LiveLoupeSinglePinAnnotation,
                   let view = mapView.view(for: pinAnn) as? LiveLoupeSinglePinAnnotationView {
                    let screenPoint = mapView.convert(pinAnn.coordinate, toPointTo: mapView)
                    let distance = hypot(screenPoint.x - center.x, screenPoint.y - center.y)
                    let eval = LiveMapLoupePhysics.evaluate(
                        distance: distance,
                        radius: radius,
                        reduceMotion: disableLoupe
                    )
                    let scale = pinAnn.descriptor.isActive ? 1.32 : eval.scale
                    let zBase = CGFloat(pinAnn.descriptor.priority) * 20
                    let zPos = (pinAnn.descriptor.isActive ? 900 : 100 + zBase) + eval.focusWeight * 480
                    view.applyLoupe(scale: scale, focusWeight: eval.focusWeight, zPosition: zPos)
                    if !disableLoupe {
                        candidates.append(.init(id: pinAnn.id, distance: distance, priority: pinAnn.descriptor.priority))
                    }
                } else if let groupAnn = item as? LiveLoupeGroupAnnotation,
                          let view = mapView.view(for: groupAnn) as? LiveLoupeGroupAnnotationView {
                    let screenPoint = mapView.convert(groupAnn.coordinate, toPointTo: mapView)
                    let distance = hypot(screenPoint.x - center.x, screenPoint.y - center.y)
                    let eval = LiveMapLoupePhysics.evaluate(
                        distance: distance,
                        radius: radius,
                        reduceMotion: disableLoupe
                    )
                    view.applyLoupe(scale: min(1.22, eval.scale), zPosition: 90 + eval.focusWeight * 220)
                } else if let trendAnn = item as? LiveLoupeTrendingSpotlightAnnotation,
                          let view = mapView.view(for: trendAnn) as? LiveLoupeTrendingSpotlightAnnotationView {
                    let screenPoint = mapView.convert(trendAnn.coordinate, toPointTo: mapView)
                    let distance = hypot(screenPoint.x - center.x, screenPoint.y - center.y)
                    let eval = LiveMapLoupePhysics.evaluate(
                        distance: distance,
                        radius: radius,
                        reduceMotion: disableLoupe
                    )
                    // Keep unsaved trending spotlights cleanly layered below saved photo stickers unless active.
                    let zPos = trendAnn.descriptor.isActive ? 880 : (60 + eval.focusWeight * 160)
                    view.applyLoupe(scale: eval.scale, focusWeight: eval.focusWeight, zPosition: zPos)
                }
            }
            CATransaction.commit()

            guard !disableLoupe else {
                currentFocusedPinID = nil
                return
            }
            let nextFocus = LiveMapLoupeFocusResolver.resolve(
                candidates: candidates,
                currentFocusedID: currentFocusedPinID
            )
            if nextFocus != currentFocusedPinID {
                currentFocusedPinID = nextFocus
                if nextFocus != nil && isUserInteracting {
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastHapticTime >= 0.085 {
                        lastHapticTime = now
                        SaveHaptics.select()
                    }
                }
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if let pinAnn = annotation as? LiveLoupeSinglePinAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: LiveLoupeSinglePinAnnotationView.reuseIdentifier,
                    for: pinAnn
                ) as? LiveLoupeSinglePinAnnotationView ?? LiveLoupeSinglePinAnnotationView(
                    annotation: pinAnn,
                    reuseIdentifier: LiveLoupeSinglePinAnnotationView.reuseIdentifier
                )
                view.annotation = pinAnn
                view.configure(with: pinAnn.descriptor)
                return view
            }
            if let groupAnn = annotation as? LiveLoupeGroupAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: LiveLoupeGroupAnnotationView.reuseIdentifier,
                    for: groupAnn
                ) as? LiveLoupeGroupAnnotationView ?? LiveLoupeGroupAnnotationView(
                    annotation: groupAnn,
                    reuseIdentifier: LiveLoupeGroupAnnotationView.reuseIdentifier
                )
                view.annotation = groupAnn
                view.configure(with: groupAnn.descriptor)
                return view
            }
            if let heatAnn = annotation as? LiveLoupeHeatZoneAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: LiveLoupeHeatZoneAnnotationView.reuseIdentifier,
                    for: heatAnn
                ) as? LiveLoupeHeatZoneAnnotationView ?? LiveLoupeHeatZoneAnnotationView(
                    annotation: heatAnn,
                    reuseIdentifier: LiveLoupeHeatZoneAnnotationView.reuseIdentifier
                )
                view.annotation = heatAnn
                view.configure(with: heatAnn.descriptor)
                return view
            }
            if let trendAnn = annotation as? LiveLoupeTrendingSpotlightAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: LiveLoupeTrendingSpotlightAnnotationView.reuseIdentifier,
                    for: trendAnn
                ) as? LiveLoupeTrendingSpotlightAnnotationView ?? LiveLoupeTrendingSpotlightAnnotationView(
                    annotation: trendAnn,
                    reuseIdentifier: LiveLoupeTrendingSpotlightAnnotationView.reuseIdentifier
                )
                view.annotation = trendAnn
                view.configure(with: trendAnn.descriptor)
                return view
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let heatCircle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: heatCircle)
                let coral = UIColor(red: 1.0, green: 77 / 255, blue: 109 / 255, alpha: 1)
                if heatCircle.title == "heat.outer" {
                    renderer.fillColor = coral.withAlphaComponent(0.10)
                    renderer.strokeColor = nil
                } else {
                    renderer.fillColor = coral.withAlphaComponent(0.18)
                    renderer.strokeColor = coral.withAlphaComponent(0.22)
                    renderer.lineWidth = 1.25
                }
                return renderer
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                if polyline.title == "spiderfy.spoke" {
                    renderer.strokeColor = UIColor(white: 0.12, alpha: 0.42)
                    renderer.lineWidth = 1.75
                    renderer.lineCap = .round
                    renderer.lineDashPattern = [3, 3]
                } else {
                    renderer.strokeColor = UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
                    renderer.lineWidth = 5
                    renderer.lineCap = .round
                    renderer.lineJoin = .round
                }
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            isUserInteracting = mapViewHasActiveUserGesture(mapView)
            if isUserInteracting {
                cancelDeferredCallbacks()
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            updateLoupeTransforms(on: mapView)
        }

        private func propagateSettledCamera(from mapView: MKMapView) {
            let region = mapView.region
            if let settledSig = regionSignature(region),
               cameraSync.recordMapSettledEcho(
                   signature: settledSig,
                   currentBindingSignature: cameraSignature(for: parent.position)
               ) {
                parent.position = .region(region)
            }
            let distance = max(1, mapView.camera.centerCoordinateDistance)
            let swiftUICamera = MapCamera(centerCoordinate: region.center, distance: distance)
            parent.onCameraSettled(swiftUICamera, region)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            isUserInteracting = false
            if hasPendingAnnotationSync {
                syncAnnotationsNow(on: mapView)
            } else {
                updateLoupeTransforms(on: mapView)
            }
            if isUpdatingFromSwiftUI {
                // MKMapView.setRegion(..., animated: false) invokes regionDidChangeAnimated synchronously
                // inside updateUIView. Defer SwiftUI state propagation to the next MainActor turn so we
                // never mutate @Binding/@State during a SwiftUI view update pass.
                deferredCameraTask?.cancel()
                deferredCameraTask = Task { @MainActor [weak self, weak mapView] in
                    guard let self, let mapView, self.mapView === mapView, !Task.isCancelled else { return }
                    guard !self.isUserInteracting else { return }
                    self.propagateSettledCamera(from: mapView)
                }
            } else {
                cancelDeferredCallbacks()
                propagateSettledCamera(from: mapView)
            }
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            updateLoupeTransforms(on: mapView)
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
            guard parent.isInteractive else {
                mapView.deselectAnnotation(annotation, animated: false)
                return
            }

            if let feature = annotation as? MKMapFeatureAnnotation {
                parent.onSelectFeatureAnnotation(feature)
                return
            }

            mapView.deselectAnnotation(annotation, animated: false)

            if let pinAnn = annotation as? LiveLoupeSinglePinAnnotation {
                SaveHaptics.select()
                parent.onSelectPin(pinAnn.descriptor.pin)
            } else if let groupAnn = annotation as? LiveLoupeGroupAnnotation {
                parent.onSelectGroup(groupAnn.descriptor.group)
            } else if let heatAnn = annotation as? LiveLoupeHeatZoneAnnotation {
                parent.onSelectHeatZone(heatAnn.descriptor.zone)
            } else if let trendAnn = annotation as? LiveLoupeTrendingSpotlightAnnotation {
                SaveHaptics.select()
                parent.onSelectPin(trendAnn.descriptor.spotlight.pin)
            }
        }

        func mapView(_ mapView: MKMapView, didDeselect annotation: any MKAnnotation) {
            guard !isUpdatingFromSwiftUI else { return }
            if annotation is MKMapFeatureAnnotation {
                parent.onDeselectFeatureAnnotation()
            }
        }

        private func mapViewHasActiveUserGesture(_ mapView: MKMapView) -> Bool {
            func hasActiveRecognizer(in view: UIView) -> Bool {
                for recognizer in view.gestureRecognizers ?? [] {
                    switch recognizer.state {
                    case .began, .changed, .ended:
                        return true
                    default:
                        continue
                    }
                }
                return false
            }
            if hasActiveRecognizer(in: mapView) { return true }
            for subview in mapView.subviews {
                if hasActiveRecognizer(in: subview) { return true }
                for nested in subview.subviews where hasActiveRecognizer(in: nested) {
                    return true
                }
            }
            return false
        }
    }
}
#endif
