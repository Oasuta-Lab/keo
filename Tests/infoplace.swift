import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The place row of the info panel: the position read by the map's own reader on a real JPEG,
/// the row that only exists with a position, the rounding and the wording, and the geocoder
/// cache on real SQLite — asked once per spot, never two at a time.
func checkInfoPlace() async throws {
    try checkPlaceInDetails()
    checkPlaceRow()
    checkPlaceKey()
    checkPlaceWording()
    try await checkPlaceNamer()
    print("ok — lieu des infos : lecture, ligne, arrondi, libellé, cache, une requête à la fois")
}

private func jpeg(gps: [CFString: Any]?) -> Data {
    let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: 0.3, green: 0.5, blue: 0.2, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
    var properties: [CFString: Any] = [
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:08:14 18:32:05"],
    ]
    if let gps { properties[kCGImagePropertyGPSDictionary] = gps }
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    assert(CGImageDestinationFinalize(destination), "ImageIO doit écrire le JPEG d'essai")
    return out as Data
}

private let french = Locale(identifier: "fr_FR")

private func photo(place: PlaceTag? = nil) -> Item {
    var item = Item(path: "/Photos/2024/IMG_0001.HEIC", name: "IMG_0001.HEIC", isDirectory: false,
                    size: 2_000_000, modified: nil, mimeType: "image/heic")
    item.place = place
    return item
}

private func checkPlaceInDetails() throws {
    let rome = jpeg(gps: [kCGImagePropertyGPSLatitude: 41.8902, kCGImagePropertyGPSLatitudeRef: "N",
                          kCGImagePropertyGPSLongitude: 12.4922, kCGImagePropertyGPSLongitudeRef: "E"])
    guard let read = PhotoDetails.read(prefix: rome, locale: french),
          case .at(let latitude, let longitude) = read.place else {
        assert(false, "le bloc GPS d'un JPEG doit arriver dans les détails du panneau")
        return
    }
    assert(abs(latitude - 41.8902) < 1e-4 && abs(longitude - 12.4922) < 1e-4,
           "la position du panneau est celle que lit la carte — \(latitude), \(longitude)")

    let sydney = jpeg(gps: [kCGImagePropertyGPSLatitude: 33.8688, kCGImagePropertyGPSLatitudeRef: "S",
                            kCGImagePropertyGPSLongitude: 151.2093, kCGImagePropertyGPSLongitudeRef: "E"])
    if case .at(let latitude, _)? = PhotoDetails.read(prefix: sydney, locale: french)?.place {
        assert(latitude < 0, "l'hémisphère sud se lit dans la lettre de référence")
    } else {
        assert(false, "Sydney doit avoir une position")
    }

    let bare = jpeg(gps: nil)
    assert(PhotoDetails.read(prefix: bare, locale: french)?.place == .nowhere,
           "sans bloc GPS, pas de position")

    let nullIsland = jpeg(gps: [kCGImagePropertyGPSLatitude: 0.0, kCGImagePropertyGPSLongitude: 0.0])
    assert(PhotoDetails.read(prefix: nullIsland, locale: french)?.place == .nowhere,
           "0, 0 est un appareil sans fix, pas un lieu : la règle de la carte vaut ici aussi")
}

