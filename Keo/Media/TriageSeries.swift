import Foundation

/// A file sorted and kept, remembered by path and size like the pile. It used to be the name
/// and the size — but two copies share both, and keeping one is exactly the decision not taken
/// about the other: the duel of copies then ended as soon as either was kept. The sort still
/// reads it by name (\`TriageSeries.make\`): there, a copy in another album has been looked at.
struct KeptKey: Hashable, Sendable {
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

/// One sorting session, photo by photo, outside SwiftUI and outside SQLite so its rules can be
/// checked alone. It only ever fills the « À supprimer » pile: nothing here reaches the NAS,
/// and the batch into Keo's trash stays the pile's own, with its confirmation.
///
/// There is no stored cursor. A series picks up where it stopped because every decision is
/// written as it is made — a keep into `kept`, a discard into the pile — and both are left
/// out of the next series. Counted as already done, so the progress reads « 12 / 240 » again
/// rather than starting over at one on a shorter series.
struct TriageSeries {
    enum Choice: Equatable, Sendable {
        case keep, discard
    }

    struct Decision: Equatable, Sendable {
        let item: Item
        var choice: Choice
        /// What entered the pile with this decision: the photo, and the Live video that
        /// followed it under `DiscardPile.companion`. Undoing takes out exactly that.
        var added: [Item]
    }

    let title: String
    /// Proposed in this order, one at a time.
    let pending: [Item]
    /// Sorted in an earlier session: kept, or already in the pile.
    let alreadyDone: Int
    /// Favourites taken out before the first photo: kept without being asked, never proposed.
    let favourites: Int
    /// Away from home, the photos with no thumbnail on the phone. Left for later and said,
    /// rather than shown as a grey square to decide on.
    let waiting: Int
    private(set) var decisions: [Decision] = []

    /// Stills only: a video has no business in a series called « Trier ces photos », and a
    /// Live video follows its still rather than being asked about. The order of `candidates`
    /// is kept, so a grid sorts in the order it shows. `available` is `nil` at home, where
    /// everything can be fetched.
    static func make(title: String, candidates: [Item], favourites: Set<String>,
                     kept: Set<KeptKey>, pile: Set<DiscardKey>,
                     available: Set<Item.ID>? = nil) -> TriageSeries {
        var seen: Set<Item.ID> = []
        var pending: [Item] = []
        var done = 0
        var favoured = 0
        var waiting = 0
        let keptNames = Set(kept.map { PrintKey(name: ($0.path as NSString).lastPathComponent,
                                                size: $0.size) })
        for item in candidates where item.kind == .image && seen.insert(item.id).inserted {
            if favourites.contains(item.path) {
                favoured += 1
            } else if pile.contains(DiscardKey(item)) || keptNames.contains(PrintKey(item)) {
                done += 1
            } else if let available, !available.contains(item.id) {
                waiting += 1
            } else {
                pending.append(item)
            }
        }
        return TriageSeries(title: title, pending: pending, alreadyDone: done,
                            favourites: favoured, waiting: waiting)
    }

    var current: Item? {
        decisions.count < pending.count ? pending[decisions.count] : nil
    }

    var isFinished: Bool { current == nil }

    var total: Int { alreadyDone + pending.count }

    /// The photo on screen, counted from one, among everything the series covers. Stays on
    /// the total once the last photo is decided.
    var position: Int { min(alreadyDone + decisions.count + 1, total) }

    /// « 12 / 240 ».
    func progressLabel(locale: Locale = .current) -> String {
        position.formatted(.number.locale(locale)) + " / " + total.formatted(.number.locale(locale))
    }

    /// The photos right after the one on screen, for the thumbnail pipeline to warm up.
    func upcoming(_ limit: Int) -> [Item] {
        let start = decisions.count + 1
        guard start < pending.count, limit > 0 else { return [] }
        return Array(pending[start ..< min(start + limit, pending.count)])
    }

