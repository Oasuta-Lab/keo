import Foundation

/// What the duel says about the two it puts face to face: the sentence under its question,
/// the line under each print, the advice, and its pages. Outside SwiftUI so every word can be
/// checked, and composed only from what is known: a definition read at home, a length read
/// from the box, never a guess.
///
/// The two are « celle de gauche » and « celle de droite »: photo and vidéo are both
/// feminine, and a side is what the eye finds, where A and B had to be looked up on a badge.
enum Faceoff {
    struct Pixels: Equatable, Sendable {
        let width: Int
        let height: Int

        var count: Int { width * height }
    }

    /// One side of the duel: the file, and what the box told about it when asked.
    struct Facts: Equatable, Sendable {
        let item: Item
        var pixels: Pixels?
        /// Seconds, for a video.
        var length: Double?
        /// « Favori », « Annotée », « Dans une collection »: why it may never lose.
        var protected: String?

        init(_ item: Item, pixels: Pixels? = nil, length: Double? = nil, protected: String? = nil) {
            self.item = item
            self.pixels = pixels
            self.length = length
            self.protected = protected
        }
    }

    /// Below a tenth, two weights or two definitions are the same to anyone looking.
    static let noticeable = 0.1

    static func side(_ side: SimilarDuel.Side) -> String {
        side == .a ? "celle de gauche" : "celle de droite"
    }

    // MARK: The sentence

    /// What they share, then where they differ: « La même prise, en deux fichiers : en HEIC
    /// dans « Photos Julien » à gauche, en JPEG dans « Photos Pauline » à droite. », and when
    /// it is so, a second sentence on definition and weight.
    static func sentence(kind: SimilarGroups.Kind, a: Facts, b: Facts,
                         locale: Locale = .current) -> String {
        let placed = placement(a.item, b.item)
        var first: String
        switch kind {
        case .similar:
            first = "Prises " + gap(a.item, b.item)
            if placed == nil, let folder = sharedFolder(a.item, b.item) {
                first += ", dans « \(folder) »"
            }
        case .twins:
            first = "La même prise, en deux fichiers"
        case .copies, .videoCopies:
            first = "Même nom et même poids, à deux endroits"
        }
        if let placed { first += (kind == .similar ? ", " : " : ") + placed }
        let second = quality(a, b, kind: kind, locale: locale)
        return ([first + "."] + (second.map { [$0] } ?? [])).joined(separator: " ")
    }

    /// « à 4 secondes d'écart », « à la même seconde », « à 2 min d'écart ».
    static func gap(_ a: Item, _ b: Item) -> String {
        guard let x = a.captureDate, let y = b.captureDate else { return "à un moment proche" }
        let seconds = Int(abs(x.timeIntervalSince(y)).rounded())
        if seconds == 0 { return "à la même seconde" }
        if seconds < 60 {
            return "à " + Plural.count(seconds, "seconde", "secondes") + " d'écart"
        }
        return "à \(seconds / 60) min d'écart"
    }

    /// Where the two lie and in what format, side by side; `nil` when neither differs.
    static func placement(_ a: Item, _ b: Item) -> String? {
        let (fa, fb) = folders(a, b)
        let (xa, xb) = (format(a), format(b))
        let byFolder = fa != fb
        let byFormat = xa != xb && !xa.isEmpty && !xb.isEmpty
        guard byFolder || byFormat else { return nil }
        func one(_ format: String, _ folder: String, _ place: String) -> String {
            [byFormat ? "en \(format)" : nil, byFolder ? "dans « \(folder) »" : nil, place]
                .compactMap { $0 }.joined(separator: " ")
        }
        return one(xa, fa, "à gauche") + ", " + one(xb, fb, "à droite")
    }

    /// The second sentence: which side has the finer definition, which weighs less. Copies
    /// share their weight by definition, so only the definition can speak for them.
    static func quality(_ a: Facts, _ b: Facts, kind: SimilarGroups.Kind,
                        locale: Locale = .current) -> String? {
        let video = a.item.kind == .video
        var sharper: SimilarDuel.Side?
        var sharpness = ""
        if let pa = a.pixels, let pb = b.pixels, differs(Double(pa.count), Double(pb.count)) {
            sharper = pa.count > pb.count ? .a : .b
            let (best, other) = pa.count > pb.count ? (pa, pb) : (pb, pa)
            sharpness = "a la meilleure définition (" + definition(best, video: video, locale: locale)
                + " contre " + definition(other, video: video, locale: locale) + ")"
        }
        var lighter: SimilarDuel.Side?
        var weight = ""
        if kind != .copies, kind != .videoCopies,
           differs(Double(a.item.size), Double(b.item.size)) {
            lighter = a.item.size < b.item.size ? .a : .b
            let saved = abs(a.item.size - b.item.size).formatted(.byteCount(style: .file).locale(locale))
            weight = "pèse \(saved) de moins"
        }
        switch (sharper, lighter) {
        case let (s?, l?) where s == l:
            return capitalised(side(s)) + " " + sharpness + " et " + weight + "."
        case let (s?, l?):
            return capitalised(side(s)) + " " + sharpness + ", " + side(l) + " " + weight + "."
        case let (s?, nil):
            return capitalised(side(s)) + " " + sharpness + "."
        case let (nil, l?):
            let same = a.pixels != nil && a.pixels == b.pixels
            return (same ? "Même définition ; " + side(l) : capitalised(side(l))) + " " + weight + "."
        case (nil, nil):
            return nil
        }
    }