private func checkPlaceRow() {
    let paris = TimeZone(identifier: "Europe/Paris")!
    let taken = Date(timeIntervalSince1970: 1_723_653_125)
    func place(_ lines: [PhotoFacts.Line]) -> String? {
        lines.first { $0.label == "Lieu" }?.value
    }

    let nowhere = PhotoFacts.lines(for: photo(), capture: taken, details: PhotoDetails(),
                                   place: nil, locale: french, timeZone: paris)
    assert(place(nowhere) == nil, "sans coordonnées, il n'y a pas de ligne Lieu")
    assert(!nowhere.contains { $0.value.hasPrefix("Inconnu") && $0.label == "Lieu" },
           "jamais « Inconnu » pour le lieu")
    let unread = PhotoFacts.lines(for: photo(place: .nowhere), capture: taken, details: nil,
                                  place: .named("Paris"), locale: french, timeZone: paris)
    assert(place(unread) == nil, "un nom sans position ne fait pas une ligne")

    let gps = PhotoDetails(place: .at(latitude: 48.85661, longitude: 2.35222))
    let offline = PhotoFacts.lines(for: photo(), capture: taken, details: gps, place: .unavailable,
                                   locale: french, timeZone: paris)
    assert(place(offline) == "48,8566° N, 2,3522° E",
           "hors réseau, les coordonnées en attendant le nom — \(place(offline) ?? "nil")")
    let waiting = PhotoFacts.lines(for: photo(), capture: taken, details: gps, place: nil,
                                   locale: french, timeZone: paris)
    assert(place(waiting) == "48,8566° N, 2,3522° E", "avant la réponse, les coordonnées aussi")
    let sea = PhotoFacts.lines(for: photo(), capture: taken, details: gps, place: .unnamed,
                               locale: french, timeZone: paris)
    assert(place(sea) == "48,8566° N, 2,3522° E", "sans nom connu, les coordonnées restent")

    let named = PhotoFacts.lines(for: photo(), capture: taken, details: gps,
                                 place: .named("Le Marais, Paris"), locale: french, timeZone: paris)
    assert(place(named) == "Le Marais, Paris", "le nom remplace les coordonnées")
    assert(named.map(\.label).prefix(2) == ["Prise de vue", "Lieu"],
           "le lieu suit la date : quand, puis où — \(named.map(\.label))")

    let indexed = PhotoFacts.lines(for: photo(place: .at(latitude: 45.764, longitude: 4.8357)),
                                   capture: taken, details: nil, place: nil,
                                   locale: french, timeZone: paris)
    assert(place(indexed) == "45,7640° N, 4,8357° E",
           "la position de l'index suffit avant que le panneau ait lu le fichier")
    let reread = PhotoFacts.position(of: photo(place: .at(latitude: 1, longitude: 1)),
                                     details: PhotoDetails(place: .at(latitude: 2, longitude: 3)))
    assert(reread == PhotoFacts.Position(latitude: 2, longitude: 3),
           "le fichier lu l'emporte sur la copie de l'index")
}

private func checkPlaceKey() {
    let key = PlaceName.Key(latitude: 48.85661, longitude: 2.35222)
    assert(key.text == "48.857,2.352", "trois décimales — \(key.text)")
    assert(PlaceName.Key(latitude: 48.8569, longitude: 2.3518).text == key.text,
           "deux photos à quelques dizaines de mètres partagent la même clé")
    assert(PlaceName.Key(latitude: 48.8575, longitude: 2.3522).text != key.text,
           "une centaine de mètres plus loin, une autre clé")
    assert(PlaceName.Key(latitude: 51.4779, longitude: -0.0001).text == "51.478,0.000",
           "pas de -0.000 : Greenwich n'a qu'une clé — \(PlaceName.Key(latitude: 51.4779, longitude: -0.0001).text)")
    assert(PlaceName.Key(latitude: -33.86882, longitude: -70.6483).text == "-33.869,-70.648",
           "les signes restent dans la clé")
}

private func checkPlaceWording() {
    assert(PlaceName.label(.init(district: "Montmartre", locality: "Paris", country: "France",
                                 countryCode: "FR"), home: "FR") == "Montmartre, Paris",
           "le quartier, puis la ville, sans le pays de la maison")
    assert(PlaceName.label(.init(district: "Trastevere", locality: "Rome", country: "Italie",
                                 countryCode: "IT"), home: "FR") == "Trastevere, Rome, Italie",
           "à l'étranger, le pays")
    assert(PlaceName.label(.init(district: "Lyon", locality: "Lyon", country: "France",
                                 countryCode: "FR"), home: "FR") == "Lyon",
           "un quartier qui porte le nom de la ville ne se dit pas deux fois")
    assert(PlaceName.label(.init(locality: nil, area: "Finistère", country: "France",
                                 countryCode: "FR"), home: "FR") == "Finistère",
           "sans ville, le département")
    assert(PlaceName.label(.init(country: "Islande", countryCode: "IS"), home: "FR") == "Islande",
           "le pays seul quand c'est tout ce qu'on sait")
    assert(PlaceName.label(.init(country: "France", countryCode: "FR"), home: "FR") == "France",
           "même celui de la maison, plutôt que rien")
    assert(PlaceName.label(.init(district: "  ", locality: ""), home: "FR") == nil,
           "rien d'utilisable, pas de nom")

    assert(PlaceName.coordinates(latitude: -33.86882, longitude: 151.20929, locale: french)
           == "33,8688° S, 151,2093° E", "le sud")
    assert(PlaceName.coordinates(latitude: 40.7128, longitude: -74.006, locale: french)
           == "40,7128° N, 74,0060° O", "l'ouest se dit O en français")
}

