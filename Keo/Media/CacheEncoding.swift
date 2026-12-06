import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Picks the on-disk format of a thumbnail from its pixels rather than from its pixel format.
///
/// `alphaInfo` only says the bitmap has room for alpha. ImageIO hands back every HEIC
/// thumbnail as `premultipliedLast` with alpha at 255 everywhere, so trusting it stored
/// nearly the whole library as 300×400 RGBA PNGs: 336 KB each where a JPEG takes 42 KB,
/// and a 512 MB cache that held 8 % of the photos.
enum CacheEncoding {
    static let jpegQuality = 0.8

    /// True when at least one pixel is not fully opaque. That is the only case where JPEG,
    /// which has no alpha, would paint white over what should show through — the blank
    /// cells PNG was brought in for.
    static func isTransparent(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else {
            return true
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 3, to: width * height * 4, by: 4) where pixels[i] != 255 {
            return true
        }
        return false
    }

    static func encode(_ image: CGImage) -> Data? {
        let transparent = isTransparent(image)
        let type = transparent ? UTType.png : UTType.jpeg
        let options: [CFString: Any] = transparent
            ? [:] : [kCGImageDestinationLossyCompressionQuality: jpegQuality]
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString,
                                                                 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }

    /// Rewrites, in place and under the same key, the PNGs written before the format was
    /// chosen from pixels. A new key would have re-downloaded every thumbnail, including the
    /// JPEGs that were right all along; the pixels are already on disk, losslessly.
    ///
    /// Both dates are put back on every file inspected, rewritten or not: the cache evicts by
    /// them, reading even a header advances the access time on APFS, and a sweep that made
    /// files look freshly used would evict what the user actually browses. A file the grid
    /// touched meanwhile keeps that touch instead: restoring over it would make the thumbnail
    /// just viewed look stale to the trim that follows.
    /// Returns how many files were rewritten.
    @discardableResult
    static func reencodeOpaquePNGs(in directory: URL) -> Int {
        let keys: Set<URLResourceKey> = [.contentAccessDateKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        ) else { return 0 }

        var rewritten = 0
        for file in files {
            guard let dates = try? file.resourceValues(forKeys: keys),
                  let handle = try? FileHandle(forReadingFrom: file) else { continue }
            var wrote = false
            var touchedMeanwhile = false
            func untouched() -> Bool {
                let now = try? URL(fileURLWithPath: file.path)
                    .resourceValues(forKeys: [.contentModificationDateKey])
                return now?.contentModificationDate == dates.contentModificationDate
            }
            defer {
                if !touchedMeanwhile && (wrote || untouched()) {
                    var restored = URLResourceValues()
                    restored.contentModificationDate = dates.contentModificationDate
                    restored.contentAccessDate = dates.contentAccessDate
                    var target = file
                    try? target.setResourceValues(restored)
                }
            }
            let head = (try? handle.read(upToCount: 8)) ?? Data()
            try? handle.close()
            guard isPNG(head),
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  !isTransparent(image),
                  let jpeg = encode(image) else { continue }
            touchedMeanwhile = !untouched()
            guard (try? jpeg.write(to: file, options: .atomic)) != nil else { continue }
            wrote = true
            rewritten += 1
        }
        return rewritten
    }
}
