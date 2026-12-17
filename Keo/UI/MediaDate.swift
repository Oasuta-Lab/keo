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

    /// « il y a huit ans », « l'année dernière »: places the photo at a glance, beside the exact
    /// date, in the words « Ce jour-là » uses (`HumanDate.yearsAgo`), so the two screens never
    /// say the same span two ways.
    ///
    /// Only from a capture date. « il y a deux ans » under a copy date would date the copy and
    /// read as the shooting, which is the very lie "Modifié le" exists to prevent. Nothing for
    /// this year's photos, whose date already reads as recent, nor for a date ahead of the clock.
    func ago(now: Date = Date(), calendar: Calendar = .current,
             locale: Locale = .current) -> String? {
        guard source == .capture, HumanDate.yearsBetween(date, now, calendar: calendar) > 0 else {
            return nil
        }
        return HumanDate.yearsAgo(from: date, to: now, calendar: calendar).lowercased(with: locale)
    }
}
