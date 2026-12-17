import Foundation

/// Dates the way a person says them, for the surfaces where a date is a memory rather than a
/// fact: "Il y a sept ans", "Un mardi de juillet 2019".
///
/// Never in place of a date that is evidence — there the exact date is the information, and
/// `MediaDate`'s hard-won "Modifié le" honesty stands. The viewer's caption only adds
/// `yearsAgo` beside a capture date (`MediaDate.ago`), so both screens say it the same way.
/// Pure and outside SwiftUI so the arithmetic that is easy to get wrong at year boundaries can
/// be pinned down.
enum HumanDate {
    /// Spelled out up to twelve, then numerals — the French typographic rule, and the point at
    /// which a word stops reading faster than a figure.
    static let spelled = ["zéro", "un", "deux", "trois", "quatre", "cinq", "six",
                                  "sept", "huit", "neuf", "dix", "onze", "douze"]

    /// "Il y a sept ans", "L'année dernière", "Cette année".
    static func yearsAgo(from then: Date, to now: Date = Date(),
                         calendar: Calendar = .current) -> String {
        let years = yearsBetween(then, now, calendar: calendar)
        switch years {
        case ..<1: return "Cette année"
        case 1: return "L'année dernière"
        default:
            let count = years < spelled.count ? spelled[years] : String(years)
            return "Il y a \(count) ans"
        }
    }

    /// Calendar years, not anniversaries: 2019 is "il y a sept ans" all through 2026, and a photo
    /// of 31 December is "l'année dernière" on 1 January, as a person would say it.
    static func yearsBetween(_ then: Date, _ now: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.year, from: now) - calendar.component(.year, from: then)
    }

    /// "Un mardi de juillet 2019" — the weekday carries more of a memory than the day number,
    /// which nobody remembers anyway.
    /// Without the year where the page already shows it in big: « Un mardi de juillet ».
    static func story(_ day: Date, year: Bool = true, locale: Locale = .current,
                      calendar: Calendar = .current) -> String {
        let weekday = formatter("EEEE", locale).string(from: day).lowercased(with: locale)
        let month = formatter("LLLL", locale).string(from: day).lowercased(with: locale)
        // "Un" and not "Le": there were four Tuesdays that July and this is one of them.
        let told = "Un \(weekday) \(of(month))"
        return year ? "\(told) \(calendar.component(.year, from: day))" : told
    }

    /// « de juillet », « d'août »: the elision French makes before a vowel. Only vowels: no
    /// month starts with an h, and an aspirated h would refuse it anyway.
    static func of(_ word: String) -> String {
        guard let first = word.first, "aeiouyàâäéèêëîïôöûüœ".contains(first.lowercased()) else {
            return "de " + word
        }
        return "d'" + word
    }

    /// "Juillet 2009 — il y a dix-sept ans".
    static func origin(_ day: Date, now: Date = Date(), locale: Locale = .current,
                       calendar: Calendar = .current) -> String {
        let month = formatter("LLLL yyyy", locale).string(from: day)
        let since = yearsAgo(from: day, to: now, calendar: calendar).lowercased(with: locale)
        return month.prefix(1).uppercased() + month.dropFirst() + " — " + since
    }

    /// "Samedi 16 décembre · il y a trois ans · 4 éléments": one year of « Ce jour-là », under
    /// its number. The weekday is that year's, which is the one the photos remember.
    static func dayLine(_ day: Date, count: Int, now: Date = Date(), locale: Locale = .current,
                        calendar: Calendar = .current) -> String {
        let date = formatter("EEEE d MMMM", locale).string(from: day)
        let since = yearsAgo(from: day, to: now, calendar: calendar).lowercased(with: locale)
        return [date.prefix(1).uppercased() + date.dropFirst(), since,
                Plural.count(count, "élément", "éléments")].joined(separator: " · ")
    }

    private static func formatter(_ template: String, _ locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}
