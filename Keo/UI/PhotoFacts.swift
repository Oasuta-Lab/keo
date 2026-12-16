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

    static let placeLabel = "Lieu"

    struct Position: Hashable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    /// Where the photo was taken: the file's own GPS block once the panel has read it, the
    /// index's copy of that same block before. `nil` when neither carries one.
    static func position(of item: Item, details: PhotoDetails?) -> Position? {
        switch details?.place ?? item.place {
        case .at(let latitude, let longitude)?:
            return Position(latitude: latitude, longitude: longitude)
        default:
            return nil
        }
    }

    /// `capture` is what the index or the open page already knows; the file's own metadata
    /// is the fallback, for a photo the indexer has not reached yet.
    ///
    /// The place row exists only when there is a position: a photo with none has no row, never
    /// an « Inconnu ». Until the geocoder answers — offline, or still waiting its turn — and
    /// when it has no name, the row shows the coordinates themselves.
    static func lines(for item: Item, capture: Date?, details: PhotoDetails?,
                      place: PlaceName.Lookup? = nil,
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

        if let position = position(of: item, details: details) {
            let value: String
            if case .named(let name)? = place {
                value = name
            } else {
                value = PlaceName.coordinates(latitude: position.latitude,
                                              longitude: position.longitude, locale: locale)
            }
            lines.append(Line(label: placeLabel, value: value))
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
