import CoreLocation
import XCTest
@testable import SAVE

/// Structured opening-hours parsing plus the itinerary hours annotation pass.
@MainActor
final class TripHoursAnnotatorTests: XCTestCase {

    // MARK: - Period parsing

    func testParsesGooglePeriodsIncludingOvernightSpans() {
        let periods = SavePlaceOpeningPeriod.periods(fromGooglePeriods: [
            ["open": ["day": 1, "time": "0900"], "close": ["day": 1, "time": "2100"]],
            ["open": ["day": 5, "time": "2000"], "close": ["day": 6, "time": "0200"]],
        ])

        XCTAssertEqual(periods?.count, 2)
        XCTAssertEqual(periods?[0], SavePlaceOpeningPeriod(day: 1, openMinutes: 540, closeMinutes: 1260))
        // Friday 8 PM → Saturday 2 AM crosses midnight.
        XCTAssertEqual(periods?[1], SavePlaceOpeningPeriod(day: 5, openMinutes: 1200, closeMinutes: 1560))
    }

    func testParsesAlwaysOpenAsSevenDaySpan() {
        let periods = SavePlaceOpeningPeriod.periods(fromGooglePeriods: [
            ["open": ["day": 0, "time": "0000"]],
        ])

        let hours = SavePlaceOpeningHours(periods: periods ?? [])
        XCTAssertTrue(hours.isAlwaysOpen)
        XCTAssertTrue(hours.isOpen(day: 3, atMinutes: 90))
        XCTAssertEqual(hours.weekdaysClosed(atMinutes: 60), [])
    }

    func testRejectsMalformedPeriods() {
        XCTAssertNil(SavePlaceOpeningPeriod.periods(fromGooglePeriods: []))
        XCTAssertNil(SavePlaceOpeningPeriod.periods(fromGooglePeriods: [
            ["open": ["day": 9, "time": "0900"]],
            ["open": ["day": 1, "time": "9am"]],
        ]))
    }

    func testOpenAndClosedEvaluationAcrossWeekdays() {
        // Open 11:00–15:00 every day except Monday (day 1).
        let hours = SavePlaceOpeningHours(periods: (0...6).compactMap { day in
            day == 1 ? nil : SavePlaceOpeningPeriod(day: day, openMinutes: 660, closeMinutes: 900)
        })

        XCTAssertTrue(hours.isOpen(day: 0, atMinutes: 750))
        XCTAssertFalse(hours.isOpen(day: 1, atMinutes: 750))
        XCTAssertEqual(hours.weekdaysClosed(atMinutes: 750), [1])
        XCTAssertEqual(hours.weekdaysClosed(atMinutes: 60).count, 7)
    }

    func testOvernightSpanCoversEarlyMorningOfNextDay() {
        // Saturday 8 PM – Sunday 2 AM.
        let hours = SavePlaceOpeningHours(periods: [
            SavePlaceOpeningPeriod(day: 6, openMinutes: 1200, closeMinutes: 1560),
        ])

        XCTAssertTrue(hours.isOpen(day: 6, atMinutes: 1260))
        XCTAssertTrue(hours.isOpen(day: 0, atMinutes: 60), "1 AM Sunday is inside Saturday's span")
        XCTAssertFalse(hours.isOpen(day: 0, atMinutes: 180))
    }

