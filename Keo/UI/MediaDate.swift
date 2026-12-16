import Foundation

/// What a viewer should print under a photo, and where the date came from.
///
/// The listing only gives the file's modification time, which on a NAS is frequently the day
/// the file was copied rather than the day it was taken. When the real capture date can be
/// read from the file, it wins and is shown bare; otherwise the modification date is shown
/// and labelled, so a misleading date is never passed off as the shooting date.
struct MediaDate: Equatable, Sendable {
    enum Source: Equatable, Sendable { case capture, modification }

    let date: Date
    let source: Source

    init?(capture: Date?, modification: Date?) {
        if let capture {
            self.date = capture
            self.source = .capture
        } else if let modification {
            self.date = modification
            self.source = .modification
        } else {
            return nil
        }
    }

    var text: String {
        let formatted = date.formatted(date: .abbreviated, time: .shortened)
        return source == .capture ? formatted : "Modifié le \(formatted)"
    }

    /// « il y a 8 ans », « il y a 3 mois »: places the photo at a glance, beside the exact date.
    ///
    /// Only from a capture date. « il y a 2 ans » under a copy date would date the copy and read
    /// as the shooting, which is the very lie "Modifié le" exists to prevent.
    ///
    /// Whole years since the anniversary, not a difference of calendar years: a photo of
    /// 30 December seen on 2 January was taken three days ago, not « il y a 1 an ». Counted from
    /// the start of each day, so the anniversary itself already says the new figure, whatever
    /// the hour. Under a year, whole months; under a month, nothing, since the date beside it
    /// already reads as recent. A date ahead of the clock says nothing either.
    func ago(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard source == .capture else { return nil }
        let elapsed = calendar.dateComponents([.year, .month],
                                              from: calendar.startOfDay(for: date),
                                              to: calendar.startOfDay(for: now))
        if let years = elapsed.year, years > 0 {
            return "il y a " + Plural.count(years, "an", "ans")
        }
        if let months = elapsed.month, months > 0 {
            return "il y a " + Plural.count(months, "mois", "mois")
        }
        return nil
    }
}
