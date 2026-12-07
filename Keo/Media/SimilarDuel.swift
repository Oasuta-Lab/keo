import Foundation

/// The duel of similar photos, outside SwiftUI and outside SQLite so its rules can be checked
/// alone: two photos side by side, keep A, keep B or keep both, then the next one.
///
/// Within a group the photos come in capture order. The one kept faces the next; when both
/// are kept, the next faces the one just kept — the latest in time, so in a burst it is its
/// nearest neighbour and the duel most worth asking — while the earlier one is settled.
///
/// What it writes is the sort's own: a loser goes into the « À supprimer » pile at once (with
/// its Live video under `DiscardPile.companion`), and when a group ends, what is left of it
/// goes into `kept`. Nothing here reaches the NAS.
///
/// No stored cursor, as for the sort. A group none of whose photos is still open — every one
/// kept or protected — is done; one interrupted halfway comes back without its losers, which
/// sit in the pile, and starts again from its first photo.
struct SimilarDuel {
    enum Choice: Equatable, Sendable {
        case keepA, keepB, keepBoth
    }

    /// Where the duel stands: the photo holding the group, and the next one to face it.
    struct Cursor: Equatable, Sendable {
        let group: Int
        let holder: Item
        let next: Int
    }

    struct Round: Equatable, Sendable {
        let group: SimilarGroups.Group
        let a: Item
        let b: Item
    }

    /// What a choice writes before the duel records it.
    struct Writes: Equatable, Sendable {
        var pile: [Item] = []
        /// Non-empty only when the choice ends the group: what survives it.
        var keep: [Item] = []
    }

    struct Decision: Equatable, Sendable {
        let before: Cursor
        let a: Item
        let b: Item
        let choice: Choice
        let loser: Item?
        let survivors: [Item]
        /// Exactly what entered the pile and `kept`: undoing takes out that and nothing else.
        var pileAdded: [Item]
        var keptAdded: [Item]
        var rescued = false
    }

    /// Groups with at least one photo still open, newest first.
    let groups: [SimilarGroups.Group]
    /// Groups all of whose photos are kept or protected.
    let alreadyDone: Int
    /// Favourites, annotated photos, members of a collection: kept, never a loser.
    let protected: Set<Item.ID>
    /// Kept by an earlier sort or duel, or protected. Two of them meeting are both kept again
    /// without asking: that question has an answer.
    let settled: Set<Item.ID>
    private(set) var decisions: [Decision] = []
    private var cursor: Cursor?

    static func make(groups: [SimilarGroups.Group], kept: Set<KeptKey>,
                     protected: Set<String>) -> SimilarDuel {
        var settled: Set<Item.ID> = []
        var open: [SimilarGroups.Group] = []
        var done = 0
        for group in groups {
            let mine = group.members.filter {
                protected.contains($0.path) || kept.contains(KeptKey($0))
            }
            settled.formUnion(mine.map(\.id))
            if mine.count == group.members.count { done += 1 } else { open.append(group) }
        }
        return SimilarDuel(groups: open, alreadyDone: done, protected: protected, settled: settled)
    }

    private init(groups: [SimilarGroups.Group], alreadyDone: Int, protected: Set<Item.ID>,
                 settled: Set<Item.ID>) {
        self.groups = groups
        self.alreadyDone = alreadyDone
        self.protected = protected
        self.settled = settled
        cursor = groups.isEmpty ? nil
            : Self.settle(Cursor(group: 0, holder: groups[0].members[0], next: 1),
                          in: groups, settled: settled)
    }

    /// Skips the meetings that need no question — two settled photos — and the ends of
    /// groups. `nil` once every group is through.
    private static func settle(_ start: Cursor, in groups: [SimilarGroups.Group],
                               settled: Set<Item.ID>) -> Cursor? {
        var cursor = start
        while cursor.group < groups.count {
            let members = groups[cursor.group].members
            if cursor.next >= members.count {
                let following = cursor.group + 1
                guard following < groups.count else { return nil }
                cursor = Cursor(group: following, holder: groups[following].members[0], next: 1)
                continue
            }
            let challenger = members[cursor.next]
            guard settled.contains(cursor.holder.id), settled.contains(challenger.id) else {
                return cursor
            }
            cursor = Cursor(group: cursor.group, holder: challenger, next: cursor.next + 1)
        }
        return nil
    }

