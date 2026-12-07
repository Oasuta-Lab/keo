import Foundation
import ImageIO

/// Reads a photo's position from the same metadata blob as its capture date.
///
/// Measured on 580 photos drawn from the real index before any of this was written: the GPS
/// block arrives on the same rung of the ladder as `DateTimeOriginal` (24 KB or 128 KB), never
/// on a later one. So the position costs no read of its own: whatever prefix found the date
/// already holds it. See README, « The map ».
enum PhotoPlace {
    /// The position in a prefix, or `.nowhere`. Whether `.nowhere` is a verdict or only a
    /// truncation is the caller's to say: it knows which rung it is on.
    static func read(prefix: Data) -> PlaceTag {
        guard let source = CGImageSourceCreateWithData(prefix as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any] else {
            return .nowhere
        }
        return tag(gps: properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
    }

    /// ImageIO hands back unsigned magnitudes and puts the hemisphere in the reference letter.
    /// A position of exactly 0, 0 is what a camera without a fix writes, not a photo taken in
    /// the Gulf of Guinea, and it would gather every such file into one false cluster.
    static func tag(gps: [CFString: Any]?) -> PlaceTag {
        guard let gps,
              let rawLatitude = number(gps[kCGImagePropertyGPSLatitude]),
              let rawLongitude = number(gps[kCGImagePropertyGPSLongitude]) else {
            return .nowhere
        }
        let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W"
        let latitude = south ? -abs(rawLatitude) : rawLatitude
        let longitude = west ? -abs(rawLongitude) : rawLongitude
        guard latitude.isFinite, longitude.isFinite,
              abs(latitude) <= 90, abs(longitude) <= 180,
              !(latitude == 0 && longitude == 0) else {
            return .nowhere
        }
        return .at(latitude: latitude, longitude: longitude)
    }

    /// The indexer's ladder, replayed for a photo indexed before positions were kept: the
    /// first rung, and the second only when the first held no date and the file is longer.
    /// `dated` is the indexer's own date test, so both stop on exactly the same rung.
    static func climb(size: Int64, rungs: [Int], dated: (Data) -> Bool,
                      fetch: (Int) async throws -> Data) async throws -> PlaceTag {
        var last = PlaceTag.nowhere
        for rung in rungs {
            let prefix = try await fetch(rung)
            last = read(prefix: prefix)
            if dated(prefix) || size <= Int64(rung) { break }
        }
        return last
    }

    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }
}
