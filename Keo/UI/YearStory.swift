import Foundation

/// « Ton année »: one calendar year told from the index — the months that stand out, the
/// busiest day, the folders and the places, the first and the last photo, and a few figures.
///
/// The same rule as `Chapter`, held harder because the page is about a whole year of
/// somebody's life: every sentence has a threshold, and a sentence that does not clear it is
/// left out rather than softened. Only the capture date is read (the index never hands a
/// modification date to this page), and anything that compares the year with others is said
/// only when the index has read every folder it knows: an unread folder is a gap, not a
/// quiet month.
enum YearStory {
    /// Below this many photos and videos a year is too thin to tell: it is left out of the
    /// choice of years, and Home does not invite to it.
    static let minimum = 20
    /// A month stands out when it holds at least half again its share of the year, and at
    /// least this many photos: a « mois fort » of five photos is not one.
    static let strongMonthFloor = 20
    static let strongMonthRatio = 1.5
    static let strongMonthsShown = 4
    /// The busiest day is named only from this many photos, and only when no other day ties.
    static let busiestDayFloor = 10
    /// A folder of the year from this many photos in it.
    static let folderFloor = 10
    static let foldersShown = 4
    /// Places are named only when this many photos of the year carry a position, and a spot
    /// counts from this many photos (or a twentieth of those that are placed, if more).
    static let placedFloor = 20
    static let spotFloor = 10
    static let spotsShown = 5

    struct Story: Sendable {
        let year: Int
        /// The year is still running: « jusqu'ici », and « pour l'instant » on the last photo.
        let ongoing: Bool
        let photos: Int
        let videos: Int
        let days: Int
        /// « 1 214 photos et 38 vidéos, sur 142 jours. »
        let headline: String
        let cover: Item?
        let months: [Month]
        let busiest: Day?
        let folders: [Folder]
        let places: Places?
        let first: Moment
        let last: Moment
        let figures: [Figure]
        /// Short true sentences under the figures: a record, last year, the months, the hearts.
        let remarks: [String]
    }

    struct Month: Sendable, Identifiable {
        let month: Int
        /// « Août »
        let title: String
        /// « 64 photos sur trois jours, presque toutes dans « Bretagne ». Toutes à Larmor-Plage. »
        let sentence: String
        let cover: Item
        let items: [Item]
        var id: Int { month }
    }

    struct Day: Sendable {
        /// « Samedi 14 août »
        let title: String
        let sentence: String
        let cover: Item
        let items: [Item]
    }

    struct Folder: Sendable, Identifiable {
        let path: String
        let name: String
        /// « Du 10 au 12 août 2026 · 64 photos »
        let detail: String
        let cover: Item
        var id: String { path }
    }

    struct Places: Sendable {
        /// « Larmor-Plage, Lisbonne et Strasbourg. »
        let towns: String
        /// « D'après les 412 photos situées, sur 1 214. »
        let basis: String
    }

    struct Moment: Sendable {
        /// « La première », « La dernière, pour l'instant »
        let label: String
        /// « Jeudi 1er janvier, 0 h 12 »
        let when: String
        let item: Item
        let day: [Item]
    }

    struct Figure: Sendable, Hashable {
        let value: String
        let label: String
    }

    /// A place to name: the spot most photos stand around, and one position in it.
    struct Spot: Sendable, Hashable {
        let latitude: Double
        let longitude: Double
        let members: [Item.ID]
    }

    // MARK: Composing

