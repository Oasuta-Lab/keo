import Foundation

/// The two gestures on the "À supprimer" pile, shared by the grid and the viewer so the
/// banner, the undo and the rule are spelled once. Local only: nothing here reaches the box.
@MainActor
enum PileActions {
    /// Returns whether anything entered the pile, so the caller knows to move on.
    @discardableResult
    static func setAside(_ items: [Item], undoer: Undoer) async -> Bool {
        let chosen = DiscardPile.eligible(items)
        guard !chosen.isEmpty,
              let added = try? await IndexStore.shared.discard(chosen),
              !added.isEmpty else { return false }
        let picked = Set(chosen.map(DiscardKey.init))
        let count = added.filter { picked.contains(DiscardKey($0)) }.count
        undoer.record(DiscardPile.setAsideLabel(max(count, 1))) {
            try? await IndexStore.shared.restore(added)
        }
        return true
    }

    /// `items` already carries any Live video that went with its still: the grid and the
    /// viewer both hold the pairing, so a still never comes back without its half.
    @discardableResult
    static func putBack(_ items: [Item], counted: Int, undoer: Undoer) async -> Bool {
        guard !items.isEmpty,
              let restored = try? await IndexStore.shared.restore(items),
              !restored.isEmpty else { return false }
        undoer.record(DiscardPile.putBackLabel(max(counted, 1))) {
            try? await IndexStore.shared.discard(restored, companions: false)
        }
        return true
    }
}
