import SwiftUI

private typealias Ink = ProfileEditsPalette
private typealias Birthday = PassportDetails.Birthday

private extension AppLanguage {
    func wording(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }

    var countryLabel: String { wording("Country / Region", "國家／地區", "国家／地区", "国・地域", "국가/지역") }
    var cityLabel: String { wording("Home city", "居住城市", "居住城市", "住んでいる街", "거주 도시") }
    var birthLabel: String { wording("Birthday", "生日", "生日", "誕生日", "생일") }

    func countryName(_ city: PassportCity) -> String {
        if city.country == "TW" { return wording("Taiwan", "台灣", "台湾", "台湾", "대만") }
        return Locale(identifier: rawValue).localizedString(forRegionCode: city.country) ?? city.country
    }

    func cityName(_ city: PassportCity) -> String {
        switch self {
        case .traditionalChinese: city.zh
        case .simplifiedChinese: city.zh.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? city.zh
        default: city.id
        }
    }
}

private struct CityPhoto: View {
    let city: PassportCity
    // Compressed thumbnails only. No network request discloses the selection.
    private static let photos: [String: Data] = {
        guard let data = NSDataAsset(name: "PassportCities")?.data else { return [:] }
        return (try? PropertyListDecoder().decode([String: Data].self, from: data)) ?? [:]
    }()

    var body: some View {
        if let data = Self.photos[city.id], let photo = UIImage(data: data) {
            Image(uiImage: photo).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            Image(systemName: "building.2").font(.largeTitle)
        }
    }
}

struct PassportCover: View {
    let city: PassportCity
    @Environment(\.appLanguageSettings) private var language
    var body: some View {
        Color.clear.frame(height: 112)
            .background { CityPhoto(city: city) }
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                Text("\(city.flag)  \(language.language.cityName(city))")
                    .font(.title3.bold()).foregroundStyle(.white).padding(12)
            }
            .overlay(alignment: .topTrailing) {
                Text(city.id.uppercased()).font(.caption.bold()).tracking(1)
                    .padding(8).background(.regularMaterial, in: Capsule()).rotationEffect(.degrees(9)).padding(12)
            }
            .clipShape(.rect(cornerRadius: 16))
    }
}

struct PassportEditorFields: View {
    @Binding var details: PassportDetails
    @Environment(\.appLanguageSettings) private var settings
    private var language: AppLanguage { settings.language }
    private var city: PassportCity? { PassportCity.lookup(details.cityID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let city { PassportCover(city: city) }
            row(language.countryLabel, "globe", city.map { $0.flag + " " + language.countryName($0) }, .country)
            Divider()
            row(language.cityLabel, "building.2", city.map(language.cityName), .city)
            Divider()
            row(language.birthLabel, "birthday.cake", details.birthday?.formatted(settings.locale), .birthday)
            Label(language.wording("Optional. Only on this device for this account.",
                                   "選填，只保存在這台裝置的目前帳號。", "选填，仅保存在这台设备的当前账号。",
                                   "任意。この端末の現在のアカウントにのみ保存されます。",
                                   "선택 사항이며 이 기기의 현재 계정에만 저장됩니다."), systemImage: "lock")
                .font(.caption).foregroundStyle(Ink.muted)
        }
    }