    var current: Round? {
        guard let cursor else { return nil }
        let group = groups[cursor.group]
        return Round(group: group, a: cursor.holder, b: group.members[cursor.next])
    }

    var isFinished: Bool { cursor == nil }

    /// A protected photo never loses: the choice that would send it to the pile is not offered.
    func allows(_ choice: Choice) -> Bool {
        guard let round = current else { return false }
        switch choice {
        case .keepA: return !protected.contains(round.b.id)
        case .keepB: return !protected.contains(round.a.id)
        case .keepBoth: return true
        }
    }

    /// The writes `choice` needs, before the duel records it; `nil` when it is not offered.
    func writes(for choice: Choice) -> Writes? {
        guard let cursor, let round = current, allows(choice) else { return nil }
        let loser = Self.loser(of: choice, round)
        var writes = Writes(pile: loser.map { [$0] } ?? [])
        if ends(cursor, with: choice) {
            let lost = Set(lostIn(cursor.group).map(\.id) + (loser.map { [$0.id] } ?? []))
            writes.keep = round.group.members.filter { !lost.contains($0.id) }
        }
        return writes
    }

    /// Records a choice whose writes the caller has made. Ignored once the duel is over, or
    /// for a choice that is not offered.
    mutating func decide(_ choice: Choice, pileAdded: [Item] = [], keptAdded: [Item] = []) {
        guard let cursor, let round = current, let writes = writes(for: choice) else { return }
        decisions.append(Decision(before: cursor, a: round.a, b: round.b, choice: choice,
                                  loser: Self.loser(of: choice, round), survivors: writes.keep,
                                  pileAdded: pileAdded, keptAdded: keptAdded))
        self.cursor = advance(cursor, round, choice)
    }

    /// No limit inside the session, since nothing has left the phone.
    @discardableResult
    mutating func undo() -> Decision? {
        guard let last = decisions.popLast() else { return nil }
        cursor = last.before
        return last
    }

    /// From the recap: a loser is kept after all. The caller has taken `pileAdded` back out of
    /// the pile and marked the photo kept; `keptAdded` is what that mark added.
    @discardableResult
    mutating func rescue(_ item: Item, keptAdded: [Item] = []) -> Decision? {
        guard let index = decisions.firstIndex(where: { $0.loser == item && !$0.rescued })
        else { return nil }
        let before = decisions[index]
        decisions[index].rescued = true
        decisions[index].pileAdded = []
        decisions[index].keptAdded += keptAdded
        return before
    }

    /// The photos the next rounds will show, for the thumbnail pipeline to warm up.
    func upcoming(_ limit: Int) -> [Item] {
        guard let cursor, limit > 0 else { return [] }
        var found: [Item] = []
        var group = cursor.group
        var next = cursor.next + 1
        while group < groups.count, found.count < limit {
            let members = groups[group].members
            if next < members.count {
                found.append(members[next])
                next += 1
            } else {
                group += 1
                next = 0
            }
        }
        return found
    }

    /// « 4 / 61 », in groups.
    func progressLabel(locale: Locale = .current) -> String {
        let position = cursor.map { $0.group + 1 } ?? groups.count
        return position.formatted(.number.locale(locale)) + " / "
            + groups.count.formatted(.number.locale(locale))
    }

    var keptCount: Int {
        decisions.reduce(0) { $0 + $1.survivors.count + ($1.rescued ? 1 : 0) }
    }

    var discarded: [Item] {
        decisions.compactMap { $0.rescued ? nil : $0.loser }
    }

    var discardedBytes: Int64 {
        decisions.reduce(0) { total, decision in
            total + decision.pileAdded.reduce(0) { $0 + $1.size }
        }
    }

    func recap(locale: Locale = .current) -> String {
        TriageSeries.recap(kept: keptCount, discarded: discarded.count, bytes: discardedBytes,
                           locale: locale)
    }

    /// Said before the first round.
    func preamble() -> String? {
        alreadyDone > 0
            ? Plural.count(alreadyDone, "groupe déjà comparé", "groupes déjà comparés")
                + " : tout y est gardé."
            : nil
    }

    // MARK: Rules

    private static func loser(of choice: Choice, _ round: Round) -> Item? {
        switch choice {
        case .keepA: return round.b
        case .keepB: return round.a
        case .keepBoth: return nil
        }
    }

    private func lostIn(_ group: Int) -> [Item] {
        decisions.filter { $0.before.group == group }.compactMap(\.loser)
    }

