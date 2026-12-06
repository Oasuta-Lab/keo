import Foundation

/// A photo's identity for its fingerprint: the name and the size, like `file_by_identity` and
/// `kept`, so renaming or moving a folder on the NAS costs no recomputation.
struct PrintKey: Hashable, Sendable {
    let name: String
    let size: Int64

    init(name: String, size: Int64) {
        self.name = name
        self.size = size
    }

    init(_ item: Item) {
        self.init(name: item.name, size: item.size)
    }
}

/// What Vision says about one thumbnail. The vector is stored in half precision: Vision's
/// revision 2 already hands out values a `Float16` holds exactly (measured: the same distances
/// to the last printed digit), and it halves the file.
struct PhotoPrint: Equatable, Sendable {
    let vector: [Float16]
    /// `CalculateImageAestheticsScoresRequest`, from -1 to 1. `nil` when Vision gave nothing.
    let aesthetics: Float?
    /// The worst face's capture quality, from 0 to 1: a group photo is as good as its closed
    /// eyes. `nil` when no face was found.
    let faces: Float?

    /// Euclidean, which is what `computeDistance` returns for revision 2 (checked against it):
    /// 0 for the same image, about 1.1 for two unrelated photos, at most 2. The study's
    /// threshold is on this scale. Not the Swift API's `distance(to:)`, which measures the
    /// square of it: 0.18 where this says 0.43.
    func distance(to other: PhotoPrint) -> Float {
        guard vector.count == other.vector.count, !vector.isEmpty else { return .infinity }
        var sum: Float = 0
        for index in vector.indices {
            let gap = Float(vector[index]) - Float(other.vector[index])
            sum += gap * gap
        }
        return sum.squareRoot()
    }
}

/// The groups the duel goes through, recomputed from the index and the prints every time
/// rather than stored: it takes milliseconds, and the threshold can move without a migration.
///
/// The rule of the study, three links and nothing else:
/// 1. twins — the same name without its extension and the same second of capture, anywhere:
///    the HEIC in one person's folder and the JPEG shared into the other's;
/// 2. copies — the same name and the same size, what « Doublons probables » already counts;
/// 3. similar — in one folder, sorted by capture date, neighbours at most `window` apart
///    whose prints are closer than the threshold. Time picks the candidates, the image
///    confirms. Neighbour to neighbour: a burst chains, two shots an hour apart never compare.
///
/// Capture dates only: on a NAS the modification date is the copy date, and it would chain
/// every photo copied in the same minute.
enum SimilarGroups {
    static let window: TimeInterval = 60
    /// From one folder of 1 528 photos (study, §6). Still to be judged by eye, which is what
    /// the review screen is for while it is being tuned.
    static let threshold: Float = 0.5

    enum Kind: Sendable {
        /// `videoCopies` never comes out of `make`, which compares stills: it is
        /// `Copies.videoGroups`, handed to the same duel.
        case twins, copies, similar, videoCopies
    }

    struct Group: Identifiable, Equatable, Sendable {
        let kind: Kind
        /// In capture order, undated last, then by path: the duel goes through them in turn.
        let members: [Item]

        var id: String { members[0].path }

        var bytes: Int64 { members.reduce(0) { $0 + $1.size } }

        /// « 3 photos similaires », the duel's title.
        var title: String {
            switch kind {
            case .similar: return Plural.count(members.count, "photo similaire", "photos similaires")
            case .twins: return "Même prise, " + Plural.count(members.count, "fichier", "fichiers")
            case .copies: return Plural.count(members.count, "copie probable", "copies probables")
            case .videoCopies: return "Même vidéo, " + Plural.count(members.count, "copie", "copies")
            }
        }
    }

    /// Two photos of one folder taken at most `window` apart, one after the other.
    struct Link: Equatable, Sendable {
        let a: Item
        let b: Item
        let gap: TimeInterval
        /// `nil` while either print is missing.
        let distance: Float?
    }

    static func folder(of item: Item) -> String {
        (item.path as NSString).deletingLastPathComponent
    }

    /// Stills only, each once: a video is not a photo to compare, and a Live video follows its
    /// still into the pile rather than being asked about.
    static func photos(_ items: [Item]) -> [Item] {
        var seen: Set<Item.ID> = []
        return items.filter { $0.kind == .image && seen.insert($0.id).inserted }
    }

