import Foundation

/// WCAG 2 contrast for the colours Keo picks itself, against the surfaces iOS paints under them.
///
/// The tint, the colour drawn on it and the warning live in the asset catalog, where a value
/// typed by eye passes every build: the peach the app shipped with stood at 2.1:1 on a white
/// row, and the system grey Keo used for its metadata at 3.4:1. This is the arithmetic a
/// check holds the catalog to; the materials and `.primary` are the system's to keep readable.
enum Contrast {

    /// The floors WCAG sets: 4.5:1 for running text, 3:1 for large text and for a glyph that
    /// carries meaning on its own.
    static let text = 4.5
    static let large = 3.0

    enum Appearance: CaseIterable, Sendable { case light, dark }

    /// Encoded sRGB, 0…1 per channel, the way the asset catalog and the screen store it.
    static func colour(hex: String) -> SIMD3<Double>? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return SIMD3(Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF)) / 255
    }

    static func ratio(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let (la, lb) = (ReadableVeil.luminance(a), ReadableVeil.luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The opaque surfaces a tinted word or a warning can land on: the plain and grouped
    /// backgrounds and their raised levels, which is where a sheet and a card sit in the dark.
    /// In light, also the grey of a bordered button and of a sheet's glass, which the screens
    /// measured as dark as E5E5EA: « Analyser le NAS » stood at 4.4:1 on it with a tint that
    /// passed on white. Keo's own card fills are lighter than that in light and darker than
    /// the raised grey in dark, so the extremes listed here bound them.
    static func surfaces(_ appearance: Appearance) -> [SIMD3<Double>] {
        let hexes = switch appearance {
        case .light: ["FFFFFF", "F2F2F7", "E5E5EA"]
        case .dark: ["000000", "1C1C1E", "2C2C2E"]
        }
        return hexes.compactMap(colour(hex:))
    }

    /// The least contrast `ink` gets over every surface of an appearance.
    static func worst(_ ink: SIMD3<Double>, in appearance: Appearance) -> Double {
        surfaces(appearance).map { ratio(ink, $0) }.min() ?? 1
    }
}
