import Foundation

/// « Ton année » : chaque phrase n'existe qu'au-dessus de son seuil, et la requête ne lit que
/// la date de prise de vue, sur le vrai SQLite.
func checkYearStory() async throws {
    let paris = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, year: Int = 2025) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    func photo(_ folder: String, _ name: String, _ date: Date, place: PlaceTag? = nil,
               video: Bool = false) -> Item {
        var item = Item(path: "/Photos/\(folder)/\(name)", name: name, isDirectory: false, size: 1,
                        modified: nil, mimeType: video ? "video/quicktime" : nil, captureDate: date)
        item.place = place
        return item
    }
    let larmor = PlaceTag.at(latitude: 47.7051, longitude: -3.3812)
    let lisbonne = PlaceTag.at(latitude: 38.7139, longitude: -9.1394)

    // Une année : un fond de deux photos par mois, la Bretagne en août (60 photos sur trois
    // jours, toutes à Larmor), Lisbonne en octobre (30 photos, dont 20 dans « Lisbonne »),
    // et un Noël de 24 photos et une vidéo le même jour.
    var items: [Item] = []
    for month in 1...12 {
        items.append(photo("2025/Vrac", "fond-\(month)-a.jpg", at(month, 3, 10)))
        items.append(photo("2025/Vrac", "fond-\(month)-b.jpg", at(month, 9, 16)))
    }
    for index in 0..<60 {
        items.append(photo("2025/08 Bretagne", "bzh-\(index).jpg", at(8, 10 + index % 3, 15, index % 50),
                           place: larmor))
    }
    for index in 0..<20 {
        items.append(photo("2025/10 Lisbonne", "lx-\(index).jpg", at(10, 4 + index % 5, 11), place: lisbonne))
    }
    for index in 0..<10 {
        items.append(photo("2025/Vrac", "lx-vrac-\(index).jpg", at(10, 6, 18, index)))
    }
    for index in 0..<24 {
        items.append(photo("2025/12 Noël", "noel-\(index).jpg", at(12, 24, 19, index * 2)))
    }
    items.append(photo("2025/12 Noël", "noel.mov", at(12, 24, 21), video: true))

    var towns: [Item.ID: String] = [:]
    for item in items where item.place == larmor { towns[item.id] = "Larmor-Plage" }
    for item in items where item.place == lisbonne { towns[item.id] = "Lisbonne" }
    let favourite = items.first { $0.name == "lx-3.jpg" }!
    let years = [YearTally(year: 2024, photos: 80, videos: 0), YearTally(year: 2025, photos: 138, videos: 1)]
    let afterwards = at(3, 1, year: 2026)

    let story = YearStory.compose(items, year: 2025, favourites: [favourite.id], towns: towns,
                                  years: years, complete: true, today: afterwards,
                                  calendar: calendar, locale: french)!

    // --- les chiffres --------------------------------------------------------------------
    assert(story.photos == 138 && story.videos == 1, "\(story.photos)/\(story.videos)")
    assert(story.headline == "138 photos et une vidéo sur 33 jours.",
           "jours distincts, et « une » vidéo — \(story.headline)")
    assert(story.figures.map(\.label) == ["photos", "vidéo", "jours photographiés", "favori"],
           "\(story.figures.map(\.label))")
    assert(!story.ongoing && story.last.label == "La dernière", "une année finie n'a pas de « pour l'instant »")

    // --- les mois forts ------------------------------------------------------------------
    assert(story.months.map(\.title) == ["Août", "Octobre", "Décembre"],
           "les mois qui tiennent une fois et demie leur part, dans l'ordre de l'année — \(story.months.map(\.title))")
    let august = story.months[0].sentence
    assert(august == "62 photos sur cinq jours, presque toutes dans « Bretagne ». Presque toutes à Larmor-Plage.",
           "quatre sur cinq : « presque toutes », jamais « toutes » — \(august)")
    let october = story.months[1].sentence
    assert(october == "32 photos sur sept jours, dont 20 dans « Lisbonne ».",
           "à la moitié, le compte exact ; la ville à moins de quatre sur cinq se tait — \(october)")
    let december = story.months[2].sentence
    assert(december == "26 photos et une vidéo sur trois jours, presque toutes dans « Noël ».",
           "la vidéo compte dans la part du dossier — \(december)")
    assert(story.months[1].cover.id == favourite.id, "un favori fait la couverture de son mois")
    assert(story.cover?.id == favourite.id, "et celle de l'année")

    // --- le jour le plus photographié ----------------------------------------------------
    assert(story.busiest?.title == "Mercredi 24 décembre",
           "le jour qui tient le plus de photos, sans ex aequo — \(story.busiest?.title ?? "aucun")")
    assert(story.busiest?.sentence == "24 photos et une vidéo, entre 19 h et 21 h, toutes dans « Noël ».",
           "\(story.busiest?.sentence ?? "")")

    // --- les dossiers et les lieux -------------------------------------------------------
    assert(story.folders.map(\.name) == ["Bretagne", "Noël", "Lisbonne"],
           "les dossiers qui racontent, sans préfixe, jamais « Vrac » — \(story.folders.map(\.name))")
    assert(story.folders[0].detail == "Du 10 au 12 août 2025 · 60 photos", story.folders[0].detail)
    assert(story.places?.towns == "Larmor-Plage et Lisbonne.", "\(story.places?.towns ?? "aucun lieu")")
    assert(story.places?.basis == "D'après les 80 photos situées, sur 138.", "\(story.places?.basis ?? "")")
    let spots = YearStory.spots(of: story, in: items)
    assert(spots.count == 2, "deux questions au géocodeur, pas une par photo — \(spots.count)")
    let unnamed = YearStory.compose(items, year: 2025, years: years, complete: true, today: afterwards,
                                    calendar: calendar, locale: french)!
    assert(unnamed.places == nil && !unnamed.months[0].sentence.contains("Larmor"),
           "sans nom de lieu, aucune ville : pas de coordonnées, pas de pays deviné")

    // --- la première, la dernière --------------------------------------------------------
    assert(story.first.when == "Vendredi 3 janvier, 10 h", story.first.when)
    assert(story.last.when == "Mercredi 24 décembre, 21 h", story.last.when)
    assert(YearStory.dayTitle(at(1, 1), calendar, french) == "Mercredi 1er janvier", "le 1er, pas le 1")

    // --- les remarques : seulement sur un index complet ----------------------------------
    assert(story.remarks == ["C'est l'année la plus photographiée de ta bibliothèque.",
                             "Des photos chaque mois de l'année.", "Tu en as mis une en favori."],
           "\(story.remarks)")
    let partial = YearStory.compose(items, year: 2025, favourites: [favourite.id], years: years,
                                    complete: false, today: afterwards, calendar: calendar, locale: french)!
    assert(partial.remarks == ["Tu en as mis une en favori."],
           "un dossier jamais lu n'est pas un mois calme : rien ne se compare sur un index partiel")
    let bigger = [YearTally(year: 2023, photos: 900, videos: 0), YearTally(year: 2024, photos: 90, videos: 0),
                  YearTally(year: 2025, photos: 138, videos: 1)]
    let versus = YearStory.compose(items, year: 2025, years: bigger, complete: true, today: afterwards,
                                   calendar: calendar, locale: french)!
    assert(versus.remarks.first == "Plus qu'en 2024 : 139 contre 90.", "\(versus.remarks)")
    let close = [YearTally(year: 2023, photos: 900, videos: 0), YearTally(year: 2024, photos: 130, videos: 0)]
    let even = YearStory.compose(items, year: 2025, years: close, complete: true, today: afterwards,
                                 calendar: calendar, locale: french)!
    assert(!even.remarks.contains { $0.contains("2024") }, "à moins d'un cinquième d'écart, on se tait — \(even.remarks)")

    // --- l'année en cours ----------------------------------------------------------------
    let running = YearStory.compose(items.filter { $0.captureDate! < at(9, 1) }, year: 2025,
                                    years: years, complete: true, today: at(8, 20),
                                    calendar: calendar, locale: french)!
    assert(running.ongoing && running.headline.hasSuffix(" jours, jusqu'ici.") && running.last.label == "La dernière, pour l'instant",
           "\(running.headline) / \(running.last.label)")
    assert(running.months.map(\.title) == ["Août"],
           "la part d'un mois se calcule sur les mois écoulés — \(running.months.map(\.title))")
    assert(running.remarks.contains("Des photos chaque mois, jusqu'ici."), "\(running.remarks)")

    // --- les seuils ----------------------------------------------------------------------
    assert(YearStory.compose(Array(items.prefix(19)), year: 2025, calendar: calendar) == nil,
           "moins de vingt photos : pas de récit")
    let flat = (1...12).flatMap { month in (0..<3).map { photo("2025/Vrac", "p-\(month)-\($0).jpg", at(month, 5 + $0)) } }
    let quiet = YearStory.compose(flat, year: 2025, complete: true, today: afterwards, calendar: calendar, locale: french)!
    assert(quiet.months.isEmpty && quiet.busiest == nil && quiet.folders.isEmpty && quiet.places == nil,
           "une année égale n'a ni mois fort, ni jour record, ni dossier, ni lieu inventés")
    var tie = flat
    for index in 0..<10 {
        tie.append(photo("2025/Vrac", "a-\(index).jpg", at(6, 1, 10)))
        tie.append(photo("2025/Vrac", "b-\(index).jpg", at(6, 2, 10)))
    }
    let tied = YearStory.compose(tie, year: 2025, calendar: calendar, locale: french)!
    assert(tied.busiest == nil, "deux jours ex aequo : aucun n'est « le plus photographié »")
    assert(YearStory.share(4, of: 5) == .nearly && YearStory.share(3, of: 5) == .half
           && YearStory.share(2, of: 5) == .less && YearStory.share(5, of: 5) == .all, "les quantificateurs")

    // --- le choix de l'année -------------------------------------------------------------
    let tallies = [YearTally(year: 2023, photos: 5, videos: 0), YearTally(year: 2024, photos: 300, videos: 0),
                   YearTally(year: 2026, photos: 40, videos: 0)]
    assert(YearStory.years(tallies) == [2026, 2024], "trop mince, 2023 n'a pas de récit")
    assert(YearStory.defaultYear(tallies, today: calendar.date(from: DateComponents(year: 2026, month: 12, day: 17))!,
                                 calendar: calendar) == 2026, "en décembre, l'année qui finit")
    assert(YearStory.defaultYear(tallies, today: calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!,
                                 calendar: calendar) == 2024, "le reste de l'année, la dernière finie")

    // --- la requête, sur le vrai SQLite --------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-annee-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    func file(_ name: String, modified: Date? = nil, mime: String? = nil, place: PlaceTag? = nil) -> Item {
        var item = Item(path: "/Photos/\(name)", name: name, isDirectory: false, size: 1_000,
                        modified: modified, mimeType: mime)
        item.place = place
        return item
    }
    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()
    try await store.commit([
        (file("reveillon.jpg"), local(2024, 12, 31, 23, 30)),
        (file("minuit.jpg", place: larmor), local(2025, 1, 1, 0, 30)),
        (file("ete.mov", mime: "video/quicktime"), local(2025, 7, 14)),
        (file("aout.jpg", place: .nowhere), local(2025, 8, 10)),
        (file("ecartee.jpg"), local(2025, 8, 11)),
        // Copiée sur le NAS en 2025, prise en 2019 : elle est de 2019.
        (file("copie.jpg", modified: local(2025, 6, 1)), local(2019, 6, 1)),
        // Sans date de prise de vue, copiée en 2025 : d'aucune année.
        (file("sansdate.jpg", modified: local(2025, 6, 1)), nil),
        (file("fin.jpg"), local(2025, 12, 31, 23, 59)),
        (file("an2026.jpg"), local(2026, 1, 1, 0, 1)),
    ], in: "/Photos", generation: generation)
    try await store.setFavourite([file("aout.jpg")], true)
    _ = try await store.discard([file("ecartee.jpg")])

    let year = try await store.yearMedia(2025)
    let found = year.items.map(\.name)
    assert(found == ["minuit.jpg", "ete.mov", "aout.jpg", "fin.jpg"],
           "l'année du calendrier local, par date de prise, sans la pile ni la date de copie — \(found)")
    assert(year.favourites == ["/Photos/aout.jpg"], "\(year.favourites)")
    assert(year.items[0].place == larmor && year.items[2].place == .nowhere && year.items[1].place == nil,
           "la position telle que l'index la sait : située, nulle part, ou jamais regardée")
    assert(year.items[1].kind == .video, "la vidéo reste une vidéo")
    print("ok — ton année : mois forts, jour record, dossiers, lieux, première et dernière, "
          + "remarques seulement sur un index complet, et la requête par date de prise")
}
