import Foundation

/// What the top of Home shows, decided outside SwiftUI so its fallbacks can be checked.
///
/// The front page is a photograph, edge to edge. On a day with memories it is « Ce jour-là ».
/// On a day without — most days, for a modest library — it is the latest moment, the folder
/// the newest photo landed in, rather than a grey sentence on a white page. Only when there is
/// no photo at all does the page fall back to the plain header.
enum FrontPage {
    struct Year: Equatable {
        let year: Int
        let items: [Item]
    }

    /// The folder the newest photo sits in, and that photo as its cover.
    struct Moment: Equatable {
        let cover: Item
        let path: String
        /// The folder's own name, for the grid's title once pushed.
        let name: String
        /// The name as it is said: without the sort prefix the owner typed to order folders.
        let title: String
    }

    enum Lead: Equatable {
        case memories
        case moment(Moment)
        case plain
    }

    /// One page per year, newest first. Photos without a capture date have no year to sit in,
    /// and the modification date is never a stand-in for one.
    static func years(of memories: [Item], calendar: Calendar = .current) -> [Year] {
        let grouped = Dictionary(grouping: memories) { item in
            item.captureDate.map { calendar.component(.year, from: $0) } ?? 0
        }
        return grouped.filter { $0.key > 0 }
            .sorted { $0.key > $1.key }
            .map { Year(year: $0.key, items: $0.value) }
    }

    /// `recent` comes from the index newest first, by capture date: its first dated photo is
    /// the latest moment. A photo at the root has no folder to open, so it leads nothing.
    static func lead(years: [Year], recent: [Item]) -> Lead {
        if !years.isEmpty { return .memories }
        guard let cover = recent.first(where: { $0.kind == .image && $0.captureDate != nil }),
              let folder = BrowserSource.parent(of: cover),
              let path = folder.folderPath, path != FreeboxClient.rootPath
        else { return .plain }
        return .moment(Moment(cover: cover, path: path, name: folder.title,
                              title: spoken(folder.title)))
    }

    /// « 12 Raclette chez Aoife » → « Raclette chez Aoife ».
    ///
    /// Two digits and a separator: the number people put in front of a folder so the Finder
    /// lists the months in order. One digit is more often part of the name (« 3 mousquetaires »),
    /// four are a year, which says something, and a name that is only a number stays whole
    /// rather than becoming nothing.
    static func spoken(_ name: String) -> String {
        guard let match = name.firstMatch(of: /^\d{2}[ ._-]+/) else { return name }
        let rest = name[match.range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let first = rest.first, first.isLetter else { return name }
        return rest
    }

    /// When the moment was, the way someone would say it a few days later: « Aujourd'hui »,
    /// « Hier », a weekday within the week, then the date, with the year once it is another.
    static func when(_ day: Date, now: Date = Date(), locale: Locale = .current,
                     calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: now)
        let then = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: then, to: start).day ?? 0
        let template: String
        switch days {
        case ..<0: template = "EEEEdMMMM"
        case 0: return "Aujourd'hui"
        case 1: return "Hier"
        case 2...6: template = "EEEE"
        default:
            template = calendar.component(.year, from: day) == calendar.component(.year, from: now)
                ? "EEEEdMMMM" : "dMMMMyyyy"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        let text = formatter.string(from: day)
        return text.prefix(1).uppercased(with: locale) + text.dropFirst()
    }
}