    /// `items` are one year's photos and videos (`IndexStore.yearMedia`), oldest first.
    /// `towns` holds what the geocoder named for the spots `spots(of:)` asked about; empty,
    /// the page simply has no place in it. `complete` is whether the index has read every
    /// folder it knows; `years` the tallies of every year, for the comparisons.
    static func compose(_ items: [Item], year: Int, favourites: Set<Item.ID> = [],
                        towns: [Item.ID: String] = [:], years: [YearTally] = [],
                        complete: Bool = false, today: Date = Date(),
                        calendar: Calendar = .current, locale: Locale = .current) -> Story? {
        let dated = items.filter { $0.captureDate != nil }
            .sorted { ($0.captureDate!, $0.path) < ($1.captureDate!, $1.path) }
        guard dated.count >= minimum, let firstItem = dated.first, let lastItem = dated.last else {
            return nil
        }
        let ongoing = calendar.component(.year, from: today) == year
        let photos = dated.count { $0.kind == .image }
        let videos = dated.count { $0.kind == .video }
        let byDay = Dictionary(grouping: dated) { calendar.startOfDay(for: $0.captureDate!) }
        let byMonth = Dictionary(grouping: dated) { calendar.component(.month, from: $0.captureDate!) }

        let headline = capitalised(Chapter.media(photos: photos, videos: videos))
            + " sur " + said(byDay.count, "jour", "jours")
            + (ongoing ? ", jusqu'ici." : ".")

        let busiestDay = busiest(byDay, favourites: favourites, calendar: calendar, locale: locale)
        let months = strongMonths(byMonth, total: dated.count,
                                  elapsed: ongoing ? calendar.component(.month, from: today) : 12,
                                  favourites: favourites, towns: towns, calendar: calendar,
                                  locale: locale)

        var figures = [Figure(value: photos.formatted(), label: photos > 1 ? "photos" : "photo")]
        if videos > 0 {
            figures.append(Figure(value: videos.formatted(), label: videos > 1 ? "vidéos" : "vidéo"))
        }
        figures.append(Figure(value: byDay.count.formatted(),
                              label: byDay.count > 1 ? "jours photographiés" : "jour photographié"))
        let hearts = dated.count { favourites.contains($0.id) }
        if hearts > 0 {
            figures.append(Figure(value: hearts.formatted(), label: hearts > 1 ? "favoris" : "favori"))
        }

        return Story(
            year: year, ongoing: ongoing, photos: photos, videos: videos, days: byDay.count,
            headline: headline,
            cover: cover(of: dated, favourites: favourites, busiest: busiestDay?.items),
            months: months,
            busiest: busiestDay,
            folders: folders(of: dated, calendar: calendar, locale: locale),
            places: places(of: dated, towns: towns),
            first: Moment(label: "La première", when: when(firstItem.captureDate!, calendar, locale),
                          item: firstItem,
                          day: byDay[calendar.startOfDay(for: firstItem.captureDate!)] ?? [firstItem]),
            last: Moment(label: ongoing ? "La dernière, pour l'instant" : "La dernière",
                         when: when(lastItem.captureDate!, calendar, locale), item: lastItem,
                         day: byDay[calendar.startOfDay(for: lastItem.captureDate!)] ?? [lastItem]),
            figures: figures,
            remarks: remarks(year: year, total: dated.count, months: byMonth.count,
                             hearts: hearts, years: years, complete: complete, ongoing: ongoing,
                             elapsed: calendar.component(.month, from: today))
        )
    }

    /// The years worth a story, newest first: those holding at least `minimum` photos.
    static func years(_ tallies: [YearTally]) -> [Int] {
        tallies.filter { $0.total >= minimum }.map(\.year).sorted(by: >)
    }

    /// The year a page opens on. In December the one ending; the rest of the year the last
    /// one finished — a story of February told in February is a story of one month.
    static func defaultYear(_ tallies: [YearTally], today: Date = Date(),
                            calendar: Calendar = .current) -> Int? {
        let eligible = years(tallies)
        let current = calendar.component(.year, from: today)
        if isSeason(today, calendar: calendar), eligible.contains(current) { return current }
        return eligible.first { $0 < current } ?? eligible.first
    }

    /// December, when Home invites to the year ending.
    static func isSeason(_ today: Date, calendar: Calendar = .current) -> Bool {
        calendar.component(.month, from: today) == 12
    }

    /// The spots worth asking the geocoder about: the year's fullest places, then the place
    /// of each strong month. A spot is a cell of a hundredth of a degree, about a kilometre,
    /// as in `Chapter.gathering`; a handful of questions at most, and the cache answers the
    /// ones already asked.
    static func spots(of story: Story, in items: [Item]) -> [Spot] {
        var found = fullestSpots(items.filter { $0.captureDate != nil })
        for month in story.months {
            if let spot = gathering(month.items, share: 0.8), !found.contains(spot) { found.append(spot) }
        }
        return found
    }

    // MARK: Pieces

