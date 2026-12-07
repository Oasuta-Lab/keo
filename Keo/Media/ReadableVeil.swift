import CoreGraphics
import Foundation

/// How dark the veil under white text on a photograph has to be, measured on the photograph.
///
/// A fixed gradient is a guess about the photo: strong enough for snow, it greys a night shot
/// for nothing; light enough for the night, it leaves the date unreadable on a beach. So the
/// part of the photo under each block of text is measured, and the veil there is the least
/// that brings every line of the block to its contrast ratio, WCAG's way.
///
/// Measured on the thumbnail already decoded for the screen, shrunk to a few dozen pixels:
/// each of those is the average of a patch about the size of a letter, which is what the eye
/// reads text against. The brightest patch under the block decides, so a single white cloud
/// behind the date is enough to darken it.
enum ReadableVeil {
    /// One line of white text: how opaque its white is, and the ratio it owes.
    struct Ink: Equatable, Sendable {
        let opacity: Double
        let ratio: Double
    }

    /// The photograph reduced to a small grid of sRGB colours, top row first.
    struct Tone: Equatable, Sendable {
        let width: Int
        let height: Int
        /// Three bytes per patch, red, green, blue, as the screen encodes them.
        let rgb: [UInt8]

        func color(x: Int, y: Int) -> SIMD3<Double> {
            let i = (y * width + x) * 3
            return SIMD3(Double(rgb[i]), Double(rgb[i + 1]), Double(rgb[i + 2])) / 255
        }
    }

    /// Patches along the long side: about ten points each on a phone-wide photograph.
    static let side = 48

    static func tone(of image: CGImage) -> Tone? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let width = max(1, image.width * side / long)
        let height = max(1, image.height * side / long)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var rgb = [UInt8]()
        rgb.reserveCapacity(width * height * 3)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            rgb.append(contentsOf: pixels[i..<i + 3])
        }
        return Tone(width: width, height: height, rgb: rgb)
    }

    /// Where `rect`, in the frame's points, falls on an image laid in it with `scaledToFill`:
    /// as fractions of the image, so the grid's size does not matter. The parts the crop hides
    /// are left out, and so is what lies outside the frame.
    static func visible(_ rect: CGRect, of image: CGSize, filling frame: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, frame.width > 0, frame.height > 0 else {
            return .zero
        }
        let scale = max(frame.width / image.width, frame.height / image.height)
        let shown = CGSize(width: image.width * scale, height: image.height * scale)
        let origin = CGPoint(x: (frame.width - shown.width) / 2, y: (frame.height - shown.height) / 2)
        let inFrame = rect.intersection(CGRect(origin: .zero, size: frame))
        guard !inFrame.isNull, !inFrame.isEmpty else { return .zero }
        return CGRect(x: (inFrame.minX - origin.x) / shown.width,
                      y: (inFrame.minY - origin.y) / shown.height,
                      width: inFrame.width / shown.width,
                      height: inFrame.height / shown.height)
    }

    /// The black veil, from 0 to 1, that every ink needs over the brightest patch of
    /// `region` (fractions of the image, top-left origin). Nothing to measure, nothing laid.
    static func veil(over tone: Tone, in region: CGRect, for inks: [Ink]) -> Double {
        guard !region.isEmpty, !inks.isEmpty else { return 0 }
        let x0 = max(0, Int((region.minX * Double(tone.width)).rounded(.down)))
        let x1 = min(tone.width, Int((region.maxX * Double(tone.width)).rounded(.up)))
        let y0 = max(0, Int((region.minY * Double(tone.height)).rounded(.down)))
        let y1 = min(tone.height, Int((region.maxY * Double(tone.height)).rounded(.up)))
        guard x0 < x1, y0 < y1 else { return 0 }
        var brightest = SIMD3<Double>(repeating: 0)
        var most = -1.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let color = tone.color(x: x, y: y)
                let lum = luminance(color)
                if lum > most { most = lum; brightest = color }
            }
        }
        return inks.map { needed(by: $0, over: brightest) }.max() ?? 0
    }

    /// The least veil, to within a thousandth, at which `ink` reaches its ratio over `color`.
    /// Darkening the photo darkens a translucent ink with it, but always less than the
    /// photo, so the contrast only ever grows with the veil and halving finds it.
    static func needed(by ink: Ink, over color: SIMD3<Double>) -> Double {
        if contrast(of: ink.opacity, over: color, veil: 0) >= ink.ratio { return 0 }
        var low = 0.0, high = 1.0
        while high - low > 0.001 {
            let mid = (low + high) / 2
            if contrast(of: ink.opacity, over: color, veil: mid) >= ink.ratio { high = mid } else { low = mid }
        }
        return high
    }

    /// White at `opacity` over `color` under a black veil. Blended the way the screen
    /// composites, on encoded values, then compared on luminance as WCAG does.
    static func contrast(of opacity: Double, over color: SIMD3<Double>, veil: Double) -> Double {
        let under = color * (1 - veil)
        let text = SIMD3<Double>(repeating: opacity) + under * (1 - opacity)
        return (luminance(text) + 0.05) / (luminance(under) + 0.05)
    }

    static func luminance(_ color: SIMD3<Double>) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.x) + 0.7152 * linear(color.y) + 0.0722 * linear(color.z)
    }
}
