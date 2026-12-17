import Foundation
import SQLite3

/// Videos copied twice: grouped on name and size with Live halves left out, the copy put away
/// suggested over the one in « Téléchargements », the doubts said, and `kept` on the path so
/// that keeping one copy does not settle the other — on the real SQLite, through the duel.
func checkDoubles() async throws {
    let fr = Locale(identifier: "fr_FR")
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let shot = Date(timeIntervalSince1970: 1_560_000_000)
    func file(_ name: String, in folder: String, size: Int64 = 80_000_000,
              mime: String = "video/quicktime", at taken: Date? = nil, cid: String? = nil) -> Item {
        var item = Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
                        modified: nil, mimeType: mime, captureDate: taken)
        item.contentID = cid
        return item
    }
    let albums = "/NAS/Vidéos/2019 Vacances", downloads = "/NAS/Téléchargements"

    // --- groups -----------------------------------------------------------------------------
    let put = file("IMG_1000.MOV", in: albums, at: shot)
    let passing = file("IMG_1000.MOV", in: downloads, at: shot)
    let otherSize = file("IMG_2000.MOV", in: albums, size: 1_000)
    let otherSizeCopy = file("IMG_2000.MOV", in: downloads, size: 1_001)
    let liveHere = file("IMG_3000.MOV", in: albums, size: 3_000, cid: "LIVE-3000")
    let liveStill = file("IMG_3000.HEIC", in: albums, size: 2_000, mime: "image/heic", cid: "LIVE-3000")
    let liveThere = file("IMG_3000.MOV", in: downloads, size: 3_000, cid: "LIVE-3000")
    let liveStillThere = file("IMG_3000.HEIC", in: downloads, size: 2_000, mime: "image/heic",
                              cid: "LIVE-3000")
    let unproven = file("IMG_4000.MOV", in: albums, size: 4_000)
    let unprovenStill = file("IMG_4000.JPG", in: albums, size: 900, mime: "image/jpeg")
    let unprovenCopy = file("IMG_4000.MOV", in: downloads, size: 4_000)
    let namesakes: [String: [Item]] = [
        liveHere.path: [liveHere, liveStill], liveThere.path: [liveThere, liveStillThere],
        unproven.path: [unproven, unprovenStill], unprovenCopy.path: [unprovenCopy],
    ]
    let groups = Copies.videoGroups([passing, put, otherSize, otherSizeCopy, liveHere, liveThere,
                                     unproven, unprovenCopy, liveStill], namesakes: namesakes)
    assert(groups.map { $0.members.map(\.path) } == [[put.path, passing.path],
                                                      [unproven.path, unprovenCopy.path]],
           "même nom et même taille, la copie rangée d'abord, la plus lourde en premier ; "
           + "les moitiés de Live Photo et les tailles différentes restent dehors — "
           + "\(groups.map { $0.members.map(\.path) })")
    assert(groups.allSatisfy { $0.kind == .videoCopies } && groups[0].title == "Même vidéo, 2 copies",
           "le titre du duel — \(groups.first?.title ?? "")")
    assert(Copies.isLiveHalf(liveHere, namesakes: [liveHere, liveStill])
           && !Copies.isLiveHalf(unproven, namesakes: [unproven, unprovenStill]),
           "DiscardPile.companion fait foi : une identité lue des deux côtés, pas le seul nom")
    assert(Copies.besideStill(unproven, namesakes: [unproven, unprovenStill])
           && !Copies.besideStill(liveHere, namesakes: [liveHere, liveStill])
           && !Copies.besideStill(unprovenCopy, namesakes: [unprovenCopy]),
           "une photo du même nom à côté, sans preuve : la vidéo est proposée, avec un mot")

    // --- which copy to keep -----------------------------------------------------------------
    assert(Copies.transitFolder(of: passing.path) == "Téléchargements"
           && Copies.transitFolder(of: "/NAS/Downloads/Week-end/a.mp4") == "Downloads"
           && Copies.transitFolder(of: "/NAS/Vidéos copie/a.mp4") == "Vidéos copie"
           && Copies.transitFolder(of: "/NAS/telechargements/a.mp4") == "telechargements"
           && Copies.transitFolder(of: put.path) == nil
           && Copies.transitFolder(of: "/NAS/Vidéos/copy.mp4") == nil,
           "les dossiers de passage, accents et casse à part ; le nom du fichier ne compte pas")
    var star = SimilarDuel.suggestion(a: passing, b: put, prints: [:], protected: [:])
    assert(star == .init(side: .b, reason: "L'autre est dans « Téléchargements »"),
           "l'étoile sur la copie rangée, et pourquoi — \(String(describing: star))")
    star = SimilarDuel.suggestion(a: passing, b: put, prints: [:], protected: [passing.path: "Favori"])
    assert(star == .init(side: .a, reason: "Favori"), "le favori passe avant le dossier")
    star = SimilarDuel.suggestion(a: put, b: file("IMG_1000.MOV", in: "/NAS/Vidéos/Best of", at: shot),
                                  prints: [:], protected: [:])
    assert(star == nil, "deux dossiers rangés : pas d'étoile au hasard")
    assert(Copies.undecided(a: put, b: file("IMG_1000.MOV", in: "/NAS/Vidéos/Best of"))
               == "Aucune des deux n'est dans un dossier de passage : à toi de voir."
           && Copies.undecided(a: passing, b: file("IMG_1000.MOV", in: "/NAS/Downloads"))
               == "Les deux sont dans un dossier de passage : à toi de voir.",
           "sans étoile, l'écran dit pourquoi, et ne prétend pas qu'aucune n'est de passage quand les deux le sont")
    star = SimilarDuel.suggestion(a: put, b: file("IMG_1000.MOV", in: downloads, size: 7),
                                  prints: [:], protected: [:])
    assert(star == nil, "pas la même taille, pas des copies : le dossier ne départage rien")

    // --- doubts -----------------------------------------------------------------------------
    assert(Copies.doubts(a: put, b: passing, lengths: (61.2, 61.4)).isEmpty,
           "même date, même durée : rien à ajouter")
    let later = file("IMG_1000.MOV", in: downloads, at: shot.addingTimeInterval(3_600))
    let lines = Copies.doubts(a: put, b: later, lengths: (60, 75), besideStill: [put.path])
    assert(lines == ["Dates de prise de vue différentes : ce ne sont peut-être pas les mêmes vidéos.",
                     "Durées différentes : ce ne sont pas les mêmes vidéos.",
                     "Une photo du même nom est à côté de celle de gauche : c'est peut-être la vidéo d'une Live Photo."],
           "le doute se dit à l'écran — \(lines)")
    assert(Copies.clock(67) == "1:07" && Copies.clock(3_723) == "1:02:03" && Copies.clock(.nan) == "–",
           "la durée sous la vignette")

    // --- on the real SQLite -----------------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-doubles-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let photo = file("plage.jpg", in: albums, size: 5_000, mime: "image/jpeg")
    let photoCopy = file("plage.jpg", in: downloads, size: 5_000, mime: "image/jpeg")
    do {
        let setup = IndexStore(directory: home)
        try await setup.commit([(put, shot), (liveHere, nil), (liveStill, nil), (photo, nil)],
                               in: albums, generation: try await setup.beginGeneration())
        try await setup.commit([(passing, shot), (liveThere, nil), (liveStillThere, nil),
                                (photoCopy, nil)],
                               in: downloads, generation: try await setup.beginGeneration())
        try await setup.markLivePairs(in: albums)
        try await setup.markLivePairs(in: downloads)
    }
    var index = IndexStore(directory: home)
    let prints = SimilarStore(directory: home.appendingPathComponent("prints"))
    let found = try await index.duplicateVideos()
    assert(Set(found.map(\.video.path)) == [put.path, passing.path, liveHere.path, liveThere.path]
           && found.first { $0.video.path == liveHere.path }?.namesakes.count == 2,
           "l'index rend les vidéos de même nom et même taille, avec leurs voisines de même nom — "
           + "\(found.map(\.video.path))")

    // The limit this fixes: an earlier sort kept one copy, and the group must stay open.
    try await index.markKept([put])
    var kept = try await index.keptKeys()
    assert(kept == [KeptKey(put)] && !kept.contains(KeptKey(passing)),
           "kept a pour clé le chemin : garder une copie ne garde pas l'autre — \(kept)")
    var library = try await SimilarLibrary.load(index: index, prints: prints)
    var duel = library.videoDuel()
    assert(duel.groups.count == 1 && duel.alreadyDone == 0
           && duel.current?.a == put && duel.current?.b.path == passing.path,
           "les deux copies côte à côte, la moitié Live dehors, la copie déjà gardée ne règle "
           + "pas le groupe — \(duel.groups.count) \(duel.alreadyDone)")
    assert(flat(library.videoSummary(locale: fr) ?? "") == "1 groupe · jusqu'à 80 Mo",
           "la ligne de l'accueil — \(flat(library.videoSummary(locale: fr) ?? "nil"))")
    let stills = library.duel(threshold: SimilarGroups.threshold).groups
    assert(stills.map(\.kind) == [.copies, .copies]
           && stills.allSatisfy { $0.members.allSatisfy { $0.kind == .image } },
           "les photos gardent leur duel à elles (plage.jpg et IMG_3000.HEIC), sans les vidéos — "
           + "\(stills.map { $0.members.map(\.name) })")

    guard let writes = duel.writes(for: .keepA) else { return assert(false, "garder A est proposé") }
    let written = try await SimilarDuel.write(writes, store: index)
    duel.decide(.keepA, pileAdded: written.pileAdded, keptAdded: written.keptAdded)
    let pile = try await index.discardKeys()
    kept = try await index.keptKeys()
    assert(pile == [DiscardKey(passing)] && kept == [KeptKey(put)] && duel.isFinished,
           "garder A : la copie de Téléchargements va dans la pile, rien d'autre — \(pile) \(kept)")
    assert(flat(duel.recap(locale: fr)) == "1 gardée, 1 à supprimer, 80 Mo",
           "le récapitulatif du duel — \(flat(duel.recap(locale: fr)))")

    index = IndexStore(directory: home)
    library = try await SimilarLibrary.load(index: index, prints: prints)
    assert(library.videoDuel().groups.isEmpty && library.videoSummary() == nil,
           "relancé : le groupe est réglé, l'entrée de l'accueil disparaît")

    if let last = duel.undo() { try await SimilarDuel.unwrite(last, store: index) }
    kept = try await index.keptKeys()
    library = try await SimilarLibrary.load(index: index, prints: prints)
    assert(kept == [KeptKey(put)] && library.videoDuel().groups.count == 1,
           "↩︎ : la copie revient, la marque posée par le tri reste — \(kept)")

    // Both kept: each copy has its own row, and the group is done.
    duel = library.videoDuel()
    if let both = duel.writes(for: .keepBoth) {
        let marks = try await SimilarDuel.write(both, store: index)
        assert(marks.keptAdded == [passing], "seule la copie pas encore gardée est ajoutée")
    }
    library = try await SimilarLibrary.load(index: index, prints: prints)
    assert(library.videoDuel().groups.isEmpty && library.videoDuel().alreadyDone == 1,
           "garder les deux : le groupe ne revient plus")

    // The sort keeps its reading by name: a copy elsewhere has been looked at. The duel, whose
    // question is which copy, reads the path.
    try await index.markKept([photo])
    kept = try await index.keptKeys()
    let sort = TriageSeries.make(title: "Téléchargements", candidates: [photoCopy], favourites: [],
                                 kept: kept, pile: [])
    library = try await SimilarLibrary.load(index: index, prints: prints)
    let photoDuel = library.duel(threshold: SimilarGroups.threshold)
    assert(sort.pending.isEmpty && sort.alreadyDone == 1
           && photoDuel.groups.contains { Set($0.members.map(\.path)) == [photo.path, photoCopy.path] }
           && photoDuel.alreadyDone == 0,
           "« Trier » ne repropose pas la copie, le duel la montre face à l'originale — "
           + "\(sort.pending.map(\.path)) \(photoDuel.groups.count)")

    // The old `kept`, on the name: carried over to every file of that name and size, and a row
    // that matches nothing yet waits for the index.
    do {
        var db: OpaquePointer?
        guard sqlite3_open(home.appendingPathComponent("index.sqlite").path, &db) == SQLITE_OK else {
            return assert(false, "la base de test s'ouvre")
        }
        defer { sqlite3_close(db) }
        sqlite3_exec(db, "DELETE FROM kept_file", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO kept (name, size, added) VALUES ('plage.jpg', 5000, 1), "
                       + "('absente.jpg', 10, 1)", nil, nil, nil)
    }
    index = IndexStore(directory: home)
    kept = try await index.keptKeys()
    assert(kept == [KeptKey(photo), KeptKey(photoCopy)],
           "l'ancienne marque passe à chaque copie de ce nom : rien n'est redemandé — \(kept)")
    do {
        var db: OpaquePointer?
        guard sqlite3_open(home.appendingPathComponent("index.sqlite").path, &db) == SQLITE_OK else {
            return assert(false, "la base de test se rouvre")
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        sqlite3_prepare_v2(db, "SELECT group_concat(name) FROM kept", -1, &statement, nil)
        sqlite3_step(statement)
        let left = sqlite3_column_text(statement, 0).map { String(cString: $0) }
        assert(left == "absente.jpg", "ce qui ne trouve aucun fichier attend la prochaine ouverture — \(left ?? "rien")")
    }
    print("ok — doubles : vidéos de même nom et même taille, moitiés Live dehors, copie rangée suggérée, doutes à l'écran, kept par chemin sur la vraie base, ancienne table reprise")
}
