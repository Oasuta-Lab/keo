import Foundation

/// The label at the top of the viewer, the way a museum labels a picture: the day in full,
/// then the hour, the place and how long ago.
///
/// The file name used to lead, with the date in small under it: « IMG_0104.JPG » before
/// « 16 déc. 2021 ». The date is why Keo exists; the name is a fact about storage and lives
/// in the info panel. Pure, so the honesty rule can be checked: a modification date is said
/// under its own name and never told as a day someone took a picture (CLAUDE.md §5).
struct Cartel: Equatable, Sendable {
    /// « Mardi 11 août 2025 », « Modifié le 16 décembre 2021 ».
    let day: String
    /// « 16 h 42 · Larmor-Plage »: when in the day, and where. `nil` when neither is known.
    let moment: String?
    /// « il y a deux ans », beside a capture date only.
    let ago: String?

    /// The second line on one line, while it fits.
    var detail: String? {
        let parts = [moment, ago].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One element for VoiceOver, read in the order it is printed.
    var spoken: String {
        ([day] + [moment, ago].compactMap { $0 }).joined(separator: ", ")
            .replacingOccurrences(of: " · ", with: ", ")
    }

    /// `place` is a name, never coordinates: a cartel that reads « 48,8566° N » says nothing a
    /// person would say, and the info panel already shows them.
    init(date: MediaDate?, place: String?, ago: String?, locale: Locale = .current,
         timeZone: TimeZone = .current) {
        guard let date else {
            day = "Date de prise de vue inconnue"
            moment = place
            self.ago = nil
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        switch date.source {
        case .capture:
            formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMy")
            let text = formatter.string(from: date.date)
            day = text.prefix(1).uppercased(with: locale) + text.dropFirst()
            self.ago = ago
        case .modification:
            formatter.setLocalizedDateFormatFromTemplate("dMMMMy")
            day = "Modifié le " + formatter.string(from: date.date)
            self.ago = nil
        }
        let parts = calendar.dateComponents([.hour, .minute], from: date.date)
        // « 16 h 42 », the French typographic hour, rather than the clock's « 16:42 ».
        let hour = parts.hour.map { "\($0) h " + String(format: "%02d", parts.minute ?? 0) }
        let shown = [hour, place].compactMap { $0 }
        moment = shown.isEmpty ? nil : shown.joined(separator: " · ")
    }
}
