import Foundation

// MARK: - A box on a string

/// Stands in for the Freebox inside a URLSession: answers from a closure and remembers every
/// request, body included. No framework — a URLProtocol is what Foundation offers for this.
final class FakeBox: URLProtocol, @unchecked Sendable {
    struct Seen: @unchecked Sendable {
        let method: String
        let path: String
        let body: [String: Any]?
    }

    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var _seen: [Seen] = []
        private var _answer: @Sendable (String, String) -> (Int, String) = { _, _ in (404, "") }

        var seen: [Seen] { lock.withLock { _seen } }
        func reset(_ answer: @escaping @Sendable (String, String) -> (Int, String)) {
            lock.withLock { _seen = []; _answer = answer }
        }
        func handle(_ seen: Seen) -> (Int, String) {
            lock.withLock { _seen.append(seen); return _answer(seen.method, seen.path) }
        }
    }
    static let state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            var read = Data()
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                read.append(buffer, count: n)
            }
            stream.close()
            data = read
        }
        let body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let url = request.url!
        // Not `url.path`: it drops the trailing slash every route of the box carries.
        let full = url.absoluteString.components(separatedBy: "/api/v16/").last ?? ""
        let path = full.components(separatedBy: "?").first ?? full
        let (status, json) = FakeBox.state.handle(
            Seen(method: request.httpMethod ?? "GET", path: path, body: body))
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func transport() -> TrashTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeBox.self]
        return TrashTransport(read: ReadOnlyTransport(session: URLSession(configuration: config)),
                              base: URL(string: "http://fake.box/api/v16/")!)
    }
}

func b64(_ path: String) -> String { Data(path.utf8).base64EncodedString() }

/// One `fs/ls` / `fs/info` entry as the box spells it.
func boxEntry(_ path: String, type: String = "file", size: Int64 = 0, link: Bool = false,
              modified: Int = 1_700_000_000) -> String {
    let name = (path as NSString).lastPathComponent
    return "{\"path\":\"\(b64(path))\",\"name\":\"\(name)\",\"type\":\"\(type)\","
        + "\"size\":\(size),\"modification\":\(modified),\"link\":\(link)}"
}

func boxListing(_ entries: [String]) -> String {
    "{\"success\":true,\"result\":{\"entries\":[" + entries.joined(separator: ",") + "]}}"
}

/// The path of a box request, decoded: `fs/ls/L05BUy9h` → `fs/ls /NAS/a`.
func decodedRoute(_ path: String) -> String {
    for route in ["fs/ls/", "fs/info/"] where path.hasPrefix(route) {
        let encoded = String(path.dropFirst(route.count))
        return route + " " + (FreeboxPath.decode(encoded.removingPercentEncoding ?? encoded) ?? "?")
    }
    return path
}

// MARK: - The checks

