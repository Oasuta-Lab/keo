import Foundation

/// « Tes années » sur l'accueil : les cartes disent ce que dit « Ton année », avec ses seuils,
/// sa couverture, et l'ordre qui met en avant l'année qui s'achève puis celle qui vient de
/// finir. Sur le vrai SQLite, et une horloge injectée.
func checkYearCards() async throws {
    let french = Locale(identifier: "fr_FR")
    let calendar = Calendar.current
    func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    func file(_ folder: String, _ name: String, modified: Date? = nil, video: Bool = false) -> Item {
        Item(path: "/Photos/\(folder)/\(name)", name: name, isDirectory: false, size: 1_000,
             modified: modified, mimeType: video ? "video/quicktime" : nil)
    }

    // --- la règle du record ---------------------------------------------------------------
    assert(YearShelf.record(["a": 12, "b": 9], floor: 10) == "a", "un record net, au-dessus du seuil")
    assert(YearShelf.record(["a": 12, "b": 12], floor: 10) == nil, "deux jours égaux : pas de record")
    assert(YearShelf.record(["a": 9], floor: 10) == nil, "sous le seuil : pas de record")

    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-annees-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()

    // 2024 : 22 photos en février, le même jour, et 22 en septembre, sur deux jours à égalité.
    var y2024: [(Item, Date?)] = []
    for index in 0..<22 { y2024.append((file("2024/02 Neige", "neige-\(index).jpg"), local(2024, 2, 10, 9, index))) }
    for index in 0..<22 {
        y2024.append((file("2024/09 Rentrée", "rentree-\(index).jpg"), local(2024, 9, 2 + index % 2, 8, index)))
    }
    // 2025 : deux photos par mois, une vidéo en juillet, et l'août de 30 photos sur trois
    // jours dont un de 12. Une photo écartée dans la pile, qui ne compte nulle part.
    var y2025: [(Item, Date?)] = []
    for month in 1...12 {
        y2025.append((file("2025/Vrac", "fond-\(month)-a.jpg"), local(2025, month, 3, 10)))
        y2025.append((file("2025/Vrac", "fond-\(month)-b.jpg"), local(2025, month, 9, 16)))
    }
    y2025.append((file("2025/Vrac", "ete.mov", video: true), local(2025, 7, 14)))
    for index in 0..<30 {
        let day = index < 12 ? 10 : index < 21 ? 11 : 12
        y2025.append((file("2025/08 Bretagne", "bzh-\(String(format: "%02d", index)).jpg"),
                      local(2025, 8, day, 15, index)))
    }
    y2025.append((file("2025/Vrac", "ecartee.jpg"), local(2025, 8, 10, 15, 59)))
    // 2026, en cours : 25 photos sur 25 jours, aucun mois fort ni record.
    var y2026: [(Item, Date?)] = []
    for index in 0..<25 {
        y2026.append((file("2026/Vrac", "jour-\(index).jpg"), local(2026, 1 + index % 11, 1 + index)))
    }
    // 2019 : trop mince pour une carte. Et une photo copiée en 2023 sans date de prise.
    var other: [(Item, Date?)] = []
    for index in 0..<5 { other.append((file("2019", "vieux-\(index).jpg"), local(2019, 5, 1 + index))) }
    other.append((file("Copies", "copie.jpg", modified: local(2023, 6, 1)), nil))

    for (folder, rows) in [("/Photos/2024/02 Neige", y2024.prefix(22)), ("/Photos/2024/09 Rentrée", y2024.suffix(22)),
                           ("/Photos/2025/Vrac", y2025.filter { $0.0.path.hasPrefix("/Photos/2025/Vrac") }[...]),
                           ("/Photos/2025/08 Bretagne", y2025.filter { $0.0.path.contains("Bretagne") }[...]),
                           ("/Photos/2026/Vrac", y2026[...]), ("/Photos/2019", other.prefix(5)),
                           ("/Photos/Copies", other.suffix(1))] {
        try await store.commit(Array(rows), in: folder, generation: generation)
    }
    _ = try await store.discard([file("2025/Vrac", "ecartee.jpg")])

    let floor = YearStory.busiestDayFloor
    var shelves = try await store.yearShelves(busiestFloor: floor)
    assert(shelves.map(\.year) == [2019, 2024, 2025, 2026],
           "par date de prise seulement : pas d'année 2023 pour une copie — \(shelves.map(\.year))")

    // --- les étagères disent ce que dit le récit ----------------------------------------
    func agrees(_ year: Int, today: Date) async throws {
        let read = try await store.yearMedia(year)
        let story = YearStory.compose(read.items, year: year, favourites: read.favourites,
                                      today: today, locale: french)!
        let shelf = shelves.first { $0.year == year }!
        assert(shelf.photos == story.photos && shelf.videos == story.videos && shelf.days == story.days,
               "\(year) : mêmes comptes que « Ton année » — \(shelf.photos)/\(shelf.videos)/\(shelf.days)")
        assert(shelf.cover?.id == story.cover?.id,
               "\(year) : la carte montre la couverture de la page — \(shelf.cover?.name ?? "-") / \(story.cover?.name ?? "-")")
        let ongoing = calendar.component(.year, from: today) == year
        let strong = YearStory.strongMonthNumbers(shelf.months, total: shelf.total,
                                                  elapsed: ongoing ? calendar.component(.month, from: today) : 12)
        assert(strong == story.months.map(\.month), "\(year) : les mêmes mois forts — \(strong)")
    }
    let december = local(2026, 12, 17)
    for year in [2024, 2025, 2026] { try await agrees(year, today: december) }
    assert(shelves.first { $0.year == 2025 }?.cover?.name == "bzh-06.jpg",
           "sans favori, la photo du milieu du jour record (12 photos, la septième)")
    assert(shelves.first { $0.year == 2026 }?.cover?.name == "jour-0.jpg",
           "sans favori ni record, la première photo de l'année")
    assert(shelves.first { $0.year == 2025 }?.photos == 54, "la photo écartée ne compte pas")

    // --- l'ordre et la mise en avant, selon le mois ---------------------------------------
    var cards = YearCards.cards(shelves, today: december, locale: french)
    assert(cards.map(\.year) == [2026, 2025, 2024], "en décembre, l'année qui s'achève en tête — \(cards.map(\.year))")
    assert(cards[0].featured && cards[0].eyebrow == "L'année qui s'achève" && !cards[1].featured,
           "une seule carte mise en avant")
    assert(cards[0].line == "25 photos · sur 25 jours, jusqu'ici", cards[0].line)
    assert(cards[1].line == "54 photos et 1 vidéo · août, le mois fort", cards[1].line)
    assert(cards[2].line == "44 photos · février et septembre, les mois forts", cards[2].line)
    assert(cards[0].spoken == "Ton année 2026, l'année qui s'achève. 25 photos, sur 25 jours, jusqu'ici.",
           cards[0].spoken)
    assert(cards[1].spoken == "Ton année 2025. 54 photos et 1 vidéo, août, le mois fort.", cards[1].spoken)

    let january = local(2027, 1, 6)
    cards = YearCards.cards(shelves, today: january, locale: french)
    assert(cards.map(\.year) == [2026, 2025, 2024] && cards[0].featured
           && cards[0].eyebrow == "L'année qui vient de finir",
           "en janvier, l'année qui vient de finir — \(cards.map(\.year))")
    assert(cards[0].line == "25 photos · sur 25 jours", "finie, elle ne dit plus « jusqu'ici » — \(cards[0].line)")

    let june = local(2026, 6, 15)
    cards = YearCards.cards(shelves, today: june, locale: french)
    assert(cards.map(\.year) == [2026, 2025, 2024] && !cards.contains(where: \.featured),
           "le reste de l'année, la plus récente d'abord, sans mise en avant")

    // Une année en cours trop mince n'est pas mise en avant, et la plus ancienne ne remonte pas.
    cards = YearCards.cards(shelves, today: local(2027, 12, 10), locale: french)
    assert(cards.map(\.year) == [2026, 2025, 2024] && !cards.contains(where: \.featured),
           "décembre sans assez de photos de l'année : pas de carte inventée")
    cards = YearCards.cards(shelves, today: local(2026, 1, 10), locale: french)
    assert(cards.map(\.year) == [2025, 2026, 2024] && cards[0].featured,
           "en janvier, la tout juste finie passe devant l'année qui commence — \(cards.map(\.year))")

    // --- le cache, qui suit l'index ------------------------------------------------------
    let again = try await store.yearShelves(busiestFloor: floor)
    assert(again == shelves, "sans écriture, la même réponse")
    try await store.setFavourite([file("2025/Vrac", "fond-3-a.jpg")], true)
    shelves = try await store.yearShelves(busiestFloor: floor)
    assert(shelves.first { $0.year == 2025 }?.cover?.name == "fond-3-a.jpg",
           "un favori posé change la couverture tout de suite")
    try await agrees(2025, today: december)
    _ = try await store.discard([file("2026/Vrac", "jour-3.jpg")])
    shelves = try await store.yearShelves(busiestFloor: floor)
    assert(shelves.first { $0.year == 2026 }?.photos == 24, "une photo mise de côté sort du compte")
    assert(YearCards.cards(shelves, today: december, locale: french).map(\.year) == [2026, 2025, 2024],
           "24 photos : toujours au-dessus du seuil de « Ton année »")

    // --- le voile sous l'année ----------------------------------------------------------
    let white = ReadableVeil.Tone(width: 4, height: 4, rgb: Array(repeating: 255, count: 48))
    let black = ReadableVeil.Tone(width: 4, height: 4, rgb: Array(repeating: 0, count: 48))
    let frame = CGSize(width: 168, height: 150)
    let year = CGRect(x: 12, y: 96, width: 100, height: 46)
    let overWhite = YearCards.veil(over: white, frame: frame, year: year)
    assert(ReadableVeil.contrast(of: 1, over: SIMD3(repeating: 1), veil: overWhite) >= PhotoLight.large,
           "sur une photo blanche, l'année tient 3,5:1")
    assert(YearCards.veil(over: black, frame: frame, year: year) == 0, "sur une nuit, aucun voile inutile")
    assert(YearCards.veil(over: nil, frame: frame, year: year) == YearCards.unmeasured
           && ReadableVeil.contrast(of: 1, over: SIMD3(repeating: 1), veil: YearCards.unmeasured) >= PhotoLight.large,
           "avant la mesure, un voile qui tient même sur du blanc")

    print("ok — tes années : les cartes disent les comptes, les mois forts et la couverture de "
          + "« Ton année », l'année qui s'achève puis celle qui vient de finir en tête, et le cache suit l'index")
}
