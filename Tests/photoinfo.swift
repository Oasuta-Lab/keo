import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The viewer's info panel: what the EXIF really says, read from a real file written by
/// ImageIO, and the rule that matters most — a modification date is never presented as a
/// capture date.
func checkInfoPanel() throws {
    let fr = Locale(identifier: "fr_FR")
    let paris = TimeZone(identifier: "Europe/Paris")!

    // --- a real JPEG, with its metadata ----------------------------------------------
    func jpeg(width: Int, height: Int, orientation: Int, exif: [CFString: Any],
              tiff: [CFString: Any]) throws -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString,
                                                           1, nil)!
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: tiff,
        ] as CFDictionary)
        assert(CGImageDestinationFinalize(destination), "ImageIO doit écrire le JPEG d'essai")
        return out as Data
    }

    let iphone = try jpeg(
        width: 400, height: 300, orientation: 6,
        exif: [kCGImagePropertyExifDateTimeOriginal: "2024:08:14 18:32:05",
               kCGImagePropertyExifLensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
               kCGImagePropertyExifFocalLenIn35mmFilm: 24,
               kCGImagePropertyExifFocalLength: 6.765,
               kCGImagePropertyExifFNumber: 1.78,
               kCGImagePropertyExifExposureTime: 1.0 / 120,
               kCGImagePropertyExifISOSpeedRatings: [50]],
        tiff: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 15 Pro"])

    guard let read = PhotoDetails.read(prefix: iphone, locale: fr) else {
        assert(false, "un JPEG avec EXIF doit se lire")
        return
    }
    assert(read.camera == "Apple iPhone 15 Pro", "la marque, puis le modèle — \(read.camera ?? "nil")")
    assert(read.lens == "back triple camera 6.765mm f/1.78",
           "le nom de l'iPhone n'est pas répété dans l'objectif — \(read.lens ?? "nil")")
    assert(read.exposure == "24 mm · ƒ/1,8 · 1/120 s · ISO 50",
           "focale en équivalent 24×36, ouverture, vitesse, ISO — \(read.exposure ?? "nil")")
    assert(read.pixelWidth == 300 && read.pixelHeight == 400,
           "orientation 6 : la photo est en portrait, les côtés s'inversent — "
           + "\(read.pixelWidth ?? 0)×\(read.pixelHeight ?? 0)")
    var local = Calendar(identifier: .gregorian)
    local.timeZone = .current
    let expected = local.date(from: DateComponents(year: 2024, month: 8, day: 14,
                                                   hour: 18, minute: 32, second: 5))
    assert(read.capture == expected, "DateTimeOriginal, lue en heure locale")

    // A truncated prefix keeps whatever its header holds, and does not crash.
    _ = PhotoDetails.read(prefix: iphone.prefix(200), locale: fr)
    assert(PhotoDetails.read(prefix: Data("pas une image".utf8)) == nil,
           "des octets qui ne sont pas une image ne donnent rien")

    // --- the rules one by one --------------------------------------------------------
    assert(PhotoDetails.camera(make: "Canon", model: "Canon EOS R6") == "Canon EOS R6",
           "un modèle qui répète la marque ne la répète pas deux fois")
    assert(PhotoDetails.camera(make: "NIKON CORPORATION", model: "NIKON D750")
           == "NIKON CORPORATION NIKON D750", "pas de devinette au-delà du préfixe exact")
    assert(PhotoDetails.camera(make: nil, model: "DMC-GX80") == "DMC-GX80")
    assert(PhotoDetails.camera(make: nil, model: nil) == nil)
    assert(PhotoDetails.lens("EF24-105mm f/4L IS USM", model: "Canon EOS R6")
           == "EF24-105mm f/4L IS USM", "un objectif tiers reste tel quel")
    assert(PhotoDetails.lens("iPhone 15 Pro", model: "iPhone 15 Pro") == "iPhone 15 Pro",
           "rien ne reste vide")
    assert(PhotoDetails.exposure(focal35: nil, focal: 50, aperture: 2, shutter: 2.5, iso: nil,
                                 locale: fr) == "50 mm · ƒ/2 · 2,5 s",
           "sans équivalent 24×36, la focale réelle ; une pose longue en secondes")
    assert(PhotoDetails.exposure(focal35: nil, focal: nil, aperture: nil, shutter: nil, iso: nil,
                                 locale: fr) == nil)

    // --- the panel's rows -----------------------------------------------------------
    let modified = Date(timeIntervalSince1970: 1_733_500_000)
    let photo = Item(path: "/NAS/Photos/2024/08 Bretagne/IMG_0042.JPG", name: "IMG_0042.JPG",
                     isDirectory: false, size: 3_210_000, modified: modified,
                     mimeType: "image/jpeg")
    func labels(_ lines: [PhotoFacts.Line]) -> [String] { lines.map(\.label) }
    func value(_ lines: [PhotoFacts.Line], _ label: String) -> String? {
        lines.first { $0.label == label }?.value
    }

    let full = PhotoFacts.lines(for: photo, capture: nil, details: read, locale: fr,
                                timeZone: paris)
    assert(labels(full) == ["Prise de vue", "Appareil", "Objectif", "Réglages", "Dimensions",
                            "Poids", "Dossier", "Nom du fichier"], "\(labels(full))")
    assert(value(full, "Dossier") == "NAS › Photos › 2024 › 08 Bretagne")
    assert(value(full, "Nom du fichier") == "IMG_0042.JPG")
    assert(value(full, "Dimensions")?.hasSuffix("· 0,1 Mpx") == true,
           "\(value(full, "Dimensions") ?? "nil")")
    assert(value(full, "Poids")?.contains("Mo") == true, "\(value(full, "Poids") ?? "nil")")
    assert(!labels(full).contains("Fichier modifié le"),
           "avec une vraie date de prise de vue, la date de copie ne s'affiche pas")

    let known = Date(timeIntervalSince1970: 1_600_000_000)
    let indexed = PhotoFacts.lines(for: photo, capture: known, details: read, locale: fr,
                                   timeZone: paris)
    var style = Date.FormatStyle(date: .complete, time: .shortened)
    style.locale = fr
    style.timeZone = paris
    assert(value(indexed, "Prise de vue") == known.formatted(style),
           "la date de l'index passe avant celle du préfixe")

    let bare = PhotoFacts.lines(for: photo, capture: nil, details: nil, locale: fr,
                                timeZone: paris)
    assert(value(bare, "Prise de vue") == "Inconnue",
           "sans date de prise de vue, le panneau le dit — il n'en invente pas une")
    assert(value(bare, "Fichier modifié le") == modified.formatted(style),
           "la date de modification est nommée pour ce qu'elle est")
    assert(labels(bare) == ["Prise de vue", "Fichier modifié le", "Poids", "Dossier",
                            "Nom du fichier"], "pas d'appareil inventé — \(labels(bare))")

    let atRoot = Item(path: "/photo.jpg", name: "photo.jpg", isDirectory: false, size: 0,
                      modified: nil, mimeType: "image/jpeg")
    let rootLines = PhotoFacts.lines(for: atRoot, capture: nil, details: nil, locale: fr)
    assert(labels(rootLines) == ["Prise de vue", "Nom du fichier"],
           "ni dossier, ni poids nul, ni date de modification absente — \(labels(rootLines))")

    assert(PhotoFacts.dimensions(width: 4032, height: 3024, locale: fr)
           == "4\u{202F}032 × 3\u{202F}024 · 12,2 Mpx",
           "\(PhotoFacts.dimensions(width: 4032, height: 3024, locale: fr))")

    print("ok — panneau d'infos : EXIF lu sur un vrai JPEG, appareil, objectif, réglages, "
          + "orientation, et la date de modification jamais prise pour une prise de vue")
}
