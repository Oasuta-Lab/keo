import UIKit

/// Computes the missing prints of a set of photos, on demand and one at a time, from the grid
/// thumbnails — the same 400 px images the grid shows, so the work also warms the grid.
///
/// Apart from indexing on purpose: it neither starts, waits for, nor completes a pass, and
/// writes only to `similar.sqlite`. It runs at utility priority in this actor rather than in
/// the screen, so closing the duel does not throw away a half-done folder; what is computed is
/// saved every few photos, and a cancelled pass loses at most that.
actor SimilarityPass {
    static let shared = SimilarityPass()

    struct Progress: Equatable, Sendable {
        var done = 0
        var total = 0
        /// Away from home, the photos with no thumbnail on the phone: left for later.
        var waiting = 0
        var running = false
    }

    private(set) var progress = Progress()
    private var task: Task<Void, Never>?
    private static let batch = 24

    /// `fetch` is whether thumbnails may be downloaded: at home only, since away from home the
    /// box cannot be reached and only what is cached can be printed.
    func start(_ items: [Item], client: FreeboxClient, fetch: Bool) async {
        task?.cancel()
        let missing = (try? await SimilarStore.shared.missing(among: items)) ?? []
        var todo = missing
        if !fetch {
            let cached = await ThumbnailPipeline.shared.cached(among: missing)
            todo = missing.filter { cached.contains($0.id) }
        }
        progress = Progress(done: 0, total: todo.count, waiting: missing.count - todo.count,
                            running: !todo.isEmpty)
        trace("similar pass start missing=\(missing.count) todo=\(todo.count) fetch=\(fetch)")
        guard !todo.isEmpty else { return }
        task = Task(priority: .utility) { await self.run(todo, client: client) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        progress.running = false
    }

    private func run(_ todo: [Item], client: FreeboxClient) async {
        let clock = ContinuousClock()
        let began = clock.now
        var fetching = Duration.zero
        var printing = Duration.zero
        var printed = 0
        var failed = 0
        var pending: [PrintKey: PhotoPrint] = [:]
        for item in todo {
            if Task.isCancelled { break }
            let fetchStart = clock.now
            let thumbnail = await ThumbnailPipeline.shared.thumbnail(for: item, client: client)
            fetching += clock.now - fetchStart
            if let image = thumbnail?.cgImage {
                let printStart = clock.now
                if let print = try? await FeaturePrinter.measure(image) {
                    pending[PrintKey(item)] = print
                    printed += 1
                } else {
                    failed += 1
                }
                printing += clock.now - printStart
            } else {
                failed += 1
            }
            progress.done += 1
            if pending.count >= Self.batch {
                try? await SimilarStore.shared.save(pending)
                pending = [:]
            }
        }
        try? await SimilarStore.shared.save(pending)
        progress.running = false
        func perPhoto(_ total: Duration, _ count: Int) -> String {
            guard count > 0 else { return "-" }
            let ms = Double(total.components.seconds) * 1_000
                + Double(total.components.attoseconds) / 1e15
            return String(format: "%.1f", ms / Double(count))
        }
        trace("similar pass photos=\(todo.count) printed=\(printed) failed=\(failed) "
            + "thumbnail_ms=\(perPhoto(fetching, todo.count)) vision_ms=\(perPhoto(printing, printed + failed)) "
            + "total_s=\(perPhoto(clock.now - began, 1000)) cancelled=\(Task.isCancelled)")
    }
}
