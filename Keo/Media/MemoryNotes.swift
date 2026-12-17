import Foundation

/// The line under each year of the « Ce jour-là » widget, composed by the app because the
/// extension knows neither the folders nor the index.
enum MemoryNotes {
    /// One line per year: the folder that stands for it (`FolderName.telling`) and how much
    /// it holds (`WidgetManifest.note`). `found` comes newest first and stops at a limit;
    /// when it is `full` no year was cut, otherwise the oldest year in it may have been, and
    /// its count is left out rather than printed short.
    static func byYear(_ found: [Item], full: Bool, calendar: Calendar = .current) -> [Int: String] {
        var byYear: [Int: [Item]] = [:]
        for item in found {
            guard let capture = item.captureDate else { continue }
            byYear[calendar.component(.year, from: capture), default: []].append(item)
        }
        let oldest = byYear.keys.min()
        return byYear.reduce(into: [:]) { notes, entry in
            let (year, items) = entry
            let whole = full || year != oldest
            notes[year] = WidgetManifest.note(
                folder: FolderName.telling(of: items),
                photos: whole ? items.count { $0.kind == .image } : nil,
                videos: whole ? items.count { $0.kind == .video } : nil)
        }
    }
}
