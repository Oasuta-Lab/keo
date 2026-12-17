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

    /// The white of each line laid on the photograph, and what it owes: Lumière's 5:1 for
    /// text of ordinary size, 3.5:1 for the large title and the logotype, a margin over WCAG's
    /// 4.5:1 and 3:1. The views read their opacity here, so the veil is measured for the text
    /// actually drawn.
    enum Ink {
        static let date = ReadableVeil.Ink(opacity: 0.85, ratio: PhotoLight.text)
        static let logotype = ReadableVeil.Ink(opacity: 1, ratio: PhotoLight.large)
        static let eyebrow = ReadableVeil.Ink(opacity: 0.8, ratio: PhotoLight.text)
        static let title = ReadableVeil.Ink(opacity: 1, ratio: PhotoLight.large)
        static let detail = ReadableVeil.Ink(opacity: 0.85, ratio: PhotoLight.text)

        /// The date and the logotype, under the status bar. The round buttons and the year
        /// chips carry their own dark glass on top of the veil, so plain text always owes more.
        static let top = [date, logotype]
        static let caption = [eyebrow, title, detail]
    }

    struct Veils: Equatable {
        let top: Double
        let caption: Double
    }

    /// Each block's veil, measured on the part of the photograph under it. The frames are in
    /// the photograph's own points; the margin keeps the text's shadow and the ascenders of a
    /// larger Dynamic Type inside what is measured.
    static func veils(over tone: ReadableVeil.Tone, frame: CGSize, top: CGRect,
                      caption: CGRect) -> Veils {
        let image = CGSize(width: tone.width, height: tone.height)
        func veil(_ block: CGRect, _ inks: [ReadableVeil.Ink]) -> Double {
            let region = ReadableVeil.visible(block.insetBy(dx: -8, dy: -8), of: image, filling: frame)
            return ReadableVeil.veil(over: tone, in: region, for: inks)
        }
        return Veils(top: veil(top, Ink.top), caption: veil(caption, Ink.caption))
    }

    /// Where a year chip stands in the carousel's turn: the years before the one on screen
    /// have had theirs, the ones after are still to come.
    enum Turn: Equatable {
        case seen, current, ahead
    }

    static func turn(of index: Int, shown: Int) -> Turn {
        index < shown ? .seen : index == shown ? .current : .ahead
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
                              title: FolderName.spoken(folder.title)))
    }

    /// Whether the status bar sits on the photograph, and so has to be drawn light whatever
    /// the appearance. The page runs up under the bar, and in light mode the system drew the
    /// clock black on a picture the veil had darkened for white text. Once the photograph has
    /// scrolled out from under the bar, the page behind it is the plain background again.
    static func statusBarOnPhoto(_ lead: Lead, photoHeight: Double, statusBar: Double,
                                 scrolled: Double) -> Bool {
        lead != .plain && photoHeight > statusBar && scrolled < photoHeight - statusBar
    }

    /// The pins' chapô: « Les quatre dossiers que tu as épinglés. »
    static func pinsLine(_ count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "Le dossier que tu as épinglé."
        default:
            let number = count < HumanDate.spelled.count ? HumanDate.spelled[count] : count.formatted()
            return "Les \(number) dossiers que tu as épinglés."
        }
    }

    /// The latest photos' chapô: « La plus récente a été prise hier. » Said from `when`,
    /// so the shelf and the une never disagree on what « vendredi » means.
    static func latestLine(_ day: Date, now: Date = Date(), locale: Locale = .current,
                           calendar: Calendar = .current) -> String {
        let said = when(day, now: now, locale: locale, calendar: calendar).lowercased(with: locale)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        // « hier », « vendredi » stand alone; a date takes its article.
        let told = (0...6).contains(days) ? said : "le " + said
        return "La plus récente a été prise \(told)."
    }

    /// The page's last line: « 18 960 photos et 312 vidéos, de 2009 à 2026. Toutes sont
    /// restées sur la Freebox. » From the dated photos only — the years they span are what
    /// is claimed. The trash is a folder of the Freebox too, which is why « toutes » holds.
    static func colophon(_ years: [YearTally]) -> String? {
        let photos = years.reduce(0) { $0 + $1.photos }
        let videos = years.reduce(0) { $0 + $1.videos }
        guard photos + videos > 0, let first = years.map(\.year).min(),
              let last = years.map(\.year).max() else { return nil }
        let span = first == last ? "en \(first)" : "de \(first) à \(last)"
        // Photo and vidéo are both feminine: « toutes » holds for any mix.
        let all = photos + videos == 1 ? "Elle est restée" : "Toutes sont restées"
        return "\(Plural.media(photos: photos, videos: videos)), \(span). \(all) sur la Freebox."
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
