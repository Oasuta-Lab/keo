import Foundation

/// The same file found twice — same name, same size — and which copy to keep. Outside SwiftUI
/// and SQLite so the rules can be checked alone.
///
/// The study counted 182 such groups across the library, 258 copies for 18.2 GB, nearly all of
/// it videos copied twice. Stills already have their duel; this hands the videos to the same
/// duel, the same pile and the same `kept`, rather than to a second system.
///
/// Same name and same size is not a hash. Keo says so on screen, and adds what it can see that
/// contradicts it: two capture dates, two lengths, a photo of the same name beside one copy.
enum Copies {
    /// Videos sharing their name and size in at least two places, as duel groups.
    ///
    /// `namesakes` gives, for a video's path, every file of its folder with the same stem.
    /// A video `DiscardPile.companion` would take along with those stills is the moving half
    /// of a Live Photo: it is never asked about, it follows its still.
    static func videoGroups(_ videos: [Item], namesakes: [String: [Item]]) -> [SimilarGroups.Group] {
        var seen: Set<Item.ID> = []
        var byIdentity: [PrintKey: [Item]] = [:]
        for video in videos where video.kind == .video && seen.insert(video.id).inserted {
            if isLiveHalf(video, namesakes: namesakes[video.path] ?? []) { continue }
            byIdentity[PrintKey(video), default: []].append(video)
        }
        return byIdentity.values
            .filter { $0.count > 1 }
            .map { SimilarGroups.Group(kind: .videoCopies,
                                       members: $0.sorted(by: canonicalFirst)) }
            .sorted(by: heaviestFirst)
    }

    static func isLiveHalf(_ video: Item, namesakes: [Item]) -> Bool {
        let stills = namesakes.filter { $0.kind == .image }
        guard !stills.isEmpty else { return false }
        let siblings = namesakes.contains { $0.path == video.path } ? namesakes : namesakes + [video]
        return DiscardPile.companion(among: siblings, leaving: Set(stills.map(DiscardKey.init)))?
            .path == video.path
    }

    /// A photo of the same stem sits beside it, without being proven its Live partner: the
    /// video is offered, and the screen says what it might be.
    static func besideStill(_ video: Item, namesakes: [Item]) -> Bool {
        namesakes.contains { $0.kind == .image } && !isLiveHalf(video, namesakes: namesakes)
    }

    // MARK: Which copy to keep

    /// Folders a file passes through rather than lives in, folded (case and accents aside).
    /// Kept to names nobody would give an album on purpose.
    static let transitFolders: Set<String> = [
        "telechargements", "telechargement", "downloads", "download", "a trier", "tmp", "temp",
        "temporaire", "copie", "copies", "copy", "backup", "backups", "sauvegarde",
        "sauvegardes", "import", "imports", "export", "exports", "airdrop", "whatsapp",
        "telegram", "nouveau dossier", "untitled folder", "sans titre", "divers",
    ]

    /// The folder on the path that marks the copy as passing through, as the owner named it,
    /// or `nil` when the copy looks put away on purpose.
    static func transitFolder(of path: String) -> String? {
        let folders = (path as NSString).deletingLastPathComponent
            .split(separator: "/").map(String.init)
        return folders.last { folder in
            let folded = SearchQuery.fold(folder).trimmingCharacters(in: .whitespaces)
            return transitFolders.contains(folded)
                || folded.hasPrefix("copie de ") || folded.hasPrefix("copy of ")
                || folded.hasSuffix(" copie") || folded.hasSuffix(" copy")
        }
    }

    /// Between two copies of one file, the one put away: the other sits in « Téléchargements »
    /// or the like. `nil` when both or neither do — then the folders say nothing.
    static func suggestion(a: Item, b: Item) -> SimilarDuel.Suggestion? {
        guard PrintKey(a) == PrintKey(b) else { return nil }
        switch (transitFolder(of: a.path), transitFolder(of: b.path)) {
        case let (nil, other?): return .init(side: .a, reason: "L'autre est dans « \(other) »")
        case let (other?, nil): return .init(side: .b, reason: "L'autre est dans « \(other) »")
        default: return nil
        }
    }

    /// Said instead of a star, so its absence reads as « the folders say nothing » rather than
    /// as a forgotten suggestion.
    static func undecided(a: Item, b: Item) -> String {
        transitFolder(of: a.path) != nil && transitFolder(of: b.path) != nil
            ? "Les deux sont dans un dossier de passage : à toi de voir."
            : "Aucune des deux n'est dans un dossier de passage : à toi de voir."
    }

    /// The order a group is shown in: the copy put away first, so it holds the duel and the
    /// copies passing through come to face it. Then by path, which is stable.
    static func canonicalFirst(_ a: Item, _ b: Item) -> Bool {
        let (x, y) = (transitFolder(of: a.path) == nil, transitFolder(of: b.path) == nil)
        if x != y { return x }
        return a.path < b.path
    }

    private static func heaviestFirst(_ a: SimilarGroups.Group, _ b: SimilarGroups.Group) -> Bool {
        let (x, y) = (a.bytes - a.members[0].size, b.bytes - b.members[0].size)
        return x != y ? x > y : a.id < b.id
    }

    // MARK: What leaves a doubt

    /// Two captures this far apart are two moments, not one file copied.
    static let captureTolerance: TimeInterval = 2
    /// Lengths read by AVFoundation from two copies of one file agree to the frame.
    static let lengthTolerance: Double = 0.5

    /// What the screen says under two copies, beyond « same name, same size ». Each line is a
    /// reason to look before choosing; none of them is a verdict.
    static func doubts(a: Item, b: Item, lengths: (Double?, Double?) = (nil, nil),
                       besideStill: Set<String> = []) -> [String] {
        var lines: [String] = []
        if let x = a.captureDate, let y = b.captureDate, abs(x.timeIntervalSince(y)) > captureTolerance {
            lines.append("Dates de prise de vue différentes : ce ne sont peut-être pas les mêmes vidéos.")
        }
        if let x = lengths.0, let y = lengths.1, abs(x - y) > lengthTolerance {
            lines.append("Durées différentes : ce ne sont pas les mêmes vidéos.")
        }
        let beside = [("celle de gauche", a), ("celle de droite", b)]
            .filter { besideStill.contains($0.1.path) }.map(\.0)
        if !beside.isEmpty {
            lines.append("Une photo du même nom est à côté de "
                         + (beside.count == 2 ? "chacune" : beside[0])
                         + " : c'est peut-être la vidéo d'une Live Photo.")
        }
        return lines
    }

    /// « 1:07 », « 1:02:03 ».
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let whole = Int(seconds.rounded())
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
