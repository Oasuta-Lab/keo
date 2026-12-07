import Foundation

/// The rows of the viewer's info panel, in the order they are read. Pure, so the rule that
/// matters most here can be checked: a modification date is never passed off as the day the
/// photo was taken (CLAUDE.md §5).
enum PhotoFacts {
    struct Line: Identifiable, Equatable, Sendable {
        let label: String
        let value: String
        var id: String { label }
    }

    /// `capture` is what the index or the open page already knows; the file's own metadata
    /// is the fallback, for a photo the indexer has not reached yet.
    static func lines(for item: Item, capture: Date?, details: PhotoDetails?,
                      locale: Locale = .current, timeZone: TimeZone = .current) -> [Line] {
        var lines: [Line] = []
        var dateStyle = Date.FormatStyle(date: .complete, time: .shortened)
        dateStyle.locale = locale
        dateStyle.timeZone = timeZone

        if let taken = capture ?? details?.capture {
            lines.append(Line(label: "Prise de vue", value: taken.formatted(dateStyle)))
        } else {
            lines.append(Line(label: "Prise de vue", value: "Inconnue"))
            // Said, since it is all there is, but under its own name: on a NAS it is the day
            // the file was copied, not a day anyone took a picture.
            if let modified = item.modified {
                lines.append(Line(label: "Fichier modifié le", value: modified.formatted(dateStyle)))
            }
        }

        if let camera = details?.camera { lines.append(Line(label: "Appareil", value: camera)) }
        if let lens = details?.lens { lines.append(Line(label: "Objectif", value: lens)) }
        if let exposure = details?.exposure {
            lines.append(Line(label: "Réglages", value: exposure))
        }
        if let width = details?.pixelWidth, let height = details?.pixelHeight,
           width > 0, height > 0 {
            lines.append(Line(label: "Dimensions",
                              value: dimensions(width: width, height: height, locale: locale)))
        }
        if item.size > 0 {
            lines.append(Line(label: "Poids",
                              value: item.size.formatted(.byteCount(style: .file)
                                                            .locale(locale))))
        }
        if let folder = folder(of: item.path) {
            lines.append(Line(label: "Dossier", value: folder))
        }
        lines.append(Line(label: "Nom du fichier", value: item.name))
        return lines
    }

    /// "4 032 × 3 024 · 12,2 Mpx": the size a screen cares about, then the one a print does.
    static func dimensions(width: Int, height: Int, locale: Locale) -> String {
        let number = IntegerFormatStyle<Int>().locale(locale)
        let megapixels = (Double(width * height) / 1_000_000)
            .formatted(.number.precision(.fractionLength(1)).locale(locale))
        return "\(width.formatted(number)) × \(height.formatted(number)) · \(megapixels) Mpx"
    }

    /// The whole way down from the volume, since two folders called « 2024 » are common.
    static func folder(of path: String) -> String? {
        var parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return nil }
        parts.removeLast()
        return parts.joined(separator: " › ")
    }
}
