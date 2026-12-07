import Foundation

/// A photo the index knows a position for.
struct PlacedPhoto: Sendable {
    let item: Item
    let latitude: Double
    let longitude: Double
}

/// Groups positions into clusters that come apart as the map zooms in.
///
/// Pure and outside SwiftUI, so it can be checked: the map hands it what it shows, it hands
/// back what to draw. The cells are squares of a fixed grid over the whole world, in Web
/// Mercator, halved at each level — not a grid laid on the screen. A cell therefore does not
/// move when the map pans: a cluster only changes when the zoom level does, and panning never
/// reshuffles what is under the finger.
enum PlaceClusters {
    /// What the map shows: a centre and a span, in degrees.
    struct Viewport: Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        var latitudeSpan: Double
        var longitudeSpan: Double
    }

    struct Cluster: Identifiable, Sendable {
        /// The cell, `level/x/y`: stable across pans, so SwiftUI keeps the annotation.
        let id: String
        let latitude: Double
        let longitude: Double
        /// Newest first, which is the order the grid opens in; the first is the cover.
        let members: [Item]

        var count: Int { members.count }
        var cover: Item { members[0] }
    }

    /// About this many cells across the visible width: few enough that a cluster has room
    /// for its thumbnail, enough that a town and the next one apart are told apart.
    static let cellsAcross = 6.0
    static let deepest = 20

    /// The grid level for a visible width: the one whose cells are closest to a sixth of it.
    static func level(longitudeSpan: Double) -> Int {
        let span = min(max(longitudeSpan, 1e-6), 360)
        let level = Int(floor(log2(cellsAcross * 360 / span)))
        return min(max(level, 0), deepest)
    }

    static func cluster(_ photos: [PlacedPhoto], in viewport: Viewport) -> [Cluster] {
        let level = level(longitudeSpan: viewport.longitudeSpan)
        let side = Double(1 << level)
        var cells: [Int64: [PlacedPhoto]] = [:]
        for photo in photos {
            let (x, y) = mercator(latitude: photo.latitude, longitude: photo.longitude)
            let column = min(Int64(x * side), Int64(side) - 1)
            let row = min(Int64(y * side), Int64(side) - 1)
            cells[column << 32 | row, default: []].append(photo)
        }

        var clusters: [Cluster] = []
        for (key, members) in merged(cells, level: level) {
            let latitude = members.map(\.latitude).reduce(0, +) / Double(members.count)
            let longitude = meanLongitude(members.map(\.longitude))
            // Half a screen of margin each way: a cluster at the edge is already drawn when
            // the finger brings it in, instead of popping up afterwards.
            guard abs(latitude - viewport.latitude) <= viewport.latitudeSpan,
                  longitudeGap(longitude, viewport.longitude) <= viewport.longitudeSpan else {
                continue
            }
            clusters.append(Cluster(id: "\(level)/\(key >> 32)/\(key & 0xFFFF_FFFF)",
                                    latitude: latitude, longitude: longitude,
                                    members: members.map(\.item).sorted(by: newestFirst)))
        }
        // Largest last, so it is drawn on top where two overlap.
        return clusters.sorted { ($0.count, $1.id) < ($1.count, $0.id) }
    }

    /// Two cells side by side can hold photos a few metres apart, one each side of the line,
    /// and their thumbnails then pile on each other. So a cell whose photos sit within one
    /// cell's width of a fuller one joins it. The fuller one keeps its key, and cells are
    /// fixed, so the result still does not move when the map pans. Seen on the simulator: at
    /// city zoom, four clusters drawn on top of one another.
    private static func merged(_ cells: [Int64: [PlacedPhoto]], level: Int) -> [(Int64, [PlacedPhoto])] {
        let width = 1 / Double(1 << level)
        func centre(_ photos: [PlacedPhoto]) -> (x: Double, y: Double) {
            let points = photos.map { mercator(latitude: $0.latitude, longitude: $0.longitude) }
            return (points.map(\.x).reduce(0, +) / Double(points.count),
                    points.map(\.y).reduce(0, +) / Double(points.count))
        }
        let ordered = cells.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
        var kept: [(key: Int64, photos: [PlacedPhoto], centre: (x: Double, y: Double))] = []
        for (key, photos) in ordered {
            let here = centre(photos)
            if let index = kept.firstIndex(where: {
                abs($0.centre.x - here.x) < width && abs($0.centre.y - here.y) < width
            }) {
                kept[index].photos += photos
            } else {
                kept.append((key, photos, here))
            }
        }
        return kept.map { ($0.key, $0.photos) }
    }

    /// The region that shows every photo, for the first frame. `nil` when there are none.
    static func fitting(_ photos: [PlacedPhoto]) -> Viewport? {
        guard let first = photos.first else { return nil }
        var south = first.latitude, north = first.latitude
        var west = first.longitude, east = first.longitude
        for photo in photos.dropFirst() {
            south = min(south, photo.latitude); north = max(north, photo.latitude)
            west = min(west, photo.longitude); east = max(east, photo.longitude)
        }
        // A quarter of margin each side, so a thumbnail on the outermost photo is not cut by
        // the screen edge (seen on the simulator at 1.2), and a floor: a single photo would
        // otherwise zoom to the pavement.
        let latitudeSpan = min(max((north - south) * 1.5, 0.05), 170)
        let longitudeSpan = min(max((east - west) * 1.5, 0.05), 360)
        return Viewport(latitude: (south + north) / 2, longitude: (west + east) / 2,
                        latitudeSpan: latitudeSpan, longitudeSpan: longitudeSpan)
    }

    /// The grid's title: when, since a cluster has no name of its own without asking a server.
    /// One month, one year, or the years it spans.
    static func title(for members: [Item], calendar: Calendar = .current) -> String {
        let dates = members.compactMap(\.captureDate)
        guard let first = dates.min(), let last = dates.max() else { return "Sans date" }
        let from = calendar.dateComponents([.year, .month], from: first)
        let to = calendar.dateComponents([.year, .month], from: last)
        guard let fromYear = from.year, let toYear = to.year else { return "Sans date" }
        if fromYear != toYear { return "\(fromYear) – \(toYear)" }
        guard from.month == to.month else { return "\(fromYear)" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "LLLL yyyy"
        let text = formatter.string(from: first)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Both in [0, 1], x eastwards from the antimeridian, y southwards from the top.
    static func mercator(latitude: Double, longitude: Double) -> (x: Double, y: Double) {
        let clamped = min(max(latitude, -85.051_128_78), 85.051_128_78) * .pi / 180
        let x = (longitude + 180) / 360
        let y = (1 - log(tan(clamped) + 1 / cos(clamped)) / .pi) / 2
        return (min(max(x, 0), 1), min(max(y, 0), 1))
    }

    /// The shorter way round: 179° and -179° are two degrees apart, not 358.
    static func longitudeGap(_ a: Double, _ b: Double) -> Double {
        let gap = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(gap, 360 - gap)
    }

    /// Averaged on the circle, so a cluster straddling the antimeridian sits on it rather
    /// than on the opposite side of the planet.
    private static func meanLongitude(_ longitudes: [Double]) -> Double {
        let radians = longitudes.map { $0 * .pi / 180 }
        let x = radians.map(cos).reduce(0, +), y = radians.map(sin).reduce(0, +)
        return atan2(y, x) * 180 / .pi
    }

    private static func newestFirst(_ a: Item, _ b: Item) -> Bool {
        switch (a.captureDate, b.captureDate) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.path < b.path
        }
    }
}
