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
    static func reminder(on morning: Date, years: [YearTally],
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
        let text = words(year: year, day: day, found: found)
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
    static func words(year: Int, day: MonthDay,
                      found: [YearTally]) -> (title: String, body: String) {
        let media = what(photos: found.reduce(0) { $0 + $1.photos },
                         videos: found.reduce(0) { $0 + $1.videos })
        let newest = found[0].year
        let oldest = found[found.count - 1].year
        switch found.count {
        case 1:
            let ago = year - newest
            return (ago == 1 ? "Il y a un an, ce jour-là…" : "Il y a \(ago) ans, ce jour-là…",
                    "\(media) du \(day.label) \(newest) à revoir.")
        case 2:
            return ("Il y a \(year - newest) et \(year - oldest) ans, ce jour-là…",
                    "\(media) de \(oldest) et \(newest) à revoir.")
        default:
            return ("Ce jour-là, \(found.count) années de souvenirs",
                    "De \(oldest) à \(newest) : \(media) à revoir.")
        }
    }

    private static func what(photos: Int, videos: Int) -> String {
        let shown = [photos > 0 ? Plural.count(photos, "photo", "photos") : nil,
                     videos > 0 ? Plural.count(videos, "vidéo", "vidéos") : nil].compactMap { $0 }
        return shown.joined(separator: " et ")
    }

    private static func fireDate(of morning: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: morning)
    }
}
