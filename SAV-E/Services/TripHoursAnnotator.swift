import Foundation

// MARK: - Structured opening hours

/// One open span in Google's `opening_hours.periods` shape.
/// `day` is 0 = Sunday … 6 = Saturday; minutes count from midnight, and
/// `closeMinutes` may exceed 1440 for spans that cross midnight.
struct SavePlaceOpeningPeriod: Equatable, Hashable, Codable, Sendable {
    let day: Int
    let openMinutes: Int
    let closeMinutes: Int

    static func periods(fromGooglePeriods raw: [[String: Any]]?) -> [SavePlaceOpeningPeriod]? {
        guard let raw, !raw.isEmpty else { return nil }
        let parsed = raw.compactMap { period -> SavePlaceOpeningPeriod? in
            guard let open = period["open"] as? [String: Any],
                  let openDay = open["day"] as? Int,
                  (0...6).contains(openDay),
                  let openMinutes = minutes(fromHHMM: open["time"] as? String) else {
                return nil
            }
            guard let close = period["close"] as? [String: Any],
                  let closeDay = close["day"] as? Int,
                  (0...6).contains(closeDay),
                  let closeMinutes = minutes(fromHHMM: close["time"] as? String) else {
                // Google encodes 24/7 as one open with no close.
                return SavePlaceOpeningPeriod(day: openDay, openMinutes: 0, closeMinutes: 24 * 60 * 7)
            }
            var dayOffset = (closeDay - openDay + 7) % 7
            if dayOffset == 0 && closeMinutes <= openMinutes {
                dayOffset = 1
            }
            return SavePlaceOpeningPeriod(
                day: openDay,
                openMinutes: openMinutes,
                closeMinutes: dayOffset * 24 * 60 + closeMinutes
            )
        }
        return parsed.isEmpty ? nil : parsed
    }

    private static func minutes(fromHHMM value: String?) -> Int? {
        guard let value, value.count == 4,
              let hours = Int(value.prefix(2)), (0...23).contains(hours),
              let mins = Int(value.suffix(2)), (0...59).contains(mins) else {
            return nil
        }
        return hours * 60 + mins
    }
}

struct SavePlaceOpeningHours: Equatable, Hashable, Sendable {
    let periods: [SavePlaceOpeningPeriod]

    var isAlwaysOpen: Bool {
        periods.contains { $0.closeMinutes - $0.openMinutes >= 24 * 60 * 7 }
    }

    func isOpen(day: Int, atMinutes minutes: Int) -> Bool {
        guard (0...6).contains(day), (0..<(24 * 60)).contains(minutes) else {
            return false
        }
        if isAlwaysOpen { return true }
        return periods.contains { period in
            guard (0...6).contains(period.day), period.closeMinutes > period.openMinutes else {
                return false
            }
            let dayOffset = (day - period.day + 7) % 7
            let elapsed = dayOffset * 24 * 60 + minutes
            return elapsed >= period.openMinutes && elapsed < period.closeMinutes
        }
    }

    func isOpen(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let components = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = components.weekday,
              let hour = components.hour,
              let minute = components.minute else {
            return false
        }
        let day = (weekday - 1 + 7) % 7
        return isOpen(day: day, atMinutes: hour * 60 + minute)
    }

    /// Returns the closing wall-clock `(hour, minute)` (0...23, 0...59) of the
    /// active span if currently open and not 24/7; `nil` if closed or always open.
    func nextClosingTime(at date: Date = Date(), calendar: Calendar = .current) -> (hour: Int, minute: Int)? {
        if isAlwaysOpen { return nil }
        let components = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = components.weekday,
              let hour = components.hour,
              let minute = components.minute else {
            return nil
        }
        let day = (weekday - 1 + 7) % 7
        let minutes = hour * 60 + minute
        var bestRemaining: Int?
        var bestCloseMinuteOfDay: Int?
        for period in periods {
            guard (0...6).contains(period.day), period.closeMinutes > period.openMinutes else { continue }
            let dayOffset = (day - period.day + 7) % 7
            let elapsed = dayOffset * 24 * 60 + minutes
            guard elapsed >= period.openMinutes && elapsed < period.closeMinutes else { continue }
            let remaining = period.closeMinutes - elapsed
            if bestRemaining == nil || remaining > bestRemaining! {
                bestRemaining = remaining
                bestCloseMinuteOfDay = period.closeMinutes % (24 * 60)
            }
        }
        guard let closeMinuteOfDay = bestCloseMinuteOfDay else { return nil }
        return (hour: closeMinuteOfDay / 60, minute: closeMinuteOfDay % 60)
    }