    func testOpeningHoursBoundaryCasesMidnight24hClosedAndOutOfRange() {
        // Same-day rollover encoding (close <= open) maps to next day.
        let sameDayRollover = SavePlaceOpeningPeriod.periods(fromGooglePeriods: [
            ["open": ["day": 2, "time": "1800"], "close": ["day": 2, "time": "0000"]],
        ])
        XCTAssertEqual(sameDayRollover, [SavePlaceOpeningPeriod(day: 2, openMinutes: 1080, closeMinutes: 1440)])

        // Exact open/close boundaries & Sunday midnight rollover (Sat 22:00 -> Sun 02:30).
        let hours = SavePlaceOpeningHours(periods: [
            SavePlaceOpeningPeriod(day: 6, openMinutes: 22 * 60, closeMinutes: 24 * 60 + 150),
        ])
        XCTAssertFalse(hours.isOpen(day: 6, atMinutes: 22 * 60 - 1))
        XCTAssertTrue(hours.isOpen(day: 6, atMinutes: 22 * 60))
        XCTAssertTrue(hours.isOpen(day: 0, atMinutes: 0), "Midnight exact rollover must be open")
        XCTAssertTrue(hours.isOpen(day: 0, atMinutes: 149))
        XCTAssertFalse(hours.isOpen(day: 0, atMinutes: 150), "Exact close minute must be closed")
        XCTAssertFalse(hours.isOpen(day: 1, atMinutes: 720), "Closed weekday must return false")
        XCTAssertFalse(hours.isOpen(day: -1, atMinutes: 720), "Out-of-range day must return false")
        XCTAssertFalse(hours.isOpen(day: 7, atMinutes: 720), "Out-of-range day must return false")
        XCTAssertFalse(hours.isOpen(day: 6, atMinutes: -1), "Out-of-range minute must return false")
        XCTAssertFalse(hours.isOpen(day: 6, atMinutes: 1440), "Out-of-range minute must return false")
    }

