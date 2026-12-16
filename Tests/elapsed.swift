import Foundation

/// « il y a N ans » under the date in the viewer: the words of « Ce jour-là », counted the same
/// way, at the edges where it goes wrong (New Year's Eve, a date ahead of the clock), and the
/// rule that a copy date never says how long ago a photo was taken.
func checkElapsed() {
    var paris = Calendar(identifier: .gregorian)
    paris.timeZone = TimeZone(identifier: "Europe/Paris")!
    let french = Locale(identifier: "fr_FR")
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour,
                                        minute: minute))!
    }
    func ago(_ taken: Date, _ now: Date) -> String? {
        MediaDate(capture: taken, modification: nil)!.ago(now: now, calendar: paris, locale: french)
    }
    let now = date(2026, 12, 16, 9)

    let may = ago(date(2024, 5, 11, 12, 40), now)
    assert(may == "il y a deux ans", "11 mai 2024 vu le 16 décembre 2026 — \(String(describing: may))")
    let eight = ago(date(2018, 12, 17, 8), now)
    assert(eight == "il y a huit ans",
           "en lettres jusqu'à douze, comme « Ce jour-là » — \(String(describing: eight))")
    let fourteen = ago(date(2012, 5, 11), now)
    assert(fourteen == "il y a 14 ans", "en chiffres au-delà de douze — \(String(describing: fourteen))")
    let last = ago(date(2025, 1, 3), now)
    assert(last == "l'année dernière", "\(String(describing: last))")

    // Calendar years, as « Ce jour-là » counts them: the evening of 31 December is last year
    // from the first minute of 1 January.
    let eve = ago(date(2025, 12, 31, 23, 30), date(2026, 1, 1, 0, 10))
    assert(eve == "l'année dernière", "réveillon vu le lendemain — \(String(describing: eve))")

    // Both screens say the same span the same way.
    let sameDay = date(2023, 12, 16, 10)
    assert(ago(sameDay, now) == HumanDate.yearsAgo(from: sameDay, to: now, calendar: paris)
            .lowercased(with: french),
           "la visionneuse et « Ce jour-là » disent la même chose")

    // This year, or ahead of the clock: nothing.
    assert(ago(date(2026, 1, 2), now) == nil, "une photo de cette année : la date suffit")
    assert(ago(date(2026, 12, 16, 8), now) == nil, "une photo de ce matin")
    assert(ago(date(2027, 3, 1), now) == nil, "une date en avance sur l'horloge ne dit rien")

    // Only a capture date says how long ago.
    let copied = MediaDate(capture: nil, modification: date(2016, 5, 1))!
    assert(copied.ago(now: now, calendar: paris, locale: french) == nil,
           "une date de modification est celle de la copie : jamais « il y a dix ans »")

    print("ok — il y a N ans : les mots de « Ce jour-là », années civiles, réveillon, "
        + "année en cours, date de copie")
}
