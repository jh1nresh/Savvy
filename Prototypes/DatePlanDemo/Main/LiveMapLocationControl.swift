#if SAVVY_MAIN_APP
import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// Explicit, one-shot camera focus. A coordinate is never saved or shared here.
@MainActor
struct LiveMapLocationControl: View {
    @Binding private var position: MapCameraPosition
    let ownerSubject: String
    let sessionGeneration: Int
    @ObservedObject private var auth = PrivyAuthService.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguageSettings) private var language
    @State private var requestTask: Task<Void, Never>?
    @State private var requestID = UUID()
    @State private var isLoading = false
    @State private var isCenteredOnUser = false
    @State private var lastCenteredCoordinate: CLLocationCoordinate2D?
    @State private var failure: LocationFailure?
    @State private var activityPhase: ScenePhase = .inactive
    @State private var pendingResult: PendingResult?

    init(position: Binding<MapCameraPosition>, ownerSubject: String, sessionGeneration: Int) {
        _position = position
        self.ownerSubject = ownerSubject
        self.sessionGeneration = sessionGeneration
    }

    var body: some View {
        Button(action: locate) {
            Group {
                if isLoading {
                    ProgressView().tint(isCenteredOnUser ? Color.white : EditsPalette.ink)
                } else {
                    Image(systemName: isCenteredOnUser ? "location.fill" : "location")
                        .font(.system(size: 16, weight: isCenteredOnUser ? .bold : .semibold))
                }
            }
            .foregroundStyle(isCenteredOnUser ? Color.white : EditsPalette.ink)
            .frame(width: 44, height: 44)
            .background(isCenteredOnUser ? EditsPalette.ink : Color.white.opacity(0.94), in: Circle())
            .overlay(Circle().stroke(isCenteredOnUser ? Color.white.opacity(0.22) : Color.black.opacity(0.06), lineWidth: 0.75))
            .contentShape(Circle())
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
        .savvyPressFeedback()
        .disabled(isLoading || scenePhase != .active || !sessionIsCurrent)
        .accessibilityLabel(isLoading
            ? language.localized(
                english: "Finding your location",
                traditionalChinese: "正在定位",
                simplifiedChinese: "正在定位",
                japanese: "現在地を取得中",
                korean: "현재 위치 찾는 중"
            )
            : language.localized(
                english: "Show my location",
                traditionalChinese: "顯示我的位置",
                simplifiedChinese: "显示我的位置",
                japanese: "現在地を表示",
                korean: "내 위치 보기"
            ))
        .accessibilityHint(language.localized(
            english: "Centers the map on you. For weather, MET Norway receives the approximate map area.",
            traditionalChinese: "將地圖移到你的位置。天氣預報會使用目前地圖的大致區域，由 MET Norway 提供。",
            simplifiedChinese: "将地图移动到你的位置。天气预报会使用当前地图的大致区域，由 MET Norway 提供。",
            japanese: "現在地を地図の中央に表示します。天気予報のため、おおよその地図エリアが MET Norway に送信されます。",
            korean: "내 위치를 중심으로 지도를 이동합니다. 날씨 정보를 위해 대략적인 지도 영역이 MET Norway로 전달됩니다."
        ))
        .accessibilityIdentifier("live.map.locate")
        .sheet(isPresented: Binding(
            get: { failure == .permission },
            set: { if !$0, failure == .permission { failure = nil } }
        )) {
            Self.permissionSheet(language: language, openSettings: {
                guard failure == .permission else { return }
                failure = nil
                guard sessionIsCurrent, scenePhase == .active,
                      let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            }, cancel: { failure = nil })
        }
        .alert(LocationFailure.unavailable.title(language: language), isPresented: Binding(
            get: { failure == .unavailable },
            set: { if !$0, failure == .unavailable { failure = nil } }
        )) {
            Button(language.localized(
                english: "Retry", traditionalChinese: "重試", simplifiedChinese: "重试",
                japanese: "再試行", korean: "다시 시도"
            ), action: locate)
            Button(Self.cancelTitle(language), role: .cancel) {}
        } message: {
            Text(LocationFailure.unavailable.message(language: language))
        }
        .onAppear { activityPhase = scenePhase }
        .onDisappear(perform: cancelRequest)
        .onChange(of: scenePhase) { _, phase in
            activityPhase = phase
            switch phase {
            case .background:
                cancelRequest()
            case .active:
                if let pendingResult { apply(pendingResult) }
            case .inactive:
                // The system permission prompt is transiently inactive. Preserve
                // the explicit request, but never move the camera in this phase.
                break
            @unknown default:
                cancelRequest()
            }
        }
        .onChange(of: auth.authState) { _, _ in
            if !sessionIsCurrent { cancelRequest() }
        }
        .onChange(of: auth.sessionGeneration) { _, _ in
            if !sessionIsCurrent { cancelRequest() }
        }
        .onChange(of: ownerSubject) { _, _ in cancelRequest() }
        .onChange(of: sessionGeneration) { _, _ in cancelRequest() }
        .onChange(of: position) { _, next in
            guard isCenteredOnUser else { return }
            guard let centered = lastCenteredCoordinate,
                  let region = next.region,
                  abs(region.center.latitude - centered.latitude) < 0.0008,
                  abs(region.center.longitude - centered.longitude) < 0.0008 else {
                isCenteredOnUser = false
                return
            }
        }
    }

    private static func cancelTitle(_ language: AppLanguageSettings) -> String {
        language.localized(english: "Cancel", traditionalChinese: "取消", simplifiedChinese: "取消",
                           japanese: "キャンセル", korean: "취소")
    }

    static func permissionSheet(
        language: AppLanguageSettings, openSettings: @escaping () -> Void, cancel: @escaping () -> Void
    ) -> some View {
        SavvyPermissionSheet(
            title: LocationFailure.permission.title(language: language),
            message: LocationFailure.permission.message(language: language),
            primary: .init(title: language.localized(
                english: "Open Settings", traditionalChinese: "開啟設定", simplifiedChinese: "打开设置",
                japanese: "設定を開く", korean: "설정 열기"
            ), id: "location.permission.settings", perform: openSettings),
            secondary: .init(title: cancelTitle(language), id: "location.permission.cancel", perform: cancel)
        )
    }

    private var sessionIsCurrent: Bool {
        guard case .authenticated(let owner) = auth.authState else { return false }
        return owner == ownerSubject && auth.currentUserId == ownerSubject
            && auth.sessionGeneration == sessionGeneration
    }

    private func locate() {
        guard sessionIsCurrent, scenePhase == .active, !isLoading else { return }
        SaveHaptics.tap()
        cancelRequest()
        let service = LocationService.shared
        guard !service.isAuthorizationDenied else {
            SaveHaptics.warning()
            failure = .permission
            return
        }
        let ticket = UUID()
        requestID = ticket
        let requestedAt = Date()
        isLoading = true
        requestTask = Task { @MainActor in
            // State-backed phase stays current inside this suspended task; a
            // captured Environment value can belong to an earlier view update.
            defer {
                if requestID == ticket {
                    requestTask = nil
                    isLoading = false
                }
            }
            guard !Task.isCancelled, requestID == ticket,
                  sessionIsCurrent, activityPhase != .background else { return }
            let location = await service.requestCurrentLocation(forceRefresh: true)
            // The shared service's continuation can outlive caller cancellation.
            // A late fix may update its cache, but cannot move this view's camera.
            guard !Task.isCancelled, requestID == ticket,
                  sessionIsCurrent, activityPhase != .background else { return }
            let result: LocationResult
            if service.isAuthorizationDenied {
                result = .failure(.permission)
            } else if let location, isUsable(location, requestedAt: requestedAt) {
                result = .location(location, requestedAt: requestedAt)
            } else {
                result = .failure(.unavailable)
            }
            let pending = PendingResult(ticket: ticket, owner: ownerSubject,
                                        generation: sessionGeneration, result: result)
            if activityPhase == .active {
                apply(pending)
            } else if activityPhase == .inactive {
                pendingResult = pending
            }
        }
    }

    private func apply(_ pending: PendingResult) {
        guard pending.ticket == requestID, pending.owner == ownerSubject,
              pending.generation == sessionGeneration, sessionIsCurrent,
              activityPhase == .active else { return }
        pendingResult = nil
        switch pending.result {
        case .failure(let result):
            isCenteredOnUser = false
            SaveHaptics.warning()
            failure = result
        case .location(let location, let requestedAt):
            guard !LocationService.shared.isAuthorizationDenied else {
                isCenteredOnUser = false
                SaveHaptics.warning()
                failure = .permission
                return
            }
            guard isUsable(location, requestedAt: requestedAt) else {
                isCenteredOnUser = false
                SaveHaptics.warning()
                failure = .unavailable
                return
            }
            lastCenteredCoordinate = location.coordinate
            isCenteredOnUser = true
            SaveHaptics.select()
            position = .region(MKCoordinateRegion(
                center: location.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
            ))
        }
    }

    private func isUsable(_ location: CLLocation, requestedAt: Date) -> Bool {
        // A failed shared request can return an old cache. A queued fix must
        // also remain fresh when the app becomes active, rather than on receipt
        // alone. No second location request is made to consume this result.
        CLLocationCoordinate2DIsValid(location.coordinate)
            && location.coordinate.latitude.isFinite && location.coordinate.longitude.isFinite
            && location.horizontalAccuracy.isFinite && location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= 10_000
            && location.timestamp >= requestedAt.addingTimeInterval(-5)
            && location.timestamp.timeIntervalSinceNow >= -SaveLocationFreshness.maxAge
            && location.timestamp.timeIntervalSinceNow <= 5
    }

    private func cancelRequest() {
        requestID = UUID()
        requestTask?.cancel()
        requestTask = nil
        isLoading = false
        isCenteredOnUser = false
        lastCenteredCoordinate = nil
        failure = nil
        pendingResult = nil
    }

    private struct PendingResult {
        let ticket: UUID
        let owner: String
        let generation: Int
        let result: LocationResult
    }

    private enum LocationResult {
        case location(CLLocation, requestedAt: Date)
        case failure(LocationFailure)
    }

    private enum LocationFailure {
        case permission, unavailable

        func title(language: AppLanguageSettings) -> String {
            switch self {
            case .permission:
                return language.localized(
                    english: "Location access is off",
                    traditionalChinese: "定位權限未開啟",
                    simplifiedChinese: "定位权限未开启",
                    japanese: "位置情報がオフです",
                    korean: "위치 권한이 꺼져 있어요"
                )
            case .unavailable:
                return language.localized(
                    english: "Couldn't get your location",
                    traditionalChinese: "無法取得目前位置",
                    simplifiedChinese: "无法获取当前位置",
                    japanese: "現在地を取得できませんでした",
                    korean: "현재 위치를 가져오지 못했어요"
                )
            }
        }

        func message(language: AppLanguageSettings) -> String {
            switch self {
            case .permission:
                return language.localized(
                    english: "Allow Savvy to use your location in Settings. If access is restricted by device management, contact your administrator. You can still browse the map manually.",
                    traditionalChinese: "請在設定中允許 Savvy 使用定位。若權限受裝置管理限制，請聯絡管理者；仍可手動瀏覽地圖。",
                    simplifiedChinese: "请在设置中允许 Savvy 使用定位。若权限受设备管理限制，请联系管理员；你仍可手动浏览地图。",
                    japanese: "設定で Savvy の位置情報利用を許可してください。デバイス管理で制限されている場合は管理者にお問い合わせください。手動でのマップ閲覧は引き続き可能です。",
                    korean: "설정에서 Savvy의 위치 접근을 허용해 주세요. 기기 관리로 제한된 경우 관리자에게 문의하세요. 지도는 수동으로 계속 둘러볼 수 있습니다."
                )
            case .unavailable:
                return language.localized(
                    english: "No valid, recent location was received. The map hasn't moved. Please try again shortly.",
                    traditionalChinese: "尚未取得有效的新位置，地圖保持原位。請稍後重試。",
                    simplifiedChinese: "未获取到有效的新位置，地图保持原位。请稍后重试。",
                    japanese: "有効な最新の位置情報を取得できなかったため、地図は移動していません。しばらくしてからもう一度お試しください。",
                    korean: "유효한 최근 위치 정보를 받지 못해 지도가 이동하지 않았습니다. 잠시 후 다시 시도해 주세요."
                )
            }
        }
    }
}
#endif