    func nextClosingLabel(
        at date: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .english
    ) -> String? {
        if isAlwaysOpen {
            return language.localized(
                english: "Open 24 hours",
                traditionalChinese: "24 小時營業",
                simplifiedChinese: "24 小时营业",
                japanese: "24時間営業",
                korean: "24시간 영업"
            )
        }
        guard let closing = nextClosingTime(at: date, calendar: calendar) else { return nil }
        let formatted = String(format: "%02d:%02d", closing.hour, closing.minute)
        return language.localized(
            english: "Closes \(formatted)",
            traditionalChinese: "營業至 \(formatted)",
            simplifiedChinese: "营业至 \(formatted)",
            japanese: "\(formatted)まで営業",
            korean: "\(formatted)까지 영업"
        )
    }

    /// Itinerary days carry no calendar date, so "open at this slot" is only
    /// verifiable across all weekdays: open on every day → verified; closed on
    /// some → worth a hours check before committing.
    func weekdaysClosed(atMinutes minutes: Int) -> [Int] {
        (0...6).filter { !isOpen(day: $0, atMinutes: minutes) }
    }
}

// MARK: - Hours provider

protocol TripHoursProviding: Sendable {
    func openingHours(for place: Place) async -> SavePlaceOpeningHours?
}

/// Fetches fresh structured hours from persisted `Place.openingPeriods` first,
/// refreshing from Google Place Details when missing or expired (keeping persisted
/// schedules as an offline fallback). Best-effort: any miss is unknown hours.
struct GoogleTripHoursService: TripHoursProviding {
    var placesService: GooglePlacesServiceProtocol = GooglePlacesService.shared
    var now: @Sendable () -> Date = { Date() }

    func openingHours(for place: Place) async -> SavePlaceOpeningHours? {
        let persisted = place.structuredOpeningHours
        if let persisted, !PlaceBusinessEnricher.needsStructuredHoursRefresh(place, now: now()) {
            return persisted
        }
        guard let googlePlaceId = place.googlePlaceId, !googlePlaceId.isEmpty else {
            return persisted
        }
        guard let details = try? await placesService.getPlaceDetails(placeId: googlePlaceId),
              let periods = details.openingPeriods, !periods.isEmpty else {
            return persisted
        }
        return SavePlaceOpeningHours(periods: periods)
    }
}

// MARK: - Annotator

/// Decorates a planned itinerary with verified opening hours: stops confirmed
/// open at their slot lose the `.hoursUnknown` risk; stops closed on some
/// weekday gain a `needsHoursCheck` gap. The deterministic draft stays the
/// source of truth for place IDs, day count, and stop order — this only
/// touches risks and health.
struct TripHoursAnnotator {
    var hoursProvider: TripHoursProviding
    /// Per-place fetch budget; the whole annotation is bounded by the slowest
    /// single fetch since they run concurrently.
    var fetchTimeoutNanoseconds: UInt64 = 4_000_000_000
    /// Fetch cap so a huge plan cannot fan out unbounded detail requests.
    var maxPlacesToCheck = 24

    func annotated(
        _ response: SaveAIResponse,
        places: [Place],
        outputLanguage: AppLanguage
    ) async -> SaveAIResponse {
        guard response.componentType == .tripItinerary else { return response }

        let placesByID = places.indexedBySavedIDString
        let checkablePlaces = response.itineraryDays
            .flatMap(\.stops)
            .filter { $0.placeState == .confirmedMapStamp && parseClockMinutes($0.time) != nil }
            .compactMap { $0.placeId.flatMap { placesByID[$0] } }
            .uniqued(by: \.id)
            .prefix(maxPlacesToCheck)

        guard !checkablePlaces.isEmpty else { return response }

        let hoursByPlaceID = await fetchHours(for: Array(checkablePlaces))
        guard !hoursByPlaceID.isEmpty else { return response }

        var updatedResponse = response
        let updatedDays = response.itineraryDays.map { day in
            annotatedDay(day, hoursByPlaceID: hoursByPlaceID, outputLanguage: outputLanguage)
        }
        updatedResponse = updatedResponse.replacingItineraryDays(
            updatedDays,
            tripHealth: response.tripHealth.map {
                TripHealth.aggregating(updatedDays, strengths: $0.strengths)
            }
        )
        return updatedResponse
    }

    // MARK: - Day rewrite