    func testOpeningHoursTimezoneBoundariesAndNextClosingLabel() throws {
        // Open daily 11:00–22:00 local time.
        let periods = (0...6).map { SavePlaceOpeningPeriod(day: $0, openMinutes: 11 * 60, closeMinutes: 22 * 60) }
        var place = makePlace("Taipei Ramen")
        place.openingPeriods = periods

        // 2026-06-03T06:30:00Z -> 14:30 in Asia/Taipei (open), 23:30 prev day in America/Los_Angeles (closed).
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-06-03T06:30:00Z"))
        var taipeiCal = Calendar(identifier: .gregorian)
        taipeiCal.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Taipei"))
        var laCal = Calendar(identifier: .gregorian)
        laCal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))

        XCTAssertEqual(place.isOpenNow(at: instant, calendar: taipeiCal), true)
        XCTAssertEqual(place.nextClosingLabel(at: instant, calendar: taipeiCal, language: .english), "Closes 22:00")
        XCTAssertEqual(place.nextClosingLabel(at: instant, calendar: taipeiCal, language: .traditionalChinese), "營業至 22:00")
        XCTAssertEqual(place.isOpenNow(at: instant, calendar: laCal), false)
        XCTAssertNil(place.nextClosingLabel(at: instant, calendar: laCal, language: .english))

        // 24/7 venue reports open always + 24h closing label.
        var allDay = makePlace("24h Diner")
        allDay.openingPeriods = [SavePlaceOpeningPeriod(day: 0, openMinutes: 0, closeMinutes: 24 * 60 * 7)]
        XCTAssertEqual(allDay.isOpenNow(at: instant, calendar: laCal), true)
        XCTAssertEqual(allDay.nextClosingLabel(at: instant, calendar: laCal, language: .english), "Open 24 hours")
        XCTAssertEqual(allDay.nextClosingLabel(at: instant, calendar: laCal, language: .traditionalChinese), "24 小時營業")

        // Unknown hours (no periods) returns nil.
        let unknown = makePlace("No Hours Yet")
        XCTAssertNil(unknown.isOpenNow(at: instant, calendar: taipeiCal))
        XCTAssertNil(unknown.nextClosingLabel(at: instant, calendar: taipeiCal))
    }

    func testOpeningHoursExhaustiveWeekPropertyAndClosingConsistency() throws {
        // Mon–Thu 11:30–14:30 & 17:30–21:30, Fri–Sat 18:00–02:00 next day, Sun closed.
        let periods = [1, 2, 3, 4].flatMap { day in
            [
                SavePlaceOpeningPeriod(day: day, openMinutes: 11 * 60 + 30, closeMinutes: 14 * 60 + 30),
                SavePlaceOpeningPeriod(day: day, openMinutes: 17 * 60 + 30, closeMinutes: 21 * 60 + 30),
            ]
        } + [
            SavePlaceOpeningPeriod(day: 5, openMinutes: 18 * 60, closeMinutes: 26 * 60),
            SavePlaceOpeningPeriod(day: 6, openMinutes: 18 * 60, closeMinutes: 26 * 60),
        ]
        let hours = SavePlaceOpeningHours(periods: periods)
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        // 2026-06-07 is Sunday 00:00 UTC.
        let sundayMidnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-06-07T00:00:00Z"))

        let start = CFAbsoluteTimeGetCurrent()
        var openMinutesTotal = 0
        for offsetMinute in 0..<(7 * 1440) {
            let date = sundayMidnight.addingTimeInterval(TimeInterval(offsetMinute * 60))
            let day = offsetMinute / 1440
            let minute = offsetMinute % 1440
            let openByInts = hours.isOpen(day: day, atMinutes: minute)
            let openByDate = hours.isOpen(at: date, calendar: utcCal)
            XCTAssertEqual(openByInts, openByDate, "Date and (day, minute) evaluation diverged at offset \(offsetMinute)")
            let closing = hours.nextClosingTime(at: date, calendar: utcCal)
            XCTAssertEqual(openByDate, closing != nil, "nextClosingTime must exist iff open at offset \(offsetMinute)")
            if openByInts { openMinutesTotal += 1 }
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        // 4 weekdays * 420m (1680) + 2 weekend nights * 480m (960) = 2640 open minutes.
        XCTAssertEqual(openMinutesTotal, 2640)
        XCTAssertLessThan(elapsedMs, 2000.0, "10,080 evaluations took \(elapsedMs)ms")
    }

    func testGoogleTripHoursServiceReusesPersistedOpeningPeriodsWithoutNetwork() async {
        let now = Date(timeIntervalSince1970: 1_765_500_000)
        var place = makePlace("Cached Hours Ramen")
        place.openingPeriods = [SavePlaceOpeningPeriod(day: 1, openMinutes: 660, closeMinutes: 1260)]
        place.hoursRefreshedAt = now.addingTimeInterval(-3 * 86_400)
        let failingService = CountingFailGooglePlacesService()
        let service = GoogleTripHoursService(placesService: failingService, now: { now })

        let resolved = await service.openingHours(for: place)
        XCTAssertEqual(resolved?.periods, place.openingPeriods)
        XCTAssertEqual(failingService.detailCalls, 0, "Fresh persisted openingPeriods must avoid Google Places API calls")
    }

    func testGoogleTripHoursServiceRefreshesExpiredHoursAndFallsBackOffline() async {
        let now = Date(timeIntervalSince1970: 1_765_500_000)
        let stalePeriods = [SavePlaceOpeningPeriod(day: 1, openMinutes: 660, closeMinutes: 1260)]
        let freshPeriods = [SavePlaceOpeningPeriod(day: 1, openMinutes: 600, closeMinutes: 1320)]
        var place = makePlace("Expired Hours Ramen")
        place.openingPeriods = stalePeriods
        place.hoursRefreshedAt = now.addingTimeInterval(-45 * 86_400)
        place.businessPhotoUrls = (0..<5).map { "https://example.com/photo-\($0).jpg" }
        place.googleRating = 4.5
        place.priceRange = "$$"
        place.openingHours = "11:00 AM – 9:00 PM"

        XCTAssertTrue(
            PlaceBusinessEnricher.needsEnrichment(place, now: now),
            "Expired persisted openingPeriods must trigger enrichment refresh"
        )

        let liveStub = CountingSuccessGooglePlacesService(periods: freshPeriods)
        let onlineService = GoogleTripHoursService(placesService: liveStub, now: { now })
        let refreshed = await onlineService.openingHours(for: place)
        XCTAssertEqual(liveStub.detailCalls, 1)
        XCTAssertEqual(refreshed?.periods, freshPeriods)

        let offlineStub = CountingFailGooglePlacesService()
        let offlineService = GoogleTripHoursService(placesService: offlineStub, now: { now })
        let fallback = await offlineService.openingHours(for: place)
        XCTAssertEqual(offlineStub.detailCalls, 1)
        XCTAssertEqual(fallback?.periods, stalePeriods, "Offline refresh failure must fall back to persisted openingPeriods")
    }

    // MARK: - Annotation

    func testAnnotationClearsHoursRiskWhenOpenEveryDay() async {
        let place = makePlace("Ramen Bar")
        let response = itineraryResponse(stops: [
            confirmedStop(for: place, time: "12:30 PM"),
        ])
        let annotator = TripHoursAnnotator(hoursProvider: StubHoursProvider(hours: [
            place.id.uuidString: openDaily(from: 660, to: 900),
        ]))

        let annotated = await annotator.annotated(response, places: [place], outputLanguage: .english)

        let stop = annotated.itineraryDays.first?.stops.first
        XCTAssertEqual(stop?.risks.contains(.hoursUnknown), false)
        XCTAssertEqual(stop?.risks.contains(.bookingUnknown), true, "Other risks stay")
        XCTAssertEqual(
            annotated.itineraryDays.first?.health?.warnings.contains { $0.type == .hoursUnknown },
            false
        )
        XCTAssertEqual(annotated.tripHealth?.warnings.contains { $0.type == .hoursUnknown }, false)
    }

    func testAnnotationAddsHoursGapWhenClosedOnSomeWeekday() async {
        let place = makePlace("Closed Mondays Cafe")
        let response = itineraryResponse(stops: [
            confirmedStop(for: place, time: "12:30 PM"),
        ])
        // Open 11:00–15:00 except day 1.
        let annotator = TripHoursAnnotator(hoursProvider: StubHoursProvider(hours: [
            place.id.uuidString: SavePlaceOpeningHours(periods: (0...6).compactMap { day in
                day == 1 ? nil : SavePlaceOpeningPeriod(day: day, openMinutes: 660, closeMinutes: 900)
            }),
        ]))

        let annotated = await annotator.annotated(response, places: [place], outputLanguage: .english)

        let stop = annotated.itineraryDays.first?.stops.first
        XCTAssertEqual(stop?.risks.contains(.hoursUnknown), true, "Closed-some-days stays unverified")
        let gap = annotated.itineraryDays.first?.health?.gaps.first { $0.type == .needsHoursCheck }
        XCTAssertNotNil(gap)
        XCTAssertTrue(gap?.message.contains("Closed Mondays Cafe") ?? false)
        XCTAssertEqual(annotated.tripHealth?.gaps.contains { $0.type == .needsHoursCheck }, true)
    }

    func testAnnotationLeavesUnknownHoursUntouched() async {
        let place = makePlace("Mystery Bar")
        let response = itineraryResponse(stops: [
            confirmedStop(for: place, time: "8:30 PM"),
        ])
        let annotator = TripHoursAnnotator(hoursProvider: StubHoursProvider(hours: [:]))

        let annotated = await annotator.annotated(response, places: [place], outputLanguage: .english)

        XCTAssertEqual(annotated, response, "No hours data → response unchanged")
    }

    func testAnnotationSkipsExternalSuggestionsAndUnparseableTimes() async {
        let place = makePlace("Ramen Bar")
        var external = confirmedStop(for: place, time: "12:30 PM")
        external.placeState = .externalSuggestion
        let noTime = ItineraryStop(
            id: UUID(),
            placeId: place.id.uuidString,
            placeState: .confirmedMapStamp,
            placeName: place.name,
            time: "sometime",
            duration: 60,
            note: nil,
            risks: [.hoursUnknown]
        )
        let response = itineraryResponse(stops: [external, noTime])
        let annotator = TripHoursAnnotator(hoursProvider: StubHoursProvider(hours: [
            place.id.uuidString: openDaily(from: 0, to: 1440),
        ]))

        let annotated = await annotator.annotated(response, places: [place], outputLanguage: .english)

        XCTAssertEqual(annotated, response, "Nothing checkable → response unchanged")
    }

    func testAnnotationSurvivesSlowProviderViaTimeout() async {
        let place = makePlace("Slow Cafe")
        let response = itineraryResponse(stops: [
            confirmedStop(for: place, time: "9:00 AM"),
        ])
        var annotator = TripHoursAnnotator(hoursProvider: NeverRespondingHoursProvider())
        annotator.fetchTimeoutNanoseconds = 50_000_000

        let annotated = await annotator.annotated(response, places: [place], outputLanguage: .english)

        XCTAssertEqual(annotated, response)
    }

    // MARK: - Fixtures

    private func openDaily(from open: Int, to close: Int) -> SavePlaceOpeningHours {
        SavePlaceOpeningHours(periods: (0...6).map {
            SavePlaceOpeningPeriod(day: $0, openMinutes: open, closeMinutes: close)
        })
    }

    private func itineraryResponse(stops: [ItineraryStop]) -> SaveAIResponse {
        let day = ItineraryDay(
            dayNumber: 1,
            label: "Day 1",
            stops: stops,
            health: TripHealth.scored(
                strengths: ["Drafted from confirmed Map Stamps"],
                warnings: [TripWarning(
                    id: "day-1-hours-unknown",
                    type: .hoursUnknown,
                    severity: .low,
                    message: "Opening hours are not verified for every stop.",
                    dayId: "day-1",
                    affectedBlockIds: stops.map(\.id.uuidString)
                )],
                gaps: []
            )
        )
        return SaveAIResponse(
            componentType: .tripItinerary,
            title: "Test Plan",
            placeIds: stops.compactMap(\.placeId),
            navigationPlaceId: nil,
            transportMode: .walking,
            itineraryDays: [day],
            tripHealth: TripHealth.aggregating([day], strengths: ["Drafted from confirmed Map Stamps"]),
            messageText: nil,
            mapAction: nil,
            aiMessage: nil
        )
    }

    private func confirmedStop(for place: Place, time: String) -> ItineraryStop {
        ItineraryStop(
            id: UUID(),
            placeId: place.id.uuidString,
            placeState: .confirmedMapStamp,
            placeName: place.name,
            time: time,
            duration: 60,
            note: nil,
            risks: [.hoursUnknown, .bookingUnknown]
        )
    }

    private func makePlace(_ name: String) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: "Tokyo, Japan",
            latitude: 35.68,
            longitude: 139.76,
            googlePlaceId: "google-\(name)",
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
    }
}

