import Foundation

/// The words of the duel: what the two share, where they differ, which one Keo would keep,
/// and nothing said that the files do not show.
func checkFaceoff() {
    let fr = Locale(identifier: "fr_FR")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let shot = calendar.date(from: DateComponents(year: 2025, month: 8, day: 12, hour: 18,
                                                  minute: 4, second: 10))!
    func file(_ path: String, size: Int64 = 2_000_000, at date: Date? = shot,
              mime: String = "image/jpeg") -> Item {
        Item(path: path, name: (path as NSString).lastPathComponent, isDirectory: false,
             size: size, modified: nil, mimeType: mime, captureDate: date)
    }
    typealias F = Faceoff.Facts

    // --- jumeaux HEIC / JPEG entre deux dossiers ---------------------------------------------
    let heic = F(file("/Disque dur/Photos Julien/2025/IMG_0937.HEIC", size: 1_600_000,
                      mime: "image/heic"),
                 pixels: .init(width: 4032, height: 3024))
    let jpeg = F(file("/Disque dur/Photos Pauline/2025/IMG_0937.JPG", size: 3_100_000),
                 pixels: .init(width: 4032, height: 3024))
    var said = flat(Faceoff.sentence(kind: .twins, a: heic, b: jpeg, locale: fr))
    assert(said == "La même prise, en deux fichiers : en HEIC dans « Photos Julien › 2025 » à gauche, "
                 + "en JPEG dans « Photos Pauline › 2025 » à droite. Même définition ; celle de gauche "
                 + "pèse 1,5 Mo de moins.",
           "les jumeaux : ce qui les distingue, au niveau où les chemins se séparent — \(said)")
    let star = SimilarDuel.suggestion(a: heic.item, b: jpeg.item, prints: [:], protected: [:])
    assert(Faceoff.advice(star, a: heic, b: jpeg) == "Keo garderait celle de gauche : l'original HEIC.",
           "l'étoile se dit en mots — \(String(describing: Faceoff.advice(star, a: heic, b: jpeg)))")

    // --- rafale dans un dossier ---------------------------------------------------------------
    let first = F(file("/NAS/Photos/2025/08 Bretagne/IMG_0861.JPG", size: 2_400_000),
                  pixels: .init(width: 4032, height: 3024))
    let next = F(file("/NAS/Photos/2025/08 Bretagne/IMG_0862.JPG", size: 2_900_000,
                      at: shot.addingTimeInterval(4)),
                 pixels: .init(width: 1600, height: 1200))
    said = flat(Faceoff.sentence(kind: .similar, a: first, b: next, locale: fr))
    assert(said == "Prises à 4 secondes d'écart, dans « Bretagne ». Celle de gauche a la meilleure "
                 + "définition (12 Mpx contre 1,9 Mpx) et pèse 500 ko de moins.",
           "la rafale : l'écart, le dossier sans préfixe, puis la définition et le poids — \(said)")
    let lead = Faceoff.caption(of: next, against: first, calendar: calendar, locale: fr)
    assert(lead.lead == "18:04:14" && flat(lead.detail) == "JPEG · 1,9 Mpx · 2,9 Mo",
           "sous la photo d'une rafale, sa seconde plutôt que le dossier commun — \(lead)")
    assert(Faceoff.sentence(kind: .similar, a: F(first.item), b: F(file(first.item.path
               .replacingOccurrences(of: "0861", with: "0863"), size: 2_450_000)), locale: fr)
               == "Prises à la même seconde, dans « Bretagne ».",
           "sans définition lue ni poids notablement différent, rien n'est inventé")

    // --- copies : le poids est le même par définition -----------------------------------------
    let kept = F(file("/NAS/Photos/2024/05 Lisbonne/IMG_0679.JPG"))
    let passing = F(file("/NAS/Téléchargements/IMG_0679.JPG"))
    said = flat(Faceoff.sentence(kind: .copies, a: kept, b: passing, locale: fr))
    assert(said == "Même nom et même poids, à deux endroits : dans « Lisbonne » à gauche, dans "
                 + "« Téléchargements » à droite.",
           "les copies : où elles sont, pas de format qui ne diffère pas — \(said)")
    let copyStar = SimilarDuel.suggestion(a: kept.item, b: passing.item, prints: [:], protected: [:])
    assert(Faceoff.advice(copyStar, a: kept, b: passing)
               == "Keo garderait celle de gauche : l'autre est dans « Téléchargements ».",
           "la copie rangée, et pourquoi")

    // --- vidéos -----------------------------------------------------------------------------
    let clipA = F(file("/NAS/Vidéos/2019/Vacances/IMG_1000.MOV", size: 80_000_000, mime: "video/quicktime"),
                  pixels: .init(width: 3840, height: 2160), length: 67)
    let clipB = F(file("/NAS/Sauvegarde/Vacances/IMG_1000.MOV", size: 80_000_000, mime: "video/quicktime"),
                  pixels: .init(width: 1920, height: 1080), length: 67)
    said = flat(Faceoff.sentence(kind: .videoCopies, a: clipA, b: clipB, locale: fr))
    assert(said == "Même nom et même poids, à deux endroits : dans « 2019 › Vacances » à gauche, dans "
                 + "« Sauvegarde › Vacances » à droite. Celle de gauche a la meilleure définition (4K contre 1080p).",
           "deux dossiers du même nom se distinguent par leur parent — \(said)")
    assert(flat(Faceoff.caption(of: clipA, against: clipB, locale: fr).detail) == "MOV · 4K · 1:07 · 80 Mo",
           "la légende d'une vidéo dit sa durée")
    assert(Faceoff.advice(nil, a: clipA, b: clipB)
               == "Aucune des deux n'est dans un dossier de passage : à toi de voir.",
           "sans étoile, une vidéo dit pourquoi ; une photo se tait")
    assert(Faceoff.advice(nil, a: kept, b: passing) == nil, "pas de conseil inventé pour une photo")

    // --- protégée ---------------------------------------------------------------------------
    var favourite = kept
    favourite.protected = "Favori"
    let held = SimilarDuel.suggestion(a: favourite.item, b: passing.item, prints: [:],
                                      protected: [favourite.item.path: "Favori"])
    assert(Faceoff.advice(held, a: favourite, b: passing)
               == "Celle de gauche est un favori : elle reste, quoi qu'il arrive.",
           "une protégée n'est pas un conseil, c'est un fait")
    assert(Faceoff.caption(of: favourite, against: passing, locale: fr).lead == "Favori · Lisbonne",
           "la légende dit pourquoi elle reste")
    let spoken = flat(Faceoff.spoken(.a, favourite, against: passing, suggested: true,
                                     calendar: calendar, locale: fr))
    assert(spoken == "Photo de gauche, JPEG, 2 Mo, dans « Lisbonne », prise à 18:04:10, Favori, "
                   + "gardée d'office, suggérée par Keo",
           "VoiceOver lit tout en un seul élément — \(spoken)")

    // --- pages ------------------------------------------------------------------------------
    let groups = [SimilarGroups.Group(kind: .similar, members: [first.item, next.item]),
                  SimilarGroups.Group(kind: .twins, members: [heic.item, jpeg.item]),
                  SimilarGroups.Group(kind: .twins, members: [heic.item, jpeg.item]),
                  SimilarGroups.Group(kind: .copies, members: [kept.item, passing.item])]
    let page = Faceoff.overview(groups: groups, bytes: 11_500_000, videos: false, locale: fr)
    assert(page.figure == 4 && page.label == "groupes de photos qui se ressemblent"
           && flat(page.lead) == "Jusqu'à 11,5 Mo à libérer, dont 1 rafale, 2 mêmes prises en deux "
                               + "fichiers et 1 copie probable.",
           "le grand chiffre, puis une phrase plutôt qu'un compte — \(page)")
    let one = Faceoff.overview(groups: [groups[0]], bytes: 0, videos: true, locale: fr)
    assert(one.label == "vidéo rangée deux fois" && one.lead == "Rien à libérer : tout y est protégé.",
           "au singulier, et sans promettre de place")
    assert(Faceoff.empty(videos: false, alreadyDone: 0).title == "Rien à comparer."
           && Faceoff.empty(videos: true, alreadyDone: 0).title == "Aucune vidéo en double."
           && Faceoff.empty(videos: true, alreadyDone: 2).lead
               == "2 vidéos déjà départagées : ce que tu as gardé ne revient pas ici.",
           "les pages vides disent pourquoi elles le sont")
    assert(Faceoff.waiting(12, home: true, wholeLibrary: true)?.hasPrefix(
               "12 photos n'ont pas encore d'empreinte : Keo ne les a jamais affichées") == true
           && Faceoff.waiting(1, home: false, wholeLibrary: true)?.hasSuffix("retour à la maison.") == true
           && Faceoff.waiting(0, home: true, wholeLibrary: true) == nil,
           "à la maison, on ne dit pas « hors de la maison »")
    print("ok — face-à-face : phrases, légendes, conseil, VoiceOver, pages")
}
