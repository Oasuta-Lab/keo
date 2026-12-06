import Foundation

/// The duel: the photo kept faces the next one, keeping both moves on to the latest, a
/// protected photo never loses, what is settled is not asked again, losers go to the pile,
/// what survives a group goes to `kept`, and nothing else is written.
func checkDuel() async throws {
    let fr = Locale(identifier: "fr_FR")
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let origin = Date(timeIntervalSince1970: 1_690_000_000)
    func photo(_ name: String, in folder: String = "/NAS/Photos Pauline/2023", size: Int64 = 3_000,
               at seconds: Double? = nil, mime: String = "image/jpeg", cid: String? = nil) -> Item {
        var item = Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
                        modified: nil, mimeType: mime,
                        captureDate: seconds.map { origin.addingTimeInterval($0) })
        item.contentID = cid
        return item
    }
    func group(_ members: [Item], _ kind: SimilarGroups.Kind = .similar) -> SimilarGroups.Group {
        SimilarGroups.Group(kind: kind, members: members)
    }
    func names(_ round: SimilarDuel.Round?) -> String {
        round.map { "\($0.a.name)-\($0.b.name)" } ?? "fin"
    }

    // --- the order of the rounds ------------------------------------------------------------
    let a = photo("a.jpg", at: 0), b = photo("b.jpg", at: 1), c = photo("c.jpg", at: 2)
    let d = photo("d.jpg", at: 3)
    let x = photo("x.jpg", at: 50), y = photo("y.jpg", at: 51)
    var duel = SimilarDuel.make(groups: [group([a, b, c, d]), group([x, y])], kept: [], protected: [])
    assert(names(duel.current) == "a.jpg-b.jpg" && duel.progressLabel(locale: fr) == "1 / 2",
           "la première photo du groupe affronte la deuxième")
    assert(duel.upcoming(3) == [c, d, x], "le préchargement : les suivantes, groupe suivant compris")
    assert(duel.writes(for: .keepA) == SimilarDuel.Writes(pile: [b], keep: []),
           "garder A : B va dans la pile, rien n'est gardé tant que le groupe n'est pas fini")
    duel.decide(.keepA, pileAdded: [b])
    assert(names(duel.current) == "a.jpg-c.jpg", "la gardante affronte la suivante")
    duel.decide(.keepBoth)
    assert(names(duel.current) == "c.jpg-d.jpg",
           "garder les deux : la suivante affronte la dernière gardée, sa voisine dans le temps")
    assert(duel.writes(for: .keepB) == SimilarDuel.Writes(pile: [c], keep: [a, d]),
           "le dernier duel du groupe garde ce qui reste : a (les deux) et d (gagnante)")
    duel.decide(.keepB, pileAdded: [c], keptAdded: [a, d])
    assert(names(duel.current) == "x.jpg-y.jpg" && duel.progressLabel(locale: fr) == "2 / 2",
           "puis le groupe suivant")
    duel.decide(.keepBoth, keptAdded: [x, y])
    assert(duel.isFinished && duel.current == nil && duel.progressLabel(locale: fr) == "2 / 2",
           "fin : plus de duel, l'avancement reste sur le total")
    duel.decide(.keepA)
    assert(duel.decisions.count == 4, "une décision après la fin est ignorée")
    assert(duel.keptCount == 4 && duel.discarded == [b, c] && duel.discardedBytes == 6_000,
           "4 gardées (a, d, x, y), 2 écartées — \(duel.keptCount) \(duel.discarded.map(\.name))")
    assert(flat(duel.recap(locale: fr)) == "4 gardées, 2 à supprimer, 6 ko", "— \(flat(duel.recap(locale: fr)))")

    let rescued = duel.rescue(c, keptAdded: [c])
    assert(rescued?.pileAdded == [c] && duel.discarded == [b] && duel.keptCount == 5
           && duel.discardedBytes == 3_000, "repêcher : la perdante devient gardée")
    assert(duel.rescue(c) == nil && duel.rescue(a) == nil, "on ne repêche qu'une perdante, une fois")
    let afterRescue = duel.undo()
    assert(afterRescue?.keptAdded == [x, y] && names(duel.current) == "x.jpg-y.jpg", "↩︎ revient au duel précédent")
    let undoneRescue = duel.undo()
    assert(undoneRescue?.keptAdded == [a, d, c] && undoneRescue?.pileAdded == [],
           "annuler un duel repêché retire aussi la marque du repêchage")
    var undone = 2
    while duel.undo() != nil { undone += 1 }
    assert(undone == 4 && names(duel.current) == "a.jpg-b.jpg", "annulation illimitée, jusqu'au début")

    // --- protected, settled, and resuming ---------------------------------------------------
    let heart = photo("coeur.jpg", at: 10), plain = photo("simple.jpg", at: 11)
    let old1 = photo("vu1.jpg", at: 20), old2 = photo("vu2.jpg", at: 21), fresh = photo("neuve.jpg", at: 22)
    let both1 = photo("gardee1.jpg", at: 30), both2 = photo("gardee2.jpg", at: 31)
    duel = SimilarDuel.make(groups: [group([heart, plain]), group([old1, old2, fresh]),
                                     group([both1, both2])],
                            kept: [KeptKey(old1), KeptKey(old2), KeptKey(both1), KeptKey(both2)],
                            protected: [heart.path])
    assert(duel.groups.count == 2 && duel.alreadyDone == 1,
           "un groupe tout gardé ne revient pas — \(duel.groups.count) \(duel.alreadyDone)")
    assert(duel.preamble() == "1 groupe déjà comparé : tout y est gardé.", "— \(duel.preamble() ?? "")")
    assert(names(duel.current) == "coeur.jpg-simple.jpg" && !duel.allows(.keepB)
           && duel.writes(for: .keepB) == nil && duel.allows(.keepA) && duel.allows(.keepBoth),
           "un favori n'est jamais perdant : « Garder B » n'est pas proposé")
    duel.decide(.keepB)
    assert(duel.decisions.isEmpty, "et un choix refusé n'est pas enregistré")
    duel.decide(.keepA, pileAdded: [plain], keptAdded: [heart])
    assert(names(duel.current) == "vu2.jpg-neuve.jpg",
           "deux photos déjà gardées ne s'affrontent pas : la nouvelle affronte la dernière")
    assert(duel.writes(for: .keepB) == SimilarDuel.Writes(pile: [old2], keep: [old1, fresh]),
           "une photo gardée autrefois peut perdre, c'est tout l'intérêt du duel")

    let interrupted = SimilarDuel.make(groups: [group([a, c, d])], kept: [], protected: [])
    assert(names(interrupted.current) == "a.jpg-c.jpg",
           "repris en cours : la perdante est dans la pile, le groupe repart de sa première photo")

    // --- the suggestion ---------------------------------------------------------------------
    let original = photo("IMG_0429.HEIC", at: 0, mime: "image/heic")
    let shared = photo("IMG_0429.JPEG", in: "/NAS/Photos Julien/2023", at: 0)
    func vector() -> [Float16] { [Float16](repeating: 0.036, count: 768) }
    func fingerprint(_ aesthetics: Float?, _ faces: Float? = nil) -> PhotoPrint {
        PhotoPrint(vector: vector(), aesthetics: aesthetics, faces: faces)
    }
    var star = SimilarDuel.suggestion(a: shared, b: original, prints: [:], protected: [:])
    assert(star == .init(side: .b, reason: "L'original HEIC"), "l'original avant la copie — \(String(describing: star))")
    star = SimilarDuel.suggestion(a: shared, b: original, prints: [:], protected: [shared.path: "Favori"])
    assert(star == .init(side: .a, reason: "Favori"), "le favori passe avant tout")
    star = SimilarDuel.suggestion(a: a, b: b, prints: [PrintKey(a): fingerprint(0.1, 0.4),
                                                       PrintKey(b): fingerprint(0.6, 0.7)], protected: [:])
    assert(star == .init(side: .b, reason: "Visages plus nets"), "puis les visages")
    star = SimilarDuel.suggestion(a: a, b: b, prints: [PrintKey(a): fingerprint(0.3, 0.5),
                                                       PrintKey(b): fingerprint(0.1)], protected: [:])
    assert(star == .init(side: .a, reason: "Mieux notée par Vision"),
           "sans visage des deux côtés, le score esthétique")
    star = SimilarDuel.suggestion(a: a, b: b, prints: [PrintKey(a): fingerprint(0.30),
                                                       PrintKey(b): fingerprint(0.27)], protected: [:])
    assert(star == nil, "un écart de 0,03 ne dit rien : pas d'étoile plutôt qu'une au hasard")

    // --- on the real SQLite -----------------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-duel-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    let pauline = "/NAS/Photos Pauline/2023", julien = "/NAS/Photos Julien/2023"
    let shot = Date(timeIntervalSince1970: 1_690_000_000)
    let still = photo("IMG_0429.HEIC", in: pauline, size: 2_500, mime: "image/heic", cid: "LIVE-429")
    let clip = photo("IMG_0429.MOV", in: pauline, size: 4_000, mime: "video/quicktime", cid: "LIVE-429")
    let twin = photo("IMG_0429.JPEG", in: julien, size: 1_900)
    let copyP = photo("plage.jpg", in: pauline, size: 6_000)
    let copyJ = photo("plage.jpg", in: julien, size: 6_000)
    let s1 = photo("IMG_0500.HEIC", in: pauline, size: 3_100, mime: "image/heic")
    let s2 = photo("IMG_0501.HEIC", in: pauline, size: 3_200, mime: "image/heic")
    let s3 = photo("IMG_0502.HEIC", in: pauline, size: 3_300, mime: "image/heic")
    let fav = photo("IMG_0503.HEIC", in: pauline, size: 3_400, mime: "image/heic")
    let alone = photo("IMG_0900.HEIC", in: pauline, size: 3_500, mime: "image/heic")
    let later = shot.addingTimeInterval(600)
    do {
        let setup = IndexStore(directory: home)
        try await setup.commit([(still, shot), (clip, shot), (copyP, nil), (s1, later),
                                (s2, later.addingTimeInterval(5)), (s3, later.addingTimeInterval(9)),
                                (fav, later.addingTimeInterval(12)),
                                (alone, later.addingTimeInterval(3_600))],
                               in: pauline, generation: try await setup.beginGeneration())
        try await setup.commit([(twin, shot), (copyJ, nil)], in: julien,
                               generation: try await setup.beginGeneration())
        try await setup.markLivePairs(in: pauline)
        try await setup.setFavourite([fav], true)
    }
    let printsHome = home.appendingPathComponent("prints")
    do {
        let setup = SimilarStore(directory: printsHome)
        try await setup.save([PrintKey(s1): fingerprint(0.2), PrintKey(s2): fingerprint(0.2),
                              PrintKey(s3): fingerprint(0.2), PrintKey(fav): fingerprint(0.2),
                              PrintKey(alone): fingerprint(0.2)])
    }

    var index = IndexStore(directory: home)
    var store = SimilarStore(directory: printsHome)
    let journalBefore = try await index.pendingSyncChanges().count
    let totals = try await index.duplicateTotals()
    assert(totals.groups == 1, "l'existant compte une copie nom + taille — \(totals.groups)")
    var library = try await SimilarLibrary.load(index: index, prints: store)
    assert(library.photos.count == 9 && library.prints.count == 5,
           "les photos de l'index, sans la vidéo Live ; les empreintes relues — \(library.photos.count)")
    var session = library.duel(threshold: SimilarGroups.threshold)
    let kinds = session.groups.map(\.kind)
    assert(kinds == [.similar, .twins, .copies],
           "sur la vraie base : la rafale, les jumeaux HEIC/JPEG, les copies — \(kinds)")
    assert(session.groups[0].members == [s1, s2, s3, fav], "la rafale, sans la photo d'une heure après")
    assert(session.groups[1].members.map(\.path) == [twin.path, still.path], "— \(session.groups[1].members.map(\.path))")
    assert(library.summary(threshold: SimilarGroups.threshold, locale: fr).hasPrefix("3 groupes · jusqu'à"),
           "— \(library.summary(threshold: SimilarGroups.threshold, locale: fr))")
    let scoped = library.duel(threshold: SimilarGroups.threshold, scope: [twin.path, copyJ.path])
    assert(scoped.groups.map(\.kind) == [.twins, .copies], "depuis la grille de Julien, ses deux groupes")

    func play(_ choice: SimilarDuel.Choice) async throws {
        guard let writes = session.writes(for: choice) else { return }
        let written = try await SimilarDuel.write(writes, store: index)
        session.decide(choice, pileAdded: written.pileAdded, keptAdded: written.keptAdded)
    }
    try await play(.keepA)          // s1 over s2
    try await play(.keepBoth)       // s1 and s3
    assert(names(session.current) == "IMG_0502.HEIC-IMG_0503.HEIC" && !session.allows(.keepA),
           "le favori en face : « Garder A » n'est pas proposé")
    try await play(.keepBoth)       // s3 and the favourite: the group ends
    var pile = try await index.discardKeys()
    var kept = try await index.keptKeys()
    assert(pile == [DiscardKey(s2)] && kept == [KeptKey(s1), KeptKey(s3), KeptKey(fav)],
           "la perdante dans la pile, ce qui reste dans kept — \(pile) \(kept)")

    let twinRound = session.current
    assert(twinRound?.a == twin && twinRound?.b.path == still.path, "puis les jumeaux")
    try await play(.keepA)          // the JPEG over the HEIC: the Live video follows
    pile = try await index.discardKeys()
    assert(pile == [DiscardKey(s2), DiscardKey(still), DiscardKey(clip)],
           "la Live Photo perdante emporte sa vidéo, par DiscardPile.companion — \(pile)")
    assert(session.discardedBytes == 3_200 + 2_500 + 4_000, "— \(session.discardedBytes)")
    if let last = session.undo() { try await SimilarDuel.unwrite(last, store: index) }
    pile = try await index.discardKeys()
    kept = try await index.keptKeys()
    assert(pile == [DiscardKey(s2)] && !kept.contains(KeptKey(twin)),
           "↩︎ retire exactement ce que le duel avait écrit — \(pile)")
    try await play(.keepB)          // the HEIC, this time
    try await play(.keepBoth)       // both copies

    // Killed: a fresh connection, a fresh library.
    index = IndexStore(directory: home)
    store = SimilarStore(directory: printsHome)
    library = try await SimilarLibrary.load(index: index, prints: store)
    session = library.duel(threshold: SimilarGroups.threshold)
    assert(session.groups.isEmpty && session.alreadyDone == 2,
           "relancé : la rafale (trois gardées) et les copies (deux gardées) sont faites, "
           + "les jumeaux n'ont plus qu'une photo — \(session.groups.count) \(session.alreadyDone)")

    let before = SimilarDuel.Decision(before: .init(group: 0, holder: s1, next: 1), a: s1, b: s2,
                                      choice: .keepA, loser: s2, survivors: [s1],
                                      pileAdded: [s2], keptAdded: [])
    let marked = try await SimilarDuel.writeRescue(before, store: index)
    pile = try await index.discardKeys()
    assert(marked == [s2] && !pile.contains(DiscardKey(s2)),
           "repêcher : hors de la pile, et gardée")

    let journalAfter = try await index.pendingSyncChanges().count
    assert(journalAfter == journalBefore, "rien de tout cela ne part vers iCloud")

    // A print made another way is not comparable: dropped, to be computed again.
    let other = SimilarStore(directory: printsHome, version: "print3-autre-taille")
    let left = try await other.prints()
    let missing = try await other.missing(among: [s1, alone])
    assert(left.isEmpty && missing == [s1, alone], "une autre version efface les empreintes")
    print("ok — duel : ordre des duels, garder les deux, favoris jamais perdants, déjà gardé, suggestion, pile et kept sur la vraie base, Live Photo, reprise, version des empreintes")
}
