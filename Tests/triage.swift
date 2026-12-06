import Foundation

/// Sorting photo by photo: the order of the grid, decisions written as they are made, an
/// undo without limit inside the series, a series that picks up where it stopped, favourites
/// and what was kept never proposed again, and nothing but the pile ever touched.
func checkTriage() async throws {
    func photo(_ name: String, in folder: String = "/NAS/Photos/2019", size: Int64 = 3_000,
               mime: String = "image/jpeg", cid: String? = nil) -> Item {
        var item = Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
                        modified: nil, mimeType: mime)
        item.contentID = cid
        return item
    }
    let fr = Locale(identifier: "fr_FR")
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    // --- the pure rules ---------------------------------------------------------------------
    let a = photo("a.jpg"), b = photo("b.jpg"), c = photo("c.jpg"), d = photo("d.jpg")
    let film = photo("film.mov", mime: "video/quicktime")
    let dir = Item(path: "/NAS/Photos/2019/Plage", name: "Plage", isDirectory: true, size: 0,
                   modified: nil, mimeType: "inode/directory")
    let heart = photo("coeur.jpg")
    let pileOne = photo("pile.jpg")
    let keptOne = photo("vue.jpg")
    let copyOfKept = photo("vue.jpg", in: "/NAS/Ailleurs")

    var series = TriageSeries.make(
        title: "2019",
        candidates: [d, film, a, dir, heart, pileOne, b, keptOne, copyOfKept, c, a],
        favourites: [heart.path], kept: [KeptKey(keptOne)], pile: [DiscardKey(pileOne)])
    assert(series.pending == [d, a, b, c],
           "l'ordre de la grille, des photos seulement, sans doublon — \(series.pending.map(\.name))")
    assert(series.favourites == 1, "un favori n'est jamais proposé, il est compté gardé d'office")
    assert(series.alreadyDone == 3,
           "la pile et ce qui est déjà gardé, copie au même nom et même taille comprise, "
           + "comptent comme faits — \(series.alreadyDone)")
    assert(series.total == 7 && series.position == 4, "— \(series.position) / \(series.total)")
    assert(series.progressLabel(locale: fr) == "4 / 7", "— \(series.progressLabel(locale: fr))")
    assert(series.current == d && series.upcoming(2) == [a, b], "préchargement : les suivantes")

    series.decide(.keep)
    series.decide(.discard, added: [a])
    assert(series.current == b && series.position == 6, "deux décisions, la troisième photo")
    assert(series.upcoming(5) == [c], "le préchargement s'arrête à la fin de la série")
    series.undo()
    assert(series.current == a && series.discarded.isEmpty, "↩︎ revient sur la photo écartée")
    series.decide(.discard, added: [a])
    series.decide(.discard, added: [b, photo("b.mov", size: 2_000, mime: "video/quicktime")])
    series.decide(.keep)
    assert(series.isFinished && series.current == nil && series.position == 7,
           "fin de la série : la position reste sur le total")
    series.decide(.keep)
    assert(series.decisions.count == 4, "une décision après la fin est ignorée")
    assert(series.keptCount == 2 && series.discarded == [a, b], "— \(series.discarded.map(\.name))")
    assert(series.discardedBytes == 8_000, "le poids compte la vidéo Live qui suit — \(series.discardedBytes)")
    assert(flat(series.recap(locale: fr)) == "2 gardées, 2 à supprimer, 8 ko",
           "— \(flat(series.recap(locale: fr)))")

    let rescued = series.rescue(b)
    assert(rescued?.added.count == 2, "repêcher rend ce qui était entré dans la pile, vidéo comprise")
    assert(series.keptCount == 3 && series.discarded == [a] && series.discardedBytes == 3_000,
           "une photo repêchée devient gardée")
    assert(series.rescue(b) == nil && series.rescue(d) == nil,
           "on ne repêche qu'une photo écartée, et une seule fois")
    var undone = 0
    while series.undo() != nil { undone += 1 }
    assert(undone == 4 && series.current == d, "l'annulation est illimitée dans la série")
    assert(series.undo() == nil && series.position == 4,
           "et s'arrête à son début : une série précédente n'est pas la sienne")

    assert(flat(TriageSeries.recap(kept: 38, discarded: 14, bytes: 410_000_000, locale: fr))
           == "38 gardées, 14 à supprimer, 410 Mo", "le récapitulatif de l'étude")
    assert(TriageSeries.recap(kept: 1, discarded: 0, bytes: 0, locale: fr)
           == "1 gardée, rien à supprimer", "singulier, et rien à supprimer")

    let away = TriageSeries.make(title: "2019", candidates: [a, b, c, heart], favourites: [heart.path],
                                 kept: [], pile: [], available: [b.id])
    assert(away.pending == [b] && away.waiting == 2 && away.total == 1,
           "hors de la maison, seulement ce qui a une vignette ; le reste attend")
    let said = away.preamble() ?? ""
    assert(said.contains("2 photos attendent le retour à la maison")
           && said.contains("1 favori gardé d'office"), "et c'est dit — \(said)")
    assert(TriageSeries.make(title: "", candidates: [a], favourites: [], kept: [], pile: [])
           .preamble() == nil, "rien à dire à la maison sans favori")
    let empty = TriageSeries.make(title: "", candidates: [film, dir], favourites: [], kept: [],
                                  pile: [])
    assert(empty.isFinished && empty.total == 0 && empty.upcoming(3).isEmpty,
           "une grille sans photo ne propose rien")

    // --- on the real SQLite -----------------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-triage-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    let album = "/NAS/Photos/2019"
    let shot = Date(timeIntervalSince1970: 1_560_000_000)
    let mer = photo("mer.jpg", size: 5_000)
    let plage = photo("plage.jpg", size: 4_000)
    let liveStill = photo("IMG_7.HEIC", size: 3_000, mime: "image/heic", cid: "LIVE-7")
    let liveClip = photo("IMG_7.MOV", size: 2_000, mime: "video/quicktime", cid: "LIVE-7")
    let cabane = photo("cabane.jpg", size: 6_000)
    let coeur = photo("coeur.jpg", size: 7_000)
    let grid = [mer, plage, liveStill, cabane, coeur]
    do {
        let setup = IndexStore(directory: home)
        try await setup.commit([(mer, shot), (plage, shot), (liveStill, shot), (liveClip, shot),
                                (cabane, shot), (coeur, shot)],
                               in: album, generation: try await setup.beginGeneration())
        try await setup.markLivePairs(in: album)
        try await setup.setFavourite([coeur], true)
    }

    var store = IndexStore(directory: home)
    let journalBefore = try await store.pendingSyncChanges().count
    let revision0 = try await store.discardRevision()
    var session = try await TriageSeries.load(title: "2019", candidates: grid, store: store)
    assert(session.pending == [mer, plage, liveStill, cabane] && session.favourites == 1,
           "sur la vraie base : le favori sort de la série — \(session.pending.map(\.name))")

    func decide(_ choice: TriageSeries.Choice) async throws {
        guard let item = session.current else { return }
        let added = try await TriageSeries.write(choice, item, store: store)
        session.decide(choice, added: added)
    }
    try await decide(.keep)        // mer
    try await decide(.discard)     // plage
    try await decide(.discard)     // IMG_7, with its video
    let keptNow = try await store.keptKeys()
    assert(keptNow == [KeptKey(mer)], "« Garder » écrit tout de suite dans kept — \(keptNow)")
    var pile = try await store.discardKeys()
    assert(pile == [DiscardKey(plage), DiscardKey(liveStill), DiscardKey(liveClip)],
           "« Supprimer » remplit la pile, et la Live Photo emporte sa vidéo — \(pile)")
    assert(session.discardedBytes == 9_000, "4 000 + 3 000 + 2 000 — \(session.discardedBytes)")
    let revision1 = try await store.discardRevision()
    assert(revision1 > revision0, "la pile a bougé : widget et rappels suivent")

    if let last = session.undo() { try await TriageSeries.unwrite(last, store: store) }
    pile = try await store.discardKeys()
    assert(pile == [DiscardKey(plage)], "↩︎ retire la photo et sa vidéo de la pile — \(pile)")
    try await decide(.discard)     // IMG_7 again

    // Killed mid-series: a fresh connection, a fresh series, the same grid.
    store = IndexStore(directory: home)
    session = try await TriageSeries.load(title: "2019", candidates: grid, store: store)
    assert(session.current == cabane && session.alreadyDone == 3 && session.total == 4,
           "une série interrompue reprend où elle s'était arrêtée — "
           + "\(session.current?.name ?? "fin") \(session.progressLabel(locale: fr))")
    assert(session.progressLabel(locale: fr) == "4 / 4", "— \(session.progressLabel(locale: fr))")
    try await decide(.keep)        // cabane
    assert(session.isFinished, "fin de la série")

    // Rescued from the recap of a series that set something aside.
    store = IndexStore(directory: home)
    session = try await TriageSeries.load(title: "2019", candidates: grid + [photo("neuve.jpg")],
                                          store: store)
    try await decide(.discard)     // neuve.jpg, absent from the index: no video to judge
    if let before = session.rescue(photo("neuve.jpg")) {
        try await TriageSeries.writeRescue(before, store: store)
    }
    pile = try await store.discardKeys()
    let keptAfter = try await store.keptKeys()
    assert(!pile.contains(DiscardKey(photo("neuve.jpg")))
           && keptAfter.contains(KeptKey(photo("neuve.jpg"))),
           "repêchée : hors de la pile, et gardée pour la suite")

    // A photo put back from the pile comes back to the next series; a kept one never does.
    try await store.restore([plage])
    session = try await TriageSeries.load(title: "2019", candidates: grid, store: store)
    assert(session.pending == [plage], "remise de la pile, elle est reproposée — \(session.pending.map(\.name))")

    // Kept outlives a rebuild of the index, and stays on this phone.
    try await store.forgetEverything()
    let afterRebuild = try await store.keptKeys()
    assert(afterRebuild.count == 3, "« Tout relire depuis zéro » ne vide pas kept — \(afterRebuild)")
    let journal = try await store.pendingSyncChanges()
    assert(journal.count == journalBefore, "le tri reste sur l'appareil : rien de plus dans le journal iCloud — \(journal.count)")
    let favourites = try await store.favourites()
    assert(favourites == [coeur], "le tri ne touche jamais aux favoris")

    print("ok — tri par balayage : ordre, favoris d'office, annulation, reprise, Live Photo, "
        + "repêchage, totaux, hors de la maison, local")
}