private actor GeocoderDouble {
    var calls: [String] = []
    var running = 0
    var widest = 0
    var failing = false

    func enter(_ key: PlaceName.Key) {
        calls.append(key.text)
        running += 1
        widest = max(widest, running)
    }

    func leave() { running -= 1 }
    func fail(_ on: Bool) { failing = on }
}

private struct Offline: Error {}

private func checkPlaceNamer() async throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-lieu-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let double = GeocoderDouble()
    let geocode: PlaceNamer.Geocode = { key in
        await double.enter(key)
        try? await Task.sleep(for: .milliseconds(30))
        await double.leave()
        if await double.failing { throw Offline() }
        switch key.text {
        case "48.857,2.352": return .init(district: "Le Marais", locality: "Paris", country: "France", countryCode: "FR")
        case "41.890,12.492": return .init(district: "Celio", locality: "Rome", country: "Italie", countryCode: "IT")
        default: return nil
        }
    }
    let store = IndexStore(directory: folder)
    let namer = PlaceNamer(store: store, home: "FR", geocode: geocode)

    let spots = [(48.85661, 2.35222), (48.8569, 2.3518), (41.8902, 12.4922), (10.0, -30.0),
                 (41.89021, 12.49219)]
    let answers = await withTaskGroup(of: PlaceName.Lookup.self) { group in
        for (latitude, longitude) in spots {
            group.addTask { await namer.name(latitude: latitude, longitude: longitude) }
        }
        var all: [PlaceName.Lookup] = []
        for await answer in group { all.append(answer) }
        return all
    }
    let widest = await double.widest
    var calls = await double.calls
    assert(widest == 1, "jamais deux requêtes au géocodeur à la fois — \(widest)")
    assert(calls.count == 3, "trois endroits distincts, trois requêtes, pas cinq — \(calls)")
    assert(answers.filter { $0 == .named("Le Marais, Paris") }.count == 2, "\(answers)")
    assert(answers.filter { $0 == .named("Celio, Rome, Italie") }.count == 2, "\(answers)")
    assert(answers.contains(.unnamed), "l'océan n'a pas de nom")

    let again = PlaceNamer(store: IndexStore(directory: folder), home: "FR", geocode: geocode)
    let kept = await again.remembered(latitude: 48.8566, longitude: 2.3522)
    assert(kept == .named("Le Marais, Paris"), "le nom survit à la relance : il est dans la vraie SQLite")
    let sea = await again.name(latitude: 10.0004, longitude: -30.0)
    assert(sea == .unnamed, "« pas de nom » est une réponse gardée aussi")
    calls = await double.calls
    assert(calls.count == 3, "rien déjà demandé n'est redemandé — \(calls)")

    await double.fail(true)
    let offline = await namer.name(latitude: 43.2965, longitude: 5.3698)
    assert(offline == .unavailable, "hors réseau, pas de réponse")
    let forgotten = await namer.remembered(latitude: 43.2965, longitude: 5.3698)
    assert(forgotten == nil, "une panne réseau ne se garde pas comme « pas de nom »")
    await double.fail(false)
    _ = await namer.name(latitude: 43.2965, longitude: 5.3698)
    calls = await double.calls
    assert(calls.count == 5, "au retour du réseau, on redemande — \(calls)")

    // A page left before its turn: it waits behind a slow request, then leaves without asking.
    let slow = Task { await namer.name(latitude: 1.5, longitude: 1.5) }
    try await Task.sleep(for: .milliseconds(5))
    let gone = Task { await namer.name(latitude: 2.5, longitude: 2.5) }
    try await Task.sleep(for: .milliseconds(5))
    gone.cancel()
    _ = await slow.value
    let left = await gone.value
    calls = await double.calls
    assert(left == .unavailable, "une page quittée n'attend pas de nom")
    assert(!calls.contains("2.500,2.500"),
           "une page quittée avant son tour ne coûte aucune requête — \(calls)")
}
