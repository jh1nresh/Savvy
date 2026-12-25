import CoreLocation
import Foundation

/// Home's 3 km Near-you filter must not keep a first-fix forever after travel
/// or a resume. Callers still show the last known location while a refresh
/// is in flight.
enum SaveLocationFreshness {
    static let maxAge: TimeInterval = 5 * 60

    static func shouldRefresh(
        cached: CLLocation?,
        at now: Date = Date(),
        maxAge: TimeInterval = maxAge
    ) -> Bool {
        guard let cached else { return true }
        return now.timeIntervalSince(cached.timestamp) >= maxAge
    }
}

/// Explicit 2-step contextual upgrade outcome (`WhenInUse` -> `Always`).
/// Never requested on cold launch. Personal and friend reminders have separate opt-ins.
nonisolated enum SaveAlwaysAuthorizationStep: Equatable, Sendable {
    case ineligible
    case requestedWhenInUse
    case requestedAlways
    case alreadyAuthorizedAlways
    case denied

    static func resolve(
        status: CLAuthorizationStatus,
        savedPlacesCount: Int
    ) -> SaveAlwaysAuthorizationStep {
        guard SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: savedPlacesCount) else {
            return .ineligible
        }
        return afterOptIn(status: status)
    }

    static func afterOptIn(status: CLAuthorizationStatus) -> SaveAlwaysAuthorizationStep {
        switch status {
        case .notDetermined:
            return .requestedWhenInUse
        case .authorizedWhenInUse:
            return .requestedAlways
        case .authorizedAlways:
            return .alreadyAuthorizedAlways
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }
}

@MainActor
final class LocationService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = LocationService()

    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var currentLocation: CLLocation?

    private let manager = CLLocationManager()
    private let territoryGeocoder = CLGeocoder()
    private var territoryRequest = UUID()
    private var pendingContinuations: [CheckedContinuation<CLLocation?, Never>] = []
    private var pendingAlwaysUpgradeAfterWhenInUse = false

#if DEBUG
    /// Deterministic denied-state for UI tests — springboard permission
    /// alerts are too flaky to drive the spec P4 recovery path.
    private let simulatesDeniedAuthorization = ProcessInfo.processInfo.arguments
        .contains("--uitest-location-denied")
        || ProcessInfo.processInfo.environment["SAVE_SKIP_LOCATION_PROMPT"] == "1"
    /// Deterministic allowed-state with a Taipei fix so Home can show
    /// Near you without a springboard permission alert.
    private let simulatesTiantanFix = ProcessInfo.processInfo.arguments
        .contains("--uitest-location-tiantan")
    private let simulatesDaanFix = ProcessInfo.processInfo.arguments
        .contains("--uitest-location-daan")
    private let simulatesAllowedAuthorization = ProcessInfo.processInfo.arguments
        .contains("--uitest-location-allowed")
        || ProcessInfo.processInfo.arguments.contains("--uitest-location-tiantan")
        || ProcessInfo.processInfo.arguments.contains("--uitest-location-daan")
    /// `--uitest-location-allowed` simulated fix: Taipei 101. Not real GPS.
    private static let uiTestTaipei = CLLocation(latitude: 25.0330, longitude: 121.5654)
    /// Codex / spec §8 Tiantan face: 450 m / 800 m / 1.1 km from the three Eat rows.
    private static let uiTestTiantan = CLLocation(latitude: 39.882192, longitude: 116.4066)
    /// Home TPE-A simulated fix: Da'an Forest Park. Not real GPS.
    private static let uiTestDaan = CLLocation(latitude: 25.0296, longitude: 121.5347)
#else
    private let simulatesDeniedAuthorization = false
    private let simulatesAllowedAuthorization = false
