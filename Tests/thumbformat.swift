import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Une vignette opaque part en JPEG, une vraie transparence reste en PNG.
///
/// Mesuré sur l'iPhone : 1 591 des 1 717 vignettes du cache étaient des PNG RGBA de 336 Ko
/// en moyenne, parce qu'une vignette HEIC sort d'ImageIO en `premultipliedLast` avec un
/// alpha plein. Le même fichier en JPEG pèse 42 Ko.
func checkOpaqueHEICThumbnailIsJPEG() {
    let heic = noisyImageData(type: .heic, width: 1200, height: 1600)
    assert(!heic.isEmpty, "ImageIO n'a pas su écrire le HEIC d'essai")

    // The options of `ImageDecoding.downsample`.
    let source = CGImageSourceCreateWithData(heic as CFData, nil)!
    let options: [CFString: Any] = [
        kCGImageSourceThumbnailMaxPixelSize: 400,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceCreateThumbnailFromImageAlways: true,
    ]
    let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)!
    let slot = ![.none, .noneSkipFirst, .noneSkipLast].contains(thumbnail.alphaInfo)
    assert(slot, "ImageIO ne rend plus la vignette HEIC avec un canal alpha "
         + "(alphaInfo \(thumbnail.alphaInfo.rawValue)) : le piège a peut-être disparu")

    assert(!CacheEncoding.isTransparent(thumbnail),
           "une vignette HEIC dont l'alpha est plein partout est opaque")
    let stored = CacheEncoding.encode(thumbnail)!
    assert(stored.starts(with: [0xFF, 0xD8]),
           "une vignette HEIC opaque doit être stockée en JPEG, pas en PNG")
    assert(stored.count < 120 << 10,
           "la vignette JPEG pèse \(stored.count / 1024) Ko : trop pour 300×400")
}

/// Le bug des cellules blanches ne doit pas revenir : JPEG peint en blanc ce qui est
/// transparent.
func checkTransparentThumbnailStaysPNG() {
    let png = cutOutPNG(width: 300, height: 400)
    let decoded = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(png as CFData, nil)!,
                                                  0, nil)!
    assert(CacheEncoding.isTransparent(decoded), "un PNG à moitié transparent est transparent")
    let stored = CacheEncoding.encode(decoded)!
    assert(CacheEncoding.isPNG(stored), "une vignette vraiment transparente doit rester en PNG")
    let back = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(stored as CFData, nil)!,
                                               0, nil)!
    assert(CacheEncoding.isTransparent(back), "la transparence doit survivre au cache")

    // One pixel is enough: an anti-aliased edge must not be flattened onto white.
    let almost = rgba(width: 64, height: 64) { x, y in x == 10 && y == 10 ? 254 : 255 }
    assert(CacheEncoding.isTransparent(almost), "un seul pixel à 254 suffit à garder le PNG")
    let full = rgba(width: 64, height: 64) { _, _ in 255 }
    assert(!CacheEncoding.isTransparent(full), "un RGBA dont l'alpha est plein est opaque")
}

