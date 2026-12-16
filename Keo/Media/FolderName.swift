import Foundation

/// How a folder's name is said, wherever it is said rather than looked up: on a card, on the
/// widget, in a notification.
///
/// The raw name stays where it is an identity — the breadcrumb, the info panel, the
/// statistics, anything the owner compares with the Finder.
enum FolderName {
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
}