    /// The caller has already written the decision: a keep into `kept`, a discard into the
    /// pile, whose answer is `added`. Ignored once the series is over.
    mutating func decide(_ choice: Choice, added: [Item] = []) {
        guard let item = current else { return }
        decisions.append(Decision(item: item, choice: choice,
                                  added: choice == .discard ? added : []))
    }

    /// The last decision, taken back. No limit inside the series, since nothing has left the
    /// phone; nothing before it either, since an earlier session is not this one's to undo.
    @discardableResult
    mutating func undo() -> Decision? {
        decisions.popLast()
    }

    /// From the recap: a photo set aside in this series is kept after all. Returns the
    /// decision as it was, so the caller takes exactly its `added` back out of the pile.
    @discardableResult
    mutating func rescue(_ item: Item) -> Decision? {
        guard let index = decisions.firstIndex(where: { $0.item == item && $0.choice == .discard })
        else { return nil }
        let before = decisions[index]
        decisions[index].choice = .keep
        decisions[index].added = []
        return before
    }

    var keptCount: Int { decisions.filter { $0.choice == .keep }.count }

    /// The photos kept in this series, in the order they were.
    var kept: [Item] { decisions.filter { $0.choice == .keep }.map(\.item) }

    /// The photos set aside in this series, in the order they were.
    var discarded: [Item] { decisions.filter { $0.choice == .discard }.map(\.item) }

    /// What the series put in the pile, Live videos included: that is what the trash would
    /// free on the NAS.
    var discardedBytes: Int64 {
        decisions.filter { $0.choice == .discard }
            .reduce(0) { total, decision in total + decision.added.reduce(0) { $0 + $1.size } }
    }

    /// « 38 gardées, 14 à supprimer, 410 Mo ».
    func recap(locale: Locale = .current) -> String {
        Self.recap(kept: keptCount, discarded: discarded.count, bytes: discardedBytes,
                   locale: locale)
    }

    static func recap(kept: Int, discarded: Int, bytes: Int64,
                      locale: Locale = .current) -> String {
        let keptPart = Plural.count(kept, "gardée", "gardées")
        guard discarded > 0 else { return keptPart + ", rien à supprimer" }
        return keptPart + ", " + discarded.formatted(.number.locale(locale)) + " à supprimer, "
            + bytes.formatted(.byteCount(style: .file).locale(locale))
    }

    /// Said before the first photo when the series is not the whole grid.
    func preamble() -> String? {
        var lines: [String] = []
        if waiting > 0 {
            lines.append("Hors de la maison : "
                + Plural.count(waiting, "photo attend", "photos attendent")
                + " le retour à la maison, faute de vignette sur le téléphone.")
        }
        if favourites > 0 {
            lines.append(Plural.count(favourites, "favori gardé", "favoris gardés") + " d'office.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

// MARK: Writing the decisions

extension TriageSeries {
    /// What the next series starts from: the favourites, what was kept, what sits in the pile.
    static func load(title: String, candidates: [Item], store: IndexStore,
                     available: Set<Item.ID>? = nil) async throws -> TriageSeries {
        let favourites = Set(try await store.favourites().map(\.path))
        let kept = try await store.keptKeys()
        let pile = try await store.discardKeys()
        return make(title: title, candidates: candidates, favourites: favourites, kept: kept,
                    pile: pile, available: available)
    }

    /// Writes a decision before the series records it, so a series killed at any point picks
    /// up exactly where its last written decision left it. Returns what entered the pile.
    static func write(_ choice: Choice, _ item: Item, store: IndexStore) async throws -> [Item] {
        switch choice {
        case .keep:
            try await store.markKept([item])
            return []
        case .discard:
            return try await store.discard([item])
        }
    }

    /// The way back from `write`: the mark taken off, or exactly what entered the pile.
    static func unwrite(_ decision: Decision, store: IndexStore) async throws {
        switch decision.choice {
        case .keep: try await store.unmarkKept([decision.item])
        case .discard: try await store.restore(decision.added)
        }
    }

    /// A rescue from the recap: out of the pile with its Live video, and kept.
    static func writeRescue(_ before: Decision, store: IndexStore) async throws {
        try await store.restore(before.added)
        try await store.markKept([before.item])
    }
}
