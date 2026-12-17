import Foundation

/// One morning's « Ce jour-là » notification, decided before `UserNotifications` sees it.
struct MorningReminder: Equatable, Sendable {
    /// One per morning, so planning the same morning twice replaces it rather than stacking.
    let id: String
    /// Year, month, day, hour and minute, with no time zone: the trigger follows the phone's
    /// clock, so a trip to Tokyo still rings at 9 h there, on the day it is there.
    let fire: DateComponents
    let day: MonthDay
    let title: String
    let body: String
    let link: URL
}

/// Which mornings get a notification, and what it says. Outside `UserNotifications` so it
/// can be checked: a notification that promises photos and opens an empty card, or that
/// rings on a day with nothing, would only show itself one morning at a time.
///
/// Local notifications planned ahead rather than a daily repeating trigger: a repeating
/// trigger carries one fixed text, and the point is to say what each morning holds — and to
/// say nothing on a morning that holds nothing.
enum MorningPlan {
    static let hour = 9
    /// Mornings planned ahead. The plan is redone on every opening and after every indexing
    /// pass, so a week only matters to someone who stopped opening Keo — and a reminder that
    /// fades after a week of silence is a reminder, not insistence. Far under the 64 pending
    /// notifications iOS keeps per app.
    static let window = 7
    static let prefix = "keo.ce-jour-la."

    /// The mornings to plan from `now`, as the start of each day: today's while 9 h has not
    /// passed, then the next ones, `window` in all.
    static func mornings(from now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let first = fireDate(of: today, calendar: calendar).map { $0 > now } == true ? 0 : 1
        return (first..<first + window).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today)
        }
    }

    /// The notification for `morning`, given what the index holds on that day in earlier
    /// years — `nil` when it holds nothing, since an empty morning says nothing.
    static func reminder(on morning: Date, years: [YearTally], folders: [MemoryFolder] = [],
                         calendar: Calendar = .current) -> MorningReminder? {
        let found = years.filter { $0.total > 0 }.sorted { $0.year > $1.year }
        guard !found.isEmpty else { return nil }
        // Two calendars on purpose: the years come from SQLite's `strftime('%Y')`, which is
        // Gregorian, while the trigger is matched against the phone's own calendar.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let said = gregorian.dateComponents([.year, .month, .day], from: morning)
        let local = calendar.dateComponents([.era, .year, .month, .day], from: morning)
        guard let year = said.year, let month = said.month, let dayNumber = said.day else {
            return nil
        }
        let day = MonthDay(morning, timeZone: calendar.timeZone)
        let text = words(year: year, day: day, found: found, folders: folders)
        var fire = local
        fire.hour = hour
        fire.minute = 0
        return MorningReminder(
            id: prefix + String(format: "%04d-%02d-%02d", year, month, dayNumber),
            fire: fire,
            day: day, title: text.title, body: text.body, link: link(day))
    }

    /// `keo://onthisday?day=MM-DD`, read back by `DeepLink`.
    static func link(_ day: MonthDay) -> URL {
        var parts = URLComponents()
        parts.scheme = "keo"
        parts.host = "onthisday"
        parts.queryItems = [URLQueryItem(name: "day", value: day.key)]
        return parts.url!
    }

    /// One year says how long ago, two say both, more say the span: past three, a list of
    /// « il y a » stops being read on a lock screen.
    ///
    /// The memory is named after its folder when one folder says what the day was: one year
    /// puts it in the title (« Il y a 3 ans : Noël »), several add it to the body. Never a
    /// preposition in front of it (« au », « à la », « en »): the name is whatever the owner
    /// typed, and a wrong one reads worse than none.
    static func words(year: Int, day: MonthDay, found: [YearTally],
                      folders: [MemoryFolder] = []) -> (title: String, body: String) {
        let media = Plural.media(photos: found.reduce(0) { $0 + $1.photos },
                                 videos: found.reduce(0) { $0 + $1.videos })
        let newest = found[0].year
        let oldest = found[found.count - 1].year
        let names = found.compactMap { tally in
            folders.first { $0.year == tally.year }
                .flatMap { name(of: $0, among: tally) }
                .map { (year: tally.year, total: tally.total, name: $0) }
        }
        switch found.count {
        case 1:
            let ago = year - newest
            let since = ago == 1 ? "Il y a un an" : "Il y a \(ago) ans"
            return (names.first.map { "\(since) : \($0.name)" } ?? "\(since), ce jour-là…",
                    "\(media) du \(day.label) \(newest) à revoir.")
        case 2:
            return ("Il y a \(year - newest) et \(year - oldest) ans, ce jour-là…",
                    "\(media) de \(oldest) et \(newest) à revoir" + among(names) + ".")
        default:
            return ("Ce jour-là, \(found.count) années de souvenirs",
                    "De \(oldest) à \(newest) : \(media) à revoir" + among(names) + ".")
        }
    }

    /// « , dont « Noël » en 2023 »: the fullest year that has a name, the newest on a tie.
    private static func among(_ names: [(year: Int, total: Int, name: String)]) -> String {
        guard let named = names.max(by: { ($0.total, $0.year) < ($1.total, $1.year) }) else {
            return ""
        }
        return ", dont « \(named.name) » en \(named.year)"
    }

    /// The folder's name when it can stand for the day: it holds at least half of that
    /// year's memories, and its name says something a date does not already say.
    static func name(of folder: MemoryFolder, among tally: YearTally) -> String? {
        guard tally.total > 0, folder.count * 2 >= tally.total,
              let last = folder.path.split(separator: "/").last else { return nil }
        let name = FolderName.spoken(String(last))
        return telling(name) ? name : nil
    }

    /// Whether a folder's name is about something. « 2023-12 », « Décembre 2023 »,
    /// « DCIM », « 100APPLE » or « Vrac » are where photos were put, not what happened.
    static func telling(_ name: String) -> Bool {
        let words = name.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
            .split { !$0.isLetter }
            .map(String.init)
        return words.contains { !filing.contains($0) }
    }

    private static let filing: Set<String> = [
        "janvier", "fevrier", "mars", "avril", "mai", "juin", "juillet", "aout", "septembre",
        "octobre", "novembre", "decembre", "janv", "fevr", "avr", "juil", "sept", "oct", "nov",
        "dec", "er", "apple", "dcim", "camera", "roll", "pellicule", "photo", "photos", "video",
        "videos", "image", "images", "img", "iphone", "ipad", "import", "imports", "export",
        "exports", "divers", "vrac", "misc", "autres", "a", "trier", "sauvegarde", "backup",
        "upload", "uploads", "telechargements", "downloads", "screenshots", "captures", "d",
        "ecran", "de", "du", "des", "et", "le", "la", "les",
    ]

    private static func fireDate(of morning: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: morning)
    }
}
