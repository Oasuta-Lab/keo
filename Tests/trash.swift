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
            let trashed = try await door.trashedFiles(in: folder, token: "t")
            if let first = trashed.first, let home = try await door.originalFolder(of: first, token: "t") {
                _ = try await door.restore(trashed, to: home, token: "t")
            }
        }
    }
    """
    let fixture = """
    import Foundation
    enum FakeDoor {
        static let door = TrashTransport(read: ReadOnlyTransport(session: .shared),
                                         base: URL(string: "http://x/")!)
        nonisolated(unsafe) static var folder: TrashFolder!
        nonisolated(unsafe) static var listed: [ListedFile] = []
        nonisolated(unsafe) static var trashed: [TrashedFile] = []
        nonisolated(unsafe) static var home: OriginalFolder!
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
        "let d = FakeDoor.door; _ = try await d.restore(FakeDoor.trashed, to: FakeDoor.folder, token: \"t\")",
        "let d = FakeDoor.door; _ = try await d.restore(FakeDoor.listed, to: FakeDoor.home, token: \"t\")",
        "let d = FakeDoor.door; _ = try await d.move(FakeDoor.trashed, into: FakeDoor.folder, token: \"t\")",
        "let d = FakeDoor.door; _ = try await d.move(FakeDoor.listed, into: FakeDoor.home, token: \"t\")",
        "let f = TrashedFile(path: \"/NAS/a.jpg\", name: \"a.jpg\", size: 1, original: \"/NAS/Photos/a.jpg\", boxPath: \"x\")",
        "let o = OriginalFolder(path: \"/NAS/Photos\", boxPath: \"L05BUy9QaG90b3M=\")",
        "let f = try JSONDecoder().decode(TrashedFile.self, from: Data())",
        "let o = try JSONDecoder().decode(OriginalFolder.self, from: Data())",
    ]
    for forgery in forgeries {
        assert(!compiles("func forge() async throws {\n    \(forgery)\n}"), "ceci ne doit pas compiler : \(forgery)")
    }
    print("ok — corbeille : ListedFile, TrashFolder, TrashedFile et OriginalFolder ne se fabriquent pas à la main")
}

