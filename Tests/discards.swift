import Foundation

/// The "À supprimer" pile: set aside on this device, hidden from every visible view of the
/// index, never purged, never journalled to iCloud, and never a write to the NAS.
func checkDiscardPile() async throws {
    func file(_ name: String, in folder: String, mime: String = "image/heic",
              size: Int64 = 3_000, cid: String? = nil) -> Item {
        var item = Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
                        modified: nil, mimeType: mime)
        item.contentID = cid
        return item
    }
    let mov = "video/quicktime"

    // --- the pure rules ---------------------------------------------------------------------
    let dir = Item(path: "/NAS/Photos", name: "Photos", isDirectory: true, size: 0,
                   modified: nil, mimeType: "inode/directory")
    let one = file("a.jpg", in: "/NAS/Photos", mime: "image/jpeg")
    let pdf = file("facture.pdf", in: "/NAS/Docs", mime: "application/pdf")
    assert(DiscardPile.eligible([dir, one, pdf]).map(\.name) == ["a.jpg", "facture.pdf"],
           "un dossier ne va jamais dans la pile, un document si")

    let split = DiscardPile.split([dir, one, pdf], pile: [DiscardKey(one), DiscardKey(dir)])
    assert(split.shown.map(\.name) == ["Photos", "facture.pdf"] && split.hidden == [one],
           "la grille masque ce qui est dans la pile, jamais un dossier — \(split.shown.map(\.name))")
    let resized = file("a.jpg", in: "/NAS/Photos", mime: "image/jpeg", size: 9_999)
    assert(DiscardPile.split([resized], pile: [DiscardKey(one)]).shown == [resized],
           "la clé est chemin + taille : un autre fichier au même nom reste visible")

    let id = "8F2A-LIVE"
    let heic = file("IMG_1.HEIC", in: "/NAS/Photos", cid: id)
    let jpeg = file("IMG_1.JPEG", in: "/NAS/Photos", mime: "image/jpeg", cid: id)
    let video = file("IMG_1.MOV", in: "/NAS/Photos", mime: mov, size: 2_000, cid: id)
    assert(DiscardPile.companion(among: [heic, video], leaving: [DiscardKey(heic)]) == video,
           "identité confirmée et dernière photo du nom : la vidéo part avec")
    assert(DiscardPile.companion(among: [heic, jpeg, video], leaving: [DiscardKey(jpeg)]) == nil,
           "le JPEG part, le HEIC reste : la vidéo reste avec le HEIC")
    assert(DiscardPile.companion(among: [heic, jpeg, video],
                                 leaving: [DiscardKey(jpeg), DiscardKey(heic)]) == video,
           "le dernier des deux formats s'en va : la vidéo suit")
    let unread = file("IMG_1.MOV", in: "/NAS/Photos", mime: mov, size: 2_000)
    assert(DiscardPile.companion(among: [heic, unread], leaving: [DiscardKey(heic)]) == nil,
           "une vidéo jamais lue est un doute : elle reste")
    let blank = file("IMG_1.MOV", in: "/NAS/Photos", mime: mov, size: 2_000, cid: "")
    assert(DiscardPile.companion(among: [heic, blank], leaving: [DiscardKey(heic)]) == nil,
           "une vidéo lue sans identifiant n'est pas une moitié de Live Photo")
    let plain = file("IMG_1.HEIC", in: "/NAS/Photos", cid: "")
    assert(DiscardPile.companion(among: [plain, video], leaving: [DiscardKey(plain)]) == nil,
           "une paire qui ne tient que par le nom ne suffit pas")
    let stranger = file("IMG_1.MOV", in: "/NAS/Photos", mime: mov, size: 2_000, cid: "AUTRE")
    assert(DiscardPile.companion(among: [heic, stranger], leaving: [DiscardKey(heic)]) == nil,
           "une vraie vidéo qui partage seulement un numéro reste")
    let twin = file("IMG_1.mp4", in: "/NAS/Photos", mime: "video/mp4", size: 2_100, cid: id)
    assert(DiscardPile.companion(among: [heic, video, twin], leaving: [DiscardKey(heic)]) == nil,
           "deux vidéos pour un même identifiant : doute, aucune ne part")

    assert(DiscardPile.setAsideLabel(1) == "Mis de côté"
           && DiscardPile.setAsideLabel(3) == "3 fichiers mis de côté",
           "bannière : « Mis de côté », puis compté au pluriel")
    assert(DiscardPile.putBackLabel(1) == "1 fichier remis"
           && DiscardPile.putBackLabel(2) == "2 fichiers remis")

    let line = DiscardPile.summary(count: 3, bytes: 1_200_000_000,
                                   locale: Locale(identifier: "fr_FR"))
    // Foundation puts a non-breaking space between the figure and its unit, as it should.
    let flat = line.replacingOccurrences(of: "\u{00A0}", with: " ")
        .replacingOccurrences(of: "\u{202F}", with: " ")
    assert(flat == "3 fichiers · 1,2 Go", "— \(flat)")
    assert(DiscardPile.summary(count: 1, bytes: 3_000_000, locale: Locale(identifier: "fr_FR"))
           .hasPrefix("1 fichier · "), "singulier à un")

    // --- on the real SQLite -----------------------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-discard-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    // A database written before the pile existed: it opens, and nothing is set aside.
    let album = "/NAS/Photos/2019"
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let today = Date()
    let parts = calendar.dateComponents([.month, .day], from: today)
    let shot = calendar.date(from: DateComponents(year: 2019, month: parts.month,
                                                  day: parts.day, hour: 12))!
    let mer = file("mer.jpg", in: album, mime: "image/jpeg", size: 5_000)
    let plage = file("plage.jpg", in: album, mime: "image/jpeg", size: 4_000)
    let liveStill = file("IMG_7.HEIC", in: album, size: 3_000, cid: "LIVE-7")
    let liveClip = file("IMG_7.MOV", in: album, mime: mov, size: 2_000, cid: "LIVE-7")
    let lone = file("IMG_8.HEIC", in: album, size: 3_100, cid: "LIVE-8")
    let loneClip = file("IMG_8.MOV", in: album, mime: mov, size: 2_100)
    do {
        let before = IndexStore(directory: home)
        let generation = try await before.beginGeneration()
        try await before.commit([(mer, shot), (plage, shot), (liveStill, shot), (liveClip, shot),
                                 (lone, shot), (loneClip, nil)],
                                in: album, generation: generation)
        try await before.markLivePairs(in: album)
        let (count, bytes) = try await before.discardTotals()
        assert(count == 0 && bytes == 0, "une base existante n'a rien de côté — \(count)")
    }

    let store = IndexStore(directory: home)
    let mood = try await store.memories(on: MonthDay(today), before: today)
    assert(Set(mood.map(\.name)) == ["mer.jpg", "plage.jpg", "IMG_7.HEIC", "IMG_8.HEIC"],
           "le décor : quatre souvenirs ce jour-là — \(mood.map(\.name))")
    let revision0 = try await store.discardRevision()

    var added = try await store.discard([mer, dir])
    assert(added == [mer], "le dossier est refusé, la photo entre — \(added.map(\.name))")
    added = try await store.discard([mer])
    assert(added.isEmpty, "mettre deux fois de côté n'ajoute rien, l'annulation ne retire rien")
    var totals = try await store.discardTotals()
    assert(totals.count == 1 && totals.bytes == 5_000, "— \(totals)")
    let revision1 = try await store.discardRevision()
    assert(revision1 > revision0, "la révision bouge : le widget se redessine")

    // Hidden everywhere the index is shown.
    let memories = try await store.memories(on: MonthDay(today), before: today)
    assert(!memories.contains(mer), "« Ce jour-là » masque la pile")
    let widgetDay = try await store.onThisDay(today)
    assert(!widgetDay.contains(mer), "le widget « Ce jour-là » aussi")
    let reminder = try await store.memoryYears(on: MonthDay(today), before: today)
    assert(reminder.map(\.photos) == [3], "le rappel du matin compte sans la pile — \(reminder)")
    let found = try await store.search(SearchQuery(text: "mer"))
    assert(!found.contains(mer), "la recherche masque la pile")
    let recent = try await store.recentMedia(under: "/NAS")
    assert(!recent.contains { $0.path == mer.path }, "« Dernières photos » et le widget aussi")
    let covers = try await store.covers(for: [album], limit: 5)
    assert(!(covers[album] ?? []).contains { $0.path == mer.path }, "une couverture de dossier aussi")
    let stats = try await store.statistics(under: "/NAS")
    assert(stats.years.first(where: { $0.year == 2019 })?.photos == 3,
           "les statistiques comptent sans la pile — \(stats.years)")
    assert(!stats.biggest.contains { $0.path == mer.path }, "« Les plus lourds » aussi")
    let summary = try await store.homeSummary(on: today)
    assert(!summary.memories.contains(mer), "la carte d'accueil aussi")

    // Hidden, not purged: the index row stays.
    let listing = try await store.listing(album)
    assert(listing.contains { $0.name == "mer.jpg" }, "la ligne de l'index reste : on masque")

    // Undo puts back exactly what was added.
    try await store.restore([mer])
    totals = try await store.discardTotals()
    assert(totals.count == 0, "« Annuler » vide ce qui avait été ajouté")
    let back = try await store.memories(on: MonthDay(today), before: today)
    assert(back.contains(mer), "remise en place, la photo revient dans « Ce jour-là »")

    // A Live Photo: the confirmed pair leaves together, the doubtful one does not.
    added = try await store.discard([liveStill])
    assert(Set(added.map(\.name)) == ["IMG_7.HEIC", "IMG_7.MOV"],
           "identité lue et égale : la vidéo part avec la photo — \(added.map(\.name))")
    added = try await store.discard([lone])
    assert(added.map(\.name) == ["IMG_8.HEIC"],
           "vidéo jamais lue : elle reste — \(added.map(\.name))")
    let keys = try await store.discardKeys()
    assert(keys == [DiscardKey(liveStill), DiscardKey(liveClip), DiscardKey(lone)], "— \(keys)")
    let remaining = try await store.listing(album)
    let shown = FolderContents(DiscardPile.split(remaining, pile: keys).shown)
    assert(shown.media.contains { $0.name == "IMG_8.MOV" },
           "la vidéo restée seule redevient une vidéo visible dans la grille")

    // Undoing a « Remettre » re-inserts what left the pile, nothing more — even when the
    // index has since learned the identifier that would now take the video along.
    try await store.commit([(file("IMG_8.MOV", in: album, mime: mov, size: 2_100, cid: "LIVE-8"),
                             shot)], in: album, generation: try await store.beginGeneration())
    let putBack = try await store.restore([lone, file("absent.jpg", in: album)])
    assert(putBack == [lone], "« Remettre » rend exactement ce qui a quitté la pile — \(putBack)")
    let redo = try await store.discard(putBack, companions: false)
    assert(redo == [lone], "l'annulation remet la photo seule — \(redo.map(\.name))")
    let afterUndo = try await store.discardKeys()
    assert(!afterUndo.contains(DiscardKey(loneClip)),
           "la vidéo, absente de la pile avant la remise, n'y entre pas à l'annulation")

    // The pile follows a file the index sees move, like a favourite.
    let generation = try await store.beginGeneration()
    let stamp = FolderStamp.Completion(modified: Date(), childCount: 1, mediaCount: 1,
                                       bytes: 1_000)
    let old = file("cabane.jpg", in: "/NAS/Ancien", mime: "image/jpeg", size: 7_000)
    try await store.commit([(file("autre.jpg", in: "/NAS/Ancien", mime: "image/jpeg"), shot)],
                           in: "/NAS/Ancien", generation: generation, stamp: stamp)
    try await store.discard([old])
    let relocated = file("cabane.jpg", in: "/NAS/Rangé", mime: "image/jpeg", size: 7_000)
    try await store.commit([(relocated, shot)], in: "/NAS/Rangé", generation: generation,
                           stamp: stamp)
    let verdict = try await store.resolve(try await store.discards())
    assert(verdict.present.contains { $0.path == relocated.path }, "— \(verdict.present.map(\.path))")
    let afterMove = try await store.discardKeys()
    assert(afterMove.contains(DiscardKey(relocated)) && !afterMove.contains(DiscardKey(old)),
           "un fichier déplacé reste dans la pile sous son nouveau chemin")

    // Outlives a rebuild of the index, and never reaches iCloud.
    try await store.forgetEverything()
    totals = try await store.discardTotals()
    assert(totals.count >= 4, "« Tout relire depuis zéro » ne vide pas la pile — \(totals)")
    let pending = try await store.pendingSyncChanges()
    assert(pending.isEmpty, "la pile reste sur l'appareil : rien dans le journal iCloud")

    // "Tout remettre".
    try await store.restore(try await store.discards())
    totals = try await store.discardTotals()
    assert(totals.count == 0 && totals.bytes == 0, "« Tout remettre » vide la pile")

    // The sentence at the head of the pile: what waits, how heavy, and that nothing moved.
    let french = Locale(identifier: "fr_FR")
    let mo = Int64(31_000_000)
    let weight = mo.formatted(.byteCount(style: .file).locale(french))
    let seven = DiscardPile.waiting(photos: 7, videos: 0, others: 0, bytes: mo, locale: french)
    assert(seven == "7 photos attendent ton feu vert, \(weight) en tout. "
           + "Pour l'instant, rien n'a bougé sur la Freebox.", seven ?? "rien")
    let single = DiscardPile.waiting(photos: 0, videos: 1, others: 0, bytes: mo, locale: french)
    assert(single == "1 vidéo attend ton feu vert (\(weight)). "
           + "Pour l'instant, rien n'a bougé sur la Freebox.",
           "une seule : le verbe au singulier, pas de « en tout » — \(single ?? "rien")")
    let mixed = DiscardPile.waiting(photos: 3, videos: 1, others: 2, bytes: mo, locale: french)
    assert(mixed?.hasPrefix("3 photos, 1 vidéo et 2 autres fichiers attendent") == true,
           "trois sortes, une seule liste — \(mixed ?? "rien")")
    let files = DiscardPile.waiting(photos: 0, videos: 0, others: 2, bytes: mo, locale: french)
    assert(files?.hasPrefix("2 fichiers attendent") == true,
           "des fichiers seuls ne sont pas « autres » — \(files ?? "rien")")
    assert(DiscardPile.waiting(photos: 0, videos: 0, others: 0, bytes: 0) == nil,
           "une pile vide n'a pas de phrase : l'écran vide parle à sa place")
    assert(DiscardPile.destination.contains("« Corbeille Keo »")
           && DiscardPile.destination.contains("« Remettre en place »")
           && !DiscardPile.destination.contains("supprim"),
           "la pile dit où vont les fichiers et comment les remettre, sans parler d'effacer")

    print("ok — pile « À supprimer » : dossiers refusés, masquage partout, Live Photo stricte, "
        + "annulation, totaux, déplacement, locale, phrase de tête")
}
