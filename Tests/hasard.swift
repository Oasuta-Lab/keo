import Foundation

/// A generator that replays: the same seed, the same draws, so a check can say which photo the
/// dice must give.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// « Surprends-moi »: the year first, then a photo of that year, never from the pile, the
/// trash, an excluded folder, a document, a Live Photo's hidden half or an undated file.
func checkSurprise() async throws {
    // --- the draw, pure ------------------------------------------------------------------------
    let lopsided = [Surprise.Tally(year: 2009, folder: "/NAS/2009", count: 1),
                    Surprise.Tally(year: 2021, folder: "/NAS/Lucie", count: 900),
                    Surprise.Tally(year: 2021, folder: "/NAS/Vacances", count: 99)]
    var generator = SeededGenerator(state: 1)
    var years: [Int: Int] = [:]
    var folders: [String: Int] = [:]
    for _ in 0..<4_000 {
        let pick = Surprise.draw(lopsided, using: &generator)!
        years[pick.year, default: 0] += 1
        folders[pick.folder, default: 0] += 1
        let shelf = lopsided.first { $0.folder == pick.folder }!
        assert(pick.year == shelf.year && (0..<shelf.count).contains(pick.offset),
               "le tirage tombe sur un fichier qui existe — \(pick)")
    }
    let lonely = years[2009] ?? 0
    assert((1_800...2_200).contains(lonely),
           "l'année d'abord : 2009 et sa photo unique ont autant de chances que les 999 de 2021 — "
           + "\(years)")
    let holidays = folders["/NAS/Vacances"] ?? 0
    assert((100...320).contains(holidays),
           "puis chaque photo de l'année a la même chance, quel que soit son dossier — \(folders)")

    var first = SeededGenerator(state: 42)
    var second = SeededGenerator(state: 42)
    assert(Surprise.draw(lopsided, using: &first) == Surprise.draw(lopsided, using: &second),
           "le même générateur donne la même photo")

    for _ in 0..<200 {
        assert(Surprise.draw(lopsided, avoiding: 2021, using: &generator)?.year == 2009,
               "relancer change d'année tant qu'il en reste une autre")
    }
    let single = [Surprise.Tally(year: 2015, folder: "/NAS/2015", count: 3)]
    assert(Surprise.draw(single, avoiding: 2015, using: &generator)?.year == 2015,
           "avec une seule année, on y reste plutôt que de ne rien montrer")
    assert(Surprise.draw([], using: &generator) == nil, "un index vide ne tire rien")
    let hidden = [Surprise.Tally(year: 2020, folder: "/NAS/Corbeille Keo/2026-12-06 11h42/Perso",
                                 count: 5),
                  Surprise.Tally(year: 2019, folder: "/NAS/dev/node_modules/a", count: 5)]
    assert(Surprise.draw(hidden, using: &generator) == nil,
           "ni la Corbeille Keo ni un dossier exclu, même s'ils ont été indexés")

    // --- against the real SQLite ---------------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-hasard-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    func file(_ folder: String, _ name: String, size: Int64 = 1_000) -> Item {
        Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
             modified: date(2026, 12, 1), mimeType: nil)
    }

    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()
    let photos = "/NAS/Photos"
    try await store.commit([
        (file(photos, "plage.jpg"), date(2012, 7, 3)),
        (file(photos, "anniversaire.mov"), date(2012, 9, 1)),
        // A Live Photo: the still is a surprise, its hidden video is not.
        (file(photos, "IMG_0429.HEIC"), date(2018, 5, 2)),
        (file(photos, "IMG_0429.MOV", size: 2_000), date(2018, 5, 2)),
        (file(photos, "sans-date.jpg"), nil),
        (file(photos, "facture.pdf"), nil),
        (file(photos, "a-supprimer.jpg"), date(2016, 4, 4)),
        // Midnight passed in local time: the year is the one the calendar showed.
        (file(photos, "reveillon.jpg", size: 3_000), date(2019, 12, 31, 23)),
    ], in: photos, generation: generation)
    try await store.markLivePairs(in: photos)
    let trash = "/NAS/Corbeille Keo/2026-12-06 11h42/Perso"
    try await store.commit([(file(trash, "jete.jpg"), date(2010, 1, 1))],
                           in: trash, generation: generation)
    let modules = "/NAS/dev/node_modules/pkg"
    try await store.commit([(file(modules, "logo.png"), date(2011, 1, 1))],
                           in: modules, generation: generation)
    try await store.discard([file(photos, "a-supprimer.jpg")])

    let tallies = try await store.surpriseTallies()
    let counted = Dictionary(grouping: tallies.filter { $0.folder == photos }, by: \.year)
        .mapValues { $0.reduce(0) { $0 + $1.count } }
    assert(counted == [2012: 2, 2018: 1, 2019: 1],
           "photos et vidéos datées, sans la moitié cachée d'une Live Photo, la pile, les "
           + "documents ni les fichiers sans date — \(counted)")

    var seen: Set<String> = []
    var dice = SeededGenerator(state: 7)
    var previous: Item?
    for _ in 0..<300 {
        guard let item = try await Surprise.photo(in: store, after: previous, using: &dice) else {
            assert(false, "un index avec des photos donne toujours une photo")
            return
        }
        if let before = previous?.captureDate, let now = item.captureDate {
            assert(Calendar.current.component(.year, from: before)
                   != Calendar.current.component(.year, from: now),
                   "relancer depuis la photo ouverte change d'année")
        }
        seen.insert(item.name)
        previous = item
    }
    assert(seen == ["plage.jpg", "anniversaire.mov", "IMG_0429.HEIC", "reveillon.jpg"],
           "toutes les photos et vidéos permises sortent, et rien d'autre — \(seen.sorted())")

    let reveillon = try await store.surprise(at: Surprise.Pick(year: 2019, folder: photos, offset: 0))
    assert(reveillon?.name == "reveillon.jpg" && reveillon?.captureDate == date(2019, 12, 31, 23),
           "le fichier tiré revient avec sa date de prise de vue — \(String(describing: reveillon))")
    let gone = try await store.surprise(at: Surprise.Pick(year: 2019, folder: photos, offset: 5))
    assert(gone == nil, "un tirage que l'index ne contient plus ne rend rien plutôt qu'un autre fichier")

    print("ok — surprends-moi : l'année d'abord, puis la photo, relance dans une autre année, "
        + "vidéos oui, ni pile ni corbeille ni dossier exclu, ni Live cachée ni sans date")
}