    private static func strongMonths(_ byMonth: [Int: [Item]], total: Int, elapsed: Int,
                                     favourites: Set<Item.ID>, towns: [Item.ID: String],
                                     calendar: Calendar, locale: Locale) -> [Month] {
        let strong = strongMonthNumbers(byMonth.mapValues(\.count), total: total, elapsed: elapsed)
        return strong.compactMap { month in byMonth[month].map { (month, $0) } }.map { month, items in
            let byDay = Dictionary(grouping: items) { calendar.startOfDay(for: $0.captureDate!) }
            var sentence = capitalised(Chapter.media(photos: items.count { $0.kind == .image },
                                                     videos: items.count { $0.kind == .video }))
            if byDay.count == 1, let day = byDay.keys.first {
                sentence += ", toutes le " + dayNumber(day, calendar)
            } else {
                sentence += " sur " + said(byDay.count, "jour", "jours")
            }
            if let folder = folderClause(items) { sentence += ", " + folder }
            sentence += "."
            if let town = townClause(items, towns: towns) { sentence += " " + capitalised(town) + "." }
            let busiestDay = byDay.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value ?? items
            return Month(month: month, title: capitalised(monthName(month, calendar, locale)),
                         sentence: sentence,
                         cover: cover(of: items, favourites: favourites, busiest: busiestDay) ?? items[0],
                         items: items)
        }
    }

