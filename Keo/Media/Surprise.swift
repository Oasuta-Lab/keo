import Foundation

/// « Surprends-moi »: a year drawn at random among those that have photos, then a photo of that
/// year.
///
/// The year first, not the photo: a library is lopsided — the years of a first child hold ten
/// times the photos of the years before — and a draw over every photo would nearly always land
/// in those few years. Drawn year first, 2009 has the same chance as 2021, and within the year
/// every photo has the same chance as the next.
///
/// Videos are in: a moment filmed is as much a memory as one photographed, and the viewer plays
/// it. The hidden half of a Live Photo is not, since its still already stands for the moment.
/// Undated files are not either: without a capture date there is no year to draw. Documents,
/// the « À supprimer » pile and excluded folders — Keo's own trash among them — are out.
enum Surprise {
    /// How many photos and videos of one year sit in one folder: what the draw is made over,
    /// small enough to read in one query, exact enough to reach every file.
    struct Tally: Equatable, Sendable {
        let year: Int
        let folder: String
        let count: Int
    }

    /// Where the draw landed: the `offset`-th file of `folder` taken in `year`, in the order
    /// `IndexStore.surprise(at:)` reads them.
    struct Pick: Equatable, Sendable {
        let year: Int
        let folder: String
        let offset: Int
    }

    /// `avoiding` is the year of the photo on screen: asking again and landing in the same year
    /// reads as the dice not having been thrown. Honoured only while another year exists.
    ///
    /// The excluded folders are left out here and not only by the walk: a row indexed before a
    /// rule changed, or a browse into Keo's trash, must still never come up as a surprise.
    static func draw(_ tallies: [Tally], avoiding: Int? = nil,
                     using generator: inout some RandomNumberGenerator) -> Pick? {
        let eligible = tallies.filter { $0.count > 0 && !FolderExclusion.excludes(path: $0.folder) }
        let all = Set(eligible.map(\.year))
        let years = all.count > 1 ? all.subtracting(avoiding.map { [$0] } ?? []) : all
        // Sorted before drawing: a Set's order changes from one run to the next, and the same
        // generator must give the same photo.
        guard let year = years.sorted().randomElement(using: &generator) else { return nil }
        let shelves = eligible.filter { $0.year == year }
            .sorted { $0.folder < $1.folder }
        var rest = Int.random(in: 0..<shelves.reduce(0) { $0 + $1.count }, using: &generator)
        for shelf in shelves {
            if rest < shelf.count { return Pick(year: year, folder: shelf.folder, offset: rest) }
            rest -= shelf.count
        }
        return nil
    }

    /// The whole gesture against the index: two queries, a draw between them.
    static func photo(in store: IndexStore, after previous: Item? = nil,
                      calendar: Calendar = .current,
                      using generator: inout some RandomNumberGenerator) async throws -> Item? {
        let tallies = try await store.surpriseTallies()
        let avoiding = previous?.captureDate.map { calendar.component(.year, from: $0) }
        guard let pick = draw(tallies, avoiding: avoiding, using: &generator) else { return nil }
        return try await store.surprise(at: pick)
    }
}
