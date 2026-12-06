import Foundation

/// « Ce jour-là » pour un jour choisi : le jour et le mois sans l'année, puis la requête sur la
/// vraie SQLite. Ce qui casse ici ne se voit pas à l'écran — un 29 février introuvable, un
/// réveillon rangé dans la mauvaise année, une copie de Noël prise pour un souvenir.
func checkChosenDay() async throws {
    // --- le jour sans l'année ---------------------------------------------------------------
    assert(MonthDay(month: 2, day: 29) != nil,
           "le 29 février se choisit toujours, même une année qui n'en a pas")
    assert(MonthDay(month: 2, day: 30) == nil && MonthDay(month: 4, day: 31) == nil
           && MonthDay(month: 13, day: 1) == nil && MonthDay(month: 1, day: 0) == nil,
           "un jour qui n'existe dans aucune année est refusé")
    let mars31 = MonthDay(month: 3, day: 31)!
    assert(mars31.with(month: 4) == MonthDay(month: 4, day: 30),
           "du 31 mars on passe au 30 avril, pas à rien")
    assert(MonthDay(month: 1, day: 31)!.with(month: 2) == MonthDay(month: 2, day: 29),
           "du 31 janvier on passe au 29 février")
    assert(MonthDay(month: 2, day: 29)!.with(month: 3) == MonthDay(month: 3, day: 29),
           "le jour se garde quand le mois l'autorise")
    assert(MonthDay(month: 2, day: 10)!.with(day: 31) == MonthDay(month: 2, day: 29),
           "un jour trop grand pour le mois est ramené au dernier")
    assert(MonthDay(month: 2, day: 29)!.key == "02-29" && MonthDay(month: 12, day: 25)!.key == "12-25"
           && MonthDay(month: 1, day: 1)!.key == "01-01",
           "la clé a la forme exacte de strftime('%m-%d')")
    assert(MonthDay(month: 1, day: 1)!.label == "1er janvier",
           "« 1er janvier », pas « 1 janvier » — \(MonthDay(month: 1, day: 1)!.label)")
    assert(MonthDay(month: 2, day: 29)!.label == "29 février"
           && MonthDay(month: 12, day: 25)!.label == "25 décembre",
           "\(MonthDay(month: 2, day: 29)!.label), \(MonthDay(month: 12, day: 25)!.label)")

    // Le même instant n'est pas le même jour partout : le jour se lit dans le fuseau local,
    // comme 'localtime' le relit dans la base.
    let paris = TimeZone(identifier: "Europe/Paris")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    var parisCalendar = Calendar(identifier: .gregorian)
    parisCalendar.timeZone = paris
    let reveillonParis = parisCalendar.date(from: DateComponents(year: 2025, month: 12, day: 31,
                                                                 hour: 23, minute: 30))!
    assert(MonthDay(reveillonParis, timeZone: paris) == MonthDay(month: 12, day: 31)
           && MonthDay(reveillonParis, timeZone: tokyo) == MonthDay(month: 1, day: 1),
           "31 décembre à Paris, déjà le 1er janvier à Tokyo")

    // --- le choix revient à aujourd'hui de lui-même ------------------------------------------
    let now = parisCalendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
    let christmas = MonthDay(month: 12, day: 25)!
    assert(DayChoice(day: christmas, madeOn: now.addingTimeInterval(-3_600))
            .shown(now: now, calendar: parisCalendar) == christmas,
           "un jour choisi ce matin reste affiché")
    assert(DayChoice(day: MonthDay(month: 12, day: 6)!, madeOn: now)
            .shown(now: now, calendar: parisCalendar) == nil,
           "choisir la date du jour, c'est revenir à aujourd'hui")
    assert(DayChoice(day: christmas, madeOn: now.addingTimeInterval(-86_400))
            .shown(now: now, calendar: parisCalendar) == nil,
           "un choix d'hier ne survit pas au changement de jour")

    // --- la requête, sur la vraie SQLite -----------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-jour-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    /// Dans le fuseau de la machine, comme `strftime(…, 'localtime')` la relira.
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day,
                                                  hour: hour, minute: minute))!
    }
    func media(_ name: String, modified: Date? = nil) -> Item {
        Item(path: "/Photos/\(name)", name: name, isDirectory: false, size: 1_000,
             modified: modified, mimeType: nil)
    }

    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()
    try await store.commit([
        (media("bissextile20.jpg"), date(2020, 2, 29)),
        (media("bissextile24.jpg"), date(2024, 2, 29)),
        (media("veille.jpg"), date(2023, 2, 28)),
        (media("lendemain.jpg"), date(2023, 3, 1)),
        (media("reveillon.jpg"), date(2019, 12, 31, 23, 30)),
        (media("minuit.jpg"), date(2020, 1, 1, 0, 30)),
        (media("noel25.jpg"), date(2025, 12, 25)),
        // Copiée sur le NAS un 25 décembre, sans date de prise : ce n'est pas un Noël.
        (media("copie.jpg", modified: date(2021, 12, 25)), nil),
        // Prise un 14 juillet, copiée un 25 décembre : elle appartient au 14 juillet.
        (media("feu.jpg", modified: date(2020, 12, 25)), date(2018, 7, 14)),
        (media("toussaint.jpg"), date(2026, 11, 1)),
        (media("aujourdhui.jpg"), date(2026, 12, 6, 9)),
    ], in: "/Photos", generation: generation)

    let today = date(2026, 12, 6, 15)
    func names(_ month: Int, _ day: Int, before: Date = today) async throws -> [String] {
        try await store.memories(on: MonthDay(month: month, day: day)!, before: before).map(\.name)
    }

    let leap = try await names(2, 29)
    assert(leap == ["bissextile24.jpg", "bissextile20.jpg"],
           "le 29 février : les années bissextiles, plus récente d'abord, ni la veille ni le "
           + "lendemain — \(leap)")
    let eve = try await names(12, 31)
    let newYear = try await names(1, 1)
    assert(eve == ["reveillon.jpg"] && newYear == ["minuit.jpg"],
           "23 h 30 un 31 décembre et 0 h 30 un 1er janvier restent chacun de leur côté de "
           + "l'année — \(eve), \(newYear)")
    let noel = try await names(12, 25)
    assert(noel == ["noel25.jpg"],
           "la date de modification n'est jamais un souvenir : seule la prise compte — \(noel)")
    let fete = try await names(7, 14)
    assert(fete == ["feu.jpg"], "une photo copiée un autre jour reste à son jour de prise — \(fete)")
    let past = try await names(11, 1)
    assert(past == ["toussaint.jpg"],
           "un jour déjà passé cette année est un souvenir comme les autres — \(past)")
    let ownDay = try await names(12, 6)
    assert(ownDay.isEmpty, "les photos de ce matin ne sont pas un souvenir — \(ownDay)")
    let tomorrow = try await names(12, 6, before: date(2026, 12, 7, 8))
    assert(tomorrow == ["aujourdhui.jpg"], "le lendemain, elles le deviennent — \(tomorrow)")

    // Le jour choisi et « aujourd'hui » sont la même requête : le rattrapage du lendemain
    // montre exactement ce que la carte montrait la veille.
    let viaToday = try await store.onThisDay(date(2027, 12, 25)).map(\.name)
    let viaChoice = try await names(12, 25, before: date(2027, 12, 26))
    assert(viaToday == viaChoice && viaToday == ["noel25.jpg"],
           "le jour même et le lendemain par le sélecteur — \(viaToday), \(viaChoice)")

    print("ok — ce jour-là, jour choisi : 29 février, bascule d'année, fuseau, date de prise "
        + "seule, jour même exclu, retour automatique à aujourd'hui")
}
