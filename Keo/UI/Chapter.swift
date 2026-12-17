import Foundation

/// The sentences a page of photos opens with, composed from the index: when, where, in which
/// folder, how many, at what time of day.
///
/// Every clause has a threshold, and a clause that does not clear it is left out rather than
/// softened: a sentence that is wrong reads worse than no sentence. The folder is named only
/// when it holds at least half of the photos and its name says something a date does not; the
/// place only when at least half of the photos were taken there; the hours only as a range
/// that contains every photo. Never a preposition guessed in front of a folder's name.
enum Chapter {
    /// The parts of a day, as they are said. Noon gets its own, because « l'après-midi » for
    /// a lunch at half past twelve is not what anyone would say.
    enum Moment: Int, CaseIterable, Comparable, Sendable {
        case night, morning, noon, afternoon, evening

        static func < (a: Moment, b: Moment) -> Bool { a.rawValue < b.rawValue }

        init(hour: Int) {
            switch hour {
            case ..<5: self = .night
            case ..<12: self = .morning
            case ..<14: self = .noon
            case ..<18: self = .afternoon
            default: self = .evening
            }
        }

        /// « L'après-midi », as a section title.
        var title: String {
            switch self {
            case .night: "La nuit"
            case .morning: "Le matin"
            case .noon: "Le midi"
            case .afternoon: "L'après-midi"
            case .evening: "Le soir"
            }
        }

        /// « le matin », « à midi »: after « toutes ».
        var when: String {
            self == .noon ? "à midi" : title.lowercased()
        }

        fileprivate var from: String {
            switch self {
            case .night: "de la nuit"
            case .morning: "du matin"
            case .noon: "de midi"
            case .afternoon: "de l'après-midi"
            case .evening: "du soir"
            }
        }

        fileprivate var to: String {
            switch self {
            case .night: "à la nuit"
            case .morning: "au matin"
            case .noon: "à midi"
            case .afternoon: "à l'après-midi"
            case .evening: "au soir"
            }
        }
    }

    /// Past this many hours a range stops reading as a time and starts reading as a
    /// timetable: « entre 9 h et 19 h » says less than « du matin au soir ».
    static let longestRange = 4

