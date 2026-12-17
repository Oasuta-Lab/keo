import Foundation

/// One year as Home's shelf of years shows it: its counts, its months and its cover, read
/// from a few aggregates over the index instead of every row of every year.
///
/// « Ton année » composes its story from a whole year in memory (`IndexStore.yearMedia`),
/// which is right for one page and wrong for a shelf that opens with Home: on a library of
/// twenty years it would read the whole index to draw twenty cards. The shelf reads the day
/// tallies once, and the cover with the same rule as the story's, so the photo on the card is
/// the one the page opens on.
struct YearShelf: Sendable, Equatable {
    let year: Int
    let photos: Int
    let videos: Int
    /// Distinct local days holding at least one photo or video.
    let days: Int
    /// Photos and videos per month of the year, 1 to 12; a month without any is absent.
    let months: [Int: Int]
    /// Same rule as `YearStory`'s cover: the latest favourite photo, otherwise the photo in
    /// the middle of the busiest day, otherwise the first photo of the year.
    let cover: Item?

    var total: Int { photos + videos }

    /// The key that holds strictly more than every other, from `floor` up. A tie names no
    /// record: « the busiest day » of two equal days would be a coin toss said as a fact.
    static func record<Key: Hashable>(_ counts: [Key: Int], floor: Int) -> Key? {
        let ranked = counts.sorted { $0.value > $1.value }
        guard let top = ranked.first, top.value >= floor,
              ranked.count < 2 || ranked[1].value < top.value else { return nil }
        return top.key
    }
}
