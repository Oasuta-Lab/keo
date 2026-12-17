import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers

/// The map: positions read from EXIF bytes made here, clusters that come apart with the zoom,
/// and the index columns on real SQLite — migration, the reread and its resumption, the pile.
func checkPlaces() async throws {
    try checkPlaceReading()
    try await checkPlaceClimb()
    checkPlaceClusters()
    try await checkPlaceStorage()
    try await checkPlaceMigration()
    print("ok — lieux : lecture GPS, échelle, regroupements, migration, relecture, pile")
}

/// A real image file written by ImageIO, with whatever metadata it is handed.
private func encoded(_ type: UTType = .jpeg, side: Int = 64, gps: [CFString: Any]?,
                     dated: Bool = true) -> Data {
    let space = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Noise rather than a flat colour, so a large image really weighs what it says.
    var seed: UInt64 = 42
    for y in 0..<side {
        for x in 0..<side {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = CGFloat(seed >> 56) / 255
            context.setFillColor(red: v, green: CGFloat(x % 7) / 7, blue: CGFloat(y % 5) / 5, alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
    }
    let image = context.makeImage()!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
    if dated {
        properties[kCGImagePropertyExifDictionary] =
            [kCGImagePropertyExifDateTimeOriginal: "2023:07:14 10:30:00"]
    }
    if let gps { properties[kCGImagePropertyGPSDictionary] = gps }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    assert(CGImageDestinationFinalize(destination), "ImageIO doit savoir écrire \(type.identifier)")
    return data as Data
}

private func gps(_ latitude: Double, _ latitudeRef: String,
                 _ longitude: Double, _ longitudeRef: String) -> [CFString: Any] {
    [kCGImagePropertyGPSLatitude: latitude, kCGImagePropertyGPSLatitudeRef: latitudeRef,
     kCGImagePropertyGPSLongitude: longitude, kCGImagePropertyGPSLongitudeRef: longitudeRef]
}

private func near(_ tag: PlaceTag?, _ latitude: Double, _ longitude: Double) -> Bool {
    guard case .at(let a, let b)? = tag else { return false }
    return abs(a - latitude) < 1e-4 && abs(b - longitude) < 1e-4
}

private func checkPlaceReading() throws {
    let lyon = encoded(gps: gps(45.7640, "N", 4.8357, "E"))
    assert(near(PhotoPlace.read(prefix: lyon), 45.7640, 4.8357),
           "Lyon se lit dans le bloc EXIF — \(PhotoPlace.read(prefix: lyon))")

    let sydney = encoded(gps: gps(33.8688, "S", 151.2093, "E"))
    assert(near(PhotoPlace.read(prefix: sydney), -33.8688, 151.2093),
           "une latitude S devient négative")
    let newYork = encoded(gps: gps(40.7580, "N", 73.9855, "W"))
    assert(near(PhotoPlace.read(prefix: newYork), 40.7580, -73.9855),
           "une longitude W devient négative")

    let heic = encoded(.heic, gps: gps(48.8584, "N", 2.2945, "E"))
    assert(near(PhotoPlace.read(prefix: heic), 48.8584, 2.2945),
           "le HEIC se lit aussi, par une source non incrémentale")

    assert(PhotoPlace.read(prefix: encoded(gps: nil)) == .nowhere,
           "une photo sans bloc GPS n'a pas de lieu")
    assert(PhotoPlace.read(prefix: encoded(gps: gps(0, "N", 0, "E"))) == .nowhere,
           "0, 0 est un appareil sans position, pas le golfe de Guinée")
    assert(PhotoPlace.read(prefix: lyon.prefix(200)) == .nowhere,
           "un préfixe trop court ne plante pas, il ne trouve rien")
    assert(PhotoPlace.read(prefix: Data("pas une image".utf8)) == .nowhere,
           "des octets quelconques ne donnent pas de lieu")

    assert(PhotoPlace.tag(gps: gps(95, "N", 2, "E")) == .nowhere, "une latitude hors bornes est refusée")
    assert(PhotoPlace.tag(gps: gps(45, "N", 190, "E")) == .nowhere, "une longitude hors bornes est refusée")
    assert(PhotoPlace.tag(gps: [kCGImagePropertyGPSLatitude: 45.0]) == .nowhere,
           "une latitude sans longitude ne fait pas un lieu")
    assert(near(PhotoPlace.tag(gps: gps(-33.8688, "S", 151.2093, "E")), -33.8688, 151.2093),
           "une valeur déjà signée n'est pas inversée deux fois")
    assert(near(PhotoPlace.tag(gps: [kCGImagePropertyGPSLatitude: 45.5,
                                     kCGImagePropertyGPSLongitude: 4.5]), 45.5, 4.5),
           "sans lettre de référence, on garde le signe lu")

    // The position rides with the date: in a large real file, the first rung the indexer
    // reads (24 KB) already holds both, far before the pixels.
    let large = encoded(side: 900, gps: gps(43.2965, "N", 5.3698, "E"))
    assert(large.count > 128 << 10, "l'image de test dépasse les deux paliers — \(large.count) octets")
    let rung = large.prefix(24 << 10)
    assert(near(PhotoPlace.read(prefix: rung), 43.2965, 5.3698),
           "le lieu est dans les 24 premiers Ko, avec la date")
    let undated = encoded(side: 900, gps: gps(43.2965, "N", 5.3698, "E"), dated: false)
    assert(near(PhotoPlace.read(prefix: undated.prefix(24 << 10)), 43.2965, 5.3698),
           "le lieu se lit même sans date, quand il est là")
}

private func checkPlaceClimb() async throws {
    let file = encoded(gps: gps(45.7640, "N", 4.8357, "E"))
    var asked: [Int] = []

    var place = try await PhotoPlace.climb(size: 5_000_000, rungs: [24 << 10, 128 << 10],
                                           dated: { _ in true },
                                           fetch: { asked.append($0); return file })
    assert(asked == [24 << 10] && near(place, 45.7640, 4.8357),
           "une date au premier palier arrête l'échelle — \(asked)")

    asked = []
    place = try await PhotoPlace.climb(size: 5_000_000, rungs: [24 << 10, 128 << 10],
                                       dated: { $0.count > 30_000 },
                                       fetch: { asked.append($0); return Data(count: $0) })
    assert(asked == [24 << 10, 128 << 10] && place == .nowhere,
           "sans date au premier palier, on monte au second, et rien n'est un verdict — \(asked)")

    asked = []
    _ = try await PhotoPlace.climb(size: 10_000, rungs: [24 << 10, 128 << 10],
                                   dated: { _ in false },
                                   fetch: { asked.append($0); return file })
    assert(asked == [24 << 10], "un fichier plus court que le palier est lu en entier : pas de second")

    struct Down: Error {}
    do {
        _ = try await PhotoPlace.climb(size: 5_000_000, rungs: [24 << 10], dated: { _ in true },
                                       fetch: { _ in throw Down() })
        assert(false, "une lecture qui échoue doit remonter, pas devenir « sans lieu »")
    } catch is Down {}
}

private func checkPlaceClusters() {
    func photo(_ name: String, _ latitude: Double, _ longitude: Double, day: Double? = nil) -> PlacedPhoto {
        let item = Item(path: "/NAS/Photos/\(name)", name: name, isDirectory: false, size: 1_000,
                        modified: nil, mimeType: "image/jpeg",
                        captureDate: day.map { Date(timeIntervalSince1970: 1_600_000_000 + $0 * 86_400) })
        return PlacedPhoto(item: item, latitude: latitude, longitude: longitude)
    }
    let france = PlaceClusters.Viewport(latitude: 46.5, longitude: 2.5,
                                        latitudeSpan: 9, longitudeSpan: 10)
    let europe = PlaceClusters.Viewport(latitude: 48, longitude: 10,
                                        latitudeSpan: 40, longitudeSpan: 60)
    let paris = [photo("p1.jpg", 48.8584, 2.2945, day: 1), photo("p2.jpg", 48.8606, 2.3376, day: 5)]
    let lyon = photo("l1.jpg", 45.7640, 4.8357, day: 3)
    let tokyo = photo("t1.jpg", 35.6762, 139.6503, day: 2)
    let all = paris + [lyon, tokyo]

    assert(PlaceClusters.level(longitudeSpan: 360) == 2 && PlaceClusters.level(longitudeSpan: 1e-9) == 20,
           "le niveau est borné aux deux bouts — \(PlaceClusters.level(longitudeSpan: 360))")
    assert(PlaceClusters.level(longitudeSpan: 10) > PlaceClusters.level(longitudeSpan: 60),
           "plus on zoome, plus les cellules sont fines")

    let wide = PlaceClusters.cluster(all, in: europe)
    assert(wide.count == 1 && wide[0].count == 3,
           "vue d'Europe : Paris et Lyon ne font qu'un, Tokyo est hors champ — \(wide.map(\.count))")
    let close = PlaceClusters.cluster(all, in: france)
    assert(close.map(\.count).sorted() == [1, 2],
           "vue de France : le regroupement se défait en Paris et Lyon — \(close.map(\.count))")
    let parisCluster = close.first { $0.count == 2 }!
    assert(parisCluster.cover.name == "p2.jpg" && parisCluster.members.map(\.name) == ["p2.jpg", "p1.jpg"],
           "la plus récente en tête et en couverture")
    assert(parisCluster.latitude > 48.85 && parisCluster.latitude < 48.87,
           "le regroupement se pose au centre de ses photos")

    let street = PlaceClusters.Viewport(latitude: 48.8595, longitude: 2.316,
                                        latitudeSpan: 0.02, longitudeSpan: 0.03)
    assert(PlaceClusters.cluster(paris, in: street).count == 2,
           "au niveau de la rue, deux photos à 3 km sont deux points")

    // A cell border at level 7 runs along 2.8125° E: two photos a few metres either side of
    // it must not be drawn as two thumbnails piled on each other.
    assert(PlaceClusters.level(longitudeSpan: france.longitudeSpan) == 7, "la vue de France est au niveau 7")
    let border = [photo("bord-o.jpg", 46.5, 2.8124), photo("bord-e.jpg", 46.5, 2.8126)]
    assert(PlaceClusters.cluster(border, in: france).map(\.count) == [2],
           "deux photos de part et d'autre d'une frontière de cellule ne font qu'un regroupement")

    var panned = france
    panned.longitude += 0.4
    panned.latitude -= 0.3
    assert(Set(PlaceClusters.cluster(all, in: panned).map(\.id)) == Set(close.map(\.id)),
           "déplacer la carte sans zoomer garde les mêmes regroupements")

    let pacific = PlaceClusters.Viewport(latitude: -17, longitude: 180, latitudeSpan: 2, longitudeSpan: 3)
    let east = photo("fidji-e.jpg", -17.1, 179.9), west = photo("fidji-o.jpg", -16.9, -179.9)
    let straddling = PlaceClusters.cluster([east, west], in: pacific)
    assert(straddling.reduce(0) { $0 + $1.count } == 2,
           "de part et d'autre de l'antiméridien, les deux restent visibles")
    assert(PlaceClusters.longitudeGap(179.9, -179.9) < 0.21, "179,9° et -179,9° sont voisins")

    assert(PlaceClusters.fitting([]) == nil, "rien à montrer : pas de région")
    let one = PlaceClusters.fitting([lyon])!
    assert(one.latitudeSpan == 0.05 && one.longitude == 4.8357,
           "une seule photo : un plancher, pas un zoom sur le trottoir")
    let both = PlaceClusters.fitting(paris + [lyon])!
    assert(both.latitude - both.latitudeSpan / 2 < 45.7640 && both.latitude + both.latitudeSpan / 2 > 48.8606,
           "la région de départ contient toutes les photos")

    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    func shot(_ text: String) -> Item {
        let formatter = ISO8601DateFormatter()
        return Item(path: "/NAS/\(text).jpg", name: "\(text).jpg", isDirectory: false, size: 1,
                    modified: nil, mimeType: "image/jpeg", captureDate: formatter.date(from: text + "T12:00:00Z"))
    }
    assert(PlaceClusters.title(for: [shot("2023-07-14"), shot("2023-07-02")], calendar: utc) == "Juillet 2023",
           "un seul mois : son nom, en français — \(PlaceClusters.title(for: [shot("2023-07-14")], calendar: utc))")
    assert(PlaceClusters.title(for: [shot("2023-07-14"), shot("2023-02-02")], calendar: utc) == "2023",
           "une seule année : l'année")
    assert(PlaceClusters.title(for: [shot("2019-07-14"), shot("2024-02-02")], calendar: utc) == "2019 – 2024",
           "plusieurs années : l'intervalle")
    let undated = Item(path: "/NAS/x.jpg", name: "x.jpg", isDirectory: false, size: 1,
                       modified: nil, mimeType: "image/jpeg")
    assert(PlaceClusters.title(for: [undated], calendar: utc) == "Sans date", "sans date, on le dit")
}

private func checkPlaceStorage() async throws {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-places-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    func photo(_ name: String, size: Int64 = 2_048, place: PlaceTag? = nil) -> Item {
        var item = Item(path: "/NAS/Photos/\(name)", name: name, isDirectory: false, size: size,
                        modified: nil, mimeType: "image/jpeg")
        item.place = place
        return item
    }
    func day(_ n: Double) -> Date { Date(timeIntervalSince1970: 1_600_000_000 + n * 86_400) }
    let album = "/NAS/Photos"
    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()

    // --- what the indexer writes, in the same pass as the date --------------------------
    let lyon = PlaceTag.at(latitude: 45.764, longitude: 4.8357)
    try await store.commit([
        (photo("situee.jpg", place: lyon), day(1)),
        (photo("nulle-part.jpg", place: .nowhere), day(2)),
        (photo("ancienne.jpg"), day(3)),
        (photo("ancienne2.jpg"), day(4)),
        (photo("ancienne3.jpg"), day(5)),
        (photo("sans-date.jpg"), nil),
    ], in: album, generation: generation)

    var placed = try await store.placedPhotos()
    assert(placed.map(\.item.name) == ["situee.jpg"] && placed[0].latitude == 45.764
           && placed[0].longitude == 4.8357 && placed[0].item.captureDate == day(1),
           "le lieu lu par l'indexeur est sur la carte, avec sa date — \(placed.map(\.item.name))")
    let count1 = try await store.placedCount()
    assert(count1 == 1, "le compte de l'accueil suit")
    let spots = try await store.positions(of: [photo("situee.jpg"), photo("nulle-part.jpg"),
                                               photo("sans-date.jpg"), photo("jamais-vue.jpg")])
    assert(spots.count == 1 && spots[photo("situee.jpg").id] == lyon,
           "la phrase d'ouverture ne reçoit que les positions connues — \(spots)")
    var todo = try await store.placeless(limit: 10)
    assert(todo.map(\.name) == ["ancienne3.jpg", "ancienne2.jpg", "ancienne.jpg"],
           "la relecture ne vise que les photos datées jamais regardées, les plus récentes d'abord — "
           + "\(todo.map(\.name))")
    let count2 = try await store.placelessCount()
    assert(count2 == 3, "le compte de la relecture suit")

    // --- writers that did not look keep what is known -----------------------------------
    try await store.commit([(photo("situee.jpg"), day(1))], in: album, generation: generation)
    let count3 = try await store.placedCount()
    assert(count3 == 1, "une réécriture sans lieu n'efface pas le lieu")
    try await store.note(day(1), for: photo("situee.jpg"), in: album)
    let count4 = try await store.placedCount()
    assert(count4 == 1, "la vignette qui n'a pas regardé n'efface rien")
    try await store.note(day(5), for: photo("ancienne3.jpg", place: lyon), in: album)
    let shown = try await store.placedCount(), left = try await store.placelessCount()
    assert(shown == 2 && left == 2,
           "la vignette qui a lu le lieu en passant le donne à la carte")
    try await store.commit([(photo("ancienne3.jpg", place: .nowhere), day(5))], in: album,
                           generation: generation)
    let count5 = try await store.placedCount()
    assert(count5 == 1,
           "une lecture délibérée qui ne trouve pas de lieu est un verdict")
    let count6 = try await store.placelessCount()
    assert(count6 == 2, "et ce verdict ne retourne pas dans la relecture")

    // --- the reread: resumable, and blind to everything but the position -----------------
    let before = try await store.fileCount()
    todo = try await store.placeless(limit: 1)
    try await store.notePlaces([(todo[0], .at(latitude: 48.8584, longitude: 2.2945))])
    let count7 = try await store.placelessCount()
    assert(count7 == 1, "un lot écrit sort de la file : la relecture reprend où elle en était")
    todo = try await store.placeless(limit: 10)
    assert(todo.map(\.name) == ["ancienne.jpg"], "il reste exactement ce qui n'a pas été lu — \(todo.map(\.name))")
    try await store.notePlaces([(todo[0], .nowhere),
                                (photo("jamais-indexee.jpg"), lyon)])
    let after = try await store.fileCount()
    assert(after == before, "la relecture ne crée jamais de ligne")
    let count8 = try await store.placelessCount()
    assert(count8 == 0, "plus rien à relire")
    try await store.notePlaces([(photo("situee.jpg"), .at(latitude: 1, longitude: 1))])
    placed = try await store.placedPhotos()
    assert(placed.first { $0.item.name == "situee.jpg" }?.latitude == 45.764,
           "la relecture n'écrase pas un lieu déjà connu")
    let dates = try await store.known([photo("ancienne.jpg"), photo("ancienne2.jpg")], in: album)
    assert(dates[photo("ancienne.jpg").id] == day(3) && dates[photo("ancienne2.jpg").id] == day(4),
           "la relecture ne touche pas aux dates")
    let unread = try await store.unread([photo("ancienne.jpg"), photo("sans-date.jpg")], in: album)
    assert(unread.isEmpty,
           "ni à ce qui a été lu")

    // --- the pile stays hidden ----------------------------------------------------------
    _ = try await store.discard([photo("situee.jpg")])
    placed = try await store.placedPhotos()
    let remaining = try await store.placedCount()
    assert(!placed.contains { $0.item.name == "situee.jpg" } && remaining == 1,
           "une photo dans « À supprimer » disparaît de la carte, comme ailleurs")
}

/// A database written before the position columns existed, opened by this build.
private func checkPlaceMigration() async throws {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-places-migration-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    var db: OpaquePointer?
    guard sqlite3_open(home.appendingPathComponent("index.sqlite").path, &db) == SQLITE_OK else {
        assert(false, "la base ancienne doit pouvoir être créée")
        return
    }
    let old = """
        CREATE TABLE folder (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, mtime REAL,
                             child_count INTEGER, media_count INTEGER, bytes INTEGER,
                             gen INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE file (folder_id INTEGER NOT NULL REFERENCES folder(id) ON DELETE CASCADE,
                           name TEXT NOT NULL, size INTEGER NOT NULL, capture REAL,
                           read INTEGER NOT NULL DEFAULT 0, kind INTEGER NOT NULL DEFAULT 3,
                           gen INTEGER NOT NULL DEFAULT 0, live INTEGER NOT NULL DEFAULT 0,
                           cid TEXT, PRIMARY KEY (folder_id, name, size)) WITHOUT ROWID;
        INSERT INTO folder (id, path, gen) VALUES (1, '/NAS/Photos', 1);
        INSERT INTO file (folder_id, name, size, capture, read, kind, gen, cid)
          VALUES (1, 'IMG_1.HEIC', 3000, 1600000000, 1, 1, 1, ''),
                 (1, 'IMG_1.MOV', 2000, 1600000000, 1, 2, 1, ''),
                 (1, 'sans-date.png', 500, NULL, 1, 1, 1, NULL);
        PRAGMA user_version = 2;
        """
    assert(sqlite3_exec(db, old, nil, nil, nil) == SQLITE_OK, "le schéma ancien s'écrit")
    sqlite3_close(db)

    let store = IndexStore(directory: home)
    let count9 = try await store.placedCount()
    assert(count9 == 0,
           "après migration, aucune photo n'est déclarée située : personne n'a encore regardé")
    let todo = try await store.placeless(limit: 10)
    assert(todo.map(\.name) == ["IMG_1.HEIC"] && todo[0].kind == .image,
           "la photo déjà indexée reste une photo, et part dans la relecture — \(todo.map(\.name))")
    let still = Item(path: "/NAS/Photos/IMG_1.HEIC", name: "IMG_1.HEIC", isDirectory: false,
                     size: 3_000, modified: nil, mimeType: "image/heic")
    let dates = try await store.known([still], in: "/NAS/Photos")
    assert(dates[still.id] == Date(timeIntervalSince1970: 1_600_000_000),
           "la migration ne touche pas à la date")
    let reopened = IndexStore(directory: home)
    let count10 = try await reopened.placelessCount()
    assert(count10 == 1, "rouvrir la base ne rejoue rien de travers")
}