    /// Neighbours in time within each folder — the only pairs a print is ever compared on.
    static func links(_ items: [Item], prints: [PrintKey: PhotoPrint] = [:]) -> [Link] {
        var byFolder: [String: [Item]] = [:]
        for item in photos(items) where item.captureDate != nil {
            byFolder[folder(of: item), default: []].append(item)
        }
        var links: [Link] = []
        for folder in byFolder.keys.sorted() {
            let dated = byFolder[folder]!.sorted(by: chronological)
            for (a, b) in zip(dated, dated.dropFirst()) {
                let gap = b.captureDate!.timeIntervalSince(a.captureDate!)
                guard gap <= window else { continue }
                var distance: Float?
                if let first = prints[PrintKey(a)], let second = prints[PrintKey(b)] {
                    distance = first.distance(to: second)
                }
                links.append(Link(a: a, b: b, gap: gap, distance: distance))
            }
        }
        return links
    }

    /// The photos a print could put in a group: those with a neighbour in time. Computing the
    /// others would download thumbnails for nothing.
    static func needingPrints(_ items: [Item]) -> [Item] {
        var seen: Set<Item.ID> = []
        var needed: [Item] = []
        for link in links(items) {
            for item in [link.a, link.b] where seen.insert(item.id).inserted {
                needed.append(item)
            }
        }
        return needed
    }

    static func make(_ items: [Item], prints: [PrintKey: PhotoPrint],
                     threshold: Float = threshold) -> [Group] {
        let photos = photos(items)
        var index: [Item.ID: Int] = [:]
        for (position, item) in photos.enumerated() { index[item.id] = position }
        var parent = Array(photos.indices)
        func root(_ node: Int) -> Int {
            var node = node
            while parent[node] != node {
                parent[node] = parent[parent[node]]
                node = parent[node]
            }
            return node
        }
        func join(_ a: Int, _ b: Int) {
            let (ra, rb) = (root(a), root(b))
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        func joinAll(_ buckets: [some Hashable: [Int]]) {
            for members in buckets.values where members.count > 1 {
                for other in members.dropFirst() { join(members[0], other) }
            }
        }

        struct Moment: Hashable { let stem: String; let second: Int64 }
        var twins: [Moment: [Int]] = [:]
        var copies: [PrintKey: [Int]] = [:]
        for (position, item) in photos.enumerated() {
            copies[PrintKey(item), default: []].append(position)
            if let taken = item.captureDate {
                let second = Int64(taken.timeIntervalSince1970.rounded(.down))
                twins[Moment(stem: LivePhotos.key(item.name), second: second), default: []]
                    .append(position)
            }
        }
        joinAll(twins)
        joinAll(copies)

        var chained: Set<Int> = []
        for link in links(photos, prints: prints) {
            guard let distance = link.distance, distance < threshold,
                  let a = index[link.a.id], let b = index[link.b.id] else { continue }
            join(a, b)
            chained.insert(a)
        }

        var components: [Int: [Int]] = [:]
        for position in photos.indices { components[root(position), default: []].append(position) }
        var groups: [Group] = []
        for positions in components.values where positions.count > 1 {
            let members = positions.map { photos[$0] }.sorted(by: chronological)
            let kind: Kind
            if positions.contains(where: chained.contains) {
                kind = .similar
            } else if Set(members.map(PrintKey.init)).count == 1 {
                kind = .copies
            } else {
                kind = .twins
            }
            groups.append(Group(kind: kind, members: members))
        }
        return groups.sorted(by: newestFirst)
    }

    /// The groups touching a grid, whole: a twin lives in the other person's folder by
    /// definition, and leaving it out would hide the very pair the grid is in.
    static func touching(_ paths: Set<String>, in groups: [Group]) -> [Group] {
        groups.filter { group in group.members.contains { paths.contains($0.path) } }
    }

    /// What could leave the NAS at most: everything but one photo per group, and never what is
    /// protected. A ceiling, not a promise — keeping both is always one tap away. Live videos
    /// that would follow are not counted.
    static func freeable(_ group: Group, protected: Set<String>) -> Int64 {
        let open = group.members.filter { !protected.contains($0.path) }
        let total = open.reduce(0) { $0 + $1.size }
        guard open.count == group.members.count else { return total }
        return total - (open.map(\.size).max() ?? 0)
    }

    /// « 61 groupes · jusqu'à 1,2 Go », the line of the home card.
    static func summary(groups: Int, bytes: Int64, locale: Locale = .current) -> String {
        guard groups > 0 else { return "Aucun groupe" }
        let part = Plural.count(groups, "groupe", "groupes")
        guard bytes > 0 else { return part }
        return part + " · jusqu'à " + bytes.formatted(.byteCount(style: .file).locale(locale))
    }

    static func chronological(_ a: Item, _ b: Item) -> Bool {
        switch (a.captureDate, b.captureDate) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.path < b.path
        }
    }

    private static func newestFirst(_ a: Group, _ b: Group) -> Bool {
        let (x, y) = (a.members[0], b.members[0])
        switch (x.captureDate, y.captureDate) {
        case let (p?, q?) where p != q: return p > q
        case (_?, nil): return true
        case (nil, _?): return false
        default: return x.path < y.path
        }
    }
}
