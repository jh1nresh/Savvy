import Foundation

/// Private, device-only fields. A city's stable ID determines the country.
nonisolated struct PassportDetails: Codable, Equatable {
    var cityID: String?
    var birthday: Birthday?

    /// Calendar components avoid timezone shifts when travelling.
    struct Birthday: Codable, Equatable {
        var year: Int
        var month: Int
        var day: Int

        static var today: Self {
            let now = Date()
            let cal = Calendar(identifier: .gregorian)
            return Self(year: cal.component(.year, from: now), month: cal.component(.month, from: now),
                        day: cal.component(.day, from: now))
        }

        func daysInMonth() -> Int {
            switch month {
            case 2: year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) ? 29 : 28
            case 4, 6, 9, 11: 30
            default: 31
            }
        }

        func clamped(to today: Self) -> Self {
            if (year, month, day) > (today.year, today.month, today.day) { return today }
            var value = self
            value.year = max(1900, year)
            value.month = min(max(1, month), 12)
            value.day = min(max(1, day), value.daysInMonth())
            return value
        }

        func age(on today: Self) -> Int {
            today.year - year - ((today.month, today.day) < (month, day) ? 1 : 0)
        }

        func formatted(_ locale: Locale) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.setLocalizedDateFormatFromTemplate("yMMMd")
            let components = DateComponents(year: year, month: month, day: day, hour: 12)
            return formatter.calendar.date(from: components).map(formatter.string(from:)) ?? ""
        }
    }
}

nonisolated struct PassportCity: Decodable, Identifiable, Equatable {
    let id: String
    let country: String
    let zh: String
    let credit: String
    let source: URL

    static let all: [Self] = {
        guard let url = Bundle.main.url(forResource: "PassportCities", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }()

    static func lookup(_ id: String?) -> Self? { all.first { $0.id == id } }

    var flag: String {
        String(country.unicodeScalars.compactMap { UnicodeScalar($0.value + 127397) }.map(Character.init))
    }
}
