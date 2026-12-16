import Foundation

/// The viewer's cartel: the day before the file name, the hour said the French way, a place
/// only when it has a name, and a copy date never told as a shooting day.
func checkCartel() {
    let paris = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour,
                                           minute: minute))!
    }
    let taken = MediaDate(capture: date(2025, 8, 11, 16, 42), modification: nil)

    let full = Cartel(date: taken, place: "Larmor-Plage", ago: "l'année dernière",
                      locale: french, timeZone: paris)
    assert(full.day == "Lundi 11 août 2025", "le jour en entier, en tête — \(full.day)")
    assert(full.moment == "16 h 42 · Larmor-Plage",
           "l'heure à la française, puis le lieu — \(full.moment ?? "rien")")
    assert(full.detail == "16 h 42 · Larmor-Plage · l'année dernière",
           "le temps écoulé ferme la ligne — \(full.detail ?? "rien")")
    assert(full.spoken == "Lundi 11 août 2025, 16 h 42, Larmor-Plage, l'année dernière",
           "VoiceOver lit le cartel d'un trait, dans l'ordre affiché — \(full.spoken)")

    let morning = Cartel(date: MediaDate(capture: date(2025, 8, 11, 9, 5), modification: nil),
                         place: nil, ago: nil, locale: french, timeZone: paris)
    assert(morning.moment == "9 h 05" && morning.detail == "9 h 05",
           "sans lieu ni écart, l'heure seule, minutes sur deux chiffres — \(morning.detail ?? "rien")")

    let copied = Cartel(date: MediaDate(capture: nil, modification: date(2021, 12, 16, 15, 20)),
                        place: "Paris", ago: "il y a cinq ans", locale: french, timeZone: paris)
    assert(copied.day == "Modifié le 16 décembre 2021",
           "une date de copie est dite sous son nom, sans jour de la semaine — \(copied.day)")
    assert(copied.ago == nil && copied.detail == "15 h 20 · Paris",
           "jamais d'« il y a » sous une date de copie — \(copied.detail ?? "rien")")

    let undated = Cartel(date: nil, place: nil, ago: nil, locale: french, timeZone: paris)
    assert(undated.day == "Date de prise de vue inconnue" && undated.detail == nil,
           "sans date, le cartel le dit au lieu de montrer un nom de fichier")
    let placed = Cartel(date: nil, place: "Lorient", ago: nil, locale: french, timeZone: paris)
    assert(placed.detail == "Lorient", "le lieu reste dit même sans date")

    print("ok — cartel de la visionneuse : jour, heure, lieu, écart, date de copie, VoiceOver")
}
