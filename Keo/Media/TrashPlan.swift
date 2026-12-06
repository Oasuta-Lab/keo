import Foundation

/// What emptying the pile into Keo's trash would do, decided before anything leaves the phone.
///
/// Pure, outside SwiftUI and SQLite, because every rule that decides what moves has to be
/// checkable on its own: which files, into which folder of the trash, with which Live videos.
/// The trash mirrors the tree — `/NAS/Perso/Photos/IMG_1.HEIC` goes to
/// `/NAS/Corbeille Keo/2026-12-06 11h42/Perso/Photos/IMG_1.HEIC` — so no two files of a batch
/// can collide, and the way back can be read in the trash itself, by any device or the Finder,
/// without Keo writing a manifest on the NAS.
struct TrashPlan: Sendable, Equatable {
    /// One `fs/mv` call: every file of one source folder, into one folder of the trash. A
    /// still and its Live video share a folder, so they always travel in the same call.
    struct Move: Sendable, Equatable {
        let source: String
        let destination: String
        let files: [Item]

        static func == (a: Move, b: Move) -> Bool {
            a.source == b.source && a.destination == b.destination
                && a.files.map(DiscardKey.init) == b.files.map(DiscardKey.init)
        }
    }

    let batch: String
    let moves: [Move]
    /// In the pile but not movable: already in the trash, or on no volume Keo can name.
    let refused: [Item]

    var files: [Item] { moves.flatMap(\.files) }
    var fileCount: Int { moves.reduce(0) { $0 + $1.files.count } }
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var isEmpty: Bool { moves.isEmpty }

    /// Videos travelling with a still of their name — what the confirmation calls « vidéos de
    /// Live Photos », so nobody is surprised to find twice as many files in the trash.
    var liveVideos: Int {
        moves.reduce(0) { total, move in
            let stills = Set(move.files.filter { $0.kind == .image }.map { LivePhotos.key($0.name) })
            return total + move.files.filter {
                $0.kind == .video && stills.contains(LivePhotos.key($0.name))
            }.count
        }
    }

    /// Every folder the batch needs, parents first, each once: the trash itself, the batch,
    /// then the original tree one level at a time — `fs/mkdir` makes a single level.
    var folders: [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for move in moves {
            guard let volume = KeoTrash.volume(of: move.destination) else { continue }
            var path = KeoTrash.root(onVolume: volume)
            let rest = move.destination.dropFirst(path.count).split(separator: "/")
            if seen.insert(path).inserted { ordered.append(path) }
            for part in rest {
                path += "/" + part
                if seen.insert(path).inserted { ordered.append(path) }
            }
        }
        return ordered
    }

    /// « 2026-12-06 11h42 » — sorts by itself in the Finder, and says when.
    static func batchName(at date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        return formatter.string(from: date)
    }

    /// Where a folder's files land in the trash of a batch, or nil off any volume.
    static func destination(for source: String, batch: String) -> String? {
        guard let volume = KeoTrash.volume(of: source + "/x") else { return nil }
        let rest = source.dropFirst(volume.count + 1)
        return KeoTrash.root(onVolume: volume) + "/" + batch + rest
    }

    /// The plan for a pile.
    ///
    /// `namesakes` is what the index knows of every file sharing a stem with a still of the
    /// pile, in the same folder — identifiers included. A Live video joins its still only
    /// under `DiscardPile.companion`, the rule the pile already applies: identity read and
    /// equal on both sides, and the last still of that name leaving. The pile may hold a still
    /// whose video was a doubt when it was set aside and has been confirmed since; this is
    /// the last chance to take it along, and the same rule decides.
    static func make(pile: [Item], namesakes: [Item], at date: Date,
                     timeZone: TimeZone = .current) -> TrashPlan {
        let batch = batchName(at: date, timeZone: timeZone)
        var refused: [Item] = []
        var chosen: [Item] = []
        for item in DiscardPile.eligible(pile) {
            let folder = (item.path as NSString).deletingLastPathComponent
            if KeoTrash.contains(item.path) || destination(for: folder, batch: batch) == nil {
                refused.append(item)
            } else {
                chosen.append(item)
            }
        }

        let leaving = Set(chosen.map(DiscardKey.init))
        var groups: [String: [Item]] = [:]
        for sibling in namesakes where !sibling.isDirectory {
            let folder = (sibling.path as NSString).deletingLastPathComponent
            groups[folder + "|" + LivePhotos.key(sibling.name), default: []].append(sibling)
        }
        var companions: [Item] = []
        var asked: Set<String> = []
        for still in chosen where still.kind == .image {
            let folder = (still.path as NSString).deletingLastPathComponent
            let group = folder + "|" + LivePhotos.key(still.name)
            guard asked.insert(group).inserted, let siblings = groups[group],
                  let video = DiscardPile.companion(among: siblings, leaving: leaving),
                  !leaving.contains(DiscardKey(video)) else { continue }
            companions.append(video)
        }

        var bySource: [String: [Item]] = [:]
        for item in chosen + companions {
            bySource[(item.path as NSString).deletingLastPathComponent, default: []].append(item)
        }
        let moves = bySource.keys.sorted().compactMap { source -> Move? in
            guard let destination = destination(for: source, batch: batch) else { return nil }
            let files = bySource[source, default: []].sorted { $0.name < $1.name }
            return Move(source: source, destination: destination, files: files)
        }
        return TrashPlan(batch: batch, moves: moves, refused: refused)
    }