    // MARK: Under each print

    /// Two short lines: what tells this one apart — its folder, or in a burst its second —
    /// then what it is: format, definition, length, weight.
    static func caption(of mine: Facts, against other: Facts, calendar: Calendar = .current,
                        locale: Locale = .current) -> (lead: String, detail: String) {
        let (folder, otherFolder) = folders(mine.item, other.item)
        var lead = folder
        if folder == otherFolder, let date = mine.item.captureDate,
           let theirs = other.item.captureDate, date != theirs {
            lead = second(date, calendar: calendar)
        }
        if let why = mine.protected { lead = why + " · " + lead }
        let video = mine.item.kind == .video
        let detail = [nonEmpty(format(mine.item)),
                      mine.pixels.map { definition($0, video: video, locale: locale) },
                      mine.length.map(Copies.clock),
                      mine.item.size.formatted(.byteCount(style: .file).locale(locale))]
            .compactMap { $0 }.joined(separator: " · ")
        return (lead, detail)
    }

    /// One element per print for VoiceOver: the side, what it is, where, when, and the star.
    static func spoken(_ side: SimilarDuel.Side, _ mine: Facts, against other: Facts,
                       suggested: Bool, calendar: Calendar = .current,
                       locale: Locale = .current) -> String {
        let video = mine.item.kind == .video
        let (folder, _) = folders(mine.item, other.item)
        let parts: [String?] = [
            (video ? "Vidéo" : "Photo") + (side == .a ? " de gauche" : " de droite"),
            nonEmpty(format(mine.item)),
            mine.pixels.map { definition($0, video: video, locale: locale) },
            mine.length.map { "durée " + Copies.clock($0) },
            mine.item.size.formatted(.byteCount(style: .file).locale(locale)),
            "dans « \(folder) »",
            mine.item.captureDate.map { "prise à " + second($0, calendar: calendar) },
            mine.protected.map { $0 + ", gardée d'office" },
            suggested ? "suggérée par Keo" : nil,
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: The advice

    /// The star said in words: « Keo garderait celle de gauche : l'original HEIC. » A
    /// protected one is not advice but a fact, and says so. For videos without a star, the
    /// copies' own « à toi de voir ».
    static func advice(_ suggestion: SimilarDuel.Suggestion?, a: Facts, b: Facts) -> String? {
        guard let suggestion else {
            return a.item.kind == .video ? Copies.undecided(a: a.item, b: b.item) : nil
        }
        let mine = suggestion.side == .a ? a : b
        if let why = mine.protected, why == suggestion.reason {
            let state: String
            switch why {
            case "Favori": state = "est un favori"
            case "Annotée": state = "porte une note"
            case "Dans une collection": state = "est dans une collection"
            default: state = "est protégée"
            }
            return capitalised(side(suggestion.side)) + " " + state + " : elle reste, quoi qu'il arrive."
        }
        return "Keo garderait " + side(suggestion.side) + " : " + lowered(suggestion.reason) + "."
    }

    // MARK: Pages

    /// The intro's large figure, what it counts, and what it is worth.
    static func overview(groups: [SimilarGroups.Group], bytes: Int64, videos: Bool,
                         locale: Locale = .current) -> (figure: Int, label: String, lead: String) {
        let many = groups.count > 1
        let label = videos
            ? (many ? "vidéos rangées deux fois" : "vidéo rangée deux fois")
            : (many ? "groupes de photos qui se ressemblent" : "groupe de photos qui se ressemblent")
        var lead = bytes > 0
            ? "Jusqu'à " + bytes.formatted(.byteCount(style: .file).locale(locale)) + " à libérer"
            : "Rien à libérer : tout y est protégé"
        if !videos {
            let similar = groups.filter { $0.kind == .similar }.count
            let twins = groups.filter { $0.kind == .twins }.count
            let copies = groups.filter { $0.kind == .copies }.count
            let parts = [similar > 0 ? Plural.count(similar, "rafale", "rafales") : nil,
                         twins > 0 ? Plural.count(twins, "même prise en deux fichiers",
                                                  "mêmes prises en deux fichiers") : nil,
                         copies > 0 ? Plural.count(copies, "copie probable", "copies probables") : nil]
                .compactMap { $0 }
            if parts.count > 1 { lead += ", dont " + list(parts) }
        }
        return (groups.count, label, lead + ".")
    }

    /// How the duel goes, said once, before it starts.
    static func howItGoes(videos: Bool) -> String {
        videos
            ? "Deux copies face à face : tu gardes l'une, l'autre ou les deux. Même nom et même "
              + "poids, c'est presque toujours la même vidéo, mais Keo ne compare pas leur contenu : "
              + "touche-en une pour la lire avant de choisir."
            : "Deux photos face à face : tu gardes l'une, l'autre ou les deux. Ce que tu écartes "
              + "attend dans la pile « À supprimer » ; rien ne bouge sur la Freebox."
    }

    /// The page when there is nothing to put face to face.
    static func empty(videos: Bool, alreadyDone: Int) -> (title: String, lead: String) {
        if alreadyDone > 0 {
            return ("Tout est départagé.",
                    Plural.count(alreadyDone,
                                 videos ? "vidéo déjà départagée" : "groupe déjà départagé",
                                 videos ? "vidéos déjà départagées" : "groupes déjà départagés")
                    + " : ce que tu as gardé ne revient pas ici.")
        }
        return videos
            ? ("Aucune vidéo en double.", "Chaque vidéo n'est rangée qu'une fois sur la Freebox.")
            : ("Rien à comparer.",
               "Ni rafale, ni même prise en deux fichiers, ni copie : chaque photo est seule de son espèce.")
    }

    /// What the photos without a print mean. From the library, at home, they are the ones Keo
    /// has never shown: the duel does not download them on its own. Away, they wait.
    static func waiting(_ count: Int, home: Bool, wholeLibrary: Bool) -> String? {
        guard count > 0 else { return nil }
        let photos = Plural.count(count, "photo n'a", "photos n'ont") + " pas encore d'empreinte"
        if home && wholeLibrary {
            return photos + " : Keo ne les a jamais affichées. Pour un dossier entier, lance la "
                + "comparaison depuis son menu …."
        }
        return photos + ", faute de vignette sur le téléphone. Leurs ressemblances viendront au "
            + "retour à la maison."
    }

    // MARK: Words

    /// « JPEG », « HEIC », « MOV »: the format as people name it, from the extension.
    static func format(_ item: Item) -> String {
        let ext = (item.name as NSString).pathExtension.uppercased()
        switch ext {
        case "JPG", "JPEG": return "JPEG"
        case "HEIC", "HEIF": return "HEIC"
        default: return ext
        }
    }

    /// « 12 Mpx », « 3,1 Mpx »; for a video, « 4K », « 1080p », « 720p ».
    static func definition(_ pixels: Pixels, video: Bool, locale: Locale = .current) -> String {
        if video {
            let short = min(pixels.width, pixels.height)
            if short >= 2160 { return "4K" }
            if short >= 1080 { return "1080p" }
            if short >= 720 { return "720p" }
            return "\(pixels.width) × \(pixels.height)"
        }
        let mega = Double(pixels.count) / 1_000_000
        let shown = mega < 10
            ? mega.formatted(.number.precision(.fractionLength(1)).locale(locale))
            : Int(mega.rounded()).formatted(.number.locale(locale))
        return shown + " Mpx"
    }

    /// The two folders as they are told apart: the last name when it differs, otherwise from
    /// the level where the paths part — two copies often differ only higher up.
    static func folders(_ a: Item, _ b: Item) -> (String, String) {
        let pa = SimilarGroups.folder(of: a).split(separator: "/").map(String.init)
        let pb = SimilarGroups.folder(of: b).split(separator: "/").map(String.init)
        guard pa != pb else { return (said(pa.suffix(1)), said(pb.suffix(1))) }
        var depth = 1
        while depth < max(pa.count, pb.count), pa.suffix(depth) == pb.suffix(depth) {
            depth += 1
        }
        return (said(pa.suffix(depth)), said(pb.suffix(depth)))
    }

    private static func sharedFolder(_ a: Item, _ b: Item) -> String? {
        let (fa, fb) = folders(a, b)
        return fa == fb ? fa : nil
    }

    private static func said(_ names: ArraySlice<String>) -> String {
        names.isEmpty ? "la racine" : names.map(FolderName.spoken).joined(separator: " › ")
    }

    private static func second(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    private static func differs(_ x: Double, _ y: Double) -> Bool {
        let larger = max(x, y)
        return larger > 0 && abs(x - y) / larger >= noticeable
    }

    private static func list(_ parts: [String]) -> String {
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " et " + last
    }

    private static func nonEmpty(_ text: String) -> String? {
        text.isEmpty ? nil : text
    }

    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func lowered(_ text: String) -> String {
        text.prefix(1).lowercased() + text.dropFirst()
    }
}
