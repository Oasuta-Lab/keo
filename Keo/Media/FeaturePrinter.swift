import CoreGraphics
import Vision

/// Vision's view of a thumbnail: a feature print, an aesthetic score, the quality of the faces.
///
/// Every revision is pinned. Apple moves the default with the SDK, and a print is only
/// comparable to one made by the same revision at the same size: the same photo printed at
/// 400 px and at 160 px lands 0.53 apart at the median, further than two photos of one burst
/// (study, §6). Changing any of them, or `side`, means changing `version`, which makes
/// `SimilarStore` drop every print and compute them again.
enum FeaturePrinter {
    /// The long side every thumbnail is redrawn to. A grid thumbnail is never smaller —
    /// `PreviewPolicy` refuses under 0.75 × 400 — so this only ever shrinks, and every print
    /// sees the same pixels whatever route the thumbnail took.
    static let side = 300
    static let version = "print2-faces3-aesthetics1-300px"

    enum Failure: Error {
        case unexpectedPrint
    }

    static func measure(_ thumbnail: CGImage) async throws -> PhotoPrint {
        let image = normalised(thumbnail) ?? thumbnail
        let print = try await GenerateImageFeaturePrintRequest(.revision2).perform(on: image)
        let vector: [Float16]
        switch print.elementType {
        case .float:
            vector = print.data.withUnsafeBytes { $0.bindMemory(to: Float.self).map { Float16($0) } }
        case .double:
            vector = print.data.withUnsafeBytes { $0.bindMemory(to: Double.self).map { Float16($0) } }
        default:
            throw Failure.unexpectedPrint
        }
        guard vector.count == print.elementCount, !vector.isEmpty else { throw Failure.unexpectedPrint }
        let score = try? await CalculateImageAestheticsScoresRequest(.revision1).perform(on: image)
        let faces = try? await DetectFaceCaptureQualityRequest(.revision3).perform(on: image)
        let qualities = (faces ?? []).compactMap { $0.captureQuality?.score }
        return PhotoPrint(vector: vector, aesthetics: score.map { Float($0.overallScore) },
                          faces: qualities.min().map { Float($0) })
    }

    /// Redrawn so the long side is exactly `side`, opaque, in sRGB.
    static func normalised(_ image: CGImage) -> CGImage? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let scale = Double(side) / Double(long)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
