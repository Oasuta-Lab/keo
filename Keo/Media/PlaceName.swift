import CoreLocation
import Foundation

/// The name of the place a photo was taken, for the info panel.
///
/// The one thing in Keo that sends a position off the phone, and only to Apple's geocoder:
/// asked once per rounded spot, ever, and never two at a time. Everything that can be checked
/// without the network lives here — the rounding, the key, the cache, the wording.
enum PlaceName {
    /// A position rounded to three decimals: about 110 m north–south, a street block. Close
    /// enough that a neighbourhood is right, coarse enough that a walk through it asks once.
    struct Key: Hashable, Sendable {
        let latitude: Double
        let longitude: Double

        init(latitude: Double, longitude: Double) {
            // Adding zero turns -0.0 into 0.0: a photo a few metres west of Greenwich must
            // not get a key of its own.
            self.latitude = (latitude * 1000).rounded() / 1000 + 0
            self.longitude = (longitude * 1000).rounded() / 1000 + 0
        }

        /// What the cache is keyed on. Fixed POSIX digits, so the device's locale never
        /// changes a key that is already stored.
        var text: String { String(format: "%.3f,%.3f", latitude, longitude) }
    }

    /// What the geocoder said about a spot, reduced to the fields the panel reads.
    struct Parts: Equatable, Sendable {
        var district: String?
        var locality: String?
        var area: String?
        var country: String?
        var countryCode: String?

        init(district: String? = nil, locality: String? = nil, area: String? = nil,
             country: String? = nil, countryCode: String? = nil) {
            self.district = district
            self.locality = locality
            self.area = area
            self.country = country
            self.countryCode = countryCode
        }

        init(_ placemark: CLPlacemark) {
            district = placemark.subLocality ?? placemark.areasOfInterest?.first
            locality = placemark.locality
            area = placemark.subAdministrativeArea ?? placemark.administrativeArea
            country = placemark.country
            countryCode = placemark.isoCountryCode
        }
    }

    enum Lookup: Equatable, Sendable {
        /// A name, from the cache or the geocoder.
        case named(String)
        /// The geocoder answered, and has no name for this spot: the open sea, a desert.
        case unnamed
        /// No answer — no network, the geocoder busy or throttling. Asked again next time.
        case unavailable
    }

    /// « Montmartre, Paris », and the country only when it is not home's: a name the reader
    /// already knows the country of does not need it. `nil` when nothing usable came back.
    static func label(_ parts: Parts, home: String? = Locale.current.region?.identifier) -> String? {
        var pieces: [String] = []
        let town = clean(parts.locality) ?? clean(parts.area)
        if let district = clean(parts.district), district != town { pieces.append(district) }
        if let town { pieces.append(town) }
        if let country = clean(parts.country),
           pieces.isEmpty || parts.countryCode?.uppercased() != home?.uppercased() {
            pieces.append(country)
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: ", ")
    }

    /// « 48,8566° N, 2,3522° E »: what the panel shows while the name is not known, or when
    /// there is none. Four decimals, about ten metres.
    static func coordinates(latitude: Double, longitude: Double, locale: Locale = .current) -> String {
        let style = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(4)).grouping(.never).locale(locale)
        let north = latitude >= 0 ? "N" : "S"
        let east = longitude >= 0 ? "E" : "O"
        return "\(abs(latitude).formatted(style))° \(north), \(abs(longitude).formatted(style))° \(east)"
    }

    private static func clean(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Asks the geocoder for names, one request at a time, and remembers every answer in the
/// index so a spot is never asked twice.
///
/// Apple's geocoder refuses a second request while one is running and throttles an app that
/// asks too often; paging through a holiday under the info panel would hit both. So requests
/// queue here, and one whose page is gone by the time its turn comes leaves without asking.
actor PlaceNamer {
    typealias Geocode = @Sendable (PlaceName.Key) async throws -> PlaceName.Parts?

    static let shared = PlaceNamer(store: .shared, geocode: PlaceNamer.apple)

    private let store: IndexStore
    private let geocode: Geocode
    private let home: String?
    private var busy = false
    private var queue: [CheckedContinuation<Void, Never>] = []

    init(store: IndexStore, home: String? = Locale.current.region?.identifier,
         geocode: @escaping Geocode) {
        self.store = store
        self.home = home
        self.geocode = geocode
    }

    /// What the cache already knows, without asking anyone: the panel paints with it at once.
    func remembered(latitude: Double, longitude: Double) async -> PlaceName.Lookup? {
        let key = PlaceName.Key(latitude: latitude, longitude: longitude)
        guard let cached = try? await store.placeName(key.text) else { return nil }
        return cached.map(PlaceName.Lookup.named) ?? .unnamed
    }

    func name(latitude: Double, longitude: Double) async -> PlaceName.Lookup {
        let key = PlaceName.Key(latitude: latitude, longitude: longitude)
        if let known = await remembered(latitude: latitude, longitude: longitude) { return known }

        await take()
        defer { give() }
        // Another page may have asked for the same spot while this one waited.
        if let known = await remembered(latitude: latitude, longitude: longitude) { return known }
        guard !Task.isCancelled else { return .unavailable }

        let parts: PlaceName.Parts?
        do {
            parts = try await geocode(key)
        } catch {
            return .unavailable
        }
        let label = parts.flatMap { PlaceName.label($0, home: home) }
        try? await store.notePlaceName(key.text, name: label)
        return label.map(PlaceName.Lookup.named) ?? .unnamed
    }

    private func take() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { queue.append($0) }
    }

    /// Hands the turn straight to the next in line, so `busy` never drops in between and a
    /// newcomer cannot slip past the queue.
    private func give() {
        if queue.isEmpty {
            busy = false
        } else {
            queue.removeFirst().resume()
        }
    }

    /// French names whatever the phone's language, like every other word in the app. "No
    /// result" is an answer and is kept; any other error is the network's and is not.
    static let apple: Geocode = { key in
        let location = CLLocation(latitude: key.latitude, longitude: key.longitude)
        do {
            let placemarks = try await CLGeocoder()
                .reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "fr_FR"))
            return placemarks.first.map(PlaceName.Parts.init)
        } catch let error as CLError where error.code == .geocodeFoundNoResult {
            return nil
        }
    }
}
