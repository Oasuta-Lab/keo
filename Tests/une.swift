import Foundation

// What leads Home, and how the years and the latest moment are said. Pure: no index needed.
func checkFrontPage() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }
    func photo(_ path: String, _ date: Date?, mime: String = "image/jpeg") -> Item {
        Item(path: path, name: String(path.split(separator: "/").last!), isDirectory: false,
             size: 1, modified: day(2026, 12, 6), mimeType: mime, captureDate: date)
    }

    // Years: newest first, one page each, undated photos left out rather than given the
    // modification date.
    let memories = [photo("/NAS/a.jpg", day(2019, 12, 6)), photo("/NAS/b.jpg", day(2023, 12, 6)),
                    photo("/NAS/c.jpg", day(2019, 12, 6, hour: 18)), photo("/NAS/d.jpg", nil),
                    photo("/NAS/e.jpg", day(2016, 12, 6))]
    let years = FrontPage.years(of: memories, calendar: calendar)
    assert(years.map(\.year) == [2023, 2019, 2016],
           "les pastilles vont de la plus récente à la plus ancienne : \(years.map(\.year))")
    assert(years[1].items.count == 2, "deux photos de 2019, une seule pastille")
    assert(years.allSatisfy { $0.items.allSatisfy { $0.captureDate != nil } },
           "une photo sans date de prise de vue n'a pas d'année, et n'en reçoit pas")
    assert(FrontPage.years(of: [photo("/NAS/d.jpg", nil)], calendar: calendar).isEmpty,
           "que des photos sans date : aucune pastille, pas d'année 0")

    // The lead: memories win; otherwise the newest dated photo's folder; otherwise plain.
    let raclette = photo("/NAS/Photos/2026/12 Raclette chez Aoife/IMG_0964.JPG", day(2026, 12, 4))
    let forest = photo("/NAS/Photos/2026/11 Forêt/IMG_0901.JPG", day(2026, 11, 29))
    assert(FrontPage.lead(years: years, recent: [raclette]) == .memories,
           "un jour avec des souvenirs, la une est « Ce jour-là »")
    guard case .moment(let moment) = FrontPage.lead(years: [], recent: [raclette, forest]) else {
        fatalError("un jour sans souvenir, la une doit montrer le dernier moment")
    }
    assert(moment.cover == raclette, "la photo de une est la plus récente")
    assert(moment.path == "/NAS/Photos/2026/12 Raclette chez Aoife",
           "la une ouvre le dossier de la photo : \(moment.path)")
    assert(moment.name == "12 Raclette chez Aoife", "le titre de la grille garde le vrai nom")
    assert(moment.title == "Raclette chez Aoife", "la une dit le nom sans le préfixe de tri")

    let undated = photo("/NAS/Photos/Vrac/IMG_0001.JPG", nil)
    guard case .moment(let skipped) = FrontPage.lead(years: [], recent: [undated, forest]) else {
        fatalError("une photo sans date ne doit pas empêcher le dernier moment")
    }
    assert(skipped.cover == forest, "une photo sans date ne fait pas la une : sa place est inconnue")
    assert(FrontPage.lead(years: [], recent: []) == .plain,
           "ni souvenir ni photo récente : l'en-tête simple, rien d'inventé")
    assert(FrontPage.lead(years: [], recent: [undated]) == .plain,
           "rien de daté : l'en-tête simple")
    assert(FrontPage.lead(years: [], recent: [photo("/loose.jpg", day(2026, 12, 1))]) == .plain,
           "une photo sans dossier à ouvrir ne fait pas la une")

    // Sort prefixes.
    assert(FolderName.spoken("08 Bretagne") == "Bretagne", "« 08 » est un préfixe de tri")
    assert(FolderName.spoken("02 - Ski") == "Ski", "un préfixe suivi d'un tiret")
    assert(FolderName.spoken("3 mousquetaires") == "3 mousquetaires", "un seul chiffre fait partie du nom")
    assert(FolderName.spoken("2023 Noël") == "2023 Noël", "quatre chiffres sont une année : on la garde")
    assert(FolderName.spoken("12") == "12", "un nom qui n'est qu'un nombre reste entier")
    assert(FolderName.spoken("101 dalmatiens") == "101 dalmatiens", "trois chiffres font partie du nom")
    assert(FolderName.spoken("1er mai") == "1er mai", "« 1er » n'est pas un préfixe de tri")
    assert(FolderName.spoken("12 -") == "12 -", "rien après le préfixe : le nom reste entier")
    assert(FolderName.spoken("Anniversaires") == "Anniversaires", "un nom sans préfixe ne bouge pas")
    let grid = BrowserSource.folder(path: "/NAS/Photos/2023/12 Noël", title: "12 Noël")
    assert(grid.heading == "Noël" && grid.title == "12 Noël",
           "la grille dit « Noël » ; le vrai nom reste pour le fil d'Ariane")
    assert(BrowserSource.collection(id: 1, name: "01 Best of").heading == "01 Best of",
           "une collection garde le nom qu'on lui a donné dans Keo")

    // When.
    let now = day(2026, 12, 6, hour: 19)
    func when(_ date: Date) -> String {
        FrontPage.when(date, now: now, locale: french, calendar: calendar)
    }
    assert(when(day(2026, 12, 6, hour: 8)) == "Aujourd'hui", "le jour même : \(when(day(2026, 12, 6, hour: 8)))")
    assert(when(day(2026, 12, 5, hour: 23)) == "Hier", "la veille, même tard le soir")
    assert(when(day(2026, 12, 4)) == "Vendredi", "dans la semaine, le jour seul : \(when(day(2026, 12, 4)))")
    assert(when(day(2026, 11, 29)) == "Dimanche 29 novembre",
           "au-delà d'une semaine, la date : \(when(day(2026, 11, 29)))")
    assert(when(day(2025, 12, 31)) == "31 décembre 2025",
           "une autre année se dit avec l'année : \(when(day(2025, 12, 31)))")
    assert(when(day(2026, 11, 30)) == "Lundi", "six jours avant, c'est encore « lundi »")
    assert(when(day(2026, 11, 29)) != "Dimanche", "sept jours avant, « dimanche » serait aujourd'hui")

    // The chapôs and the colophon.
    assert(FrontPage.pinsLine(0) == nil && FrontPage.pinsLine(1) == "Le dossier que tu as épinglé."
           && FrontPage.pinsLine(4) == "Les quatre dossiers que tu as épinglés.",
           "le chapô des épinglés compte en lettres, et se tait sans épinglé")
    func latest(_ date: Date) -> String {
        FrontPage.latestLine(date, now: now, locale: french, calendar: calendar)
    }
    assert(latest(day(2026, 12, 5)) == "La plus récente a été prise hier.", latest(day(2026, 12, 5)))
    assert(latest(day(2026, 12, 4)) == "La plus récente a été prise vendredi.", latest(day(2026, 12, 4)))
    assert(latest(day(2026, 11, 29)) == "La plus récente a été prise le dimanche 29 novembre.",
           "une date prend son article — \(latest(day(2026, 11, 29)))")
    let library = [YearTally(year: 2009, photos: 12_000, videos: 0),
                   YearTally(year: 2026, photos: 6_960, videos: 312)]
    let colophon = FrontPage.colophon(library) ?? "rien"
    // The thousands separator is the locale's, as everywhere `Plural` counts.
    assert(colophon.hasPrefix("18") && colophon.hasSuffix(
               "960 photos et 312 vidéos, de 2009 à 2026. Toutes sont restées sur la Freebox."),
           "le colophon : les photos datées, les années qu'elles couvrent — \(colophon)")
    assert(FrontPage.colophon([YearTally(year: 2026, photos: 1, videos: 0)])
           == "1 photo, en 2026. Elle est restée sur la Freebox.", "une seule photo, une seule année")
    assert(FrontPage.colophon([]) == nil, "rien de daté : pas de colophon")

    print("ok — la une de l'accueil (années, dernier moment, préfixes, dates, chapôs, colophon)")
}