/// Keo's trash: the door's types, the plan, the journal and its resumption on the real SQLite.
func checkTrash() async throws {
    // --- KeoTrash: what counts as inside --------------------------------------------------
    assert(KeoTrash.volume(of: "/NAS/Photos/a.jpg") == "NAS")
    assert(KeoTrash.volume(of: "/") == nil && KeoTrash.volume(of: "relatif/a.jpg") == nil
           && KeoTrash.volume(of: "/../a") == nil, "pas de volume inventé")
    assert(KeoTrash.contains("/NAS/Corbeille Keo") && KeoTrash.contains("/NAS/Corbeille Keo/lot/a.jpg"))
    for outside in ["/NAS/Photos", "/NAS/Corbeille Keon", "/NAS/Corbeille Keo/../Photos",
                    "/NAS/Corbeille Keo/./x", "/Corbeille Keo", "NAS/Corbeille Keo/x",
                    "/NAS//Corbeille Keo", "/NAS/Photos/Corbeille Keo"] {
        assert(!KeoTrash.contains(outside), "« \(outside) » n'est pas dans la corbeille")
    }
    assert(FolderExclusion.excludes(folder: "Corbeille Keo")
           && FolderExclusion.excludes(folder: "CORBEILLE KEO")
           && FolderExclusion.excludes(path: "/NAS/Corbeille Keo/2026-12-06 11h42/Photos"),
           "la corbeille sort de l'index, à toute profondeur")
    assert(!FolderExclusion.excludes(folder: "Corbeille") && !FolderExclusion.excludes(folder: "Keo"),
           "un dossier qui s'appelle seulement « Corbeille » reste indexé")

    // --- TrashPlan --------------------------------------------------------------------------
    func file(_ path: String, mime: String = "image/heic", size: Int64 = 3_000,
              cid: String? = nil) -> Item {
        var item = Item(path: path, name: (path as NSString).lastPathComponent, isDirectory: false,
                        size: size, modified: nil, mimeType: mime)
        item.contentID = cid
        return item
    }
    let mov = "video/quicktime"
    let album = "/NAS/Perso/Photos Julien"
    let still = file(album + "/IMG_1.HEIC", cid: "LIVE-1")
    let clip = file(album + "/IMG_1.MOV", mime: mov, size: 2_000, cid: "LIVE-1")
    let doubt = file(album + "/IMG_2.HEIC", cid: "LIVE-2")
    let doubtClip = file(album + "/IMG_2.MOV", mime: mov, size: 2_100)
    let other = file("/NAS/Autre/facture.pdf", mime: "application/pdf", size: 500)
    let atRoot = file("/NAS/vrac.txt", mime: "text/plain", size: 10)
    let trashed = file("/NAS/Corbeille Keo/2026-01-01 10h00/Photos/x.jpg", mime: "image/jpeg")
    let folder = Item(path: album, name: "Photos Julien", isDirectory: true, size: 0,
                      modified: nil, mimeType: nil)

    var utc = TimeZone(identifier: "UTC")!
    let moment = ISO8601DateFormatter().date(from: "2026-12-06T11:42:31Z")!
    assert(TrashPlan.batchName(at: moment, timeZone: utc) == "2026-12-06 11h42")
    utc = TimeZone(identifier: "Europe/Paris")!
    assert(TrashPlan.batchName(at: moment, timeZone: utc) == "2026-12-06 12h42",
           "le lot porte l'heure du téléphone")

    let plan = TrashPlan.make(pile: [still, doubt, other, atRoot, trashed, folder],
                              namesakes: [still, clip, doubt, doubtClip],
                              at: moment, timeZone: TimeZone(identifier: "UTC")!)
    assert(plan.batch == "2026-12-06 11h42")
    assert(plan.refused == [trashed], "ce qui est déjà dans la corbeille n'y retourne pas — \(plan.refused)")
    assert(plan.moves.map(\.source) == ["/NAS", "/NAS/Autre", album], "— \(plan.moves.map(\.source))")
    assert(plan.moves.map(\.destination) == [
        "/NAS/Corbeille Keo/2026-12-06 11h42",
        "/NAS/Corbeille Keo/2026-12-06 11h42/Autre",
        "/NAS/Corbeille Keo/2026-12-06 11h42/Perso/Photos Julien",
    ], "la corbeille reflète l'arborescence — \(plan.moves.map(\.destination))")
    let live = plan.moves.last!.files.map(\.name)
    assert(live == ["IMG_1.HEIC", "IMG_1.MOV", "IMG_2.HEIC"],
           "la vidéo confirmée part dans le même appel que sa photo, la douteuse reste — \(live)")
    assert(plan.fileCount == 5 && plan.bytes == 3_000 + 2_000 + 3_000 + 500 + 10, "— \(plan.bytes)")
    assert(plan.liveVideos == 1, "une vidéo de Live Photo dans le lot — \(plan.liveVideos)")
    assert(plan.folders == [
        "/NAS/Corbeille Keo",
        "/NAS/Corbeille Keo/2026-12-06 11h42",
        "/NAS/Corbeille Keo/2026-12-06 11h42/Autre",
        "/NAS/Corbeille Keo/2026-12-06 11h42/Perso",
        "/NAS/Corbeille Keo/2026-12-06 11h42/Perso/Photos Julien",
    ], "les dossiers à créer, un niveau à la fois, les parents d'abord — \(plan.folders)")
    assert(!plan.files.contains(folder), "jamais de dossier dans un lot")

    let jpegTwin = file(album + "/IMG_1.JPEG", mime: "image/jpeg", cid: "LIVE-1")
    let half = TrashPlan.make(pile: [still], namesakes: [still, jpegTwin, clip], at: moment)
    assert(half.files.map(\.name) == ["IMG_1.HEIC"],
           "le HEIC part, le JPEG du même nom reste : la vidéo reste avec lui")
    let already = TrashPlan.make(pile: [still, clip], namesakes: [still, clip], at: moment)
    assert(already.files.map(\.name) == ["IMG_1.HEIC", "IMG_1.MOV"], "pas de doublon de la vidéo")
    assert(TrashPlan.make(pile: [], namesakes: [], at: moment).isEmpty)

    let fr = Locale(identifier: "fr_FR")
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let asked = flat(TrashPlan.confirmation(fileCount: 42, bytes: 1_200_000_000, favourites: 3,
                                            notes: 2, liveVideos: 31, locale: fr))
    assert(asked.hasPrefix("42 fichiers · 1,2 Go iront dans « Corbeille Keo » sur la Freebox."), "— \(asked)")
    assert(asked.hasSuffix("Dont 3 favoris, 2 fichiers avec une note et 31 vidéos de Live Photos."),
           "la confirmation dit ce qui mérite d'être su — \(asked)")
    let plainAsk = flat(TrashPlan.confirmation(fileCount: 1, bytes: 10, favourites: 0, notes: 0,
                                               liveVideos: 0, locale: fr))
    assert(plainAsk.contains("1 fichier · ") && plainAsk.contains(" ira dans") && !plainAsk.contains("Dont"),
           "rien à signaler, rien de dit — \(plainAsk)")
    assert(TrashPlan.outcome(moved: 3, stayed: 0, vanished: 0) == "3 fichiers dans la corbeille")
    assert(TrashPlan.outcome(moved: 1, stayed: 2, vanished: 1)
           == "1 fichier dans la corbeille · 2 restés dans la pile · 1 introuvable")
    assert(TrashPlan.outcome(moved: 0, stayed: 2, vanished: 0) == "2 restés dans la pile")

    // --- The door, against a box on a string -----------------------------------------------
    let door = FakeBox.transport()
    let photos = "/NAS/Keo-test"
    FakeBox.state.reset { method, path in
        switch decodedRoute(path) {
        case "fs/ls/ " + photos:
            return (200, boxListing([
                boxEntry(photos + "/IMG_1.HEIC", size: 3_000),
                boxEntry(photos + "/IMG_1.MOV", size: 2_000),
                boxEntry(photos + "/Sous-dossier", type: "dir"),
                boxEntry(photos + "/raccourci.jpg", size: 10, link: true),
            ]))
        case "fs/info/ /NAS/Corbeille Keo":
            return (200, "{\"success\":true,\"result\":" + boxEntry("/NAS/Corbeille Keo", type: "dir") + "}")
        case "fs/info/ /NAS/Corbeille Keo/lien":
            return (200, "{\"success\":true,\"result\":"
                    + boxEntry("/NAS/Corbeille Keo/lien", type: "dir", link: true) + "}")
        case "fs/info/ /NAS/Corbeille Keo/fichier":
            return (200, "{\"success\":true,\"result\":" + boxEntry("/NAS/Corbeille Keo/fichier") + "}")
        case "fs/info/ /NAS/Corbeille Keo/absent":
            return (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        case "fs/mv/":
            return (200, "{\"success\":true,\"result\":{\"id\":57,\"state\":\"queued\"}}")
        case "fs/mkdir/":
            return (200, "{\"success\":true}")
        case "fs/tasks/57":
            return (200, "{\"success\":true,\"result\":{\"id\":57,\"state\":\"done\",\"error\":\"none\",\"nfiles_done\":2}}")
        default:
            return (404, "{\"success\":false,\"error_code\":\"invalid_request\",\"msg\":\"\(method) \(path)\"}")
        }
    }
    let listed = try await door.files(in: photos, token: "t")
    assert(listed.map(\.name) == ["IMG_1.HEIC", "IMG_1.MOV"],
           "un listing ne rend jamais un dossier ni un lien comme fichier — \(listed.map(\.name))")
    assert(listed[0].path == photos + "/IMG_1.HEIC" && listed[0].size == 3_000)

    let trash = try await door.folder(at: "/NAS/Corbeille Keo", token: "t")
    assert(trash?.path == "/NAS/Corbeille Keo", "la corbeille confirmée par fs/info")
    let missing = try await door.folder(at: "/NAS/Corbeille Keo/absent", token: "t")
    assert(missing == nil, "un dossier absent n'est pas une erreur, c'est rien")
    for refused in ["/NAS/Corbeille Keo/lien", "/NAS/Corbeille Keo/fichier"] {
        do {
            _ = try await door.folder(at: refused, token: "t")
            assertionFailure("« \(refused) » ne doit pas devenir un TrashFolder")
        } catch let refusal as TrashRefusal {
            assert(refusal == .notAFolder(refused), "— \(refusal)")
        }
    }
    let before = FakeBox.state.seen.count
    for outside in ["/NAS/Photos", "/NAS/Corbeille Keo/../Photos"] {
        do {
            _ = try await door.folder(at: outside, token: "t")
            assertionFailure("« \(outside) » ne doit jamais être une destination")
        } catch let refusal as TrashRefusal {
            assert(refusal == .outsideTheTrash(outside))
        }
    }
    assert(FakeBox.state.seen.count == before, "un chemin hors de la corbeille est refusé avant tout appel")

    guard let trash else { return }
    let task = try await door.move(listed, into: trash, token: "t")
    assert(task.value == 57)
    let move = FakeBox.state.seen.last!
    assert(move.method == "POST" && move.path == "fs/mv/", "— \(move.method) \(move.path)")
    assert(move.body?["mode"] as? String == "skip", "le mode est « skip », et rien d'autre")
    assert(move.body?["files"] as? [String] == listed.map { b64($0.path) },
           "les chemins partent tels que fs/ls les a rendus")
    assert(move.body?["dst"] as? String == b64("/NAS/Corbeille Keo"))
    assert(Set(move.body?.keys.map { $0 } ?? []) == ["files", "dst", "mode"], "aucun autre champ")
    let progress = try await door.task(task, token: "t")
    assert(progress.isOver && progress.filesDone == 2 && progress.error == "none")

    try await door.makeFolder(named: "2026-12-06 11h42", in: trash, token: "t")
    let mkdir = FakeBox.state.seen.last!
    assert(mkdir.method == "POST" && mkdir.path == "fs/mkdir/"
           && mkdir.body?["parent"] as? String == b64("/NAS/Corbeille Keo")
           && mkdir.body?["dirname"] as? String == "2026-12-06 11h42", "— \(String(describing: mkdir.body))")
    try await door.makeTrash(onVolume: "NAS", token: "t")
    let root = FakeBox.state.seen.last!
    assert(root.body?["parent"] as? String == b64("/NAS") && root.body?["dirname"] as? String == "Corbeille Keo",
           "le nom de la corbeille n'est pas un paramètre")
    let quiet = FakeBox.state.seen.count
    for bad in ["..", ".", "a/b", ""] {
        do {
            try await door.makeFolder(named: bad, in: trash, token: "t")
            assertionFailure("« \(bad) » ne doit pas devenir un dossier")
        } catch is TrashRefusal {}
    }
    do {
        try await door.makeTrash(onVolume: "..", token: "t")
        assertionFailure("« .. » n'est pas un volume")
    } catch is TrashRefusal {}
    do {
        _ = try await door.move([], into: trash, token: "t")
        assertionFailure("un lot vide ne part pas")
    } catch is TrashRefusal {}
    assert(FakeBox.state.seen.count == quiet, "un nom qui sortirait de la corbeille ne part jamais")

    // --- Before and after a move: only what the box shows --------------------------------
    let heic = file(photos + "/IMG_1.HEIC", size: 3_000)
    let movie = file(photos + "/IMG_1.MOV", mime: mov, size: 2_000)
    let replaced = file(photos + "/IMG_1.MOV", mime: mov, size: 9_999)
    let gone = file(photos + "/parti.jpg", mime: "image/jpeg", size: 1)
    let fresh = TrashPlan.stillThere([heic, replaced, gone], in: listed)
    assert(fresh.kept.map(\.item) == [heic] && fresh.changed == [replaced, gone],
           "un fichier remplacé ou disparu depuis l'index est écarté, pas déplacé")

    func listing(of folder: String, _ entries: [String]) async throws -> [ListedFile] {
        FakeBox.state.reset { _, path in
            decodedRoute(path) == "fs/ls/ " + folder ? (200, boxListing(entries))
                : (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        }
        return try await door.files(in: folder, token: "t")
    }
    let lot = "/NAS/Corbeille Keo/2026-12-06 11h42/Keo-test"
    let sourceAfter = try await listing(of: photos, [boxEntry(photos + "/IMG_1.MOV", size: 2_000)])
    let landed = try await listing(of: lot, [boxEntry(lot + "/IMG_1.HEIC", size: 3_000),
                                             boxEntry(lot + "/IMG_1.MOV", size: 2_000)])
    let judged = TrashPlan.verdict(for: [heic, movie, gone], source: sourceAfter, destination: landed)
    assert(judged.moved == [heic], "parti de la source, arrivé dans la corbeille : déplacé")
    assert(judged.stayed == [movie], "encore dans la source : resté, même si « skip » a trouvé un homonyme")
    assert(judged.vanished == [gone], "ni ici ni là : introuvable, compté à part")

    // Two names the box keeps apart and Swift's String equality does not: composed and
    // decomposed « é ». The pile names one; only that one may be moved.
    let composed = "\u{00E9}t\u{00E9}.jpg"
    let decomposed = "e\u{0301}te\u{0301}.jpg"
    assert(composed == decomposed, "le décor : Swift les tient pour égaux")
    let twins = try await listing(of: photos, [boxEntry(photos + "/" + composed, size: 42),
                                               boxEntry(photos + "/" + decomposed, size: 42)])
    assert(twins.count == 2, "la box rend les deux — \(twins.count)")
    let chosenTwin = file(photos + "/" + decomposed, mime: "image/jpeg", size: 42)
    let picked = TrashPlan.stillThere([chosenTwin], in: twins)
    assert(picked.kept.count == 1 && Array(picked.kept[0].listed.name.utf8) == Array(decomposed.utf8),
           "seul le fichier de la pile, octet pour octet, est retenu")
    let afterTwin = try await listing(of: photos, [boxEntry(photos + "/" + composed, size: 42)])
    let twinVerdict = TrashPlan.verdict(for: [chosenTwin], source: afterTwin, destination: [])
    assert(twinVerdict.stayed.isEmpty && twinVerdict.vanished.count == 1,
           "l'homonyme resté à la source ne fait pas croire que le fichier choisi est resté")

    // A move the box has not finished must not be judged.
    FakeBox.state.reset { _, path in
        guard path == "fs/tasks/" else { return (404, "{}") }
        return (200, "{\"success\":true,\"result\":["
                + "{\"id\":1,\"type\":\"mv\",\"state\":\"done\",\"dst\":\"/NAS/Corbeille Keo/a\"},"
                + "{\"id\":2,\"type\":\"mv\",\"state\":\"queued\",\"dst\":\"/NAS/Corbeille Keo/b\"},"
                + "{\"id\":3,\"type\":\"mv\",\"state\":\"paused\",\"dst\":\"\(b64("/NAS/Corbeille Keo/c"))\"},"
                + "{\"id\":4,\"type\":\"cp\",\"state\":\"running\",\"dst\":\"/NAS/Ailleurs\"}]}")
    }
    let unfinished = try await door.unfinishedMoves(token: "t")
    assert(unfinished.contains("/NAS/Corbeille Keo/b") && unfinished.contains("/NAS/Corbeille Keo/c")
           && !unfinished.contains("/NAS/Corbeille Keo/a") && !unfinished.contains("/NAS/Ailleurs"),
           "en file, en cours ou en pause : pas encore jugé ; fini ou étranger : ignoré — \(unfinished)")
    FakeBox.state.reset { _, _ in (200, "{\"success\":true}") }
    let idle = try await door.unfinishedMoves(token: "t")
    assert(idle.isEmpty, "une box sans tâche n'en invente pas")
    for broken in ["{\"success\":true,\"result\":[{\"id\":5,\"type\":\"mv\"}]}",
                   "{\"success\":true,\"result\":[{\"id\":6,\"type\":\"mv\",\"state\":\"queued\"}]}",
                   "{\"success\":true,\"result\":{\"id\":7}}"] {
        FakeBox.state.reset { _, _ in (200, broken) }
        do {
            let read = try await door.unfinishedMoves(token: "t")
            assertionFailure("une liste de tâches illisible n'est pas une liste vide — \(read)")
        } catch {}
    }

    var doubtful = TrashBatch.Outcome()
    doubtful.unsettled = 1
    assert(doubtful.summary == "Lot à vérifier au prochain lancement",
           "un déplacement non vérifié n'est jamais annoncé « rien déplacé » — \(doubtful.summary)")

    // --- The journal, on the real SQLite --------------------------------------------------
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-trash-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: home)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    let shot = Date(timeIntervalSince1970: 1_600_000_000)
    let stamp = FolderStamp.Completion(modified: Date(timeIntervalSince1970: 1_700_000_000),
                                       childCount: 2, mediaCount: 2, bytes: 5_000)
    let keep = file(photos + "/garder.jpg", mime: "image/jpeg", size: 700)
    let liveHeic = file(photos + "/IMG_1.HEIC", size: 3_000, cid: "LIVE-T")
    let liveMov = file(photos + "/IMG_1.MOV", mime: mov, size: 2_000, cid: "LIVE-T")
    let earlier: Double
    do {
        let first = IndexStore(directory: home)
        let generation = try await first.beginGeneration()
        try await first.commit([(liveMov, shot), (keep, shot)], in: photos,
                               generation: generation, stamp: stamp)
        // Arrives on a later pass, so it has an arrival row like a freshly copied file.
        try await first.commit([(liveHeic, shot)], in: photos, generation: generation, stamp: stamp)
        try await first.markLivePairs(in: photos)
        let arrived = try await first.arrivalsSince(0)
        assert(arrived == 1, "le décor : la photo est une arrivée — \(arrived)")
        try await first.discard([liveHeic])
        try await first.setFavourite([liveHeic], true)
        try await first.setNote("anniversaire", on: liveHeic)
        let pile = try await first.discards()
        assert(Set(pile.map(\.name)) == ["IMG_1.HEIC", "IMG_1.MOV"], "la vidéo est entrée avec sa photo")

        let namesakes = try await first.trashNamesakes(of: pile)
        let thePlan = TrashPlan.make(pile: pile, namesakes: namesakes, at: moment)
        assert(thePlan.files.count == 2 && thePlan.liveVideos == 1, "— \(thePlan.files.map(\.name))")
        let marks = try await first.marks(among: thePlan.files)
        assert(marks.favourites == 1 && marks.notes == 1, "la confirmation compte favori et note — \(marks)")

        earlier = Date().timeIntervalSince1970 - 60
        let step = thePlan.moves[0]
        try await first.recordTrashIntent(step.files, source: step.source,
                                          destination: step.destination, batch: thePlan.batch,
                                          at: earlier)
        // The app dies here, after the POST, before anything was settled.
    }

    let relaunched = IndexStore(directory: home)
    let launch = Date().timeIntervalSince1970
    try await relaunched.recordTrashIntent([keep], source: photos, destination: lot,
                                           batch: "en cours", at: launch + 1)
    let pending = try await relaunched.trashIntents(before: launch)
    assert(pending.map(\.file.name) == ["IMG_1.HEIC", "IMG_1.MOV"],
           "au lancement suivant, le journal rend le lot interrompu, pas celui en cours — \(pending.map(\.file.name))")
    assert(pending.allSatisfy { $0.source == photos && $0.destination.hasSuffix("/Keo-test") },
           "— \(pending.map(\.destination))")
    let journalled = try await relaunched.trashIntents()
    assert(journalled.count == 3, "le lot en cours est bien dans le journal")

    // What the box shows after the kill: the photo moved, its video did not.
    let afterKill = try await listing(of: photos, [boxEntry(photos + "/IMG_1.MOV", size: 2_000),
                                                   boxEntry(photos + "/garder.jpg", size: 700)])
    let inTrash = try await listing(of: pending[0].destination,
                                    [boxEntry(pending[0].destination + "/IMG_1.HEIC", size: 3_000)])
    let resumed = TrashPlan.verdict(for: pending.map(\.file), source: afterKill, destination: inTrash)
    assert(resumed.moved.map(\.name) == ["IMG_1.HEIC"] && resumed.stayed.map(\.name) == ["IMG_1.MOV"])
    let revision = try await relaunched.discardRevision()
    try await relaunched.settleTrash(resumed, source: photos)

    let index = try await relaunched.listing(photos)
    assert(!index.contains { $0.name == "IMG_1.HEIC" } && index.contains { $0.name == "IMG_1.MOV" }
           && index.contains { $0.name == "garder.jpg" },
           "l'index suit la box : la photo sort, la vidéo restée et le reste demeurent — \(index.map(\.name))")
    let left = try await relaunched.discardKeys()
    assert(left == [DiscardKey(liveMov)], "ce qui est resté attend dans la pile — \(left)")
    let unchanged = try await relaunched.isUnchanged(photos, modified: stamp.modified, childCount: 2)
    assert(!unchanged, "le dossier source perd son tampon : la prochaine passe le relit")
    let journal = try await relaunched.trashIntents()
    assert(journal.map(\.file.name) == ["garder.jpg"], "le journal du lot repris est soldé, pas l'autre — \(journal.map(\.file.name))")
    let moved = try await relaunched.discardRevision()
    assert(moved > revision, "la révision bouge : widget et rappels suivent")
    let arrivals = try await relaunched.arrivalsSince(0)
    assert(arrivals == 0, "l'arrivée de la photo partie ne hante plus « Derniers ajouts » — \(arrivals)")
    let favourites = try await relaunched.favourites()
    let note = try await relaunched.note(on: liveHeic)
    assert(favourites.contains { $0.path == liveHeic.path } && note == "anniversaire",
           "favori et note restent : une remise en place doit les retrouver")

    // Settling twice changes nothing; « Tout relire depuis zéro » keeps the journal.
    try await relaunched.settleTrash(resumed, source: photos)
    try await relaunched.forgetEverything()
    let all = try await relaunched.trashIntents()
    assert(all.count == 1, "le journal décrit le NAS, pas l'index")
    try await relaunched.settleTrash(TrashPlan.Verdict(stayed: all.map(\.file)), source: photos)
    let closed = try await relaunched.trashIntents()
    assert(closed.isEmpty)

    print("ok — corbeille : chemins, plan, Live Photos, porte (types, mode, refus), "
        + "vérification avant et après, journal et reprise")
}

/// The door's types cannot be made by hand: the compiler itself refuses it. Checked by asking
/// it — a snippet that fabricates a `ListedFile` or a `TrashFolder` from a path must not
/// compile, and one that only uses what the door hands out must, so a failure cannot be the
/// toolchain's.
func checkTrashTypesCannotBeForged() {
    let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-forge-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }

    func compiles(_ snippet: String) -> Bool {
        let file = work.appendingPathComponent("snippet.swift")
        try? snippet.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc", "-swift-version", "6", "-typecheck",
                             "Keo/Freebox/Item.swift", "Keo/Freebox/MediaSection.swift",
                             "Keo/Freebox/Transport.swift", "Keo/Freebox/FreeboxClient.swift",
                             "Keo/Freebox/TrashTransport.swift", "Keo/Media/LivePhotos.swift",
                             work.appendingPathComponent("fixture.swift").path, file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    let legit = """
    func use(_ door: TrashTransport) async throws {
        let files = try await door.files(in: "/NAS/Photos", token: "t")
        if let folder = try await door.folder(at: "/NAS/Corbeille Keo", token: "t") {
            _ = try await door.move(files, into: folder, token: "t")
        }
    }
    """
    let fixture = """
    import Foundation
    enum FakeDoor {
        static let door = TrashTransport(read: ReadOnlyTransport(session: .shared),
                                         base: URL(string: "http://x/")!)
        nonisolated(unsafe) static var folder: TrashFolder!
    }
    """
    try? fixture.write(to: work.appendingPathComponent("fixture.swift"), atomically: true, encoding: .utf8)
    assert(compiles(legit), "le témoin doit compiler, sinon les refus ci-dessous ne prouvent rien")
    let forgeries = [
        "let f = ListedFile(path: \"/NAS/a.jpg\", name: \"a.jpg\", size: 1, modified: nil, boxPath: \"x\")",
        "let t = TrashFolder(path: \"/NAS/Photos\", boxPath: \"L05BUy9QaG90b3M=\")",
        "let f = try JSONDecoder().decode(ListedFile.self, from: Data())",
        "let t = try JSONDecoder().decode(TrashFolder.self, from: Data())",
        "let d = FakeDoor.door; try await d.post(.move, 1, token: \"t\")",
        "let d = FakeDoor.door; _ = try await d.restore([], to: FakeDoor.folder, token: \"t\")",
    ]
    for forgery in forgeries {
        assert(!compiles("func forge() async throws {\n    \(forgery)\n}"), "ceci ne doit pas compiler : \(forgery)")
    }
    print("ok — corbeille : ListedFile et TrashFolder ne se fabriquent pas à la main")
}