// MARK: - Fakes

private struct StubHoursProvider: TripHoursProviding {
    let hours: [String: SavePlaceOpeningHours]

    func openingHours(for place: Place) async -> SavePlaceOpeningHours? {
        hours[place.id.uuidString]
    }
}

private struct NeverRespondingHoursProvider: TripHoursProviding {
    func openingHours(for place: Place) async -> SavePlaceOpeningHours? {
        try? await Task.sleep(nanoseconds: 60_000_000_000)
        return nil
    }
}

private final class CountingFailGooglePlacesService: GooglePlacesServiceProtocol {
    var detailCalls = 0
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        throw GooglePlacesError.noResults
    }
    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        detailCalls += 1
        throw GooglePlacesError.noResults
    }
    func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
}

private final class CountingSuccessGooglePlacesService: GooglePlacesServiceProtocol {
    let periods: [SavePlaceOpeningPeriod]
    var detailCalls = 0
    init(periods: [SavePlaceOpeningPeriod]) { self.periods = periods }
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        detailCalls += 1
        return GooglePlaceDetails(
            placeId: placeId,
            name: "Refreshed",
            formattedAddress: "Tokyo",
            latitude: 35.68,
            longitude: 139.76,
            rating: 4.6,
            priceLevel: 2,
            openingHours: nil,
            phoneNumber: nil,
            websiteUrl: nil,
            photoReferences: nil,
            types: ["restaurant"],
            openingPeriods: periods
        )
    }
    func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
}