// The clock over the front page: light while the photograph is under it, the system's after.
func checkStatusBarOnPhoto() {
    let moment = FrontPage.Moment(cover: onDay("2026-11-29", "IMG_0001.JPG"), path: "/NAS/Photos/11 Forêt",
                                  name: "11 Forêt", title: "Forêt")
    for lead in [FrontPage.Lead.memories, .moment(moment)] {
        assert(FrontPage.statusBarOnPhoto(lead, photoHeight: 547, statusBar: 62, scrolled: 0),
               "en haut de page, l'heure est posée sur la photo : \(lead)")
        assert(FrontPage.statusBarOnPhoto(lead, photoHeight: 547, statusBar: 62, scrolled: 484),
               "à un point du bas de la photo, l'heure est encore dessus")
        assert(!FrontPage.statusBarOnPhoto(lead, photoHeight: 547, statusBar: 62, scrolled: 485),
               "la photo est passée sous la barre : la page reprend la main")
    }
    assert(!FrontPage.statusBarOnPhoto(.plain, photoHeight: 547, statusBar: 62, scrolled: 0),
           "sans photo, l'heure suit l'apparence")
    assert(!FrontPage.statusBarOnPhoto(.memories, photoHeight: 0, statusBar: 62, scrolled: 0),
           "photo pas encore mesurée : rien n'est encore dessous")
    print("ok — l'heure claire sur la photo de la une")
}

// The year chips' contour, as the carousel turns.
func checkYearTurn() {
    // The years already shown keep a full contour, the one on screen fills, the rest have none.
    let turns = (0..<4).map { FrontPage.turn(of: $0, shown: 2) }
    assert(turns == [.seen, .seen, .current, .ahead],
           "la pastille en cours se remplit, les précédentes restent cerclées : \(turns)")
    assert(FrontPage.turn(of: 0, shown: 0) == .current && FrontPage.turn(of: 1, shown: 0) == .ahead,
           "au premier tour, aucune année n'est encore vue")
}
