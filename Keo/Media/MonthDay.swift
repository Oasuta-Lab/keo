import Foundation

/// A day of the year with no year attached: what « Ce jour-là » is about.
///
/// Not a `Date`: a date picker bound to a `Date` lives in the current year, and in 2026 it
/// cannot offer 29 February — the one day a person born on it most wants to look back on.
/// The day stays within what *some* year allows, so February always goes to 29.
struct MonthDay: Hashable, Sendable {
    let month: Int
    let day: Int

    init?(month: Int, day: Int) {
        guard (1...12).contains(month), (1...Self.days(in: month)).contains(day) else {
            return nil
        }
        self.month = month
        self.day = day
    }

    /// Read in the Gregorian calendar whatever the phone is set to: the index compares
    /// against `strftime('%m-%d')`, which knows no other. Local time zone, like `'localtime'`.
    init(_ date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day], from: date)
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    /// The longest the month ever gets, leap years included.
    static func days(in month: Int) -> Int {
        switch month {
        case 2: return 29
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Same day in another month, pulled back to the month's last day when it has no such day:
    /// turning the month wheel from 31 March to April lands on 30 April, not on nothing.
    func with(month newMonth: Int) -> MonthDay {
        let clamped = min(max(newMonth, 1), 12)
        return MonthDay(month: clamped, day: min(day, Self.days(in: clamped)))!
    }

    func with(day newDay: Int) -> MonthDay {
        MonthDay(month: month, day: min(max(newDay, 1), Self.days(in: month)))!
    }

    /// Back from `key`, the form a link carries. Strict: a day no year has is refused here
    /// rather than clamped, since a link that names one was not written by Keo.
    init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              let month = Int(parts[0]), let day = Int(parts[1]) else { return nil }
        self.init(month: month, day: day)
    }

    /// `MM-DD`, the shape `strftime('%m-%d', …)` produces.
    var key: String {
        (month < 10 ? "0" : "") + String(month) + "-" + (day < 10 ? "0" : "") + String(day)
    }

    /// « 25 décembre », « 1er janvier » — the ordinal is French typography, and no
    /// `DateFormatter` template writes it.
    var label: String {
        (day == 1 ? "1er" : String(day)) + " " + Self.monthNames[month - 1]
    }

    /// Lowercase, format context: the form that follows a day number.
    static let monthNames: [String] = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.monthSymbols
    }()
}

/// A day someone chose instead of today, and when they chose it.
///
/// The choice is for catching up on a day just missed, not a new default: once the calendar
/// has moved on, the card goes back to today on its own rather than keep showing a day that
/// nobody asked for today.
struct DayChoice: Equatable, Sendable {
    let day: MonthDay
    let madeOn: Date

    /// The day to show, `nil` meaning today. Choosing today's own date is not a choice.
    func shown(now: Date = Date(), calendar: Calendar = .current) -> MonthDay? {
        guard calendar.isDate(madeOn, inSameDayAs: now) else { return nil }
        let today = MonthDay(now, timeZone: calendar.timeZone)
        return day == today ? nil : day
    }
}