    // MARK: Before and after the move

    /// What a fresh listing still shows exactly as the index knew it — same name, same size.
    /// A file replaced or removed since is left out and named, never moved on trust.
    static func stillThere(_ files: [Item], in listing: [ListedFile])
        -> (kept: [(item: Item, listed: ListedFile)], changed: [Item]) {
        var byKey: [Identity: ListedFile] = [:]
        for file in listing { byKey[Identity(file.name, file.size)] = file }
        var kept: [(item: Item, listed: ListedFile)] = []
        var changed: [Item] = []
        for item in files {
            if let listed = byKey[Identity(item.name, item.size)] {
                kept.append((item, listed))
            } else {
                changed.append(item)
            }
        }
        return (kept, changed)
    }

    /// The way back for files of a batch, as the trash shows them right now: what is still
    /// there exactly as it left — same name byte for byte, same size, and a path in the trash
    /// that leads back to the folder it came from — and what is not, which is never moved.
    static func stillInTrash(_ files: [Item], from source: String, in listing: [TrashedFile])
        -> (kept: [(item: Item, trashed: TrashedFile)], changed: [Item]) {
        var byKey: [Identity: TrashedFile] = [:]
        for file in listing where file.originalFolder == source {
            byKey[Identity(file.name, file.size)] = file
        }
        var kept: [(item: Item, trashed: TrashedFile)] = []
        var changed: [Item] = []
        for item in files {
            if let trashed = byKey[Identity(item.name, item.size)] {
                kept.append((item, trashed))
            } else {
                changed.append(item)
            }
        }
        return (kept, changed)
    }

    /// Splits what is about to go back between what can, and what would land on a name the
    /// original folder already holds again. "skip" would leave those in the trash anyway;
    /// knowing it beforehand is what lets Keo say why. Byte for byte again: a composed and a
    /// decomposed « é.jpg » are two names, and the box would take the one back.
    static func freePlaces<T>(_ files: [T], name: (T) -> String, in folder: [ListedFile])
        -> (free: [T], taken: [T]) {
        let occupied = Set(folder.map { Array($0.name.utf8) })
        var free: [T] = []
        var taken: [T] = []
        for file in files {
            if occupied.contains(Array(name(file).utf8)) {
                taken.append(file)
            } else {
                free.append(file)
            }
        }
        return (free, taken)
    }

    /// What « Remettre en place » takes back for one file seen in the trash: the file, plus
    /// the videos of its name in the same folder of the trash when it is a still. Each one
    /// carries the path it came from.
    ///
    /// Looser than the way in, on purpose. Going in, a video wrongly taken along would leave
    /// its folder; coming back, every file of that folder of the trash came from the same
    /// place, so the worst a homonymous video can do is go home too. And the trash is out of
    /// the index: its Live identifiers were never read, so the strict rule would never match.
    static func restoring(_ file: Item, among siblings: [Item]) -> [Item] {
        guard let original = KeoTrash.original(of: file.path) else { return [] }
        let folder = (original as NSString).deletingLastPathComponent
        let back = { (item: Item) in
            Item(path: folder + "/" + item.name, name: item.name, isDirectory: false,
                 size: item.size, modified: item.modified, mimeType: item.mimeType,
                 captureDate: item.captureDate)
        }
        var taken = [back(file)]
        let here = (file.path as NSString).deletingLastPathComponent
        let key = LivePhotos.key(file.name)
        if file.kind == .image {
            taken += siblings.filter {
                $0.kind == .video && ($0.path as NSString).deletingLastPathComponent == here
                    && LivePhotos.key($0.name) == key
            }.sorted { $0.name < $1.name }.map(back)
        }
        return taken
    }

    /// The verdict on each file of a move, from what the box shows **afterwards** — never from
    /// the answer to the request. A dropped connection after the move, a task that said
    /// "failed" halfway, an app killed in the middle: the two listings settle all of them.
    ///
    /// - in the source: it did not move (whatever the destination says — "skip" kept it).
    /// - gone from the source, in the destination with its size: it is in the trash.
    /// - gone from both: it left, but not to where Keo put it. The index lets it go, since the
    ///   box no longer shows it there, and the count says so apart.
    static func verdict(for files: [Item], source: [ListedFile],
                        destination: [ListedFile]) -> Verdict {
        let here = Set(source.map { Identity($0.name, $0.size) })
        let there = Set(destination.map { Identity($0.name, $0.size) })
        var verdict = Verdict()
        for item in files {
            let key = Identity(item.name, item.size)
            if here.contains(key) {
                verdict.stayed.append(item)
            } else if there.contains(key) {
                verdict.moved.append(item)
            } else {
                verdict.vanished.append(item)
            }
        }
        return verdict
    }

