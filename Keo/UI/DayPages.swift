import Foundation

/// « Ce jour-là » opened on one year: the day it is about, and the year to land on.
///
/// Today's memories and a day picked with the calendar are titled differently — « Ce jour-là
/// en 2019 » reads wrong under a day that is not today — so whether the day was chosen
/// travels with it.
struct MemoryDay: Hashable, Sendable {
    let day: MonthDay
    let chosen: Bool
    let year: Int

    /// « Ce jour-là en 2019 » for today, « 25 décembre 2019 » for a chosen day.
    func title(_ year: Int) -> String {
        chosen ? "\(day.label) \(year)" : "Ce jour-là en \(year)"
    }

    /// The bar's title once the page carries its year in big: « Ce jour-là », or the chosen
    /// day. The year again beside it would say the same thing twice.
    var heading: String {
        chosen ? day.label : "Ce jour-là"
    }
}

/// Every year of one day, each lived in the order it happened.
///
/// On this screen the grid is a day, not a library: what makes sense is to walk through it
/// from the morning to the evening, and to go from one year to the next as time went. So the
/// years run oldest first and the photos earliest first — on the capture date alone, since
/// the modification date on a NAS is the day the file was copied.
struct DayPages: Equatable {
    /// Oldest first, the way the selector reads left to right.
    let years: [Int]
    private let byYear: [Int: [Item]]

    init(_ memories: [Item], calendar: Calendar = .current) {
        var grouped: [Int: [Item]] = [:]
        for item in memories {
            guard let date = item.captureDate else { continue }
            grouped[calendar.component(.year, from: date), default: []].append(item)
        }
        byYear = grouped.mapValues { $0.sorted(by: ItemOrder.oldest.precedes) }
        years = grouped.keys.sorted()
    }

    var isEmpty: Bool { years.isEmpty }

    /// Morning to evening.
    func items(in year: Int) -> [Item] { byYear[year] ?? [] }

    func year(after year: Int) -> Int? { years.first { $0 > year } }

    func year(before year: Int) -> Int? { years.last { $0 < year } }

    /// The year asked for, or the closest one left when the index no longer has it — a photo
    /// moved or redated between the tap on Home and the query. The older one on a tie.
    func landing(on wanted: Int) -> Int? {
        years.min { abs($0 - wanted) < abs($1 - wanted) }
    }
}
