import Foundation

enum ClipPreviewFixtures {
    static func requestedScreen() -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--uitest-clip-screen"),
           arguments.indices.contains(index + 1) {
            return arguments[index + 1]
        }
        return nil
    }

    static func samplePlace() -> SharedPlaceData {
        SharedPlaceData(
            id: "quarter-sheets-pizza-club",
            name: "Quarter Sheets Pizza Club",
            address: "1305 Portia St, Los Angeles, CA 90026",
            lat: 34.0779,
            lng: -118.2543,
            category: "Food",
            rating: 4.6,
            reviewCount: 412,
            priceRange: nil,
            hours: nil,
            sourceLabel: "Savvy",
            sourceURL: "https://maps.apple.com/",
            photoURLs: [],
            note: "Save this for a slow dinner night"
        )
    }

    static func sampleList() -> SharedListData {
        SharedListData(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID(),
            title: "Tokyo cafes",
            note: nil,
            ownerDisplayName: "Mina",
            viewerRole: "viewer",
            items: [
                listItem(id: "1", source: "savedPlace", title: "Onibus Coffee", subtitle: "Nakameguro", category: "Cafe", lat: 35.644, lng: 139.699),
                listItem(id: "2", source: "savedPlace", title: "Katsu Midori", subtitle: "Shinjuku", category: "Food", lat: 35.690, lng: 139.700),
                listItem(id: "3", source: "mapCandidate", title: "Senso-ji", subtitle: "Asakusa", category: "Attraction", lat: 35.715, lng: 139.797),
                listItem(id: "4", source: "savedPlace", title: "Blue Bottle", subtitle: "Kiyosumi", category: "Cafe", lat: 35.682, lng: 139.798),
                listItem(id: "5", source: "savedPlace", title: "Tsukiji Outer Market", subtitle: "Tsukiji", category: "Food", lat: 35.665, lng: 139.770),
            ],
            createdAt: Date(timeIntervalSince1970: 812_505_600),
            updatedAt: Date(timeIntervalSince1970: 812_505_600)
        )
    }

#if DEBUG
    /// Bundled real-photo preview assets used strictly by DEBUG fixture screens
    /// (`place-photo`, `list-photo`, `place-photo-pending`) without weakening `ClipOwnedPhotoPolicy`.
    static func debugPhotoAssetName(for screen: String?, pageIndex: Int) -> String? {
        switch screen {
        case "place-photo", "place-photo-pending":
            return "ClipHeroCafe"
        case "list-photo":
            let assets = ["ClipHeroCafe", "ClipHeroBreakfast", "ClipHeroMuseum", "ClipHeroNightMarket", "ClipHeroCafe"]
            guard !assets.isEmpty else { return nil }
            let safeIndex = ((pageIndex % assets.count) + assets.count) % assets.count
            return assets[safeIndex]
        default:
            return nil
        }
    }

    /// Close-together Nakameguro / Daikanyama neighborhood stops (~300m–400m apart)
    /// to showcase numbered photo pins + dashed walking route on the muted MapKit stage.
    static func samplePhotoList() -> SharedListData {
        SharedListData(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333") ?? UUID(),
            title: "中目黑週末散步",
            note: nil,
            ownerDisplayName: "Mina",
            viewerRole: "viewer",
            items: [
                listItem(
                    id: "1",
                    source: "savedPlace",
                    title: "Onibus Coffee",
                    subtitle: "Nakameguro",
                    category: "Cafe",
                    lat: 35.6442,
                    lng: 139.6987,
                    note: "二樓靠窗可以看電車經過",
                    overlapCount: 2,
                    isOverlapping: true,
                    voteCount: 4
                ),
                listItem(
                    id: "2",
                    source: "savedPlace",
                    title: "I'm donut ?",
                    subtitle: "Nakameguro",
                    category: "Food",
                    lat: 35.6459,
                    lng: 139.7016,
                    note: "生甜甜圈趁熱吃最好吃",
                    overlapCount: 1,
                    isOverlapping: false,
                    voteCount: 2
                ),
                listItem(
                    id: "3",
                    source: "mapCandidate",
                    title: "Daikanyama T-Site",
                    subtitle: "Daikanyama",
                    category: "Attraction",
                    lat: 35.6486,
                    lng: 139.6997,
                    note: "下午順路逛設計書店"
                ),
                listItem(
                    id: "4",
                    source: "savedPlace",
                    title: "Nakameguro Taproom",
                    subtitle: "Nakameguro",
                    category: "Food",
                    lat: 35.6466,
                    lng: 139.6962,
                    note: "晚上沿目黑川散步收尾"
                ),
            ],
            createdAt: Date(timeIntervalSince1970: 812_505_600),
            updatedAt: Date(timeIntervalSince1970: 812_505_600)
        )
    }
#endif

    private static func listItem(
        id: String,
        source: String,
        title: String,
        subtitle: String,
        category: String,
        lat: Double,
        lng: Double,
        note: String? = nil,
        overlapCount: Int = 1,
        isOverlapping: Bool = false,
        voteCount: Int = 0
    ) -> SharedListItem {
        SharedListItem(
            id: UUID(uuidString: "11111111-1111-1111-1111-11111111111\(id)") ?? UUID(),
            source: source,
            sourceID: "place\(id)",
            title: title,
            subtitle: subtitle,
            latitude: lat,
            longitude: lng,
            category: category,
            rating: nil,
            reviewCount: nil,
            sourceURL: nil,
            photoURLs: [],
            note: note,
            addedByDisplayName: "Mina",
            addedAt: Date(timeIntervalSince1970: 812_505_600),
            coordinateSystem: nil,
            locationProvider: nil,
            providerMapUrl: nil,
            overlapCount: overlapCount,
            isOverlapping: isOverlapping,
            voteCount: voteCount
        )
    }
}