    /// A name as the box stores it, byte for byte. Swift's `String` equality is canonical:
    /// a composed and a decomposed « é.jpg » compare equal, yet they are two files on the box,
    /// and matching them would move the one the owner did not choose.
    private struct Identity: Hashable {
        let bytes: [UInt8]
        let size: Int64

        init(_ name: String, _ size: Int64) {
            self.bytes = Array(name.utf8)
            self.size = size
        }
    }

    struct Verdict: Sendable, Equatable {
        var moved: [Item] = []
        var stayed: [Item] = []
        var vanished: [Item] = []

        static func == (a: Verdict, b: Verdict) -> Bool {
            a.moved.map(DiscardKey.init) == b.moved.map(DiscardKey.init)
                && a.stayed.map(DiscardKey.init) == b.stayed.map(DiscardKey.init)
                && a.vanished.map(DiscardKey.init) == b.vanished.map(DiscardKey.init)
        }
    }

    // MARK: Words

    /// The one confirmation: how many, how heavy, where it goes, and what is worth knowing.
    static func confirmation(fileCount: Int, bytes: Int64, favourites: Int, notes: Int,
                             liveVideos: Int, locale: Locale = .current) -> String {
        let weight = bytes.formatted(.byteCount(style: .file).locale(locale))
        var text = Plural.count(fileCount, "fichier", "fichiers") + " · " + weight
            + (fileCount > 1 ? " iront" : " ira")
            + " dans « \(KeoTrash.name) » sur la Freebox. Rien n'est effacé : "
            + "la corbeille se vide à la main, depuis le Finder ou Freebox OS."
        var worth: [String] = []
        if favourites > 0 { worth.append(Plural.count(favourites, "favori", "favoris")) }
        if notes > 0 { worth.append(Plural.count(notes, "fichier", "fichiers") + " avec une note") }
        if liveVideos > 0 {
            worth.append(Plural.count(liveVideos, "vidéo", "vidéos") + " de Live Photos")
        }
        if !worth.isEmpty { text += "\n\nDont " + Self.joined(worth) + "." }
        return text
    }

    /// « 3 fichiers remis en place », and what stayed in the trash, with the reason.
    static func restored(moved: Int, taken: Int, homeless: Int, stayed: Int,
                         vanished: Int) -> String {
        var parts: [String] = []
        if moved > 0 || (taken == 0 && homeless == 0 && stayed == 0 && vanished == 0) {
            parts.append(Plural.count(moved, "fichier remis", "fichiers remis") + " en place")
        }
        if taken > 0 {
            parts.append(Plural.count(taken, "resté", "restés") + " dans la corbeille : "
                         + "la place est prise")
        }
        if homeless > 0 {
            parts.append(Plural.count(homeless, "resté", "restés") + " dans la corbeille : "
                         + "le dossier n'existe plus")
        }
        if stayed > 0 { parts.append(Plural.count(stayed, "resté", "restés") + " dans la corbeille") }
        if vanished > 0 { parts.append(Plural.count(vanished, "introuvable", "introuvables")) }
        return parts.joined(separator: " · ")
    }

    /// « 3 fichiers dans la corbeille », and what did not go, said apart.
    static func outcome(moved: Int, stayed: Int, vanished: Int) -> String {
        var parts: [String] = []
        if moved > 0 || (stayed == 0 && vanished == 0) {
            parts.append(Plural.count(moved, "fichier", "fichiers") + " dans la corbeille")
        }
        if stayed > 0 { parts.append(Plural.count(stayed, "resté", "restés") + " dans la pile") }
        if vanished > 0 { parts.append(Plural.count(vanished, "introuvable", "introuvables")) }
        return parts.joined(separator: " · ")
    }

    private static func joined(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " et " + parts[parts.count - 1]
    }
}

/// One line of the intention journal: a file Keo is about to move, written **before** the
/// request goes out, so an app killed mid-batch can find out what happened on its next launch
/// by listing two folders instead of guessing.
///
/// Both ways use it. `source` is always where the file leaves from and `destination` where it
/// goes; `file.path` is always the place it had before the trash, which is what the index,
/// the favourites and the memory of `trashed` are keyed on.
struct TrashIntent: Sendable, Equatable {
    enum Direction: Int, Sendable {
        case toTrash = 0
        case fromTrash = 1
    }

    let file: Item
    let source: String
    let destination: String
    let batch: String
    let added: Double
    var direction: Direction = .toTrash

    static func == (a: TrashIntent, b: TrashIntent) -> Bool {
        DiscardKey(a.file) == DiscardKey(b.file) && a.source == b.source
            && a.destination == b.destination && a.batch == b.batch
            && a.direction == b.direction
    }
}