/// Les PNG opaques déjà en cache sont réécrits en JPEG sous la même clé, sans toucher aux
/// JPEG ni aux vrais PNG, et sans rajeunir les fichiers aux yeux de l'éviction LRU.
func checkOpaquePNGsInCacheAreReencoded() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("keocheck-thumbs-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let opaque = directory.appendingPathComponent("opaque.thumb")
    let cutOut = directory.appendingPathComponent("cutout.thumb")
    let jpeg = directory.appendingPathComponent("jpeg.thumb")
    let opaquePNG = noisyImageData(type: .png, width: 300, height: 400, alpha: true)
    let cutOutPNG = cutOutPNG(width: 300, height: 400)
    let jpegBytes = noisyImageData(type: .jpeg, width: 300, height: 400)
    try! opaquePNG.write(to: opaque)
    try! cutOutPNG.write(to: cutOut)
    try! jpegBytes.write(to: jpeg)

    let old = Date(timeIntervalSince1970: 1_700_000_000)
    for file in [opaque, cutOut, jpeg] {
        var values = URLResourceValues()
        values.contentModificationDate = old
        values.contentAccessDate = old
        var target = file
        try! target.setResourceValues(values)
    }

    let rewritten = CacheEncoding.reencodeOpaquePNGs(in: directory)
    assert(rewritten == 1, "seul le PNG opaque doit être réécrit — \(rewritten) l'ont été")

    // Read before the contents are, since reading a file advances its access time on APFS.
    for file in [opaque, cutOut, jpeg] {
        let dates = try! URL(fileURLWithPath: file.path)
            .resourceValues(forKeys: [.contentModificationDateKey, .contentAccessDateKey])
        assert(dates.contentModificationDate == old,
               "le passage ne doit pas rajeunir la date de modification de \(file.lastPathComponent)")
        assert(dates.contentAccessDate == old,
               "le passage ne doit pas rajeunir la date d'accès de \(file.lastPathComponent), "
             + "que l'éviction lit en premier")
    }

    let after = try! Data(contentsOf: opaque)
    assert(after.starts(with: [0xFF, 0xD8]), "le PNG opaque doit devenir un JPEG")
    assert(after.count * 3 < opaquePNG.count,
           "le JPEG doit peser bien moins que le PNG — \(after.count) contre \(opaquePNG.count)")
    assert(try! Data(contentsOf: cutOut) == cutOutPNG, "un vrai PNG transparent ne bouge pas")
    assert(try! Data(contentsOf: jpeg) == jpegBytes, "un JPEG déjà en cache ne bouge pas")

    assert(CacheEncoding.reencodeOpaquePNGs(in: directory) == 0,
           "un deuxième passage n'a plus rien à réécrire")

    // The grid may read a file while the sweep holds its old dates: that touch must survive.
    let swept = Date(timeIntervalSince1970: 1_800_000_000)
    assert(CacheEncoding.mayRestoreDates(expected: swept, current: swept),
           "un fichier que seul le passage a touché retrouve ses dates")
    assert(!CacheEncoding.mayRestoreDates(expected: swept, current: swept.addingTimeInterval(1)),
           "un fichier lu par la grille pendant le passage garde la date de cette lecture")
    assert(!CacheEncoding.mayRestoreDates(expected: nil, current: nil),
           "sans date connue, rien n'est restauré")
}

private func rgba(width: Int, height: Int, alpha: (Int, Int) -> UInt8) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0 ..< height {
        for x in 0 ..< width {
            let a = alpha(x, y)
            let i = (y * width + x) * 4
            pixels[i] = UInt8(Int(a) * 200 / 255)
            pixels[i + 1] = UInt8(Int(a) * 120 / 255)
            pixels[i + 2] = UInt8(Int(a) * 40 / 255)
            pixels[i + 3] = a
        }
    }
    return context.makeImage()!
}

private func cutOutPNG(width: Int, height: Int) -> Data {
    let image = rgba(width: width, height: height) { x, _ in x < width / 2 ? 0 : 255 }
    return encoded(image, type: .png, quality: nil)
}

/// Noise rather than a flat colour, so the sizes compared look like a photo's.
private func noisyImageData(type: UTType, width: Int, height: Int, alpha: Bool = false) -> Data {
    let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: info.rawValue)!
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 7
    for i in 0 ..< width * height * 4 {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        pixels[i] = i % 4 == 3 ? 255 : UInt8(seed >> 25) + 64
    }
    return encoded(context.makeImage()!, type: type, quality: type == .png ? nil : 0.9)
}

private func encoded(_ image: CGImage, type: UTType, quality: Double?) -> Data {
    let out = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString,
                                                             1, nil) else { return Data() }
    let options: [CFString: Any] = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] }
        ?? [:]
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    CGImageDestinationFinalize(destination)
    return out as Data
}
