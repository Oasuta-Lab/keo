import Foundation

// The « Ce jour-là » screen: every year of the day, oldest first, each read from the morning
// on. On the real SQLite, since the screen asks the index for the whole day.
func checkMemoryDay() async throws {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-annees-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    /// In the machine's time zone, the way `strftime(…, 'localtime')` will read it back.
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day,
                                                  hour: hour, minute: minute))!
    }
    func media(_ name: String, modified: Date? = nil) -> Item {
        Item(path: "/Photos/\(name)", name: name, isDirectory: false, size: 1_000,
             modified: modified, mimeType: nil)
    }

    // A busy recent day — more than the Home card holds — and an old one whose names run
    // against the clock, so an order by name or by arrival cannot pass for the right one.
    var files: [(Item, Date?)] = (0..<(IndexStore.cardLimit + 5)).map { index in
        (media(String(format: "IMG_%04d.jpg", 9_000 - index)),
         date(2024, 12, 6, 8 + index / 60, index % 60))
    }
    files += [
        (media("a-soir.jpg"), date(2015, 12, 6, 21)),
        // Copied before dawn, taken after dinner: the copy time says nothing about the day.
        (media("b-diner.jpg", modified: date(2015, 12, 6, 5)), date(2015, 12, 6, 20)),
        (media("y-midi.jpg"), date(2015, 12, 6, 12)),
        (media("z-matin.jpg"), date(2015, 12, 6, 7)),
        (media("rafale-2.jpg"), date(2019, 12, 6, 10, 30)),
        (media("rafale-1.jpg"), date(2019, 12, 6, 10, 30)),
        // Copied on 6 December, taken who knows when: no year for it here.
        (media("copie.jpg", modified: date(2020, 12, 6, 9)), nil),
        (media("veille.jpg"), date(2019, 12, 5, 23, 59)),
    ]
    let store = IndexStore(directory: home)
    let generation = try await store.beginGeneration()
    try await store.commit(files, in: "/Photos", generation: generation)

    let today = date(2026, 12, 6, 15)
    let day = MonthDay(month: 12, day: 6)!

    // The card's cap keeps the newest photos: the screen must not inherit it.
    let card = DayPages(try await store.memories(on: day, before: today))
    assert(card.years == [2024],
           "la carte de l'accueil s'arrête à \(IndexStore.cardLimit) photos — \(card.years)")
    let pages = DayPages(try await store.memories(on: day, before: today, limit: .max))
    assert(pages.years == [2015, 2019, 2024],
           "l'écran a toutes les années du jour, de la plus ancienne à la plus récente — "
           + "\(pages.years)")

    let old = pages.items(in: 2015).map(\.name)
    assert(old == ["z-matin.jpg", "y-midi.jpg", "b-diner.jpg", "a-soir.jpg"],
           "une année se lit du matin au soir, sur la seule date de prise de vue — \(old)")
    let burst = pages.items(in: 2019).map(\.name)
    assert(burst == ["rafale-1.jpg", "rafale-2.jpg"],
           "deux photos de la même minute se suivent par leur nom, et la veille n'y est pas — "
           + "\(burst)")
    let busy = pages.items(in: 2024)
    assert(busy.count == IndexStore.cardLimit + 5
           && zip(busy, busy.dropFirst()).allSatisfy { $0.captureDate! <= $1.captureDate! },
           "la journée chargée est entière et dans l'ordre — \(busy.count) photos")
    assert(pages.items(in: 2020).isEmpty,
           "une photo copiée ce jour-là mais sans date de prise de vue ne crée pas d'année")

    // Going from one year to the next.
    assert(pages.year(after: 2015) == 2019 && pages.year(after: 2019) == 2024
           && pages.year(after: 2024) == nil,
           "l'année suivante, puis rien après la plus récente")
    assert(pages.year(before: 2024) == 2019 && pages.year(before: 2015) == nil,
           "l'année précédente, puis rien avant la plus ancienne")
    assert(pages.year(after: 2016) == 2019 && pages.year(before: 2016) == 2015,
           "depuis une année absente, on repart de ses voisines")
    assert(pages.landing(on: 2019) == 2019 && pages.landing(on: 2021) == 2019
           && pages.landing(on: 2017) == 2015 && pages.landing(on: 2030) == 2024,
           "une année disparue de l'index mène à la plus proche, la plus ancienne à égalité")
    assert(DayPages([]).landing(on: 2019) == nil && DayPages([]).isEmpty,
           "un jour vide n'a aucune année où atterrir")

    // The title follows the year, and says the day when it was chosen.
    let todays = MemoryDay(day: day, chosen: false, year: 2019)
    let christmas = MemoryDay(day: MonthDay(month: 12, day: 25)!, chosen: true, year: 2019)
    assert(todays.title(2015) == "Ce jour-là en 2015" && christmas.title(2015) == "25 décembre 2015",
           "\(todays.title(2015)), \(christmas.title(2015))")
    assert(todays.heading == "Ce jour-là" && christmas.heading == "25 décembre",
           "la barre dit le jour sans répéter l'année que la page affiche en grand : "
           + "\(todays.heading), \(christmas.heading)")

    // Under the year: that year's weekday, how long ago, and how many.
    var paris = Calendar(identifier: .gregorian)
    paris.timeZone = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    let saturday = paris.date(from: DateComponents(year: 2023, month: 12, day: 16, hour: 10))!
    let now = paris.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9))!
    let line = HumanDate.dayLine(saturday, count: 4, now: now, locale: french, calendar: paris)
    assert(line == "Samedi 16 décembre · il y a trois ans · 4 éléments", line)
    let lastYear = paris.date(from: DateComponents(year: 2025, month: 12, day: 16, hour: 10))!
    let single = HumanDate.dayLine(lastYear, count: 1, now: now, locale: french, calendar: paris)
    assert(single == "Mardi 16 décembre · l'année dernière · 1 élément", single)

    let source = BrowserSource.memories(todays)
    assert(source.title == "Ce jour-là en 2019"
           && source.id != BrowserSource.memories(christmas).id,
           "l'écran porte le titre de son année, et deux jours ne se confondent pas")

    print("ok — ce jour-là, année par année : toutes les années, du matin au soir, "
        + "suivante et précédente, titre qui suit l'année")
}