/// The way back out of Keo's trash: the path it came from read in the trash itself, the door's
/// two new types and its one new gesture, the memory that lets a file come home without being
/// read again, and the journal in that direction too.
func checkTrashRestore() async throws {
    func file(_ path: String, mime: String = "image/heic", size: Int64 = 3_000,
              cid: String? = nil) -> Item {
        var item = Item(path: path, name: (path as NSString).lastPathComponent, isDirectory: false,
                        size: size, modified: nil, mimeType: mime)
        item.contentID = cid
        return item
    }
    let mov = "video/quicktime"
    let lot = "2026-12-06 11h42"
    let trash = "/NAS/Corbeille Keo/" + lot

    // --- The path back, read in the trash ---------------------------------------------------
    assert(KeoTrash.original(of: trash + "/Perso/Photos/a.jpg") == "/NAS/Perso/Photos/a.jpg")
    assert(KeoTrash.original(of: trash + "/vrac.txt") == "/NAS/vrac.txt",
           "un fichier de la racine du volume revient à la racine")
    for nowhere in ["/NAS/Corbeille Keo/a.jpg", trash, "/NAS/Corbeille Keo", "/NAS/Perso/a.jpg",
                    "/NAS/Corbeille Keo/../Perso/a.jpg"] {
        assert(KeoTrash.original(of: nowhere) == nil, "« \(nowhere) » n'a pas d'origine")
    }
    for source in ["/NAS", "/NAS/Perso", "/NAS/Perso/Photos Julien/2024"] {
        let there = TrashPlan.destination(for: source, batch: lot)! + "/x.jpg"
        assert(KeoTrash.original(of: there) == source + "/x.jpg",
               "l'aller et le retour se répondent — \(source)")
    }

    // --- What « Remettre en place » takes ----------------------------------------------------
    let shelf = trash + "/Perso"
    let still = file(shelf + "/IMG_7.HEIC")
    let clip = file(shelf + "/IMG_7.mov", mime: mov, size: 2_000)
    let stranger = file(shelf + "/IMG_8.MOV", mime: mov, size: 2_100)
    let elsewhere = file(trash + "/Autre/IMG_7.MOV", mime: mov, size: 2_200)
    let back = TrashPlan.restoring(still, among: [still, clip, stranger, elsewhere])
    assert(back.map(\.path) == ["/NAS/Perso/IMG_7.HEIC", "/NAS/Perso/IMG_7.mov"],
           "la photo revient avec la vidéo de son nom, du même dossier, rien d'autre — \(back.map(\.path))")
    assert(TrashPlan.restoring(clip, among: [still, clip]).map(\.name) == ["IMG_7.mov"],
           "une vidéo seule n'emmène pas la photo")
    assert(TrashPlan.restoring(file("/NAS/Perso/IMG_7.HEIC"), among: []).isEmpty,
           "hors de la corbeille, rien à remettre")

    // --- Words ------------------------------------------------------------------------------
    assert(TrashPlan.restored(moved: 3, taken: 0, homeless: 0, stayed: 0, vanished: 0)
           == "3 fichiers remis en place")
    assert(TrashPlan.restored(moved: 1, taken: 1, homeless: 2, stayed: 0, vanished: 1)
           == "1 fichier remis en place · 1 resté dans la corbeille : la place est prise · "
           + "2 restés dans la corbeille : le dossier n'existe plus · 1 introuvable")
    assert(TrashPlan.restored(moved: 0, taken: 1, homeless: 0, stayed: 0, vanished: 0)
           == "1 resté dans la corbeille : la place est prise", "rien remis : on ne dit que la raison")
    var back2 = TrashBatch.Outcome(direction: .fromTrash)
    back2.moved = [still]
    back2.taken = [clip]
    assert(back2.summary == "1 fichier remis en place · 1 resté dans la corbeille : la place est prise",
           "— \(back2.summary)")

    // --- The door: two types from the box, one gesture, one end in the trash ---------------
    let door = FakeBox.transport()
    let photosTrash = trash + "/Keo-test"
    FakeBox.state.reset { _, path in
        switch decodedRoute(path) {
        case "fs/ls/ " + photosTrash:
            return (200, boxListing([boxEntry(photosTrash + "/IMG_1.HEIC", size: 3_000),
                                     boxEntry(photosTrash + "/IMG_1.MOV", size: 2_000),
                                     boxEntry(photosTrash + "/sous-dossier", type: "dir"),
                                     boxEntry(photosTrash + "/lien.jpg", size: 9, link: true)]))
        case "fs/ls/ " + trash:
            return (200, boxListing([boxEntry(trash + "/Keo-test", type: "dir")]))
        case "fs/info/ " + photosTrash:
            return (200, "{\"success\":true,\"result\":" + boxEntry(photosTrash, type: "dir") + "}")
        case "fs/info/ " + trash:
            return (200, "{\"success\":true,\"result\":" + boxEntry(trash, type: "dir") + "}")
        case "fs/info/ /NAS/Keo-test":
            return (200, "{\"success\":true,\"result\":" + boxEntry("/NAS/Keo-test", type: "dir") + "}")
        case "fs/mv/":
            return (200, "{\"success\":true,\"result\":{\"id\":58}}")
        default:
            return (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        }
    }
    guard let folder = try await door.folder(at: photosTrash, token: "t") else {
        assertionFailure("le dossier de la corbeille doit être confirmé")
        return
    }
    let trashed = try await door.trashedFiles(in: folder, token: "t")
    assert(trashed.map(\.name) == ["IMG_1.HEIC", "IMG_1.MOV"],
           "ni dossier ni lien ne deviennent un TrashedFile — \(trashed.map(\.name))")
    assert(trashed.allSatisfy { $0.originalFolder == "/NAS/Keo-test" }, "— \(trashed.map(\.original))")
    let batchFolder = try await door.folder(at: trash, token: "t")!
    let loose = try await door.trashedFiles(in: batchFolder, token: "t")
    assert(loose.isEmpty, "un dossier de lot ne rend pas de fichier à remettre")

    guard let home = try await door.originalFolder(of: trashed[0], token: "t") else {
        assertionFailure("le dossier d'origine existe : il doit être confirmé")
        return
    }
    assert(home.path == "/NAS/Keo-test")
    let task = try await door.restore(trashed, to: home, token: "t")
    assert(task.value == 58)
    let move = FakeBox.state.seen.last!
    assert(move.method == "POST" && move.path == "fs/mv/")
    assert(move.body?["mode"] as? String == "skip", "le retour est en « skip » aussi")
    assert(move.body?["files"] as? [String] == trashed.map { b64($0.path) },
           "les fichiers partent de la corbeille, tels que fs/ls les a rendus")
    assert(move.body?["dst"] as? String == b64("/NAS/Keo-test"), "ils reviennent à leur dossier d'origine")
    assert(Set(move.body?.keys.map { $0 } ?? []) == ["files", "dst", "mode"], "aucun autre champ")

    // The folder the file came from is gone: nil, never created.
    FakeBox.state.reset { _, _ in (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}") }
    let gone = try await door.originalFolder(of: trashed[0], token: "t")
    assert(gone == nil, "un dossier d'origine disparu n'est pas une erreur, c'est rien")
    assert(FakeBox.state.seen.allSatisfy { $0.method == "GET" }, "et rien ne le recrée")

    // Another file's folder is not this one's origin, and is refused before any request.
    FakeBox.state.reset { _, path in
        switch decodedRoute(path) {
        case "fs/ls/ " + trash + "/Autre":
            return (200, boxListing([boxEntry(trash + "/Autre/b.pdf", size: 5)]))
        case "fs/info/ " + trash + "/Autre":
            return (200, "{\"success\":true,\"result\":" + boxEntry(trash + "/Autre", type: "dir") + "}")
        default: return (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        }
    }
    let other = try await door.trashedFiles(in: try await door.folder(at: trash + "/Autre", token: "t")!,
                                            token: "t")
    let quiet = FakeBox.state.seen.count
    do {
        _ = try await door.restore(trashed + other, to: home, token: "t")
        assertionFailure("un lot mêlé ne repart pas")
    } catch let refusal as TrashRefusal {
        assert(refusal == .notItsOrigin("/NAS/Keo-test"), "— \(refusal)")
    }
    do {
        _ = try await door.restore([], to: home, token: "t")
        assertionFailure("un retour vide ne part pas")
    } catch is TrashRefusal {}
    assert(FakeBox.state.seen.count == quiet, "refusé avant tout appel")

    // An origin inside the trash cannot be one.
    FakeBox.state.reset { _, path in
        switch decodedRoute(path) {
        case "fs/info/ " + trash + "/Corbeille Keo":
            return (200, "{\"success\":true,\"result\":" + boxEntry(trash + "/Corbeille Keo", type: "dir") + "}")
        case "fs/ls/ " + trash + "/Corbeille Keo/x":
            return (200, boxListing([boxEntry(trash + "/Corbeille Keo/x/c.jpg", size: 1)]))
        case "fs/info/ " + trash + "/Corbeille Keo/x":
            return (200, "{\"success\":true,\"result\":" + boxEntry(trash + "/Corbeille Keo/x", type: "dir") + "}")
        case "fs/info/ /NAS/Corbeille Keo/x":
            return (200, "{\"success\":true,\"result\":" + boxEntry("/NAS/Corbeille Keo/x", type: "dir") + "}")
        default: return (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        }
    }
    let nested = try await door.trashedFiles(in: try await door.folder(at: trash + "/Corbeille Keo/x", token: "t")!,
                                             token: "t")
    assert(nested.first?.originalFolder == "/NAS/Corbeille Keo/x", "le décor : une origine dans la corbeille")
    do {
        _ = try await door.originalFolder(of: nested[0], token: "t")
        assertionFailure("une origine dans la corbeille ne devient pas un OriginalFolder")
    } catch let refusal as TrashRefusal {
        assert(refusal == .notAFolder("/NAS/Corbeille Keo/x"), "— \(refusal)")
    }

    // --- Before the way back: same file, free place, byte for byte ------------------------
    let photos = "/NAS/Keo-test"
    let heic = file(photos + "/IMG_1.HEIC", size: 3_000)
    let movie = file(photos + "/IMG_1.MOV", mime: mov, size: 2_000)
    let changed = file(photos + "/IMG_1.MOV", mime: mov, size: 9_999)
    let fresh = TrashPlan.stillInTrash([heic, changed], from: photos, in: trashed)
    assert(fresh.kept.map(\.item) == [heic] && fresh.changed == [changed],
           "ce que la corbeille ne montre plus à l'identique ne repart pas")
    let wrongHome = TrashPlan.stillInTrash([heic], from: "/NAS/Ailleurs", in: trashed)
    assert(wrongHome.kept.isEmpty, "un fichier ne revient que vers le dossier que son chemin nomme")

    let composed = "\u{00E9}t\u{00E9}.jpg"
    let decomposed = "e\u{0301}te\u{0301}.jpg"
    FakeBox.state.reset { _, path in
        decodedRoute(path) == "fs/ls/ " + photos
            ? (200, boxListing([boxEntry(photos + "/IMG_1.MOV", size: 1), boxEntry(photos + "/" + composed, size: 1)]))
            : (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
    }
    let occupied = try await door.files(in: photos, token: "t")
    let places = TrashPlan.freePlaces([heic, movie, file(photos + "/" + decomposed, size: 1)],
                                      name: \.name, in: occupied)
    assert(places.free.map(\.name) == ["IMG_1.HEIC", decomposed] && places.taken == [movie],
           "la place est prise par le même nom, octet pour octet, quelle que soit la taille — "
           + "\(places.free.map(\.name)) / \(places.taken.map(\.name))")

    // --- The index on the real SQLite: out, then home again -------------------------------
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("keo-restore-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let shot = Date(timeIntervalSince1970: 1_600_000_000)
    let stamp = FolderStamp.Completion(modified: Date(timeIntervalSince1970: 1_700_000_000),
                                       childCount: 2, mediaCount: 2, bytes: 5_000)
    let liveHeic = file(photos + "/IMG_1.HEIC", size: 3_000, cid: "LIVE-R")
    let liveMov = file(photos + "/IMG_1.MOV", mime: mov, size: 2_000, cid: "LIVE-R")
    let destination = TrashPlan.destination(for: photos, batch: lot)!
    let earlier = Date().timeIntervalSince1970 - 60
    do {
        let store = IndexStore(directory: directory)
        let generation = try await store.beginGeneration()
        try await store.commit([(liveMov, shot)], in: photos, generation: generation, stamp: stamp)
        try await store.commit([(liveHeic, shot)], in: photos, generation: generation, stamp: stamp)
        try await store.markLivePairs(in: photos)
        let arrived = try await store.arrivalsSince(0)
        assert(arrived == 1, "le décor : la photo est une arrivée — \(arrived)")
        try await store.discard([liveHeic])
        try await store.setFavourite([liveHeic], true)

        try await store.settleTrash(TrashPlan.Verdict(moved: [liveHeic, liveMov]), source: photos)
        let emptied = try await store.listing(photos)
        assert(emptied.isEmpty, "le décor : les deux sont partis de l'index — \(emptied.map(\.name))")

        // « Annuler » journals the way back, then the app dies before settling.
        try await store.recordTrashIntent([liveHeic, liveMov], source: destination,
                                          destination: photos, batch: lot,
                                          direction: .fromTrash, at: earlier)
    }

    let relaunched = IndexStore(directory: directory)
    let launch = Date().timeIntervalSince1970
    let pending = try await relaunched.trashIntents(before: launch)
    assert(pending.count == 2 && pending.allSatisfy { $0.direction == .fromTrash
                                                       && $0.source == destination
                                                       && $0.destination == photos },
           "le journal se souvient du sens — \(pending.map(\.direction))")

    // What the box shows after the kill: the photo is home, the video's place was taken.
    let homeAfter: [ListedFile]
    let trashAfter: [ListedFile]
    FakeBox.state.reset { _, path in
        switch decodedRoute(path) {
        case "fs/ls/ " + photos: return (200, boxListing([boxEntry(photos + "/IMG_1.HEIC", size: 3_000)]))
        case "fs/ls/ " + destination: return (200, boxListing([boxEntry(destination + "/IMG_1.MOV", size: 2_000)]))
        default: return (404, "{\"success\":false,\"error_code\":\"path_not_found\",\"msg\":\"\"}")
        }
    }
    homeAfter = try await door.files(in: photos, token: "t")
    trashAfter = try await door.files(in: destination, token: "t")
    let verdict = TrashPlan.verdict(for: pending.map(\.file), source: trashAfter, destination: homeAfter)
    assert(verdict.moved.map(\.name) == ["IMG_1.HEIC"] && verdict.stayed.map(\.name) == ["IMG_1.MOV"],
           "même verdict dans l'autre sens : source = corbeille, destination = origine")

    let revision = try await relaunched.discardRevision()
    let before = Date().timeIntervalSince1970
    try await relaunched.settleRestore(verdict, into: photos)

    let index = try await relaunched.listing(photos)
    assert(index.map(\.name) == ["IMG_1.HEIC"], "la photo revenue retrouve sa ligne — \(index.map(\.name))")
    let row = index.first
    assert(row?.captureDate == shot, "sa date de prise de vue revient sans relecture — \(String(describing: row?.captureDate))")
    assert(row?.contentID == "LIVE-R", "son identifiant Live revient aussi")
    let newArrivals = try await relaunched.arrivalsSince(before)
    let allArrivals = try await relaunched.arrivalsSince(0)
    assert(newArrivals == 0 && allArrivals == 1,
           "l'arrivée revient avec sa date d'origine, pas en tête de « Derniers ajouts » — \(newArrivals)/\(allArrivals)")
    let pile = try await relaunched.discards()
    assert(pile.isEmpty, "remettre en place ne remet pas dans la pile")
    let favourites = try await relaunched.favourites()
    assert(favourites.contains { $0.path == liveHeic.path }, "le favori retrouve sa photo")
    let unchanged = try await relaunched.isUnchanged(photos, modified: stamp.modified, childCount: 2)
    assert(!unchanged, "le dossier perd son tampon : la prochaine passe le relit")
    let moved = try await relaunched.discardRevision()
    assert(moved > revision, "la révision bouge : widget et rappels suivent")
    let journal = try await relaunched.trashIntents()
    assert(journal.isEmpty, "le journal du retour est soldé — \(journal.map(\.file.name))")

    // The video stayed in the trash: its memory too, for a later try once the place is free.
    try await relaunched.settleRestore(TrashPlan.Verdict(moved: [liveMov]), into: photos)
    let both = try await relaunched.listing(photos)
    assert(Set(both.map(\.name)) == ["IMG_1.HEIC", "IMG_1.MOV"],
           "restée dans la corbeille, la vidéo gardait sa mémoire — \(both.map(\.name))")
    let video = both.first { $0.name == "IMG_1.MOV" }
    assert(video?.captureDate == shot, "— \(String(describing: video?.captureDate))")

    // A file Keo has no memory of — put there from the Finder — is left to the next pass.
    let stranger2 = file(photos + "/du-finder.jpg", mime: "image/jpeg", size: 77)
    try await relaunched.settleRestore(TrashPlan.Verdict(moved: [stranger2]), into: photos)
    let after = try await relaunched.listing(photos)
    assert(!after.contains { $0.name == "du-finder.jpg" }, "sans mémoire, rien n'est inventé dans l'index")

    // Settling twice changes nothing.
    try await relaunched.settleRestore(verdict, into: photos)
    let again = try await relaunched.listing(photos)
    let arrivalsAgain = try await relaunched.arrivalsSince(0)
    assert(again.count == 2 && arrivalsAgain == 1, "solder deux fois ne double rien")

    print("ok — corbeille, retour : chemin d'origine, types et geste de la porte, place prise, "
        + "dossier disparu, mémoire de l'index, arrivée datée d'origine, journal et reprise")
}
