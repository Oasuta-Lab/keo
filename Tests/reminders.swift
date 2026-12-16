import Foundation

/// The morning notification: which mornings, what it says, where a tap lands, and the count
/// on the real SQLite. A wrong morning or a promise the card does not keep would only show
/// one day at a time, on the lock screen.
func checkMorningReminders() async throws {
    var paris = Calendar(identifier: .gregorian)
    paris.timeZone = TimeZone(identifier: "Europe/Paris")!
    func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day,
                                        hour: hour, minute: minute))!
    }

    // --- which mornings -------------------------------------------------------------------
    let early = MorningPlan.mornings(from: at(2026, 12, 6, 8, 59), calendar: paris)
    assert(early.count == MorningPlan.window && early.first == at(2026, 12, 6, 0),
           "avant 9 h, ce matin compte encore — \(early.first.map { "\($0)" } ?? "rien")")
    let nine = MorningPlan.mornings(from: at(2026, 12, 6, 9), calendar: paris)
    assert(nine.first == at(2026, 12, 7, 0) && nine.count == MorningPlan.window,
           "à 9 h pile, ce matin est passé : on commence demain")
    let evening = MorningPlan.mornings(from: at(2026, 12, 6, 22), calendar: paris)
    assert(evening.first == at(2026, 12, 7, 0) && evening.last == at(2026, 12, 13, 0),
           "le soir, la fenêtre va de demain à dans une semaine")
    let spring = MorningPlan.mornings(from: at(2027, 3, 27, 10), calendar: paris)
    let springDays = spring.map { paris.component(.day, from: $0) }
    assert(springDays == [28, 29, 30, 31, 1, 2, 3],
           "le passage à l'heure d'été ne saute ni ne double aucun matin — \(springDays)")

    // --- what it says -----------------------------------------------------------------------
    let morning = at(2026, 12, 7, 0)
    assert(MorningPlan.reminder(on: morning, years: [], calendar: paris) == nil,
           "un matin sans souvenirs ne sonne pas")
    assert(MorningPlan.reminder(on: morning, years: [YearTally(year: 2020, photos: 0, videos: 0)],
                                calendar: paris) == nil,
           "une année à zéro n'est pas un souvenir")

    let one = MorningPlan.reminder(on: morning, years: [YearTally(year: 2023, photos: 12, videos: 0)],
                                   calendar: paris)!
    assert(one.title == "Il y a 3 ans, ce jour-là…" && one.body == "12 photos du 7 décembre 2023 à revoir.",
           "une année : combien de temps, et quoi — \(one.title) / \(one.body)")
    assert([one.fire.year, one.fire.month, one.fire.day, one.fire.hour, one.fire.minute]
            == [2026, 12, 7, 9, 0] && one.fire.timeZone == nil,
           "9 h à l'heure du téléphone, où qu'il soit — \(one.fire)")
    assert(one.id == "keo.ce-jour-la.2026-12-07" && one.id.hasPrefix(MorningPlan.prefix),
           "un identifiant par matin, qui remplace au lieu d'empiler — \(one.id)")

    let lastYear = MorningPlan.reminder(on: morning, years: [YearTally(year: 2025, photos: 1, videos: 1)],
                                        calendar: paris)!
    assert(lastYear.title == "Il y a un an, ce jour-là…"
           && lastYear.body == "1 photo et 1 vidéo du 7 décembre 2025 à revoir.",
           "un an au singulier, photo et vidéo au singulier — \(lastYear.title) / \(lastYear.body)")

    let two = MorningPlan.reminder(on: morning,
                                   years: [YearTally(year: 2020, photos: 0, videos: 2),
                                           YearTally(year: 2024, photos: 0, videos: 1)],
                                   calendar: paris)!
    assert(two.title == "Il y a 2 et 6 ans, ce jour-là…" && two.body == "3 vidéos de 2020 et 2024 à revoir.",
           "deux années, dans l'ordre, sans photo annoncée — \(two.title) / \(two.body)")

    let many = MorningPlan.reminder(on: morning,
                                    years: [YearTally(year: 2015, photos: 1_200, videos: 3),
                                            YearTally(year: 2019, photos: 4, videos: 0),
                                            YearTally(year: 2022, photos: 2, videos: 0)],
                                    calendar: paris)!
    assert(many.title == "Ce jour-là, 3 années de souvenirs"
           && many.body == "De 2015 à 2022 : \(1_206.formatted()) photos et 3 vidéos à revoir.",
           "au-delà de deux années, l'étendue — \(many.title) / \(many.body)")

    let first = MorningPlan.reminder(on: at(2027, 1, 1, 0),
                                     years: [YearTally(year: 2020, photos: 2, videos: 0)],
                                     calendar: paris)!
    assert(first.body == "2 photos du 1er janvier 2020 à revoir." && first.title == "Il y a 7 ans, ce jour-là…",
           "le 1er janvier, et les ans comptés depuis l'année du matin — \(first.body)")

    // A phone set to the Buddhist calendar: the years said stay Gregorian, like SQLite's,
    // and the trigger speaks the phone's calendar, the one iOS matches it against.
    var buddhist = Calendar(identifier: .buddhist)
    buddhist.timeZone = paris.timeZone
    let thai = MorningPlan.reminder(on: morning, years: [YearTally(year: 2023, photos: 12, videos: 0)],
                                    calendar: buddhist)!
    assert(thai.title == one.title && thai.body == one.body && thai.id == one.id,
           "calendrier bouddhiste : toujours il y a 3 ans, en 2023 — \(thai.title) / \(thai.body)")
    assert(buddhist.nextDate(after: morning, matching: thai.fire, matchingPolicy: .strict)
            == at(2026, 12, 7, 9),
           "calendrier bouddhiste : le déclencheur tombe le 7 décembre 2026 à 9 h — \(thai.fire)")

    // --- naming the memory ------------------------------------------------------------------
    let noel = MemoryFolder(year: 2023, path: "/NAS/Photos/2023/12 Noël", count: 8)
    let named = MorningPlan.reminder(on: morning, years: [YearTally(year: 2023, photos: 12, videos: 0)],
                                     folders: [noel], calendar: paris)!
    assert(named.title == "Il y a 3 ans : Noël" && named.body == one.body,
           "une année dont un dossier dit le jour : son nom en titre, sans préfixe de tri, "
           + "sans préposition devinée — \(named.title) / \(named.body)")
    let minority = MorningPlan.reminder(on: morning, years: [YearTally(year: 2023, photos: 12, videos: 0)],
                                        folders: [MemoryFolder(year: 2023, path: noel.path, count: 5)],
                                        calendar: paris)!
    assert(minority.title == one.title,
           "un dossier qui ne tient pas la moitié du jour ne le nomme pas — \(minority.title)")
    for filing in ["/NAS/DCIM/100APPLE", "/NAS/Photos/2023/2023-12", "/NAS/Photos/2023/12 Décembre",
                   "/NAS/Photos/Décembre 2023", "/NAS/Photos/Vrac", "/NAS/Photos/Camera Roll",
                   "/NAS/Photos/2023"] {
        let said = MorningPlan.reminder(on: morning, years: [YearTally(year: 2023, photos: 4, videos: 0)],
                                        folders: [MemoryFolder(year: 2023, path: filing, count: 4)],
                                        calendar: paris)!
        assert(said.title == "Il y a 3 ans, ce jour-là…",
               "un dossier de rangement ne nomme rien : \(filing) — \(said.title)")
    }
    assert(MorningPlan.telling("Anniversaire de Léa") && MorningPlan.telling("Ski à Tignes")
           && MorningPlan.telling("Été 2024"),
           "un nom qui raconte quelque chose est gardé")
    let lastYearNamed = MorningPlan.reminder(on: morning, years: [YearTally(year: 2025, photos: 3, videos: 0)],
                                             folders: [MemoryFolder(year: 2025, path: "/P/Ski", count: 3)],
                                             calendar: paris)!
    assert(lastYearNamed.title == "Il y a un an : Ski", lastYearNamed.title)
    let twoNamed = MorningPlan.reminder(on: morning,
                                        years: [YearTally(year: 2020, photos: 2, videos: 0),
                                                YearTally(year: 2024, photos: 6, videos: 0)],
                                        folders: [MemoryFolder(year: 2020, path: "/P/Plage", count: 2),
                                                  MemoryFolder(year: 2024, path: "/P/03 Mariage", count: 4)],
                                        calendar: paris)!
    assert(twoNamed.title == two.title
           && twoNamed.body == "8 photos de 2020 et 2024 à revoir, dont « Mariage » en 2024.",
           "plusieurs années : le titre ne change pas, le corps nomme l'année la plus fournie — "
           + "\(twoNamed.body)")
    let manyNamed = MorningPlan.words(year: 2026, day: MonthDay(month: 12, day: 7)!,
                                      found: [YearTally(year: 2022, photos: 2, videos: 0),
                                              YearTally(year: 2019, photos: 2, videos: 0),
                                              YearTally(year: 2015, photos: 2, videos: 0)],
                                      folders: [MemoryFolder(year: 2019, path: "/P/Noël", count: 2),
                                                MemoryFolder(year: 2015, path: "/P/Vrac", count: 2)])
    assert(manyNamed.body == "De 2015 à 2022 : 6 photos à revoir, dont « Noël » en 2019.",
           "trois années : seule celle qui a un vrai nom est citée — \(manyNamed.body)")
    assert(Plural.media(photos: 0, videos: 1) == "1 vidéo"
           && Plural.media(photos: 3, videos: 1) == "3 photos et 1 vidéo",
           "photos et vidéos dites par leur nom, rien sur ce qui manque")

    // --- where a tap lands ------------------------------------------------------------------
    for day in [MonthDay(month: 12, day: 7)!, MonthDay(month: 2, day: 29)!, MonthDay(month: 1, day: 1)!] {
        assert(DeepLink(MorningPlan.link(day)) == .onThisDay(day),
               "le lien de la notification rouvre le même jour — \(MorningPlan.link(day))")
    }
    assert(one.link == MorningPlan.link(MonthDay(month: 12, day: 7)!),
           "la notification du 7 décembre ouvre le 7 décembre")
    for bad in ["keo://onthisday?day=02-30", "keo://onthisday?day=2-3", "keo://onthisday?day=12",
                "keo://onthisday?day=aa-bb", "keo://onthisday"] {
        assert(DeepLink(URL(string: bad)!) == nil, "un jour qu'aucune année n'a est refusé — \(bad)")
    }

    // --- the count, on the real SQLite -------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-matin-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    /// In the machine's time zone, the way `strftime(…, 'localtime')` will read it back.
    func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    func media(_ name: String, modified: Date? = nil) -> Item {
        Item(path: "/Photos/\(name)", name: name, isDirectory: false, size: 1_000,
             modified: modified, mimeType: nil)
    }

    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()
    try await store.commit([
        (media("anniv19a.jpg"), local(2019, 12, 8)),
        (media("anniv19b.jpg"), local(2019, 12, 8, 18)),
        (media("anniv19.mov"), local(2019, 12, 8, 19)),
        (media("anniv23.jpg"), local(2023, 12, 8)),
        // Copied on 8 December, taken on 3 May: neither a memory of the 8th nor counted.
        (media("copie.jpg", modified: local(2021, 12, 8)), local(2017, 5, 3)),
        (media("sansdate.jpg", modified: local(2022, 12, 8)), nil),
        (media("veille.jpg"), local(2024, 12, 7, 23)),
        // This year's own 8 December, at 8 h: not yet a memory at 9 h the same morning.
        (media("cematin.jpg"), local(2026, 12, 8, 8)),
    ], in: "/Photos", generation: generation)

    let eighth = MonthDay(month: 12, day: 8)!
    let morningOf8 = Calendar.current.startOfDay(for: local(2026, 12, 8))
    let years = try await store.memoryYears(on: eighth, before: morningOf8)
    let shape = years.map { "\($0.year):\($0.photos)+\($0.videos)" }
    assert(shape == ["2023:1+0", "2019:2+1"],
           "par année, la plus récente d'abord, photos et vidéos à part, date de copie ignorée, "
           + "ce matin exclu — \(shape)")

    let listed = try await store.memories(on: eighth, before: morningOf8)
    assert(listed.count == years.reduce(0) { $0 + $1.total },
           "la notification annonce exactement ce que la carte montre — \(listed.count)")

    let saidOn8 = MorningPlan.reminder(on: morningOf8, years: years)!
    assert(saidOn8.title == "Il y a 3 et 7 ans, ce jour-là…"
           && saidOn8.body == "3 photos et 1 vidéo de 2019 et 2023 à revoir.",
           "le matin du 8 décembre, depuis l'index — \(saidOn8.title) / \(saidOn8.body)")

    let folders8 = try await store.memoryFolders(on: eighth, before: morningOf8)
    assert(folders8 == [MemoryFolder(year: 2023, path: "/Photos", count: 1),
                        MemoryFolder(year: 2019, path: "/Photos", count: 3)],
           "un dossier par année, compté sur la même sélection que la carte — \(folders8)")

    // A heavy day: the morning counts what the card holds, its most recent 120, so
    // every year it announces is one the card can open.
    let heavy = (0..<IndexStore.cardLimit).map { (media(String(format: "fete%03d.jpg", $0)), local(2024, 6, 21, 10)) }
    try await store.commit(heavy + [(media("fete2010.jpg"), local(2010, 6, 21))],
                           in: "/Photos", generation: generation)
    let solstice = MonthDay(month: 6, day: 21)!
    let june = Calendar.current.startOfDay(for: local(2027, 6, 21))
    let heavyYears = try await store.memoryYears(on: solstice, before: june)
    let cardYears = Set(try await store.memories(on: solstice, before: june).compactMap {
        $0.captureDate.map { Calendar.current.component(.year, from: $0) }
    })
    assert(heavyYears.map(\.year) == [2024] && heavyYears[0].photos == IndexStore.cardLimit
           && cardYears == [2024],
           "au-delà de \(IndexStore.cardLimit), la notification s'arrête où la carte s'arrête — "
           + "\(heavyYears.map { "\($0.year):\($0.total)" }), \(cardYears)")

    // A week planned from the evening of the 6th: only the mornings with something ring.
    var ringing: [String] = []
    for day in MorningPlan.mornings(from: local(2026, 12, 6, 22)) {
        let found = try await store.memoryYears(on: MonthDay(day), before: day)
        if let reminder = MorningPlan.reminder(on: day, years: found) { ringing.append(reminder.id) }
    }
    assert(ringing == ["keo.ce-jour-la.2026-12-07", "keo.ce-jour-la.2026-12-08"],
           "sur la semaine, seuls les matins qui ont des souvenirs sonnent — \(ringing)")

    print("ok — rappel du matin : fenêtre, 9 h, silence les jours vides, textes, souvenir nommé, lien du jour, "
        + "compte identique à la carte")
}
