import Foundation

/// « il y a N ans » under the date in the viewer: the arithmetic that goes wrong at the edges
/// (an anniversary in the morning, 29 February, New Year's Eve), and the rule that a copy date
/// never says how long ago a photo was taken.
func checkElapsed() {
    var paris = Calendar(identifier: .gregorian)
    paris.timeZone = TimeZone(identifier: "Europe/Paris")!
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    func ago(_ taken: Date, _ now: Date) -> String? {
        MediaDate(capture: taken, modification: nil)!.ago(now: now, calendar: paris)
    }
    let now = date(2026, 12, 16, 9)

    let may = ago(date(2024, 5, 11, 12), now)
    assert(may == "il y a 2 ans", "11 mai 2024 vu le 16 décembre 2026 — \(String(describing: may))")
    let eight = ago(date(2018, 12, 16, 18), now)
    assert(eight == "il y a 8 ans",
           "le jour anniversaire dit déjà le nouveau chiffre, même avant l'heure — "
           + "\(String(describing: eight))")
    let eve = ago(date(2018, 12, 17, 8), now)
    assert(eve == "il y a 7 ans", "la veille de l'anniversaire, pas encore — \(String(describing: eve))")
    let one = ago(date(2025, 12, 1), now)
    assert(one == "il y a 1 an", "« 1 an », au singulier — \(String(describing: one))")

    // Whole years since the anniversary, not a difference of calendar years.
    let newYear = ago(date(2025, 12, 30), date(2026, 1, 2))
    assert(newYear == nil,
           "une photo du 30 décembre vue le 2 janvier a trois jours, pas un an — "
           + "\(String(describing: newYear))")
    let leap = ago(date(2024, 2, 29), date(2025, 3, 1))
    assert(leap == "il y a 1 an", "le 29 février a son anniversaire le 1er mars — \(String(describing: leap))")

    // Under a year: whole months, « mois » invariable.
    let three = ago(date(2026, 9, 10), now)
    assert(three == "il y a 3 mois", "\(String(describing: three))")
    let single = ago(date(2026, 11, 16), now)
    assert(single == "il y a 1 mois", "\(String(describing: single))")
    let eleven = ago(date(2025, 12, 17), now)
    assert(eleven == "il y a 11 mois", "la veille du premier anniversaire — \(String(describing: eleven))")

    // Under a month, or ahead of the clock: nothing.
    assert(ago(date(2026, 11, 17), now) == nil, "moins d'un mois : la date suffit")
    assert(ago(date(2026, 12, 16, 8), now) == nil, "une photo de ce matin")
    assert(ago(date(2027, 3, 1), now) == nil, "une date en avance sur l'horloge ne dit rien")

    // Only a capture date says how long ago.
    let copied = MediaDate(capture: nil, modification: date(2016, 5, 1))!
    assert(copied.ago(now: now, calendar: paris) == nil,
           "une date de modification est celle de la copie : jamais « il y a 10 ans »")

    print("ok — il y a N ans : anniversaire, 29 février, bascule d'année, mois, date de copie")
}
