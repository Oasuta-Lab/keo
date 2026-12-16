import Foundation

/// The local "À supprimer" pile: files set aside on this device, hidden everywhere else, and
/// nothing more. Nothing here touches the NAS — emptying the pile into the box's trash is a
/// separate door, built later and on purpose.
///
/// Keyed like a favourite, on the path and the size: the pile has to follow a file the index
/// sees move, and must outlive a sweep or a rebuild of the index.
struct DiscardKey: Hashable, Sendable {
    let path: String
    let size: Int64

    init(path: String, size: Int64) {
        self.path = path
        self.size = size
    }

    init(_ item: Item) {
        self.init(path: item.path, size: item.size)
    }
}

/// The rules of the pile, outside SwiftUI and outside SQLite so they can be checked alone.
enum DiscardPile {
    /// A file, one at a time, never a folder: setting a folder aside would hide a whole
    /// subtree on the strength of one long press.
    static func eligible(_ items: [Item]) -> [Item] {
        items.filter { !$0.isDirectory }
    }

    /// Splits a listing into what a grid may show and what the pile hides. Folders always
    /// stay; a hidden item is kept aside rather than dropped so an undo can bring it back
    /// without asking the box again.
    static func split(_ items: [Item], pile: Set<DiscardKey>)
        -> (shown: [Item], hidden: [Item]) {
        guard !pile.isEmpty else { return (items, []) }
        var shown: [Item] = []
        var hidden: [Item] = []
        shown.reserveCapacity(items.count)
        for item in items {
            if !item.isDirectory, pile.contains(DiscardKey(item)) {
                hidden.append(item)
            } else {
                shown.append(item)
            }
        }
        return (shown, hidden)
    }

    /// The video that leaves with the stills of one name, if any.
    ///
    /// `siblings` is every file of the folder sharing the stem, as the index knows them;
    /// `leaving` is what is set aside now plus what already sits in the pile. The video
    /// follows only under both conditions of the study, and stays otherwise — a video left
    /// behind becomes visible again, which is cosmetic, whereas a real video taken along
    /// with a homonymous photo would be lost:
    ///
    /// - identity confirmed: the video carries an identifier, and a still of that name
    ///   carries the very same one. Both read, both equal. A pair held only by the name, or
    ///   an unread half, is a doubt.
    /// - the last still of that name is leaving: dropping the JPEG while keeping the HEIC
    ///   leaves the `.MOV` with the HEIC.
    ///
    /// Two videos claiming the same identifier is a doubt too, and neither follows.
    static func companion(among siblings: [Item], leaving: Set<DiscardKey>) -> Item? {
        let stills = siblings.filter { $0.kind == .image }
        guard !stills.isEmpty,
              stills.allSatisfy({ leaving.contains(DiscardKey($0)) }) else { return nil }
        let identities = Set(stills.compactMap(\.contentID).filter { !$0.isEmpty })
        guard !identities.isEmpty else { return nil }
        let videos = siblings.filter { video in
            guard video.kind == .video, let id = video.contentID, !id.isEmpty else { return false }
            return identities.contains(id)
        }
        return videos.count == 1 ? videos[0] : nil
    }

    /// The undo banner after setting aside. A Live Photo counts once: its video follows, it
    /// is not a second thing the owner chose.
    static func setAsideLabel(_ count: Int) -> String {
        count > 1 ? Plural.count(count, "fichier", "fichiers") + " mis de côté" : "Mis de côté"
    }

    static func putBackLabel(_ count: Int) -> String {
        Plural.count(count, "fichier remis", "fichiers remis")
    }

    /// The head of the pile, where what reassures has to be read before the button rather than
    /// in its confirmation: « 3 photos et 1 vidéo attendent ton feu vert, 31 Mo en tout. Pour
    /// l'instant, rien n'a bougé sur la Freebox. »
    ///
    /// The weight is the pile's own total, Live videos included, the one the confirmation will
    /// announce; the kinds are what the grid shows, so a photo and its hidden video count once.
    static func waiting(photos: Int, videos: Int, others: Int, bytes: Int64,
                        locale: Locale = .current) -> String? {
        let total = photos + videos + others
        guard total > 0 else { return nil }
        var parts = [photos > 0 ? Plural.count(photos, "photo", "photos") : nil,
                     videos > 0 ? Plural.count(videos, "vidéo", "vidéos") : nil].compactMap { $0 }
        if others > 0 {
            parts.append(Plural.count(others, parts.isEmpty ? "fichier" : "autre fichier",
                                      parts.isEmpty ? "fichiers" : "autres fichiers"))
        }
        let what = parts.count > 1
            ? parts.dropLast().joined(separator: ", ") + " et " + parts[parts.count - 1]
            : parts[0]
        let weight = bytes.formatted(.byteCount(style: .file).locale(locale))
        return total > 1
            ? "\(what) attendent ton feu vert, \(weight) en tout. "
                + "Pour l'instant, rien n'a bougé sur la Freebox."
            : "\(what) attend ton feu vert (\(weight)). "
                + "Pour l'instant, rien n'a bougé sur la Freebox."
    }

    /// Where the pile goes, and how back is found: said once, under the sentence above.
    static let destination = "Au feu vert, tout part dans « Corbeille Keo », à la racine du "
        + "disque de la Freebox. Rien n'y est effacé : dans Parcourir, un appui long sur un "
        + "fichier de la corbeille, puis « Remettre en place »."

    /// « 3 fichiers · 1,2 Go » — the line on the home card.
    static func summary(count: Int, bytes: Int64, locale: Locale = .current) -> String {
        let weight = bytes.formatted(.byteCount(style: .file).locale(locale))
        return Plural.count(count, "fichier", "fichiers") + " · " + weight
    }
}
