import Foundation

/// Carries out a `TrashPlan` against the box, and finishes what a killed app left halfway.
///
/// The order is the safety, so it is written once, here:
/// 1. a fresh listing of the source folder — only what it shows, with the size the index
///    knows, is moved;
/// 2. the intention, in SQLite, **before** any request that changes the NAS;
/// 3. the trash's folders, each created then confirmed by `fs/info`;
/// 4. one `fs/mv` per source folder, "skip" mode, and its task followed to the end;
/// 5. fresh listings of the source and the destination, and the index updated from those —
///    never from the answer to the request.
///
/// Foundation only, so the same code runs against the real box from a bench on the Mac.
actor TrashBatch {
    static let shared = TrashBatch()

    struct Outcome: Sendable {
        var moved: [Item] = []
        var stayed: [Item] = []
        var vanished: [Item] = []
        /// Left out before moving: replaced or gone since the index saw them.
        var changed: [Item] = []
        /// Moves whose aftermath could not be read: their journal waits for the next launch.
        var unsettled = 0
        /// Why the batch stopped before its last folder, once something had already moved.
        var stopped: String?
        /// The way back: left in the trash because their name is taken again in the folder
        /// they came from.
        var taken: [Item] = []
        /// The way back: left in the trash because the folder they came from is gone, and
        /// Keo never creates a folder outside its trash.
        var homeless: [Item] = []
        /// What actually reached its destination, folder by folder — what « Annuler » puts back.
        var placed: [TrashPlan.Move] = []
        var direction: TrashIntent.Direction = .toTrash

        var summary: String {
            if moved.isEmpty, stayed.isEmpty, vanished.isEmpty, changed.isEmpty, taken.isEmpty,
               homeless.isEmpty, unsettled > 0 {
                return "Lot à vérifier au prochain lancement"
            }
            switch direction {
            case .toTrash:
                return TrashPlan.outcome(moved: moved.count, stayed: stayed.count + changed.count,
                                         vanished: vanished.count)
            case .fromTrash:
                return TrashPlan.restored(moved: moved.count, taken: taken.count,
                                          homeless: homeless.count, stayed: stayed.count,
                                          vanished: vanished.count + changed.count)
            }
        }

        fileprivate mutating func add(_ verdict: TrashPlan.Verdict, source: String,
                                      destination: String) {
            moved += verdict.moved
            stayed += verdict.stayed
            vanished += verdict.vanished
            if !verdict.moved.isEmpty {
                placed.append(TrashPlan.Move(source: source, destination: destination,
                                             files: verdict.moved))
            }
        }
    }

    enum Failure: LocalizedError {
        case busy
        case folderNotConfirmed(String)

        var errorDescription: String? {
            switch self {
            case .busy: return "Un lot est déjà en cours."
            case .folderNotConfirmed(let path):
                return "La Freebox n'a pas confirmé le dossier « \(path) »."
            }
        }
    }

    /// When this process started: an intention older than that belongs to a batch a previous
    /// launch never finished, anything newer to one running now.
    private let launched = Date().timeIntervalSince1970
    private var busy = false

    func run(_ plan: TrashPlan, client: FreeboxClient, store: IndexStore = .shared,
             log: @Sendable (String) -> Void = { _ in }) async throws -> Outcome {
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }

        var outcome = Outcome(direction: .toTrash)
        var confirmed: [String: TrashFolder] = [:]
        log("trash batch=\(plan.batch) moves=\(plan.moves.count) files=\(plan.fileCount)")

        for move in plan.moves {
            do {
                try await carry(move, batch: plan.batch, client: client, store: store,
                                into: &outcome, cache: &confirmed, log: log)
            } catch {
                // Verified that nothing moved: the caller may say so. Something moved, or a
                // move may have happened that nobody could check: the batch stops here and
                // says what it knows, which is the truth the owner needs.
                guard !outcome.moved.isEmpty || outcome.unsettled > 0 else { throw error }
                outcome.stopped = error.localizedDescription
                break
            }
        }
        return outcome
    }

    private func carry(_ move: TrashPlan.Move, batch: String, client: FreeboxClient,
                       store: IndexStore, into outcome: inout Outcome,
                       cache confirmed: inout [String: TrashFolder],
                       log: @Sendable (String) -> Void) async throws {
        let before = try await client.trashListing(of: move.source)
        let fresh = TrashPlan.stillThere(move.files, in: before)
        outcome.changed += fresh.changed
        log("trash source=\(move.source) listed=\(before.count) kept=\(fresh.kept.count) "
            + "changed=\(fresh.changed.map(\.name))")
        guard !fresh.kept.isEmpty else { return }

        let files = fresh.kept.map(\.item)
        try await store.recordTrashIntent(files, source: move.source,
                                          destination: move.destination, batch: batch)

        var failure: Error?
        var finished = false
        do {
            let folder = try await confirm(move.destination, client: client,
                                           cache: &confirmed, log: log)
            let started = Date()
            let task = try await client.moveToTrash(fresh.kept.map(\.listed), into: folder)
            let last = await follow(task, client: client)
            finished = last?.isOver == true
            log("trash mv task=\(task.value) state=\(last?.state ?? "?") "
                + "error=\(last?.error ?? "-") done=\(last?.filesDone ?? -1) "
                + "ms=\(Int(Date().timeIntervalSince(started) * 1000))")
        } catch {
            failure = error
            log("trash move FAILED source=\(move.source) error=\(error)")
        }

        // A move the box has not finished — still queued, running, paused, or a request whose
        // answer was lost — is not judged: the listings would call "stayed" what the box is
        // about to move, and the journal that could catch it would be gone. It waits for the
        // next launch, which asks the box first.
        let pending = finished ? false : await stillPending(move.destination, client: client)
        if !pending, let verdict = await look(files, source: move.source,
                                              destination: move.destination, client: client) {
            do {
                try await store.settleTrash(verdict, source: move.source)
            } catch {
                // The box has shown the verdict, the index could not record it: the journal
                // survived the rollback and the next launch settles it. Until then this move
                // is uncertain, never "nothing moved".
                outcome.unsettled += 1
                log("trash settle FAILED source=\(move.source) error=\(error)")
                if let failure { throw failure }
                return
            }
            outcome.add(verdict, source: move.source, destination: move.destination)
            log("trash settled source=\(move.source) moved=\(verdict.moved.count) "
                + "stayed=\(verdict.stayed.count) vanished=\(verdict.vanished.count)")
        } else {
            outcome.unsettled += 1
            log("trash unsettled source=\(move.source) pending=\(pending)")
        }
        if let failure { throw failure }
    }

    /// True when the box still holds a move into this folder, or cannot say: doubt keeps the
    /// journal open.
    private func stillPending(_ destination: String, client: FreeboxClient) async -> Bool {
        guard let unfinished = try? await client.unfinishedTrashMoves() else { return true }
        return unfinished.contains(destination)
    }

    /// Puts back into the folders they came from the files of moves that reached the trash.
    /// Each `Move` is one as the batch made it — `source` the folder of origin, `destination`
    /// the folder of the trash — and `files` carry their path of origin.
    ///
    /// The same order as the way in, and the same distrust:
    /// 1. a fresh listing of the folder of the trash — only what it shows, with the same name
    ///    and size, and a path leading back to that very folder, goes back;
    /// 2. the folder of origin confirmed by `fs/info` — a folder that is gone is never
    ///    recreated, the files stay in the trash and Keo says so;
    /// 3. a listing of that folder: a name taken again is not even asked for;
    /// 4. the intention, in SQLite, before the request;
    /// 5. one `fs/mv` in "skip" mode, followed to the end, and the verdict from two fresh
    ///    listings.
    func restore(_ moves: [TrashPlan.Move], client: FreeboxClient, store: IndexStore = .shared,
                 log: @Sendable (String) -> Void = { _ in }) async throws -> Outcome {
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }

        var outcome = Outcome(direction: .fromTrash)
        log("restore moves=\(moves.count) files=\(moves.reduce(0) { $0 + $1.files.count })")
        for move in moves {
            do {
                try await bringBack(move, client: client, store: store, into: &outcome, log: log)
            } catch {
                guard !outcome.moved.isEmpty || outcome.unsettled > 0 else { throw error }
                outcome.stopped = error.localizedDescription
                break
            }
        }
        return outcome
    }

    private func bringBack(_ move: TrashPlan.Move, client: FreeboxClient, store: IndexStore,
                           into outcome: inout Outcome,
                           log: @Sendable (String) -> Void) async throws {
        guard let shelf = try await client.trashFolder(at: move.destination) else {
            outcome.changed += move.files
            log("restore trash folder gone path=\(move.destination)")
            return
        }
        let listed = try await client.trashedFiles(in: shelf)
        let fresh = TrashPlan.stillInTrash(move.files, from: move.source, in: listed)
        outcome.changed += fresh.changed
        guard let first = fresh.kept.first else { return }

        guard let home = try await client.originalFolder(of: first.trashed) else {
            outcome.homeless += fresh.kept.map(\.item)
            log("restore origin gone path=\(move.source)")
            return
        }
        let places = TrashPlan.freePlaces(fresh.kept, name: \.item.name,
                                          in: try await client.trashListing(of: home.path))
        outcome.taken += places.taken.map(\.item)
        log("restore source=\(move.destination) listed=\(listed.count) "
            + "kept=\(places.free.count) taken=\(places.taken.map(\.item.name)) "
            + "changed=\(fresh.changed.map(\.name))")
        guard !places.free.isEmpty else { return }

        let files = places.free.map(\.item)
        try await store.recordTrashIntent(files, source: move.destination,
                                          destination: move.source,
                                          batch: (move.destination as NSString).lastPathComponent,
                                          direction: .fromTrash)
        var failure: Error?
        var finished = false
        do {
            let task = try await client.restoreFromTrash(places.free.map(\.trashed), to: home)
            let last = await follow(task, client: client)
            finished = last?.isOver == true
            log("restore mv task=\(task.value) state=\(last?.state ?? "?") "
                + "error=\(last?.error ?? "-")")
        } catch {
            failure = error
            log("restore move FAILED source=\(move.destination) error=\(error)")
        }

        let pending = finished ? false : await stillPending(move.source, client: client)
        if !pending, let verdict = await look(files, source: move.destination,
                                              destination: move.source, client: client) {
            do {
                try await store.settleRestore(verdict, into: move.source)
            } catch {
                outcome.unsettled += 1
                log("restore settle FAILED source=\(move.destination) error=\(error)")
                if let failure { throw failure }
                return
            }
            outcome.add(verdict, source: move.destination, destination: move.source)
            log("restore settled into=\(move.source) moved=\(verdict.moved.count) "
                + "stayed=\(verdict.stayed.count) vanished=\(verdict.vanished.count)")
        } else {
            outcome.unsettled += 1
            log("restore unsettled into=\(move.source) pending=\(pending)")
        }
        if let failure { throw failure }
    }

    /// Settles what a previous launch wrote in the journal and never closed, whichever way it
    /// was going: two listings per move, and the same verdict as a batch that ran to the end.
    /// Nothing is moved again — a file still where it started simply stays there.
    @discardableResult
    func resume(client: FreeboxClient, store: IndexStore = .shared,
                log: @Sendable (String) -> Void = { _ in }) async -> Outcome? {
        guard !busy, let intents = try? await store.trashIntents(before: launched),
              !intents.isEmpty else { return nil }
        busy = true
        defer { busy = false }

        var outcome = Outcome()
        guard let unfinished = try? await client.unfinishedTrashMoves() else {
            log("trash resume postponed: the box did not list its tasks")
            return nil
        }
        var groups: [String: [TrashIntent]] = [:]
        for intent in intents {
            groups["\(intent.direction.rawValue)\n\(intent.source)\n\(intent.destination)",
                   default: []].append(intent)
        }
        var directions: Set<Int> = []
        for key in groups.keys.sorted() {
            guard let group = groups[key], let first = group.first else { continue }
            let files = group.map(\.file)
            guard !unfinished.contains(first.destination),
                  let verdict = await look(files, source: first.source,
                                           destination: first.destination, client: client) else {
                outcome.unsettled += 1
                continue
            }
            switch first.direction {
            case .toTrash: try? await store.settleTrash(verdict, source: first.source)
            case .fromTrash: try? await store.settleRestore(verdict, into: first.destination)
            }
            directions.insert(first.direction.rawValue)
            outcome.add(verdict, source: first.source, destination: first.destination)
        }
        // Both ways at once only after two kills in a row; the banner then speaks of the way
        // back, the one the owner asked for last.
        if directions.contains(TrashIntent.Direction.fromTrash.rawValue) {
            outcome.direction = .fromTrash
        }
        log("trash resumed intents=\(intents.count) moved=\(outcome.moved.count) "
            + "stayed=\(outcome.stayed.count) vanished=\(outcome.vanished.count) "
            + "unsettled=\(outcome.unsettled)")
        return outcome
    }

    // MARK: Steps

    /// Makes sure every folder down to `path` exists in the trash, creating what is missing
    /// one level at a time, and believes only `fs/info`: a `mkdir` that answers an error
    /// because the folder is already there is fine, one that answers success over nothing is
    /// not.
    private func confirm(_ path: String, client: FreeboxClient,
                         cache: inout [String: TrashFolder],
                         log: @Sendable (String) -> Void) async throws -> TrashFolder {
        if let known = cache[path] { return known }
        guard let volume = KeoTrash.volume(of: path) else { throw Failure.folderNotConfirmed(path) }
        let root = KeoTrash.root(onVolume: volume)
        var chain: [String] = [root]
        for part in path.dropFirst(root.count).split(separator: "/") {
            chain.append(chain[chain.count - 1] + "/" + part)
        }

        var parent: TrashFolder?
        for step in chain {
            if let known = cache[step] { parent = known; continue }
            if let there = try await client.trashFolder(at: step) {
                cache[step] = there
                parent = there
                continue
            }
            var refusal: Error?
            do {
                if let parent {
                    try await client.makeTrashFolder(named: (step as NSString).lastPathComponent,
                                                     in: parent)
                } else {
                    try await client.makeTrash(onVolume: volume)
                }
            } catch {
                refusal = error
            }
            guard let made = try await client.trashFolder(at: step) else {
                log("trash mkdir FAILED path=\(step) error=\(refusal.map { "\($0)" } ?? "none")")
                throw refusal ?? Failure.folderNotConfirmed(step)
            }
            log("trash mkdir path=\(step) confirmed")
            cache[step] = made
            parent = made
        }
        guard let folder = parent else { throw Failure.folderNotConfirmed(path) }
        return folder
    }

    /// Follows a move until the box says it is over, or gives up waiting — the listings that
    /// come next decide anyway. Only one task runs on the box at a time, so a long queue ahead
    /// of ours is possible; two minutes is far beyond a rename on one volume.
    private func follow(_ task: TrashTaskID, client: FreeboxClient) async -> TrashTask? {
        let deadline = Date().addingTimeInterval(120)
        var last: TrashTask?
        while Date() < deadline {
            last = try? await client.trashTask(task)
            if last?.isOver == true { return last }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return last
    }

    /// The verdict from two fresh listings, or nil when either cannot be read: the journal
    /// then stays as it is for the next launch. A folder the box does not find is an empty
    /// one — the destination of a move that never started, or a source emptied since.
    private func look(_ files: [Item], source: String, destination: String,
                      client: FreeboxClient) async -> TrashPlan.Verdict? {
        func listing(_ folder: String) async -> [ListedFile]? {
            do {
                return try await client.trashListing(of: folder)
            } catch let error as FreeboxError where error.apiCode == "path_not_found" {
                return []
            } catch {
                return nil
            }
        }
        guard let after = await listing(source), let landed = await listing(destination) else {
            return nil
        }
        return TrashPlan.verdict(for: files, source: after, destination: landed)
    }
}
