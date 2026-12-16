import Foundation
import ImageIO

/// What the shutter wrote into the file, beyond the date the index already keeps: the camera,
/// the lens and the exposure, and the pixel size.
///
/// Read from a prefix of the file, the way the indexer reads the date: the metadata sits at
/// the head of a JPEG or a HEIC, and the original never has to come down for a panel.
struct PhotoDetails: Equatable, Sendable {
    var camera: String?
    var lens: String?
    var exposure: String?
    var pixelWidth: Int?
    var pixelHeight: Int?
    var capture: Date?
    /// Read by `PhotoPlace`, the map's own reader, from the same properties.
    var place: PlaceTag = .nowhere

    /// The indexer's deep try: whatever 128 KB misses, the measured library never had.
    static let prefixBytes = 128 << 10

    static func read(prefix: Data, locale: Locale = .current) -> PhotoDetails? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(prefix as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any] else { return nil }
        return PhotoDetails(properties: properties, locale: locale)
    }

    init(camera: String? = nil, lens: String? = nil, exposure: String? = nil,
         pixelWidth: Int? = nil, pixelHeight: Int? = nil, capture: Date? = nil,
         place: PlaceTag = .nowhere) {
        self.camera = camera
        self.lens = lens
        self.exposure = exposure
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.capture = capture
        self.place = place
    }

    init(properties: [CFString: Any], locale: Locale = .current) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        let make = Self.clean(tiff[kCGImagePropertyTIFFMake])
        let model = Self.clean(tiff[kCGImagePropertyTIFFModel])
        camera = Self.camera(make: make, model: model)
        lens = Self.lens(Self.clean(exif[kCGImagePropertyExifLensModel]), model: model)
        exposure = Self.exposure(
            focal35: exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double,
            focal: exif[kCGImagePropertyExifFocalLength] as? Double,
            aperture: exif[kCGImagePropertyExifFNumber] as? Double,
            shutter: exif[kCGImagePropertyExifExposureTime] as? Double,
            iso: (exif[kCGImagePropertyExifISOSpeedRatings] as? [Double])?.first,
            locale: locale)

        var width = (properties[kCGImagePropertyPixelWidth] as? Int)
            ?? (exif[kCGImagePropertyExifPixelXDimension] as? Int)
        var height = (properties[kCGImagePropertyPixelHeight] as? Int)
            ?? (exif[kCGImagePropertyExifPixelYDimension] as? Int)
        // Orientations 5 to 8 turn the sensor a quarter: a portrait shot is stored landscape.
        if let orientation = properties[kCGImagePropertyOrientation] as? Int,
           (5...8).contains(orientation) {
            swap(&width, &height)
        }
        pixelWidth = width
        pixelHeight = height

        let stamp = exif[kCGImagePropertyExifDateTimeOriginal] as? String
                 ?? exif[kCGImagePropertyExifDateTimeDigitized] as? String
        capture = stamp.flatMap { Self.exifStamp.date(from: $0) }
        place = PhotoPlace.tag(gps: properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
    }

    /// "Canon" + "Canon EOS R6" is one camera, not "Canon Canon EOS R6"; "Apple" + "iPhone 15
    /// Pro" reads as Photos says it, "Apple iPhone 15 Pro".
    static func camera(make: String?, model: String?) -> String? {
        switch (make, model) {
        case let (make?, model?):
            return model.lowercased().hasPrefix(make.lowercased()) ? model : "\(make) \(model)"
        case let (make?, nil): return make
        case let (nil, model?): return model
        default: return nil
        }
    }

    /// An iPhone writes its own name again at the head of the lens, "iPhone 15 Pro back
    /// triple camera 6.86mm f/1.78": once is enough, the camera line already says it.
    static func lens(_ lens: String?, model: String?) -> String? {
        guard let lens else { return nil }
        guard let model, lens.count > model.count,
              lens.lowercased().hasPrefix(model.lowercased()) else { return lens }
        let rest = lens.dropFirst(model.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? lens : rest
    }

    /// The four numbers a photographer reads first, in the order a camera prints them.
    static func exposure(focal35: Double?, focal: Double?, aperture: Double?, shutter: Double?,
                         iso: Double?, locale: Locale) -> String? {
        var parts: [String] = []
        if let focal35, focal35 > 0 {
            parts.append("\(Int(focal35.rounded())) mm")
        } else if let focal, focal > 0 {
            parts.append("\(decimal(focal, locale)) mm")
        }
        if let aperture, aperture > 0 { parts.append("ƒ/\(decimal(aperture, locale))") }
        if let shutter, shutter > 0 {
            parts.append(shutter < 1
                ? "1/\(Int((1 / shutter).rounded())) s"
                : "\(decimal(shutter, locale)) s")
        }
        if let iso, iso > 0 { parts.append("ISO \(Int(iso.rounded()))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func decimal(_ value: Double, _ locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    /// Camera firmware pads with spaces and NULs.
    private static func clean(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return trimmed.isEmpty ? nil : trimmed
    }

    /// EXIF stamps carry no timezone and are read as local time, like the indexer reads them.
    private static let exifStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()
}