#endif

    /// MapKit must never start real location updates on the strength of a simulated fix.
    static func effectiveMapAuthorization(
        status: CLAuthorizationStatus,
        simulatesDenied: Bool,
        simulatesAllowed: Bool
    ) -> CLAuthorizationStatus {
        if simulatesDenied || simulatesAllowed { return .denied }
        return status
    }

    var mapAuthorization: CLAuthorizationStatus {
        Self.effectiveMapAuthorization(
            status: authorizationStatus,
            simulatesDenied: simulatesDeniedAuthorization,
            simulatesAllowed: simulatesAllowedAuthorization
        )
    }

    /// Spec P4: a denied/restricted locate tap must surface a recovery
    /// affordance instead of failing silently.
    var isAuthorizationDenied: Bool {
        if simulatesDeniedAuthorization { return true }
        if simulatesAllowedAuthorization { return false }
        switch manager.authorizationStatus {
        case .denied, .restricted: return true
        default: return false
        }
    }

    override init() {
        if simulatesDeniedAuthorization {
            authorizationStatus = .denied
        } else if simulatesAllowedAuthorization {
            authorizationStatus = .authorizedWhenInUse
        } else {
            authorizationStatus = manager.authorizationStatus
        }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
#if DEBUG
        if simulatesAllowedAuthorization {
            if simulatesTiantanFix {
                currentLocation = Self.uiTestTiantan
            } else if simulatesDaanFix {
                currentLocation = Self.uiTestDaan
            } else {
                currentLocation = Self.uiTestTaipei
            }
        }
#endif
    }

    func requestCurrentLocation() async -> CLLocation? {
        await requestCurrentLocation(forceRefresh: false)
    }

    func requestCurrentLocation(forceRefresh: Bool) async -> CLLocation? {
        if simulatesDeniedAuthorization {
            return nil
        }
        if simulatesAllowedAuthorization {
            return currentLocation
        }
        if !forceRefresh,
           let currentLocation,
           !SaveLocationFreshness.shouldRefresh(cached: currentLocation) {
            return currentLocation
        }

        return await withCheckedContinuation { continuation in
            pendingContinuations.append(continuation)
            guard pendingContinuations.count == 1 else { return }
            startRequest()
        }
    }

    /// Explicit 2-step contextual upgrade (`WhenInUse` -> `Always`) for opt-in nearby reminders.
    /// Never called on cold launch; returns `.ineligible` until the user has >= 2 saved places.
    @discardableResult
    func requestAlwaysAuthorizationIfEligible(savedPlacesCount: Int) -> SaveAlwaysAuthorizationStep {
        guard SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: savedPlacesCount) else {
            pendingAlwaysUpgradeAfterWhenInUse = false
            return .ineligible
        }
        return requestAlwaysAfterOptIn()
    }

    /// Called only after an explicit opt-in, including the independent Friends switch.
    @discardableResult
    func requestAlwaysAfterOptIn() -> SaveAlwaysAuthorizationStep {
        if simulatesDeniedAuthorization {
            pendingAlwaysUpgradeAfterWhenInUse = false
            return .denied
        }
        if simulatesAllowedAuthorization {
            pendingAlwaysUpgradeAfterWhenInUse = false
            return .alreadyAuthorizedAlways
        }

        let step = SaveAlwaysAuthorizationStep.afterOptIn(status: manager.authorizationStatus)
        switch step {
        case .requestedWhenInUse:
            pendingAlwaysUpgradeAfterWhenInUse = true
            manager.requestWhenInUseAuthorization()
        case .requestedAlways:
            pendingAlwaysUpgradeAfterWhenInUse = false
            manager.requestAlwaysAuthorization()
        case .alreadyAuthorizedAlways, .denied, .ineligible:
            pendingAlwaysUpgradeAfterWhenInUse = false
        }
        return step
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if simulatesDeniedAuthorization || simulatesAllowedAuthorization { return }
        authorizationStatus = manager.authorizationStatus
        if authorizationStatus != .authorizedAlways && authorizationStatus != .authorizedWhenInUse {
            invalidateTerritory()
        }

        if pendingAlwaysUpgradeAfterWhenInUse {
            switch manager.authorizationStatus {
            case .authorizedWhenInUse:
                pendingAlwaysUpgradeAfterWhenInUse = false
                manager.requestAlwaysAuthorization()
            case .authorizedAlways, .denied, .restricted:
                pendingAlwaysUpgradeAfterWhenInUse = false
            case .notDetermined:
                break
            @unknown default:
                pendingAlwaysUpgradeAfterWhenInUse = false
            }
        }

        SaveNearbyWakeupManager.shared.handleLocationAuthorizationChanged(authorizationStatus)

        guard !pendingContinuations.isEmpty else { return }

        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finish(with: nil)
        case .notDetermined:
            break
        @unknown default:
            finish(with: nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(with: locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("LocationService: failed to resolve current location: \(error)")
        finish(with: nil)
    }

    private func startRequest() {
        invalidateTerritory()
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finish(with: nil)
        @unknown default:
            finish(with: nil)
        }
    }

    private func invalidateTerritory() {
        territoryRequest = UUID()
        territoryGeocoder.cancelGeocode()
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: nil)
    }

    private func refreshTerritory(from location: CLLocation) {
        invalidateTerritory()
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse,
              location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 10_000,
              abs(location.timestamp.timeIntervalSinceNow) < GoogleMapsPlatformAvailability.maxAge else { return }
        let request = territoryRequest
        territoryGeocoder.reverseGeocodeLocation(location) { [weak self] placemarks, error in
            Task { @MainActor [weak self] in
                guard let self, self.territoryRequest == request,
                      self.manager.authorizationStatus == .authorizedAlways || self.manager.authorizationStatus == .authorizedWhenInUse else { return }
                GoogleMapsPlatformAvailability.updateTerritory(
                    regionCode: error == nil ? placemarks?.first?.isoCountryCode : nil,
                    observedAt: location.timestamp
                )
            }
        }
    }

    private func finish(with location: CLLocation?) {
        if let location {
            currentLocation = location
            refreshTerritory(from: location)
        } else {
            invalidateTerritory()
        }
        let waiters = pendingContinuations
        pendingContinuations = []
        let result = location ?? currentLocation
        waiters.forEach { $0.resume(returning: result) }
    }
}