    /// The months that stand out, in the order of the year: those holding at least
    /// `strongMonthRatio` times their share of the `elapsed` months, and `strongMonthFloor`
    /// photos; the fullest `strongMonthsShown` when more do. Shared with Home's shelf, so a
    /// card never names a month the page would not.
    static func strongMonthNumbers(_ counts: [Int: Int], total: Int, elapsed: Int) -> [Int] {
        let share = Double(total) / Double(max(elapsed, 1))
        return counts
            .filter { $0.value >= strongMonthFloor && Double($0.value) >= share * strongMonthRatio }
            .sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }
            .prefix(strongMonthsShown)
            .map(\.key)
            .sorted()
    }

    private static func busiest(_ byDay: [Date: [Item]], favourites: Set<Item.ID>,
                                calendar: Calendar, locale: Locale) -> Day? {
        guard let key = YearShelf.record(byDay.mapValues(\.count), floor: busiestDayFloor),
              let items = byDay[key] else { return nil }
        let top = (key: key, value: items)
        var sentence = capitalised(Chapter.media(photos: items.count { $0.kind == .image },
                                                 videos: items.count { $0.kind == .video }))
        if let hours = Chapter.hours(items.compactMap(\.captureDate), calendar: calendar) {
            sentence += ", " + hours
        }
        if let folder = folderClause(items) { sentence += ", " + folder }
        return Day(title: dayTitle(top.key, calendar, locale), sentence: sentence + ".",
                   cover: cover(of: items, favourites: favourites, busiest: items) ?? items[0],
                   items: items)
    }

    /// « toutes dans « Bretagne » », « presque toutes dans … » (four in five), « dont 52 dans
    /// … » (at least half). Below half, or for a name that only files photos, nothing.
    static func folderClause(_ items: [Item]) -> String? {
        let byFolder = Dictionary(grouping: items) { ($0.path as NSString).deletingLastPathComponent }
        guard let (path, members) = byFolder.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }),
              path != FreeboxClient.rootPath, let last = path.split(separator: "/").last else { return nil }
        let name = FolderName.spoken(String(last))
        guard MorningPlan.telling(name) else { return nil }
        let quoted = "dans « \(name) »"
        switch share(members.count, of: items.count) {
        case .all: return "toutes " + quoted
        case .nearly: return "presque toutes " + quoted
        case .half: return "dont \(members.count.formatted()) " + quoted
        case .less: return nil
        }
    }

    /// « toutes à Larmor-Plage », « presque toutes à … »: four in five at least, counted over
    /// every photo — one without a position or a name counts against, never for.
    static func townClause(_ items: [Item], towns: [Item.ID: String]) -> String? {
        let counted = Dictionary(grouping: items.compactMap { towns[$0.id] }) { $0 }
        guard let (town, hits) = counted.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) })
        else { return nil }
        switch share(hits.count, of: items.count) {
        case .all: return "toutes " + Chapter.at(town)
        case .nearly: return "presque toutes " + Chapter.at(town)
        case .half, .less: return nil
        }
    }

    enum Share { case all, nearly, half, less }

    static func share(_ part: Int, of whole: Int) -> Share {
        guard whole > 0, part > 0 else { return .less }
        if part == whole { return .all }
        if part * 5 >= whole * 4 { return .nearly }
        if part * 2 >= whole { return .half }
        return .less
    }

    private static func folders(of items: [Item], calendar: Calendar, locale: Locale) -> [Folder] {
        let byFolder = Dictionary(grouping: items) { ($0.path as NSString).deletingLastPathComponent }
        return byFolder
            .compactMap { path, members -> (String, String, [Item])? in
                guard members.count >= folderFloor, path != FreeboxClient.rootPath,
                      let last = path.split(separator: "/").last else { return nil }
                let name = FolderName.spoken(String(last))
                return MorningPlan.telling(name) ? (path, name, members) : nil
            }
            .sorted { ($0.2.count, $1.0) > ($1.2.count, $0.0) }
            .prefix(foldersShown)
            .map { path, name, members in
                let count = Plural.media(photos: members.count { $0.kind == .image },
                                         videos: members.count { $0.kind == .video })
                let span = Chapter.span(from: members.first!.captureDate!, to: members.last!.captureDate!,
                                        calendar: calendar, locale: locale)
                return Folder(path: path, name: name, detail: span + " · " + count,
                              cover: members.first { $0.kind == .image } ?? members[0])
            }
    }

    private static func places(of items: [Item], towns: [Item.ID: String]) -> Places? {
        let placed = items.count(where: isPlaced)
        guard placed >= placedFloor else { return nil }
        var names: [String] = []
        for spot in fullestSpots(items) {
            guard let town = spot.members.lazy.compactMap({ towns[$0] }).first,
                  !names.contains(town) else { continue }
            names.append(town)
        }
        guard !names.isEmpty else { return nil }
        let list = names.count == 1 ? names[0]
            : names.dropLast().joined(separator: ", ") + " et " + names.last!
        // Over photos alone: a video never carries a position in the index.
        let photos = items.count { $0.kind == .image }
        return Places(towns: list + ".",
                      basis: placed >= photos
                          ? "Toutes les photos de l'année sont situées."
                          : "D'après les \(placed.formatted()) photos situées, sur \(photos.formatted()).")
    }

    private static func isPlaced(_ item: Item) -> Bool {
        if case .at = item.place { return true }
        return false
    }

    /// The fullest cells of the year, fullest first: those of at least `spotFloor` photos, or
    /// a twentieth of the placed ones when that is more.
    static func fullestSpots(_ items: [Item]) -> [Spot] {
        let cells = cells(of: items)
        let placed = cells.values.reduce(0) { $0 + $1.count }
        guard placed >= placedFloor else { return [] }
        let floor = max(spotFloor, placed / 20)
        return cells.values
            .filter { $0.count >= floor }
            .sorted { ($0.count, $1[0].id) > ($1.count, $0[0].id) }
            .prefix(spotsShown)
            .map { members in
                Spot(latitude: members[0].latitude, longitude: members[0].longitude,
                     members: members.map(\.id))
            }
    }

    /// The one cell holding at least `share` of `items`, when there is one.
    private static func gathering(_ items: [Item], share: Double) -> Spot? {
        guard let fullest = cells(of: items).values.max(by: { ($0.count, $1[0].id) < ($1.count, $0[0].id) }),
              Double(fullest.count) >= Double(items.count) * share else { return nil }
        return Spot(latitude: fullest[0].latitude, longitude: fullest[0].longitude,
                    members: fullest.map(\.id))
    }

    private static func cells(of items: [Item])
        -> [SIMD2<Int>: [(id: Item.ID, latitude: Double, longitude: Double)]] {
        var cells: [SIMD2<Int>: [(id: Item.ID, latitude: Double, longitude: Double)]] = [:]
        for item in items {
            guard case .at(let latitude, let longitude) = item.place else { continue }
            let cell = SIMD2(Int((longitude * 100).rounded(.down)), Int((latitude * 100).rounded(.down)))
            cells[cell, default: []].append((item.id, latitude, longitude))
        }
        return cells.mapValues { $0.sorted { $0.id < $1.id } }
    }

    /// A favourite photo when the year has one — the most recent, the one chosen last —
    /// otherwise the photo in the middle of the busiest day. Never a claim that it is « the »
    /// photo of the year: the page does not say why it is there.
    private static func cover(of items: [Item], favourites: Set<Item.ID>, busiest: [Item]?) -> Item? {
        let images = items.filter { $0.kind == .image }
        if let favourite = images.last(where: { favourites.contains($0.id) }) { return favourite }
        let day = (busiest ?? []).filter { $0.kind == .image }
        if !day.isEmpty { return day[day.count / 2] }
        return images.first
    }

    private static func remarks(year: Int, total: Int, months: Int, hearts: Int,
                                years: [YearTally], complete: Bool, ongoing: Bool,
                                elapsed: Int) -> [String] {
        var said: [String] = []
        // Comparisons only on an index that has read every folder it knows: an unread
        // folder would make a busy year look quiet.
        if complete {
            let others = years.filter { $0.year != year && $0.total > 0 }
            let previous = years.first { $0.year == year - 1 && $0.total > 0 }
            if !others.isEmpty, others.allSatisfy({ $0.total < total }) {
                said.append(ongoing ? "C'est déjà l'année la plus photographiée de ta bibliothèque."
                                    : "C'est l'année la plus photographiée de ta bibliothèque.")
            } else if let previous {
                let more = total * 5 >= previous.total * 6
                let fewer = total * 6 <= previous.total * 5
                if more {
                    said.append((ongoing ? "Déjà plus" : "Plus") + " qu'en \(previous.year) : "
                                + "\(total.formatted()) contre \(previous.total.formatted()).")
                } else if fewer, !ongoing {
                    said.append("Moins qu'en \(previous.year) : "
                                + "\(total.formatted()) contre \(previous.total.formatted()).")
                }
            }
            if ongoing {
                if months >= elapsed, elapsed > 1 { said.append("Des photos chaque mois, jusqu'ici.") }
            } else if months == 12 {
                said.append("Des photos chaque mois de l'année.")
            } else {
                said.append("Des photos sur \(Self.said(months, "mois", "mois")).")
            }
        }
        if hearts == 1 {
            said.append("Tu en as mis une en favori.")
        } else if hearts > 1 {
            let number = hearts < HumanDate.spelled.count ? HumanDate.spelled[hearts] : hearts.formatted()
            said.append("Tu en as mis \(number) en favoris.")
        }
        return said
    }

    // MARK: Words

    /// « trois jours », « 142 jours », « un jour »: words up to twelve.
    static func said(_ n: Int, _ one: String, _ many: String) -> String {
        if n == 1 { return "un " + one }
        let number = n < HumanDate.spelled.count ? HumanDate.spelled[n] : n.formatted()
        return "\(number) \(many)"
    }

    /// « Jeudi 1er janvier, 0 h 12 »
    static func when(_ date: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return dayTitle(date, calendar, locale) + ", " + Chapter.clock(parts.hour ?? 0, parts.minute ?? 0)
    }

    /// « Samedi 14 août », « Jeudi 1er janvier »
    static func dayTitle(_ date: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        let weekday = formatter("EEEE", calendar, locale).string(from: date)
        let month = formatter("MMMM", calendar, locale).string(from: date)
        return capitalised("\(weekday) \(dayNumber(date, calendar)) \(month)".lowercased(with: locale))
    }

    private static func dayNumber(_ date: Date, _ calendar: Calendar) -> String {
        let number = calendar.component(.day, from: date)
        return number == 1 ? "1er" : String(number)
    }

    static func monthName(_ month: Int, _ calendar: Calendar, _ locale: Locale) -> String {
        let formatter = formatter("LLLL", calendar, locale)
        guard let date = calendar.date(from: DateComponents(year: 2001, month: month, day: 15)) else { return "" }
        return formatter.string(from: date).lowercased(with: locale)
    }

    private static func formatter(_ template: String, _ calendar: Calendar, _ locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private static func capitalised(_ text: String) -> String { Chapter.capitalised(text) }
}
