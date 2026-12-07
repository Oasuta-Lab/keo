import Foundation

/// Reads the positions of photos indexed before Keo kept them.
///
/// Apart from indexing on purpose, like `SimilarityPass`: it neither starts, waits for, nor
/// completes a walk, and writes only the three position columns of rows that already exist
/// (`IndexStore.notePlaces`). New files never come here — the indexer reads their position
/// on the prefix it already fetches. Resuming needs no bookkeeping: a row is done the moment
/// its `geo` is no longer NULL, so a killed pass loses at most the batch in flight.
actor PlacePass {
    static let shared = PlacePass()

    struct Progress: Equatable, Sendable {
        var done = 0
        var total = 0
        var running = false
    }

    private(set) var progress = Progress()
    private var task: Task<Void, Never>?
    private static let batch = 64
    /// Half the indexer's width: this pass is never what someone is waiting for, and it may
    /// run beside a walk.
    private static let parallel = 2

    /// Started by the map, at home only: away from home the box cannot be reached. Carries on
    /// once the map is closed — 17 000 photos are not read in the time a map stays open.
    func start(client: FreeboxClient) async {
        guard task == nil else { return }
        let total = (try? await IndexStore.shared.placelessCount()) ?? 0
        progress = Progress(done: 0, total: total, running: total > 0)
        trace("places pass start todo=\(total)")
        guard total > 0 else { return }
        task = Task(priority: .utility) { await self.run(client: client) }
    }

    private func run(client: FreeboxClient) async {
        let began = ContinuousClock.now
        var placed = 0
        var failed = 0
        // A file the box refused stays NULL and would come back at the head of every batch;
        // skipped for the rest of this run, retried on the next one.
        var refused: Set<Item.ID> = []
        while !Task.isCancelled {
            let candidates = (try? await IndexStore.shared.placeless(limit: Self.batch + refused.count)) ?? []
            let todo = Array(candidates.filter { !refused.contains($0.id) }.prefix(Self.batch))
            guard !todo.isEmpty else { break }

            var found: [(item: Item, place: PlaceTag)] = []
            await withTaskGroup(of: (Item, PlaceTag?).self) { group in
                var next = 0
                func feed() {
                    guard next < todo.count else { return }
                    let item = todo[next]
                    next += 1
                    group.addTask {
                        let place = try? await PhotoPlace.climb(
                            size: item.size,
                            rungs: [Indexer.prefixBytes, Indexer.deepPrefixBytes],
                            dated: { ImageDecoding.captureDate(prefix: $0) != nil },
                            fetch: { try await client.bytes(item.path, prefix: $0) })
                        return (item, place)
                    }
                }
                for _ in 0..<min(Self.parallel, todo.count) { feed() }
                while let (item, place) = await group.next() {
                    if let place {
                        found.append((item, place))
                        if case .at = place { placed += 1 }
                    } else {
                        refused.insert(item.id)
                        failed += 1
                    }
                    feed()
                }
            }
            try? await IndexStore.shared.notePlaces(found)
            progress.done += todo.count
            // Every file of the batch refused: the box is gone, not a few files unreadable.
            if found.isEmpty { break }
        }
        progress.running = false
        task = nil
        trace("places pass done=\(progress.done) placed=\(placed) failed=\(failed) "
            + "seconds=\((ContinuousClock.now - began).components.seconds) cancelled=\(Task.isCancelled)")
    }
}