    /// « entre 17 h et 19 h », « à 17 h 12 », « du matin au soir ». The range is the whole
    /// hours around the first and the last photo, so it holds every one of them.
    static func hours(_ dates: [Date], calendar: Calendar = .current) -> String? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let start = calendar.dateComponents([.hour, .minute], from: first)
        let end = calendar.dateComponents([.hour, .minute, .second], from: last)
        guard let startHour = start.hour, let endHour = end.hour else { return nil }
        if dates.count == 1 || first == last {
            return "à " + clock(startHour, start.minute ?? 0)
        }
        let roundedUp = (end.minute ?? 0) > 0 || (end.second ?? 0) > 0 ? endHour + 1 : endHour
        let upper = max(roundedUp, startHour + 1)
        if upper - startHour <= longestRange {
            return "entre \(clock(startHour, 0)) et \(clock(upper, 0))"
        }
        let opening = Moment(hour: startHour)
        let closing = Moment(hour: endHour)
        return opening == closing ? opening.title.lowercased()
                                  : "\(opening.from) \(closing.to)"
    }

    /// « 17 h », « 17 h 05 », « midi », « minuit ».
    static func clock(_ hour: Int, _ minute: Int) -> String {
        let minutes = minute > 0 ? String(format: " %02d", minute) : ""
        switch hour % 24 {
        case 0: return "minuit" + minutes
        case 12: return "midi" + minutes
        default: return "\(hour % 24) h" + minutes
        }
    }

    /// « dix photos et une vidéo »: words up to twelve, like the rest of the app's sentences,
    /// then figures. Photo and vidéo are both feminine, hence « une ».
    static func media(photos: Int, videos: Int) -> String {
        func said(_ n: Int, _ one: String, _ many: String) -> String {
            let number = n == 1 ? "une" : n < HumanDate.spelled.count ? HumanDate.spelled[n]
                                                                       : n.formatted()
            return "\(number) \(n > 1 ? many : one)"
        }
        return [photos > 0 ? said(photos, "photo", "photos") : nil,
                videos > 0 ? said(videos, "vidéo", "vidéos") : nil]
            .compactMap { $0 }
            .joined(separator: " et ")
    }

    /// The folder that holds at least half of the photos, by its spoken name, when that name
    /// is about something (`MorningPlan.telling`). Folders are compared by path: two
    /// « Noël » in two years are two folders.
    static func folder(of items: [Item]) -> String? {
        guard !items.isEmpty else { return nil }
        let byFolder = Dictionary(grouping: items) { BrowserSource.parent(of: $0)?.folderPath ?? "" }
        guard let (path, members) = byFolder.max(by: { $0.value.count < $1.value.count }),
              members.count * 2 >= items.count, path != FreeboxClient.rootPath,
              let last = path.split(separator: "/").last else { return nil }
        let name = FolderName.spoken(String(last))
        return MorningPlan.telling(name) ? name : nil
    }

    /// The town a geocoder label names: « Montmartre, Paris » → « Paris », « Rome, Italie » →
    /// « Rome ». A label that is only a country names no town, and the right preposition in
    /// front of a country (« en », « au », « aux ») is a guess, so there is none.
    static func town(of label: String) -> String? {
        var pieces = label.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        while let last = pieces.last, countries.contains(last) { pieces.removeLast() }
        return pieces.last
    }

    /// « à Larmor-Plage », « au Havre », « aux Sables-d'Olonne »: the article of a town's
    /// name is the one case where French contracts « à ».
    static func at(_ town: String) -> String {
        if town.hasPrefix("Le ") { return "au " + town.dropFirst(3) }
        if town.hasPrefix("Les ") { return "aux " + town.dropFirst(4) }
        return "à " + town
    }

    /// The town at least half of the photos were taken in. `towns` holds what is known; a
    /// photo without a position or a name counts against, never for.
    static func town(of items: [Item], towns: [Item.ID: String]) -> String? {
        guard !items.isEmpty else { return nil }
        let counted = Dictionary(grouping: items.compactMap { towns[$0.id] }) { $0 }
        guard let (town, hits) = counted.max(by: { $0.value.count < $1.value.count }),
              hits.count * 2 >= items.count else { return nil }
        return town
    }

    /// The spot most of the photos stand around: cells of a hundredth of a degree, about a
    /// kilometre, and the fullest one only if it holds at least half of `count` photos. One
    /// position in it is what gets named, so a page asks the geocoder once, not per photo.
    static func gathering(_ positions: [Item.ID: PlaceTag], among count: Int)
        -> (members: [Item.ID], latitude: Double, longitude: Double)? {
        struct Cell: Hashable { let x: Int; let y: Int }
        var cells: [Cell: [(id: Item.ID, latitude: Double, longitude: Double)]] = [:]
        for (id, place) in positions {
            guard case .at(let latitude, let longitude) = place else { continue }
            let cell = Cell(x: Int((longitude * 100).rounded(.down)), y: Int((latitude * 100).rounded(.down)))
            cells[cell, default: []].append((id, latitude, longitude))
        }
        guard let fullest = cells.values.max(by: { $0.count < $1.count }),
              count > 0, fullest.count * 2 >= count else { return nil }
        let members = fullest.sorted { $0.id < $1.id }
        return (members.map(\.id), members[0].latitude, members[0].longitude)
    }

    /// The une's two sentences: « Un samedi de décembre, à Larmor-Plage. » and « « Noël » :
    /// dix photos, entre 17 h et 19 h. ». The year is left out, the page shows it in big.
    static func opening(_ items: [Item], towns: [Item.ID: String] = [:],
                        calendar: Calendar = .current, locale: Locale = .current) -> String? {
        let dated = items.compactMap(\.captureDate)
        guard let first = dated.min() else { return nil }
        var when = HumanDate.story(first, year: false, locale: locale, calendar: calendar)
        if let town = town(of: items, towns: towns) { when += ", " + at(town) }
        var count = media(photos: items.count { $0.kind == .image },
                          videos: items.count { $0.kind == .video })
        // Only when every photo has its time: a range over some of them would leave the
        // others outside it.
        if dated.count == items.count, let hours = hours(dated, calendar: calendar) {
            count += ", " + hours
        }
        let detail = folder(of: items).map { "« \($0) » : " + count } ?? capitalised(count)
        return when + ". " + detail + "."
    }

    /// « Le 10 août 2025 », « Du 10 au 12 août 2025 », « Du 28 juillet au 3 août 2025 »;
    /// past two months, the months (« D'avril à juin 2025 »), past two years, the years.
    static func span(from first: Date, to last: Date, calendar: Calendar = .current,
                     locale: Locale = .current) -> String {
        func format(_ template: String, _ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date).lowercased(with: locale)
        }
        func day(_ date: Date) -> String {
            let number = calendar.component(.day, from: date)
            return number == 1 ? "1er" : String(number)
        }
        let a = calendar.dateComponents([.year, .month], from: first)
        let b = calendar.dateComponents([.year, .month], from: last)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                           to: calendar.startOfDay(for: last)).day ?? 0
        let months = (b.year! - a.year!) * 12 + (b.month! - a.month!)
        if days == 0 { return "Le \(day(first)) \(format("MMMMyyyy", first))" }
        if months == 0 { return "Du \(day(first)) au \(day(last)) \(format("MMMMyyyy", last))" }
        if days <= 62 {
            let start = a.year == b.year ? format("MMMM", first) : format("MMMMyyyy", first)
            return "Du \(day(first)) \(start) au \(day(last)) \(format("MMMMyyyy", last))"
        }
        if months > 24 { return "De \(a.year!) à \(b.year!)" }
        let start = a.year == b.year ? format("LLLL", first) : format("LLLLyyyy", first)
        return capitalised(HumanDate.of(start)) + " à " + format("LLLLyyyy", last)
    }

    /// A grid's chapô: « Du 10 au 12 août 2025. Quarante-huit photos, presque toutes
    /// l'après-midi. » The dates only when every photo has one, or the span would leave some
    /// out; the moment only from six photos on, when it holds four in five of them, and
    /// « toutes » only when it holds every one.
    static func summary(_ media: [Item], calendar: Calendar = .current,
                        locale: Locale = .current) -> String? {
        let photos = media.count { $0.kind == .image }
        let videos = media.count { $0.kind == .video }
        guard photos + videos > 0 else { return nil }
        var count = capitalised(Chapter.media(photos: photos, videos: videos))
        let dated = media.compactMap(\.captureDate)
        guard dated.count == media.count, let first = dated.min(), let last = dated.max() else {
            return count + "."
        }
        let byMoment = Dictionary(grouping: dated) { Moment(hour: calendar.component(.hour, from: $0)) }
        if dated.count >= 6, let (moment, hits) = byMoment.max(by: { $0.value.count < $1.value.count }),
           hits.count * 5 >= dated.count * 4 {
            count += ", " + (hits.count == dated.count ? "toutes " : "presque toutes ") + moment.when
        }
        return span(from: first, to: last, calendar: calendar, locale: locale) + ". " + count + "."
    }

    /// One day cut into its moments, in the order it was lived: « Le matin », « L'après-midi ».
    /// `media` comes earliest first, so each moment is one run of it; photos without a time
    /// close the day under « Sans heure » rather than being placed in one.
    static func momentSections(_ media: [Item], calendar: Calendar = .current) -> [MediaSection] {
        var sections: [MediaSection] = []
        var start = 0
        var run: [Item] = []
        var current: Moment??
        func flush() {
            guard let moment = current, !run.isEmpty else { return }
            sections.append(MediaSection(id: moment.map { "moment-\($0.rawValue)" } ?? MediaGrouping.undatedID,
                                         title: moment?.title ?? "Sans heure",
                                         startIndex: start, items: run, year: nil))
            start += run.count
            run = []
        }
        for item in media {
            let moment = item.captureDate.map { Moment(hour: calendar.component(.hour, from: $0)) }
            if current == nil || current! != moment {
                flush()
                current = .some(moment)
            }
            run.append(item)
        }
        flush()
        return sections
    }

    /// The towns behind `opening`: one geocoder question at most, for the spot most of the
    /// photos gather around (`gathering`), and none when the index knows no position for
    /// half of them. The cache is asked first, so a page seen once is named without network.
    static func towns(of items: [Item], store: IndexStore = .shared,
                      namer: PlaceNamer = .shared) async -> [Item.ID: String] {
        let positions = (try? await store.positions(of: items)) ?? [:]
        guard let gathering = gathering(positions, among: items.count) else { return [:] }
        let lookup = await namer.name(latitude: gathering.latitude, longitude: gathering.longitude)
        guard case .named(let label) = lookup, let town = town(of: label) else { return [:] }
        return Dictionary(uniqueKeysWithValues: gathering.members.map { ($0, town) })
    }

    static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Country names in French, the language every place name is asked in (`PlaceNamer`).
    private static let countries: Set<String> = {
        let french = Locale(identifier: "fr_FR")
        return Set(Locale.Region.isoRegions.compactMap { french.localizedString(forRegionCode: $0.identifier) })
    }()
}
