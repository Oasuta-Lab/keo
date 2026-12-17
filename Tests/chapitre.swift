import Foundation

/// The opening sentences: each clause stands only when it is true of the photos it speaks of.
func checkChapter() {
    let paris = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    func at(_ hour: Int, _ minute: Int, day: Int = 16) -> Date {
        calendar.date(from: DateComponents(year: 2023, month: 12, day: day, hour: hour, minute: minute))!
    }
    func photo(_ folder: String, _ name: String, _ date: Date?) -> Item {
        Item(path: "/Disque dur/Photos/\(folder)/\(name)", name: name, isDirectory: false,
             size: 1, modified: nil, mimeType: nil, captureDate: date)
    }

    // --- les heures -----------------------------------------------------------------------
    assert(Chapter.hours([at(17, 12), at(18, 40)], calendar: calendar) == "entre 17 h et 19 h",
           "la plage contient chaque photo — \(Chapter.hours([at(17, 12), at(18, 40)], calendar: calendar) ?? "rien")")
    assert(Chapter.hours([at(17, 5), at(17, 40)], calendar: calendar) == "entre 17 h et 18 h",
           "dans la même heure, une heure entière plutôt qu'un « vers » approximatif")
    assert(Chapter.hours([at(17, 0), at(19, 0)], calendar: calendar) == "entre 17 h et 19 h",
           "19 h pile n'ajoute pas une heure")
    assert(Chapter.hours([at(17, 12)], calendar: calendar) == "à 17 h 12",
           "une seule photo : son heure exacte")
    assert(Chapter.hours([at(11, 10), at(11, 50)], calendar: calendar) == "entre 11 h et midi",
           "midi et minuit se disent en mots")
    assert(Chapter.hours([at(22, 30), at(23, 10)], calendar: calendar) == "entre 22 h et minuit",
           "la plage qui finit à 24 h finit à minuit")
    assert(Chapter.hours([at(9, 0), at(19, 30)], calendar: calendar) == "du matin au soir",
           "au-delà de quatre heures, les moments plutôt qu'un horaire")
    assert(Chapter.hours([at(14, 30), at(20, 10)], calendar: calendar) == "de l'après-midi au soir",
           "les contractions : de l', au")
    assert(Chapter.hours([at(6, 0), at(11, 30)], calendar: calendar) == "le matin",
           "une longue matinée reste « le matin »")
    assert(Chapter.hours([], calendar: calendar) == nil, "sans date, aucune heure")

    assert(Chapter.Moment(hour: 12) == .noon && Chapter.Moment(hour: 14) == .afternoon
           && Chapter.Moment(hour: 4) == .night && Chapter.Moment(hour: 23) == .evening,
           "midi a son moment, 23 h est encore le soir")

    // --- les nombres ----------------------------------------------------------------------
    assert(Chapter.media(photos: 10, videos: 1) == "dix photos et une vidéo",
           "en lettres jusqu'à douze, et « une » au féminin — \(Chapter.media(photos: 10, videos: 1))")
    assert(Chapter.media(photos: 1, videos: 0) == "une photo", "une, pas un")
    assert(Chapter.media(photos: 48, videos: 0) == "48 photos", "au-delà de douze, des chiffres")
    assert(Chapter.media(photos: 0, videos: 2) == "deux vidéos", "silencieux sur ce qui manque")

    // --- le dossier -----------------------------------------------------------------------
    let noel = (0..<6).map { photo("2023/12 Noël", "IMG_\($0).jpg", at(17, 10 + $0)) }
    let vrac = (0..<4).map { photo("2023/Vrac", "IMG_\($0 + 10).jpg", at(18, $0)) }
    assert(Chapter.folder(of: noel + vrac) == "Noël",
           "le dossier qui tient plus de la moitié, sans son préfixe de tri")
    assert(Chapter.folder(of: Array(noel.prefix(3)) + vrac) == nil,
           "un dossier minoritaire ne nomme pas la journée")
    assert(Chapter.folder(of: vrac) == nil, "un nom de rangement ne raconte rien")
    let months = (0..<3).map { photo("2023-12", "IMG_\($0).jpg", at(17, $0)) }
    assert(Chapter.folder(of: months) == nil, "« 2023-12 » n'est pas un souvenir")

    // --- le lieu --------------------------------------------------------------------------
    assert(Chapter.town(of: "Montmartre, Paris") == "Paris", "la ville, pas le quartier")
    assert(Chapter.town(of: "Rome, Italie") == "Rome", "la ville, sans le pays")
    assert(Chapter.town(of: "Italie") == nil, "un pays seul : la préposition serait devinée")
    assert(Chapter.at("Larmor-Plage") == "à Larmor-Plage" && Chapter.at("Le Havre") == "au Havre"
           && Chapter.at("Les Sables-d'Olonne") == "aux Sables-d'Olonne"
           && Chapter.at("La Rochelle") == "à La Rochelle",
           "à, au, aux, et « à La » qui ne se contracte pas")
    let all = noel + vrac
    var towns: [Item.ID: String] = [:]
    for item in all.prefix(5) { towns[item.id] = "Strasbourg" }
    assert(Chapter.town(of: all, towns: towns) == "Strasbourg", "la moitié pile suffit")
    towns[all[0].id] = nil
    assert(Chapter.town(of: all, towns: towns) == nil,
           "une photo sans lieu compte contre, jamais pour")

    let near: [Item.ID: PlaceTag] = [
        "a": .at(latitude: 47.7051, longitude: -3.3812), "b": .at(latitude: 47.7055, longitude: -3.3830),
        "c": .at(latitude: 47.7060, longitude: -3.3801), "d": .at(latitude: 48.8566, longitude: 2.3522),
        "e": .nowhere,
    ]
    let gathered = Chapter.gathering(near, among: 6)
    assert(gathered?.members == ["a", "b", "c"],
           "trois photos à quelques mètres sur six : la moitié, on nomme ce coin-là")
    assert(Chapter.gathering(near, among: 7) == nil, "trois sur sept : pas de lieu")
    assert(Chapter.gathering([:], among: 3) == nil, "sans position, rien")

    // --- la phrase ------------------------------------------------------------------------
    var everywhere: [Item.ID: String] = [:]
    for item in all { everywhere[item.id] = "Strasbourg" }
    let told = Chapter.opening(all, towns: everywhere, calendar: calendar, locale: french)
    assert(told == "Un samedi de décembre, à Strasbourg. « Noël » : dix photos, entre 17 h et 19 h.",
           "le jour, le lieu, le dossier, le nombre et la plage — \(told ?? "rien")")
    let bare = Chapter.opening(vrac, calendar: calendar, locale: french)
    assert(bare == "Un samedi de décembre. Quatre photos, entre 18 h et 19 h.",
           "sans lieu ni dossier, la phrase ne garde que ce qu'elle sait — \(bare ?? "rien")")
    let partial = Chapter.opening(vrac + [photo("2023/Vrac", "sans-date.jpg", nil)],
                                  calendar: calendar, locale: french)
    assert(partial == "Un samedi de décembre. Cinq photos.",
           "pas de plage horaire si une photo n'a pas d'heure — \(partial ?? "rien")")
    assert(Chapter.opening([photo("x", "a.jpg", nil)], calendar: calendar) == nil,
           "rien de daté, rien à raconter")
    assert(HumanDate.story(at(17, 0), year: false, locale: french, calendar: calendar)
           == "Un samedi de décembre", "le jour raconté, sans l'année que la page montre en grand")

    // --- la grille : l'étendue ------------------------------------------------------------
    func on(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    func span(_ a: Date, _ b: Date) -> String {
        Chapter.span(from: a, to: b, calendar: calendar, locale: french)
    }
    assert(span(on(2025, 8, 10), on(2025, 8, 10, 20)) == "Le 10 août 2025", span(on(2025, 8, 10), on(2025, 8, 10)))
    assert(span(on(2025, 8, 10), on(2025, 8, 12)) == "Du 10 au 12 août 2025", span(on(2025, 8, 10), on(2025, 8, 12)))
    assert(span(on(2025, 8, 1), on(2025, 8, 3)) == "Du 1er au 3 août 2025", "le premier du mois s'écrit 1er")
    assert(span(on(2025, 7, 28), on(2025, 8, 3)) == "Du 28 juillet au 3 août 2025",
           span(on(2025, 7, 28), on(2025, 8, 3)))
    assert(span(on(2024, 12, 28), on(2025, 1, 3)) == "Du 28 décembre 2024 au 3 janvier 2025",
           span(on(2024, 12, 28), on(2025, 1, 3)))
    assert(span(on(2025, 4, 2), on(2025, 6, 30)) == "D'avril à juin 2025",
           "au-delà de deux mois, les mois, avec l'élision — \(span(on(2025, 4, 2), on(2025, 6, 30)))")
    assert(span(on(2019, 7, 2), on(2021, 3, 30)) == "De juillet 2019 à mars 2021",
           span(on(2019, 7, 2), on(2021, 3, 30)))
    assert(span(on(2009, 7, 2), on(2021, 3, 30)) == "De 2009 à 2021", "au-delà de deux ans, les années")

    // --- la grille : le chapô --------------------------------------------------------------
    let holiday = (0..<48).map { n in
        photo("2025/08 Bretagne", "IMG_\(n).jpg", on(2025, 8, 10 + n % 3, n < 45 ? 15 : 10))
    }
    let summary = Chapter.summary(holiday, calendar: calendar, locale: french)
    assert(summary == "Du 10 au 12 août 2025. 48 photos, presque toutes l'après-midi.",
           "quatre sur cinq suffisent pour « presque toutes » — \(summary ?? "rien")")
    let three = Array(holiday.prefix(3))
    let few = Chapter.summary(three, calendar: calendar, locale: french)
    assert(few == "Du 10 au 12 août 2025. Trois photos.",
           "sous six photos, pas de « toutes l'après-midi » — \(few ?? "rien")")
    let evening = (0..<6).map { photo("x", "s\($0).jpg", on(2025, 8, 10, 20)) }
    assert(Chapter.summary(evening, calendar: calendar, locale: french)
           == "Le 10 août 2025. Six photos, toutes le soir.", "toutes, quand c'est toutes")
    let undatedToo = Chapter.summary(three + [photo("x", "n.jpg", nil)], calendar: calendar, locale: french)
    assert(undatedToo == "Quatre photos.", "une photo sans date : pas d'étendue — \(undatedToo ?? "rien")")
    assert(Chapter.summary([], calendar: calendar) == nil, "rien à résumer")

    // --- Ce jour-là : les moments ---------------------------------------------------------
    let day = [photo("x", "a.jpg", at(9, 0)), photo("x", "b.jpg", at(10, 30)),
               photo("x", "c.jpg", at(16, 0)), photo("x", "d.jpg", at(17, 30)),
               photo("x", "e.jpg", at(19, 0)), photo("x", "f.jpg", nil)]
    let moments = Chapter.momentSections(day, calendar: calendar)
    assert(moments.map(\.title) == ["Le matin", "L'après-midi", "Le soir", "Sans heure"],
           "la journée dans l'ordre vécu, et ce qui n'a pas d'heure à la fin — \(moments.map(\.title))")
    assert(moments.map(\.startIndex) == [0, 2, 4, 5] && moments.map(\.items.count) == [2, 2, 1, 1],
           "chaque moment sait où il commence dans la grille")
    assert(moments.last?.id == MediaGrouping.undatedID && Set(moments.map(\.id)).count == 4,
           "des identifiants distincts, pour le défilement")

    print("ok — chapitres : heures, nombres, dossier, lieu, phrase d'ouverture, chapô des grilles et moments")
}