    private func advance(_ cursor: Cursor, _ round: Round, _ choice: Choice) -> Cursor? {
        let holder = choice == .keepA ? round.a : round.b
        return Self.settle(Cursor(group: cursor.group, holder: holder, next: cursor.next + 1),
                           in: groups, settled: settled)
    }

    private func ends(_ cursor: Cursor, with choice: Choice) -> Bool {
        guard let round = current else { return true }
        return advance(cursor, round, choice)?.group != cursor.group
    }
}

// MARK: The suggestion

extension SimilarDuel {
    enum Side: Equatable, Sendable {
        case a, b
    }

    struct Suggestion: Equatable, Sendable {
        let side: Side
        /// Shown under the star and read by VoiceOver: a suggestion says why, or it reads as a
        /// verdict.
        let reason: String
    }

    /// Below this, two Vision scores say the same thing: within a group the best and the
    /// worst aesthetic score differ by 0.09 at the median (study, §6).
    static let scoreMargin: Float = 0.05

    /// The study's order: what is protected, the original before its re-export, the copy put
    /// away before the one in « Téléchargements », sharper faces, then the aesthetic score. A star on screen, never a choice made for the owner.
    static func suggestion(a: Item, b: Item, prints: [PrintKey: PhotoPrint],
                           protected: [String: String]) -> Suggestion? {
        switch (protected[a.path], protected[b.path]) {
        case let (why?, nil): return Suggestion(side: .a, reason: why)
        case let (nil, why?): return Suggestion(side: .b, reason: why)
        default: break
        }
        if LivePhotos.key(a.name) == LivePhotos.key(b.name) {
            switch (isOriginal(a), isOriginal(b)) {
            case (true, false): return Suggestion(side: .a, reason: "L'original HEIC")
            case (false, true): return Suggestion(side: .b, reason: "L'original HEIC")
            default: break
            }
        }
        if let placed = Copies.suggestion(a: a, b: b) { return placed }
        let (pa, pb) = (prints[PrintKey(a)], prints[PrintKey(b)])
        if let fa = pa?.faces, let fb = pb?.faces, abs(fa - fb) >= scoreMargin {
            return Suggestion(side: fa > fb ? .a : .b, reason: "Visages plus nets")
        }
        if let sa = pa?.aesthetics, let sb = pb?.aesthetics, abs(sa - sb) >= scoreMargin {
            return Suggestion(side: sa > sb ? .a : .b, reason: "Mieux notée par Vision")
        }
        return nil
    }

    private static func isOriginal(_ item: Item) -> Bool {
        ["heic", "heif"].contains((item.name as NSString).pathExtension.lowercased())
    }
}

// MARK: Writing the decisions

extension SimilarDuel {
    /// What the next duel starts from: what was kept, and what may never lose.
    static func load(groups: [SimilarGroups.Group], store: IndexStore) async throws -> SimilarDuel {
        let kept = try await store.keptKeys()
        let protected = try await protectedReasons(store: store)
        return make(groups: groups, kept: kept, protected: Set(protected.keys))
    }

    /// Favourites first, then notes, then collections: the reason the star gives.
    static func protectedReasons(store: IndexStore) async throws -> [String: String] {
        var reasons: [String: String] = [:]
        for path in try await store.collectedPaths() { reasons[path] = "Dans une collection" }
        for path in try await store.notedPaths() { reasons[path] = "Annotée" }
        for item in try await store.favourites() { reasons[item.path] = "Favori" }
        return reasons
    }

    /// Writes a choice before the duel records it, so a duel killed at any point loses nothing
    /// it was told. Returns what entered the pile and `kept`.
    static func write(_ writes: Writes, store: IndexStore) async throws
        -> (pileAdded: [Item], keptAdded: [Item]) {
        let pile = try await store.discard(writes.pile)
        do {
            return (pile, try await store.markKept(writes.keep))
        } catch {
            try? await store.restore(pile)
            throw error
        }
    }

    static func unwrite(_ decision: Decision, store: IndexStore) async throws {
        try await store.restore(decision.pileAdded)
        try await store.unmarkKept(decision.keptAdded)
    }

    /// A rescue from the recap: out of the pile with its Live video, and kept. Returns what
    /// the mark added.
    static func writeRescue(_ before: Decision, store: IndexStore) async throws -> [Item] {
        guard let loser = before.loser else { return [] }
        try await store.restore(before.pileAdded)
        return try await store.markKept([loser])
    }
}