    private func row(_ label: String, _ icon: String, _ value: String?, _ page: PassportPicker.Page) -> some View {
        NavigationLink {
            PassportPicker(details: $details, page: page)
        } label: {
            HStack {
                Label(label, systemImage: icon)
                Spacer()
                Text(value ?? "—").foregroundStyle(Ink.muted)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("profile.passport.\(page.rawValue)")
    }
}

private struct PassportPicker: View {
    enum Page: String { case country, city, birthday }
    enum Part: CaseIterable { case month, day, year }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var details: PassportDetails
    @State private var page: Page
    @State private var nation: Int
    @State private var cityIndex: Int
    @State private var birth: Birthday
    @State private var part = Part.month
    private let today = Birthday.today
    private var language: AppLanguage { settings.language }
    private static let countries = PassportCity.all.filter { city in
        PassportCity.all.first { $0.country == city.country } == city
    }
    private var country: PassportCity { Self.countries[nation] }
    private var cities: [PassportCity] { PassportCity.all.filter { $0.country == country.country } }
    private var title: String {
        switch page {
        case .country: language.countryLabel
        case .city: language.cityLabel
        case .birthday: language.birthLabel
        }
    }

    init(details: Binding<PassportDetails>, page: Page) {
        _details = details
        let saved = details.wrappedValue
        let city = PassportCity.lookup(saved.cityID)
        let code = city?.country ?? Locale.current.region?.identifier ?? "TW"
        let countries = Self.countries
        let start = countries.firstIndex { $0.country == code } ?? countries.firstIndex { $0.country == "TW" } ?? 0
        _nation = State(initialValue: start)
        _cityIndex = State(initialValue: PassportCity.all.filter { $0.country == code }.firstIndex { $0.id == city?.id } ?? 0)
        _page = State(initialValue: page == .city && city == nil ? .country : page)
        _birth = State(initialValue: saved.birthday ?? Birthday(year: 2000, month: 1, day: 1))
    }

    var body: some View {
        VStack(spacing: 16) {
            if page == .birthday {
                datePicker
            } else if !Self.countries.isEmpty {
                if page == .country { countryPicker } else { cityPicker }
            } else {
                ContentUnavailableView(language.cityLabel, systemImage: "photo")
            }
            if page == .birthday || !Self.countries.isEmpty {
                Button(action: confirm) {
                    Text(page == .country ? language.wording("Choose city", "選擇城市", "选择城市", "街を選択", "도시 선택")
                         : language.wording("Done", "完成", "完成", "完了", "완료"))
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                        .background(Ink.ink, in: Capsule()).foregroundStyle(.white)
                }
                .padding(.horizontal, 22).accessibilityIdentifier("profile.passport.done")
            }
        }
        .foregroundStyle(Ink.ink).padding(.bottom, 12).background(Ink.canvas)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if page == .birthday ? details.birthday != nil : details.cityID != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(language.wording("Clear", "清除", "清除", "クリア", "지우기")) {
                        if page == .birthday { details.birthday = nil } else { details.cityID = nil }
                        dismiss()
                    }
                }
            }
        }
    }

    private func confirm() {
        switch page {
        case .country:
            withAnimation(reduceMotion ? nil : .snappy) { page = .city }
            return
        case .city: details.cityID = cities[cityIndex].id
        case .birthday: details.birthday = birth.clamped(to: .today)
        }
        dismiss()
    }

    private var countryPicker: some View {
        let countries = Self.countries
        let names = countries.map(language.countryName)
        let selection = Binding(get: { nation }, set: { value in
            nation = value
            cityIndex = cities.firstIndex { $0.id == details.cityID } ?? 0
        })
        return PassportWheel(style: .flags, labels: names, title: title, index: selection) { i in
            HStack(spacing: 12) {
                Text(countries[i].flag)
                Text(names[i]).lineLimit(1).minimumScaleFactor(0.45)
                Spacer()
            }
            .font(.system(size: 40, weight: .bold)).padding(.leading, 70).padding(.trailing, 12)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: -8) {
                ForEach(cities.prefix(3)) { city in
                    CityPhoto(city: city).frame(width: 38, height: 38).clipShape(Circle())
                        .overlay(Circle().stroke(Ink.canvas, lineWidth: 2))
                }
                Text(AppLanguage.english.countryName(country)).font(.headline).padding(.leading, 18)
            }.padding(.bottom, 18)
        }
    }

    @ViewBuilder private var cityPicker: some View {
        let choices = cities
        let city = choices[cityIndex]
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { page = .country }
            } label: {
                HStack {
                    Text(country.flag + " " + language.countryName(country)).font(.headline)
                    Spacer()
                    Text(language.wording("Change", "更改國家", "更改国家", "変更", "변경")).font(.subheadline)
                }.frame(minHeight: 44)
            }
            Text(language.cityName(city)).font(.system(size: 48, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(language.isChinese ? city.id : language.countryName(city)).foregroundStyle(Ink.muted)
        }.padding(.horizontal, 24)
        PassportWheel(style: .cities, labels: choices.map(language.cityName), title: title, index: $cityIndex) { i in
            VStack(spacing: 8) {
                Color.clear.aspectRatio(1, contentMode: .fit).background { CityPhoto(city: choices[i]) }
                    .frame(maxWidth: .infinity).clipShape(Circle())
                Text(language.cityName(choices[i])).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65)
            }
        }
        Link(destination: city.source) {
            Label(city.credit, systemImage: "photo").font(.caption).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).frame(minHeight: 44)
        }.padding(.horizontal)
    }

    private var monthNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = settings.locale
        formatter.calendar = Calendar(identifier: .gregorian)
        return formatter.shortMonthSymbols
    }

    private var datePicker: some View {
        let months = monthNames
        let maxMonth = birth.year == today.year ? today.month : 12
        let maxDay = birth.year == today.year && birth.month == today.month ? today.day : birth.daysInMonth()
        let labels: [String]
        let selection: Binding<Int>
        let component: String
        switch part {
        case .month:
            labels = Array(months.prefix(maxMonth))
            selection = componentBinding(\.month, start: 1)
            component = language.wording("Month", "月", "月", "月", "월")
        case .day:
            labels = (1...maxDay).map { String(format: "%02d", $0) }
            selection = componentBinding(\.day, start: 1)
            component = language.wording("Day", "日", "日", "日", "일")
        case .year:
            labels = (1900...today.year).reversed().map { String($0) }
            selection = componentBinding(\.year, start: today.year, direction: -1)
            component = language.wording("Year", "年", "年", "年", "연도")
        }
        let age = birth.age(on: today)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Part.allCases, id: \.self) { field in
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { part = field }
                    } label: {
                        Text(field == .month ? months[birth.month - 1] :
                                field == .year ? String(birth.year) : String(format: "%02d", birth.day))
                            .font(.system(size: 62, weight: .bold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.48)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                            .opacity(part == field ? 1 : 0.32)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityAddTraits(part == field ? .isSelected : [])
                }
                Text(language.wording("\(age) years old", "\(age) 歲", "\(age) 岁", "\(age) 歳", "\(age)세"))
                    .foregroundStyle(Ink.muted)
            }.padding(.leading, 20)
            PassportWheel(style: .date, labels: labels, title: component, index: selection) { i in
                Text(labels[i]).font(.system(size: 42, weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            }
            .id(part)
            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        }.clipped()
    }

    private func componentBinding(_ path: WritableKeyPath<Birthday, Int>, start: Int, direction: Int = 1) -> Binding<Int> {
        Binding(get: { (birth[keyPath: path] - start) * direction }, set: { i in
            var next = birth
            next[keyPath: path] = start + i * direction
            birth = next.clamped(to: today)
        })
    }
}
