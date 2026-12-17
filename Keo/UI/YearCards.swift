import CoreGraphics
import Foundation

/// Home's shelf of years: one card per year « Ton année » can tell, the newest first, each with
/// its cover, the year in big and one short line.
///
/// The line follows the story's thresholds and nothing else (`YearStory`): the months it names
/// are the page's « mois forts », and a year without one says how many days it holds rather
/// than inventing a highlight. In December the year ending leads the shelf, larger; in January
/// the year just finished does, since that is when it is complete.
enum YearCards {
    struct Card: Sendable, Equatable, Identifiable {
        let year: Int
        /// Larger, and first: the year ending in December, the year just finished in January.
        let featured: Bool
        /// « L'année qui s'achève », only on the featured card.
        let eyebrow: String?
        /// « 1 240 photos · août, le mois fort »
        let line: String
        /// What VoiceOver reads for the whole card.
        let spoken: String
        let cover: Item?

        var id: Int { year }
    }

    /// The cards, in the order they stand. `today` is the clock, injectable so December and
    /// January can be checked on any day.
    static func cards(_ shelves: [YearShelf], today: Date = Date(), calendar: Calendar = .current,
                      locale: Locale = .current) -> [Card] {
        let eligible = Set(YearStory.years(shelves.map {
            YearTally(year: $0.year, photos: $0.photos, videos: $0.videos)
        }))
        let current = calendar.component(.year, from: today)
        let month = calendar.component(.month, from: today)
        let lead = featured(eligible: eligible, today: today, calendar: calendar)
        let ordered = shelves.filter { eligible.contains($0.year) }
            .sorted { ($0.year == lead ? 1 : 0, $0.year) > ($1.year == lead ? 1 : 0, $1.year) }
        return ordered.map { shelf in
            let ongoing = shelf.year == current
            let line = parts(shelf, ongoing: ongoing, elapsed: ongoing ? month : 12,
                             calendar: calendar, locale: locale)
            let isLead = shelf.year == lead
            let eyebrow = isLead ? (ongoing ? "L'année qui s'achève" : "L'année qui vient de finir") : nil
            let title = "Ton année \(String(shelf.year))"
            return Card(year: shelf.year, featured: isLead, eyebrow: eyebrow,
                        line: line.joined(separator: " · "),
                        spoken: (eyebrow.map { "\(title), \($0.lowercased(with: locale))" } ?? title)
                            + ". " + line.joined(separator: ", ") + ".",
                        cover: shelf.cover)
        }
    }

    /// December: the year ending. January: the one that has just ended. Otherwise none — the
    /// shelf simply runs newest first.
    static func featured(eligible: Set<Int>, today: Date, calendar: Calendar = .current) -> Int? {
        let current = calendar.component(.year, from: today)
        switch calendar.component(.month, from: today) {
        case 12: return eligible.contains(current) ? current : nil
        case 1: return eligible.contains(current - 1) ? current - 1 : nil
        default: return nil
        }
    }

    /// The black veil under the year, from the bottom of the photograph up to the top of the
    /// figure: the least that holds it at the large-text ratio over the brightest patch under
    /// it. Until the thumbnail is measured, `unmeasured`, which holds it even over white.
    static func veil(over tone: ReadableVeil.Tone?, frame: CGSize, year: CGRect) -> Double {
        guard let tone, frame.width > 0, frame.height > 0, !year.isEmpty else { return unmeasured }
        let region = ReadableVeil.visible(year.insetBy(dx: -8, dy: -8),
                                          of: CGSize(width: tone.width, height: tone.height), filling: frame)
        return ReadableVeil.veil(over: tone, in: region, for: [FrontPage.Ink.title])
    }

    static let unmeasured = 0.55

    /// The count, then the strong months when the story has some, otherwise the days.
    static func parts(_ shelf: YearShelf, ongoing: Bool, elapsed: Int, calendar: Calendar = .current,
                      locale: Locale = .current) -> [String] {
        let count = Plural.media(photos: shelf.photos, videos: shelf.videos)
        let strong = YearStory.strongMonthNumbers(shelf.months, total: shelf.total, elapsed: elapsed)
        let names = strong.map { YearStory.monthName($0, calendar, locale) }
        switch names.count {
        case 1:
            return [count, "\(names[0]), le mois fort"]
        case 2:
            return [count, "\(names[0]) et \(names[1]), les mois forts"]
        case 0:
            return [count, "sur " + YearStory.said(shelf.days, "jour", "jours")
                    + (ongoing ? ", jusqu'ici" : "")]
        default:
            return [count, YearStory.said(names.count, "mois fort", "mois forts")]
        }
    }
}