    private func annotatedDay(
        _ day: ItineraryDay,
        hoursByPlaceID: [String: SavePlaceOpeningHours],
        outputLanguage: AppLanguage
    ) -> ItineraryDay {
        var closedStopNames: [String] = []
        let stops = day.stops.map { stop -> ItineraryStop in
            guard stop.placeState == .confirmedMapStamp,
                  let placeID = stop.placeId,
                  let hours = hoursByPlaceID[placeID],
                  let minutes = parseClockMinutes(stop.time) else {
                return stop
            }
            let closedDays = hours.weekdaysClosed(atMinutes: minutes)
            if closedDays.isEmpty {
                var updated = stop
                updated.risks = stop.risks.filter { $0 != .hoursUnknown }
                return updated
            }
            if closedDays.count >= 1 {
                closedStopNames.append(stop.placeName)
            }
            return stop
        }

        guard let health = day.health else {
            return day.replacingStops(stops)
        }

        let dayId = "day-\(day.dayNumber)"
        // Re-derive the hours warning from the updated risks instead of
        // keeping the planner's blanket one.
        var warnings = health.warnings.filter { $0.type != .hoursUnknown }
        let unverifiedStops = stops.filter { $0.risks.contains(.hoursUnknown) }
        if !unverifiedStops.isEmpty {
            warnings.append(TripWarning(
                id: "\(dayId)-hours-unknown",
                type: .hoursUnknown,
                severity: .low,
                message: outputLanguage.localized(
                    english: "Opening hours are not verified for every stop.",
                    traditionalChinese: "不是每一站都已確認營業時間。",
                    simplifiedChinese: "并非每一站都已核实营业时间。",
                    japanese: "すべてのスポットで営業時間が確認できているわけではありません。",
                    korean: "모든 장소의 영업시간이 확인된 것은 아닙니다."
                ),
                dayId: dayId,
                affectedBlockIds: unverifiedStops.map(\.id.uuidString)
            ))
        }

        var gaps = health.gaps.filter { $0.type != .needsHoursCheck }
        if !closedStopNames.isEmpty {
            let names = closedStopNames.joined(separator: ", ")
            gaps.append(TripGap(
                id: "\(dayId)-needs-hours-check",
                type: .needsHoursCheck,
                dayId: dayId,
                severity: .medium,
                message: outputLanguage.localized(
                    english: "\(names): closed at the planned time on some weekdays — check hours before committing.",
                    traditionalChinese: "\(names)：在排定時段有些日子沒營業，確認行程前先查一下營業時間。",
                    simplifiedChinese: "\(names)：在排定时段部分日期不营业，确认行程前请先核对营业时间。",
                    japanese: "\(names)：予定の時間帯に休業日があります。確定前に営業時間をご確認ください。",
                    korean: "\(names): 예정된 시간대에 휴무인 요일이 있습니다. 확정 전에 영업시간을 확인해 주세요."
                )
            ))
        }

        var updatedDay = day.replacingStops(stops)
        updatedDay.health = TripHealth.scored(
            strengths: health.strengths,
            warnings: warnings,
            gaps: gaps
        )
        return updatedDay
    }

    // MARK: - Fetch

    private func fetchHours(for places: [Place]) async -> [String: SavePlaceOpeningHours] {
        await withTaskGroup(of: (String, SavePlaceOpeningHours)?.self) { group in
            for place in places {
                group.addTask {
                    let hours = await withTimeout(fetchTimeoutNanoseconds) {
                        await hoursProvider.openingHours(for: place)
                    }
                    guard let hours else { return nil }
                    return (place.id.uuidString, hours)
                }
            }
            var result: [String: SavePlaceOpeningHours] = [:]
            for await entry in group {
                if let (id, hours) = entry { result[id] = hours }
            }
            return result
        }
    }

    /// Parses the planner's fixed "h:mm AM/PM" clock strings into minutes
    /// since midnight. Anything else (missing, localized, model-invented) is
    /// unparseable → the stop stays unverified.
    private func parseClockMinutes(_ time: String?) -> Int? {
        guard let time else { return nil }
        let trimmed = time.trimmingCharacters(in: .whitespaces).uppercased()
        let isPM = trimmed.hasSuffix("PM")
        let isAM = trimmed.hasSuffix("AM")
        guard isPM || isAM else { return nil }
        let clock = trimmed.dropLast(2).trimmingCharacters(in: .whitespaces)
        let parts = clock.split(separator: ":")
        guard parts.count == 2,
              let rawHour = Int(parts[0]), (1...12).contains(rawHour),
              let minute = Int(parts[1]), (0...59).contains(minute) else {
            return nil
        }
        var hour = rawHour % 12
        if isPM { hour += 12 }
        return hour * 60 + minute
    }
}

// MARK: - Helpers

private func withTimeout<T: Sendable>(
    _ nanoseconds: UInt64,
    _ operation: @escaping @Sendable () async -> T?
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask {
            try? await Task.sleep(nanoseconds: nanoseconds)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

private extension Sequence {
    func uniqued<ID: Hashable>(by key: (Element) -> ID) -> [Element] {
        var seen = Set<ID>()
        return filter { seen.insert(key($0)).inserted }
    }
}

extension SaveAIResponse {
    func replacingItineraryDays(_ days: [ItineraryDay], tripHealth: TripHealth?) -> SaveAIResponse {
        SaveAIResponse(
            componentType: componentType,
            title: title,
            placeIds: placeIds,
            navigationPlaceId: navigationPlaceId,
            transportMode: transportMode,
            itineraryDays: days,
            tripHealth: tripHealth,
            messageText: messageText,
            mapAction: mapAction,
            aiMessage: aiMessage,
            followUpChoices: followUpChoices,
            travelLegs: travelLegs
        )
    }
}
