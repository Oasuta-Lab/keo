// Checks for the logic that can silently lie, plus a guard on the one rule that must never
// be broken: Keo never destroys anything on the NAS, and the only thing it changes there is
// putting a file into its own trash.
//
// Run from the repo root:
//   rm -f /tmp/keocheck
//   (la commande complète, tenue à jour, est dans CLAUDE.md, section 2)
import Foundation

// MARK: - Keo only moves to its trash

/// Scans code, not prose: the doc comments name the very routes they forbid.
func strippingComments(_ source: String) -> String {
    source.split(separator: "\n", omittingEmptySubsequences: false)
        .map { line -> Substring in
            guard let comment = line.range(of: "//") else { return line }
            return line[line.startIndex..<comment.lowerBound]
        }
        .joined(separator: "\n")
}

/// One source file as the scan sees it: its folder at the root of the repo, its name, its code.
struct ScannedSource {
    let root: String
    let name: String
    let code: String
}

/// Every way a source tree can break the rule, as readable French sentences; empty when the
/// tree holds. Pure, so the check can be shown to bite on a tree made up for the occasion.
///
/// The structural guarantee it keeps from rotting: deleting, renaming, copying, overwriting
/// cannot be expressed anywhere; moving and creating a folder exist only in the door that
/// can only aim at Keo's trash; the only POSTs are the login handshake and that door; the
/// widget extension can reach nothing at all.
func trashDoorViolations(_ sources: [ScannedSource]) -> [String] {
    let door = "TrashTransport.swift"
    let forbiddenVerbs = ["\"PUT\"", "\"DELETE\"", "\"PATCH\"", "\"MOVE\"", "\"MKCOL\"", "\"COPY\""]
    let forbiddenRoutes = ["fs/rm", "fs/rename", "fs/cp", "fs/copy", "fs/delete", "fs/archive",
                           "fs/extract", "fs/chmod", "fs/repair", "fs/cat", "fs/hash"]
    let forbiddenModes = ["\"overwrite\"", "\"both\"", "\"recent\"", "overwrite"]
    let doorRoutes = ["fs/mv", "fs/mkdir"]
    let doorLiterals: Set<String> = ["fs/mkdir/", "fs/mv/", "fs/ls/", "fs/info/", "fs/tasks/"]

    var violations: [String] = []
    var postSites: [String] = []
    var bodySites: [String] = []

    for source in sources {
        let code = source.code
        let name = source.name

        if source.root == "KeoWidget" {
            for reach in ["fs/", "httpMethod", "URLSession", "FreeboxClient", "TrashTransport"]
            where code.contains(reach) {
                violations.append("\(name) (widget) atteint « \(reach) » : l'extension ne touche à rien")
            }
        }
        for verb in forbiddenVerbs where code.contains(verb) {
            violations.append("\(name) emploie \(verb)")
        }
        for route in forbiddenRoutes where code.contains(route) {
            violations.append("\(name) appelle \(route)")
        }
        for mode in forbiddenModes where code.contains(mode) {
            violations.append("\(name) contient \(mode) : seul le mode « skip » existe")
        }
        if name != door {
            for route in doorRoutes where code.contains(route) {
                violations.append("\(name) appelle \(route) hors de \(door)")
            }
            for type in ["extension ListedFile", "extension TrashFolder", "extension TrashedFile",
                         "extension OriginalFolder", "extension TrashTransport"]
            where code.contains(type) {
                violations.append("\(name) étend un type de la porte : \(type)")
            }
        }
        let methods = code.components(separatedBy: "httpMethod").count - 1
        if methods > 0 {
            postSites += Array(repeating: name, count: methods)
            let posts = code.components(separatedBy: "httpMethod = \"POST\"").count - 1
            if posts != methods { violations.append("\(name) règle httpMethod sur autre chose que POST") }
        }
        let bodies = code.components(separatedBy: "httpBody").count - 1
        bodySites += Array(repeating: name, count: bodies)

        guard name == door else { continue }
        var literals: Set<String> = []
        var rest = code[...]
        while let start = rest.range(of: "\"fs/") {
            let tail = rest[start.upperBound...]
            let end = tail.firstIndex(where: { $0 == "\\" || $0 == "\"" || $0 == "?" }) ?? tail.endIndex
            literals.insert("fs/" + tail[..<end])
            rest = tail[end...]
        }
        if !literals.isSubset(of: doorLiterals) {
            violations.append("\(door) connaît des routes en trop : \(literals.subtracting(doorLiterals).sorted())")
        }
        let modes = code.components(separatedBy: "mode").count - 1
        if modes != 1 || !code.contains("let mode = \"skip\"") {
            violations.append("\(door) doit fixer un seul mode, « skip »")
        }
        let inits = code.split(separator: "\n").filter { $0.contains("init(") || $0.contains("init?(") }
        if inits.count != 4 || !inits.allSatisfy({ $0.contains("fileprivate init?(_ entry: BoxEntry)") }) {
            violations.append("\(door) : ListedFile, TrashFolder, TrashedFile et OriginalFolder "
                              + "ne se construisent que depuis la box")
        }
        // Every move has one end in the trash, and the types say which: what a fresh listing
        // shows goes *into* a folder of the trash, what a listing of the trash shows goes back
        // to the folder its path names. Any other pairing — or a third move — is refused.
        let allowedMoves = ["(_ files: [ListedFile], into folder: TrashFolder, token: String)",
                            "(_ files: [TrashedFile], to folder: OriginalFolder, token: String)"]
        let functions = code.components(separatedBy: "func ").dropFirst()
        let moving = functions.filter { $0.contains("send(.move") }
        let signatures = moving.compactMap { body -> String? in
            guard let open = body.firstIndex(of: "("), let close = body.firstIndex(of: ")") else { return nil }
            return String(body[open...close])
        }
        if code.components(separatedBy: "send(.move").count - 1 != 2 || signatures.sorted() != allowedMoves.sorted() {
            violations.append("\(door) : un déplacement doit aller d'un ListedFile vers un TrashFolder, "
                              + "ou d'un TrashedFile vers son OriginalFolder, trouvé : \(signatures)")
        }
        if !code.contains("notItsOrigin") {
            violations.append("\(door) : restore doit refuser un dossier qui n'est pas l'origine du fichier")
        }
        for (type, guardCall) in [("struct TrashFolder", "KeoTrash.contains(path)"),
                                  ("struct TrashedFile", "KeoTrash.original(of: path)"),
                                  ("struct OriginalFolder", "!KeoTrash.contains(path)")] {
            let body = code.components(separatedBy: type).dropFirst().first?
                .components(separatedBy: "\n}").first ?? ""
            if !body.contains(guardCall) {
                violations.append("\(door) : \(type) doit vérifier \(guardCall)")
            }
        }
    }

    if postSites.sorted() != ["Transport.swift", door] {
        violations.append("les POST autorisés sont le login et la porte de la corbeille, trouvés dans : \(postSites.sorted())")
    }
    if bodySites.sorted() != ["Transport.swift", door] {
        violations.append("un corps de requête n'existe que dans le login et la porte, trouvé dans : \(bodySites.sorted())")
    }
    return violations
}

func scannedSources() -> [ScannedSource] {
    var sources: [ScannedSource] = []
    for root in ["Keo", "KeoWidget"] {
        guard let walker = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil)
        else {
            assertionFailure("\(root) introuvable — lance le check depuis la racine du dépôt")
            return []
        }
        for case let file as URL in walker where file.pathExtension == "swift" {
            guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
            sources.append(ScannedSource(root: root, name: file.lastPathComponent,
                                         code: strippingComments(raw)))
        }
    }
    return sources
}

func checkKeoOnlyMovesToItsTrash() {
    let sources = scannedSources()
    // L'extension widget compte autant que l'app : un répertoire non parcouru rendrait la
    // garantie déclarative au lieu de structurelle.
    assert(sources.count > 5, "le scan n'a vu que \(sources.count) fichiers, il a dû rater l'arbre")
    assert(sources.contains { $0.root == "KeoWidget" }, "le scan n'a pas lu KeoWidget/")
    assert(sources.contains { $0.name == "TrashTransport.swift" }, "la porte de la corbeille a disparu du scan")
    let found = trashDoorViolations(sources)
    assert(found.isEmpty, "la règle du NAS est enfreinte :\n" + found.joined(separator: "\n"))

    // Le check doit mordre : chaque façon d'enfreindre la règle, glissée dans une copie de
    // l'arbre réel, doit être nommée.
    func breaking(_ name: String, root: String = "Keo", _ code: String) -> [String] {
        trashDoorViolations(sources + [ScannedSource(root: root, name: name, code: code)])
    }
    func patched(_ change: (String) -> String) -> [String] {
        trashDoorViolations(sources.map {
            $0.name == "TrashTransport.swift"
                ? ScannedSource(root: $0.root, name: $0.name, code: change($0.code)) : $0
        })
    }
    assert(breaking("Purge.swift", "let route = \"fs/rm/\"").contains { $0.contains("fs/rm") },
           "un fs/rm hors de la porte doit faire échouer le check")
    assert(!patched { $0 + "\nlet route = \"fs/rm/\"" }.isEmpty,
           "un fs/rm dans la porte elle-même doit faire échouer le check")
    assert(breaking("Sneaky.swift", "var r = URLRequest(url: u); r.httpMethod = \"POST\"")
               .contains { $0.contains("POST autorisés") },
           "un POST en dehors des deux fichiers autorisés doit faire échouer le check")
    assert(!breaking("Sneaky.swift", "r.httpMethod = verb").isEmpty,
           "un verbe HTTP passé en variable doit faire échouer le check")
    assert(!breaking("Mover.swift", "let route = \"fs/mv/\"").isEmpty,
           "fs/mv hors de la porte doit faire échouer le check")
    assert(!breaking("Folders.swift", "let route = \"fs/mkdir/\"").isEmpty,
           "fs/mkdir hors de la porte doit faire échouer le check")
    for (name, code) in [("Rename.swift", "\"fs/rename/\""), ("Copy.swift", "\"fs/cp/\""),
                         ("Zip.swift", "\"fs/archive/\""), ("Verb.swift", "m = \"DELETE\""),
                         ("Put.swift", "m = \"PUT\""), ("Patch.swift", "m = \"PATCH\"")] {
        assert(!breaking(name, code).isEmpty, "\(name) doit faire échouer le check")
    }
    assert(!patched { $0.replacingOccurrences(of: "[TrashedFile], to folder: OriginalFolder",
                                              with: "[ListedFile], to folder: OriginalFolder") }.isEmpty,
           "un retour qui part d'un fichier hors de la corbeille doit faire échouer le check")
    assert(!patched { $0.replacingOccurrences(of: "[TrashedFile], to folder: OriginalFolder",
                                              with: "[TrashedFile], to folder: TrashFolder") }.isEmpty,
           "un retour qui reste dans la corbeille doit faire échouer le check")
    assert(!patched { $0 + "\nfunc shuffle() async throws { try await send(.move, 1, token: \"t\") }" }.isEmpty,
           "un troisième déplacement dans la porte doit faire échouer le check")
    assert(!patched { $0.replacingOccurrences(of: "let original = KeoTrash.original(of: path)",
                                              with: "let original = Optional(path)") }.isEmpty,
           "un TrashedFile qui ne vient pas de la corbeille doit faire échouer le check")
    assert(!patched { $0.replacingOccurrences(of: "!KeoTrash.contains(path),", with: "") }.isEmpty,
           "un OriginalFolder dans la corbeille doit faire échouer le check")
    assert(!patched { $0.replacingOccurrences(of: "throw TrashRefusal.notItsOrigin(folder.path)",
                                              with: "throw TrashRefusal.nothingToMove")
                         .replacingOccurrences(of: "case notItsOrigin", with: "case other")
                         .replacingOccurrences(of: "case .notItsOrigin", with: "case .other") }.isEmpty,
           "un retour qui accepte n'importe quel dossier doit faire échouer le check")
    assert(!patched { $0 + "\nstruct Loose { init(path: String) {} }" }.isEmpty,
           "un cinquième constructeur dans la porte doit faire échouer le check")
    assert(!breaking("Widen.swift", "extension TrashedFile { init(p: String) {} }").isEmpty,
           "étendre TrashedFile hors de la porte doit faire échouer le check")
    for mode in ["overwrite", "both", "recent"] {
        assert(!patched { $0.replacingOccurrences(of: "\"skip\"", with: "\"\(mode)\"") }.isEmpty,
               "le mode \(mode) doit faire échouer le check")
    }
    assert(!patched { $0.replacingOccurrences(of: "case move = \"fs/mv/\"",
                                             with: "case move = \"fs/mv/\"\n case wipe = \"fs/rm/\"") }.isEmpty,
           "une route de plus dans la porte doit faire échouer le check")
    assert(!patched { $0.replacingOccurrences(of: "fileprivate init?(_ entry: BoxEntry)",
                                             with: "init?(_ entry: BoxEntry)") }.isEmpty,
           "un ListedFile fabricable à la main doit faire échouer le check")
    assert(!breaking("Helper.swift", "extension ListedFile { init(p: String) {} }").isEmpty,
           "une extension qui fabriquerait un ListedFile doit faire échouer le check")
    assert(!breaking("Spy.swift", root: "KeoWidget", "let s = URLSession.shared").isEmpty,
           "le widget qui touche au réseau doit faire échouer le check")
    assert(!breaking("Body.swift", "r.httpBody = data").isEmpty,
           "un corps de requête hors des deux fichiers doit faire échouer le check")
}

checkKeoOnlyMovesToItsTrash()
checkPrefetchWindow()
checkDeepLinks()
checkBreadcrumb()
checkClimb()
checkFrontPage()
checkReadableVeil()
checkYearTurn()
checkKeoColoursRead()
checkPhotoLight()
checkStatusBarOnPhoto()
checkHumanDates()
checkFilenameDates()

// MARK: - Le jeton d'application se synchronise

/// A source scan for the same reason as above: both ways of breaking a synchronizable item fail
/// by doing nothing at all — no error, no log, just a device that asks for the box button again.
/// A `…ThisDeviceOnly` class never leaves the device, and a query without `Synchronizable` is
/// blind to half the keychain, the attribute being part of the item's primary key.
func checkTheAppTokenCanSync() {
    let file = URL(fileURLWithPath: "Keo/App/Keychain.swift")
    guard let raw = try? String(contentsOf: file, encoding: .utf8) else {
        assertionFailure("Keychain.swift introuvable — lance le check depuis la racine du dépôt")
        return
    }
    let source = strippingComments(raw)
    assert(!source.contains("ThisDeviceOnly"),
           "une classe ThisDeviceOnly ne se synchronise pas, et le refuse en silence")
    assert(source.contains("kSecAttrSynchronizableAny"),
           "lire ou supprimer sans Synchronizable: Any laisse passer un jeton de l'autre nature")
}

checkTheAppTokenCanSync()

// MARK: - Les deux copies du manifeste

/// L'extension porte sa propre copie de `WidgetManifest`, parce que partager le fichier
/// demanderait de le sortir du groupe synchronisé de l'app. Une copie qui dérive, c'est un
/// widget qui décode dans le vide sans rien dire : les deux sont donc comparées à l'octet.
func checkTheManifestCopiesMatch() {
    let app = "Keo/Media/WidgetManifest.swift"
    let widget = "KeoWidget/WidgetManifest.swift"
    guard let inApp = try? Data(contentsOf: URL(fileURLWithPath: app)),
          let inWidget = try? Data(contentsOf: URL(fileURLWithPath: widget)) else {
        assertionFailure("copies du manifeste introuvables — lance le check depuis la racine")
        return
    }
    assert(inApp == inWidget,
           "\(app) et \(widget) ont divergé : le widget décoderait dans le vide")
    assert(inApp.count > 200,
           "le manifeste fait \(inApp.count) octets, le scan a dû lire le mauvais fichier")
}

checkTheManifestCopiesMatch()

/// Même raison pour le thème : l'extension en porte sa copie, et deux voiles qui divergent
/// donnent un widget qui ne ressemble plus à l'app sans que rien ne le signale.
func checkTheThemeCopiesMatch() {
    let app = "Keo/UI/Theme.swift"
    let widget = "KeoWidget/Theme.swift"
    guard let inApp = try? Data(contentsOf: URL(fileURLWithPath: app)),
          let inWidget = try? Data(contentsOf: URL(fileURLWithPath: widget)) else {
        assertionFailure("copies du thème introuvables — lance le check depuis la racine")
        return
    }
    assert(inApp == inWidget,
           "\(app) et \(widget) ont divergé : le widget cesserait de ressembler à l'app")
    assert(inApp.count > 200,
           "le thème fait \(inApp.count) octets, le scan a dû lire le mauvais fichier")
}

checkTheThemeCopiesMatch()

/// Troisième fichier dupliqué vers l'extension, même raison : une règle de pluriel qui dérive
/// donne « 0 photos » dans un widget et « 0 photo » dans l'app, sans que rien ne le signale.
func checkThePluralCopiesMatch() {
    let app = "Keo/Media/Plural.swift"
    let widget = "KeoWidget/Plural.swift"
    guard let inApp = try? Data(contentsOf: URL(fileURLWithPath: app)),
          let inWidget = try? Data(contentsOf: URL(fileURLWithPath: widget)) else {
        assertionFailure("copies de la règle de pluriel introuvables — lance le check depuis la racine")
        return
    }
    assert(inApp == inWidget, "\(app) et \(widget) ont divergé : deux règles de pluriel")
    assert(inApp.count > 200, "le fichier fait \(inApp.count) octets, le scan a lu le mauvais")
}

checkThePluralCopiesMatch()

/// Quatrième duplication vers l'extension, mais une logique et non un fichier entier : le
/// widget recopie le décodage de `ImageDecoding.downsample(fileAt:)` sans pouvoir partager le
/// fichier. Les deux copies avaient déjà divergé une fois, chacune ayant un garde que l'autre
/// n'avait pas. On compare donc les décisions de décodage — les options `kCGImageSource…` et
/// les gardes — plutôt que les octets.
func checkTheDownsampleLogicMatches() {
    func read(_ path: String) -> String {
        guard let raw = try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8) else {
            assertionFailure("\(path) introuvable — lance le check depuis la racine")
            return ""
        }
        return strippingComments(raw)
    }

    /// Chaque ligne portant une option ImageIO, réduite à « clé=valeur » pour survivre aux
    /// différences de forme (`options[…] = true` côté app, `…: true,` côté widget).
    func decisions(_ source: String) -> Set<String> {
        var found: Set<String> = []
        for line in source.split(separator: "\n") {
            guard let start = line.range(of: "kCGImageSource") else { continue }
            let key = line[start.lowerBound...].prefix { $0.isLetter || $0.isNumber }
            let rest = line[start.lowerBound...].dropFirst(key.count)
            let value = ["true", "false", "maxPixel"].first { rest.contains($0) } ?? "?"
            found.insert("\(key)=\(value)")
        }
        return found
    }

    let app = read("Keo/Media/ImageDecoding.swift")
    let widget = read("KeoWidget/KeoWidget.swift")

    let inApp = decisions(app)
    assert(inApp.count >= 5, "le scan n'a vu que \(inApp.count) options côté app — mauvais fichier ?")
    assert(inApp == decisions(widget),
           "les options de décodage ont divergé — app : \(inApp.sorted()), "
           + "widget : \(decisions(widget).sorted())")

    // Les gardes ne portent pas de `kCGImageSource` : vérifiés par présence. Celui sur
    // `maxPixel` n'existe que côté widget, où une proposition de taille nulle arrive vraiment.
    assert(app.contains("image.width > 16"), "le garde « width > 16 » a disparu côté app")
    assert(widget.contains("image.width > 16"), "le garde « width > 16 » a disparu côté widget")
    assert(widget.contains("maxPixel > 0"), "le garde « maxPixel > 0 » a disparu du widget")
}

checkTheDownsampleLogicMatches()

checkPreviewProbeTrust()
checkTruncatedJPEGProbe()
checkOpaqueHEICThumbnailIsJPEG()
checkTransparentThumbnailStaysPNG()
checkOpaquePNGsInCacheAreReencoded()
checkFrenchPlural()
try await checkRecentKinds()
try await checkArrivalDate()
checkWalkSummary()
checkIndexingLine()
try await checkLastPass()
try await checkSweepCounts()
try await checkUnseenArrivals()

// MARK: - Envelope

struct Entry: Decodable {
    let path: String
    let name: String
    let type: String
    let mimetype: String?
    let size: Int64?
}
struct Listing: Decodable { let entries: [Entry] }

let listing = """
{"success":true,"result":{"entries":[
  {"path":"L05BUw==","name":"NAS","type":"dir","mimetype":"inode/directory","size":4096},
  {"path":"L0Rpc3F1ZSBkdXIvYW/DqQ==","name":"aoé.jpg","type":"file","mimetype":"image/jpeg","size":1234}
]}}
"""
let entries = try Envelope.unwrap(Data(listing.utf8), as: Listing.self).entries
assert(entries.count == 2, "fs/ls renvoie result = {entries: [...]}, pas un tableau nu")
assert(entries[1].size == 1234)

do {
    _ = try Envelope.unwrap(Data("""
    {"success":false,"msg":"Vous devez vous connecter","error_code":"auth_required","result":{}}
    """.utf8), as: Listing.self)
    assertionFailure("un envelope success:false doit lever")
} catch let error as FreeboxError {
    assert(error.isSessionProblem, "auth_required doit déclencher une réouverture de session")
    assert(error.errorDescription == "Vous devez vous connecter")
}

// Le refus que la box oppose à l'application, par opposition à la session périmée.
do {
    _ = try Envelope.unwrap(Data("""
    {"success":false,"msg":"Erreur d'authentification de l'application","error_code":"invalid_token","result":{}}
    """.utf8), as: Listing.self)
    assertionFailure("un envelope success:false doit lever")
} catch let error as FreeboxError {
    assert(error.isAuthorizationLost, "invalid_token est une révocation, pas une session expirée")
    assert(!error.isSessionProblem, "rouvrir une session n'y changerait rien")
    assert(error.apiCode == "invalid_token", "le code doit rester lisible pour la trace")
}

// Ce que la poignée de main doit considérer comme un refus. La liste blanche de codes y est
// trop courte : l'ouverture de session ne demande que la reconnaissance du jeton, donc tout
// refus nommé y est définitif. `ratelimited` est la seule exception, parce qu'il se lève seul
// et que le prendre pour une révocation enverrait appuyer sur ✓ pour rien.
for code in ["invalid_token", "pending_token", "new_apps_denied", "insufficient_rights",
             "un_code_que_free_ajoutera_demain"] {
    assert(FreeboxError.api(code: code, message: "").refusesTheApplication,
           "\(code) refusé à l'ouverture de session est définitif")
}
assert(!FreeboxError.api(code: "ratelimited", message: "").refusesTheApplication,
       "ratelimited est temporaire : il ne doit pas déclencher de réassociation")
assert(!FreeboxError.http(403).refusesTheApplication,
       "un 403 sans enveloppe ne nomme rien — on ne devine pas")
assert(!FreeboxError.noFileAccess.refusesTheApplication,
       "le jeton est bon, c'est la permission « Accès aux fichiers » qui manque")

// MARK: - Chemins base64

for path in ["/", "/NAS", "/NAS/Photos/Noël 2024", "/NAS/aoé"] {
    let encoded = FreeboxPath.encode(path)
    assert(!encoded.contains("/"), "le base64 ne doit pas ajouter de segment : \(encoded)")
    assert(!encoded.contains("+") && !encoded.contains("="), "tout est percent-encodé : \(encoded)")
    assert(FreeboxPath.decode(encoded.removingPercentEncoding!) == path, "aller-retour cassé : \(path)")
}
assert(FreeboxPath.decode("L0Rpc3F1ZSBkdXIvYW/DqQ==") == "/Disque dur/aoé")

let base = URL(string: "http://mafreebox.freebox.fr/api/v16/")!
let url = FreeboxPath.url(base: base, suffix: "fs/ls/" + FreeboxPath.encode("/"))
assert(url.absoluteString == "http://mafreebox.freebox.fr/api/v16/fs/ls/Lw%3D%3D",
       "le base64 encodé doit passer tel quel — obtenu \(url.absoluteString)")
assert(!url.absoluteString.contains("%25"),
       "appendingPathComponent ré-encodait le %, la box répondait invalid_request")

// MARK: - Classification et découpage

func item(_ path: String, dir: Bool = false, mime: String? = nil) -> Item {
    Item(path: path, name: (path as NSString).lastPathComponent, isDirectory: dir,
         size: 0, modified: nil, mimeType: mime)
}

assert(item("/NAS", dir: true, mime: "inode/directory").kind == .folder)
assert(item("/a/x.jpg", mime: "image/jpeg").kind == .image)
assert(item("/a/clip.MOV").kind == .video, "sans mimetype on retombe sur l'extension")
assert(item("/a/scan.CR3").kind == .image, "les RAW comptent comme des photos")
assert(item("/a/notes.pdf", mime: "application/pdf").kind == .other)
// Un dessin vectoriel s'annonce `image/*` et n'est pas une photo. Rien ici ne sait le rendre
// — ImageIO ne connaît pas le format du tout — et compté comme photo il remonte en tête de la
// timeline et de « Dernières photos » sous la forme d'une case grise qui n'arrive jamais.
assert(item("/a/logo.svg", mime: "image/svg+xml").kind == .other,
       "le mime dit image : c'est l'extension qui doit trancher, et avant lui")
assert(item("/a/LOGO.SVG", mime: "image/svg+xml").kind == .other, "casse indifférente")
assert(item("/a/planche.ai").kind == .other)
assert(!item("/a/logo.svg", mime: "image/svg+xml").isMedia,
       "sinon la file des dates de prise de vue lui offre un aller-retour réseau pour rien")
assert(item("/a/vraie.png", mime: "image/png").kind == .image,
       "les images matricielles restent des photos")
assert(item("/a/x.jpg", mime: "image/jpeg").isMedia)
assert(!item("/a/notes.pdf", mime: "application/pdf").isMedia)

let contents = FolderContents([
    item("/NAS/Photos", dir: true), item("/a/x.jpg", mime: "image/jpeg"),
    item("/a/clip.mp4", mime: "video/mp4"), item("/a/notes.pdf", mime: "application/pdf"),
])
assert(contents.folders.count == 1)
assert(contents.media.count == 2, "images et vidéos vont dans la grille")
assert(contents.documents.count == 1)
assert(contents.selectableCount == 3, "tout sauf les dossiers est sélectionnable")
assert(contents.selectable.map(\.name) == ["clip.mp4", "x.jpg", "notes.pdf"],
       "l'ordre de sélection suit l'ordre affiché : médias triés puis documents, "
     + "et sans date le tri retombe sur le nom")
assert(FolderContents([]).isEmpty)

// MARK: - Regroupement en sections pour la timeline

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(secondsFromGMT: 0)!
let fr = Locale(identifier: "fr_FR")

func onDay(_ iso: String, _ name: String) -> Item {
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.timeZone = TimeZone(secondsFromGMT: 0)
    parser.dateFormat = "yyyy-MM-dd"
    // Capture date, not mtime: the timeline only ever looks at when the shutter fired.
    return Item(path: "/a/\(name)", name: name, isDirectory: false, size: 0,
                modified: nil, mimeType: "image/jpeg",
                captureDate: parser.date(from: iso))
}

let acrossMonths = MediaGrouping.sections(from: [
    onDay("2024-08-20", "a.jpg"), onDay("2024-08-02", "b.jpg"),
    onDay("2024-07-15", "c.jpg"),
    onDay("2023-12-25", "d.jpg"),
], calendar: utc, locale: fr)

assert(acrossMonths.map(\.id) == ["2024-08", "2024-07", "2023-12"],
       "une section par mois, dans l'ordre reçu — \(acrossMonths.map(\.id))")
assert(acrossMonths.map { $0.items.count } == [2, 1, 1])
assert(acrossMonths.map(\.startIndex) == [0, 2, 3],
       "startIndex situe la section dans le tableau plat, pour le préchargement")
assert(acrossMonths[0].year == "2024" && acrossMonths[1].year == nil,
       "l'année ne s'affiche qu'au changement d'année")
assert(acrossMonths[2].year == "2023")
assert(acrossMonths[0].title.contains("2024"), "titre localisé — \(acrossMonths[0].title)")

// Un seul mois et beaucoup de photos : le mois seul ne regrouperait rien.
let holiday = (1...25).map { onDay(String(format: "2024-08-%02d", ($0 % 20) + 1), "p\($0).jpg") }
let byDay = MediaGrouping.sections(from: holiday, calendar: utc, locale: fr)
assert(byDay.count > 1, "un dossier tenant dans un mois se regroupe par jour")
assert(byDay[0].id.count == 10, "clé au jour près — \(byDay[0].id)")

// Peu de photos dans un seul mois : pas la peine de découper.
let few = MediaGrouping.sections(from: [onDay("2024-08-20", "a.jpg"), onDay("2024-08-21", "b.jpg")],
                                 calendar: utc, locale: fr)
assert(few.map(\.id) == ["2024-08"], "sous le seuil, on garde le mois")

// Les fichiers sans date restent navigables.
let undated = MediaGrouping.sections(from: [
    onDay("2024-08-20", "a.jpg"),
    Item(path: "/a/x.jpg", name: "x.jpg", isDirectory: false, size: 0,
         modified: nil, mimeType: "image/jpeg"),
], calendar: utc, locale: fr)
assert(undated.map(\.id) == ["2024-08", MediaGrouping.undatedID],
       "les sans-date forment leur propre section plutôt que d'être perdus")
assert(undated.last?.year == nil, "pas d'année pour les sans-date")

assert(MediaGrouping.sections(from: [], calendar: utc, locale: fr).isEmpty)

// La section d'une photo, pour ramener la grille sous la visionneuse.
assert(MediaSection.containing(0, in: acrossMonths)?.id == "2024-08")
assert(MediaSection.containing(1, in: acrossMonths)?.id == "2024-08",
       "la dernière photo d'une section est encore à elle")
assert(MediaSection.containing(2, in: acrossMonths)?.id == "2024-07",
       "la première photo d'une section ouvre la suivante")
assert(MediaSection.containing(3, in: acrossMonths)?.id == "2023-12")
assert(MediaSection.containing(4, in: acrossMonths) == nil, "au-delà du tableau, rien")
assert(MediaSection.containing(-1, in: acrossMonths) == nil)
assert(MediaSection.containing(0, in: []) == nil, "sans sections (tri par nom), rien")
for (index, item) in byDay.flatMap(\.items).enumerated() {
    let found = MediaSection.containing(index, in: byDay)
    assert(found?.items.contains(item) == true,
           "chaque photo retrouve sa section par dichotomie — \(item.name)")
}

// MARK: - Reprise de l'indexation quand un dossier change

let indexedAt = Date(timeIntervalSince1970: 1_700_000_000)

assert(FolderStamp.isUnchanged(recorded: indexedAt.timeIntervalSince1970, modified: indexedAt),
       "un dossier intact est ignoré, sans même être listé")

// Le cas qui compte : on ajoute des photos, la mtime du dossier bouge.
let afterAdding = Date(timeIntervalSince1970: 1_700_000_900)
assert(!FolderStamp.isUnchanged(recorded: indexedAt.timeIntervalSince1970, modified: afterAdding),
       "ajouter des photos doit forcer un nouveau passage sur le dossier")

assert(FolderStamp.isUnchanged(recorded: indexedAt.timeIntervalSince1970,
                               modified: indexedAt.addingTimeInterval(0.4)),
       "le bruit sous la seconde ne doit pas provoquer de relecture")
assert(!FolderStamp.isUnchanged(recorded: indexedAt.timeIntervalSince1970,
                                modified: indexedAt.addingTimeInterval(2)),
       "deux secondes d'écart, c'est un vrai changement")

assert(!FolderStamp.isUnchanged(recorded: nil, modified: indexedAt),
       "jamais indexé, donc jamais ignoré")
assert(!FolderStamp.isUnchanged(recorded: indexedAt.timeIntervalSince1970, modified: nil),
       "sans date de dossier, on ne peut rien garantir : on relit")
assert(FolderStamp.stamp(for: nil) == nil,
       "un dossier sans date n'est pas marqué comme terminé")

// MARK: - Un parcours interrompu ne doit jamais se croire complet

// Le cas qui a detruit l'index : l'app suspendue, chaque listing echoue, la file se vide
// toute seule et la boucle se termine sans annulation.
assert(!WalkOutcome.isComplete(cancelled: false, visited: 40, limit: 5_000,
                               listingFailures: 37, queueEmpty: true),
       "un parcours dont des dossiers étaient injoignables n'est pas complet")
assert(!WalkOutcome.isComplete(cancelled: false, visited: 40, limit: 5_000,
                               listingFailures: 1, queueEmpty: true),
       "et un seul échec suffit à interdire le balayage : il effacerait des dossiers bien vivants")

assert(WalkOutcome.isComplete(cancelled: false, visited: 40, limit: 5_000,
                              listingFailures: 0, queueEmpty: true),
       "un parcours sans échec et arrivé au bout est complet")

assert(!WalkOutcome.isComplete(cancelled: true, visited: 40, limit: 5_000,
                               listingFailures: 0, queueEmpty: true),
       "une annulation, c'est une pause, pas une fin")
assert(!WalkOutcome.isComplete(cancelled: false, visited: 5_000, limit: 5_000,
                               listingFailures: 0, queueEmpty: true),
       "le garde-fou anti-boucle atteint veut dire qu'on n'a pas tout vu")
assert(!WalkOutcome.isComplete(cancelled: false, visited: 10, limit: 5_000,
                               listingFailures: 0, queueEmpty: false),
       "il reste des dossiers à visiter : on ne conclut pas")

// MARK: - Géométrie du rail de la timeline

import CoreGraphics

let railHeight: CGFloat = 900

// Trois mois concentrent l'essentiel : en proportions pures les autres seraient des traits.
let busy = RailLayout.segments(counts: [2100, 1400, 1800, 30, 25, 15], height: railHeight)
assert(busy.count == 6)
assert(abs(busy[0].start) < 0.0001, "le premier segment part du haut")
let lastEnd = busy[5].start + busy[5].height
assert(abs(lastEnd - 1) < 0.001, "les segments couvrent exactement le rail — \(lastEnd)")
for segment in busy {
    assert(segment.height * railHeight >= RailLayout.minimumSegment - 0.001,
           "chaque période reste visible et cliquable — \(segment.height * railHeight) pt")
}
assert(busy[0].height > busy[3].height * 5, "la densité reste lisible malgré le plancher")

// Trop de périodes pour donner un plancher à chacune : on retombe sur les proportions.
let crowded = RailLayout.segments(counts: Array(repeating: 1, count: 400), height: 100)
assert(crowded.count == 400)
assert(abs(crowded.reduce(0) { $0 + $1.height } - 1) < 0.001,
       "même saturé, le rail couvre exactement sa hauteur")

assert(RailLayout.segments(counts: [], height: railHeight).isEmpty)
assert(RailLayout.segments(counts: [5], height: 0).isEmpty, "hauteur nulle, pas de division")

// Les années trop proches ne doivent pas se chevaucher.
let dense = RailLayout.segments(counts: [10, 10, 10, 10], height: railHeight)
let allYears = RailLayout.yearPositions(years: ["2026", "2025", "2024", "2023"],
                                        segments: dense, height: railHeight)
assert(allYears.count == 4, "bien espacées, toutes s'affichent")
for pair in zip(allYears, allYears.dropFirst()) {
    assert(pair.1.y - pair.0.y >= RailLayout.minimumYearGap, "espacement minimal respecté")
}

let squeezed = RailLayout.segments(counts: [1, 1, 1, 1], height: 60)
let fewYears = RailLayout.yearPositions(years: ["2026", "2025", "2024", "2023"],
                                        segments: squeezed, height: 60)
assert(fewYears.count < 4, "sur un rail court, on n'empile pas les étiquettes")

// Aucune étiquette ne sort de l'écran.
for label in allYears {
    assert(label.y >= RailLayout.edgeInset, "pas sous la barre d'état — \(label.y)")
    assert(label.y <= railHeight - RailLayout.edgeInset - RailLayout.labelHeight + 0.001,
           "pas coupée en bas — \(label.y)")
}

// Le glissé retombe sur la bonne période.
assert(RailLayout.index(at: 0, in: busy) == 0)
assert(RailLayout.index(at: 1, in: busy) == 5, "le bas du rail vise la dernière période")
assert(RailLayout.index(at: -5, in: busy) == 0, "au-dessus du rail, on reste sur la première")
assert(RailLayout.index(at: 0.5, in: []) == nil)

// MARK: - Dates de prise de vue appliquées après coup

// Le cas réel : tout a été copié sur le NAS le même jour, donc tous les mtimes sont identiques.
let copyDay = Date(timeIntervalSince1970: 1_700_000_000)
func copied(_ name: String) -> Item {
    Item(path: "/a/\(name)", name: name, isDirectory: false, size: 10,
         modified: copyDay, mimeType: "image/jpeg")
}

let bulk = FolderContents([copied("a.jpg"), copied("b.jpg"), copied("c.jpg")], order: .newest)
assert(bulk.media.allSatisfy { $0.timelineDate == nil },
       "sans EXIF, la timeline n'a pas de date — elle ne retombe pas sur la date de copie, "
       + "qui ferait remonter en tête des photos que personne n'a prises ce jour-là")
assert(bulk.media.allSatisfy { $0.modified == copyDay },
       "le mtime reste disponible pour « Modifié le »")

let discovered: [Item.ID: Date] = [
    "/a/a.jpg": Date(timeIntervalSince1970: 1_500_000_000),   // la plus ancienne
    "/a/b.jpg": Date(timeIntervalSince1970: 1_600_000_000),
    "/a/c.jpg": Date(timeIntervalSince1970: 1_650_000_000),   // la plus récente
]
let resolved = bulk.applying(discovered, order: .newest)
assert(resolved.media.map(\.name) == ["c.jpg", "b.jpg", "a.jpg"],
       "une fois les dates EXIF connues, l'ordre devient le vrai ordre chronologique")
assert(resolved.media[0].captureDate != nil && resolved.media[0].timelineDate != copyDay,
       "la date de prise de vue est la seule que la timeline regarde")
assert(resolved.media[0].modified == copyDay, "le mtime d'origine reste disponible")

assert(bulk.applying([:], order: .newest).media.map(\.name) == bulk.media.map(\.name),
       "sans rien à appliquer, la liste n'est pas remuée")

// Et le regroupement suit : un bloc unique devient une vraie timeline.
let beforeScan = MediaGrouping.sections(from: bulk.media, calendar: utc, locale: fr)
assert(beforeScan.count == 1, "mtimes identiques = une seule section, donc un rail inutile")

let afterScan = MediaGrouping.sections(from: resolved.media, calendar: utc, locale: fr)
assert(afterScan.count == 3, "après le scan, chaque photo retrouve son mois — \(afterScan.map(\.id))")
assert(afterScan.map(\.startIndex) == [0, 1, 2])

// MARK: - Niveaux de regroupement

let overYears = [
    onDay("2024-08-20", "a.jpg"), onDay("2024-02-02", "b.jpg"),
    onDay("2023-12-25", "c.jpg"), onDay("2023-01-05", "d.jpg"),
    onDay("2019-07-14", "e.jpg"),
]

let yearCut = MediaGrouping.sections(from: overYears, granularity: .year,
                                    calendar: utc, locale: fr)
assert(yearCut.map(\.id) == ["2024", "2023", "2019"],
       "en vue années, une section par année — \(yearCut.map(\.id))")
assert(yearCut[0].items.count == 2 && yearCut[2].items.count == 1)
assert(yearCut.map(\.year) == ["2024", "2023", "2019"],
       "chaque section porte son année, puisqu'elles changent toutes")
assert(yearCut[0].title.contains("2024"), "titre localisé — \(yearCut[0].title)")

let monthCut = MediaGrouping.sections(from: overYears, granularity: .month,
                                     calendar: utc, locale: fr)
assert(monthCut.count == 5, "en vue mois, cinq mois distincts — \(monthCut.count)")

let dayCut = MediaGrouping.sections(from: overYears, granularity: .day,
                                   calendar: utc, locale: fr)
assert(dayCut.count == 5)
assert(dayCut[0].id.count == 10, "clé au jour près — \(dayCut[0].id)")

// Les startIndex restent cohérents quel que soit le découpage.
for cut in [Granularity.year, .month, .day] {
    let cuts = MediaGrouping.sections(from: overYears, granularity: cut,
                                      calendar: utc, locale: fr)
    var expected = 0
    for section in cuts {
        assert(section.startIndex == expected,
               "startIndex suit l'ordre affiché en vue \(cut) — \(section.startIndex)")
        expected += section.items.count
    }
    assert(expected == overYears.count, "aucun élément perdu en vue \(cut)")
}

// Un dossier tenant dans un seul mois se découpe quand même par jour.
let holidayWeek = (1...25).map { onDay(String(format: "2024-08-%02d", ($0 % 20) + 1), "h\($0).jpg") }
let auto = MediaGrouping.sections(from: holidayWeek, granularity: .month,
                                  calendar: utc, locale: fr)
assert(auto.count > 1, "un mois unique se recoupe par jour, sinon la vue n'apprend rien")
let forcedYear = MediaGrouping.sections(from: holidayWeek, granularity: .year,
                                        calendar: utc, locale: fr)
assert(forcedYear.count == 1, "mais la vue années reste une vue années")

assert(Granularity.year.cellWidth < Granularity.month.cellWidth,
       "une vue plus large a des cellules plus petites")
assert(Granularity.month.cellWidth < Granularity.day.cellWidth)
assert(Granularity.allCases.count == 3)

// MARK: - Date affichée en plein écran

let shot = Date(timeIntervalSince1970: 1_000_000)
let copied = Date(timeIntervalSince1970: 2_000_000)

let fromExif = MediaDate(capture: shot, modification: copied)
assert(fromExif?.source == .capture, "la date de prise de vue prime sur le mtime")
assert(fromExif?.date == shot)
assert(fromExif?.text.hasPrefix("Modifié le") == false,
       "une vraie date de prise de vue s'affiche nue")

let fromMtime = MediaDate(capture: nil, modification: copied)
assert(fromMtime?.source == .modification)
assert(fromMtime?.text.hasPrefix("Modifié le") == true,
       "sans EXIF on annonce que c'est la date de modification, pas la prise de vue")

assert(MediaDate(capture: nil, modification: nil) == nil,
       "sans aucune date, on n'affiche rien plutôt qu'une date inventée")
assert(MediaDate(capture: shot, modification: nil)?.source == .capture)

// MARK: - Acceptation d'un aperçu embarqué

func size(_ w: CGFloat, _ h: CGFloat) -> CGSize { CGSize(width: w, height: h) }

// Le cas réel qui a motivé ça : un JPEG 6016×6016 dont la vignette EXIF fait 160×160.
assert(!PreviewPolicy.accepts(preview: size(160, 160), fullImage: size(6016, 6016), requested: 400),
       "une vignette de 160 px étirée dans une cellule de 400 px se voit")
assert(PreviewPolicy.accepts(preview: size(400, 300), fullImage: size(4000, 3000), requested: 400),
       "même ratio et taille suffisante : on garde")
assert(PreviewPolicy.accepts(preview: size(300, 225), fullImage: size(4000, 3000), requested: 400),
       "75% de la taille demandée reste acceptable")

// Mauvais cadrage : vignette 4:3 pour une photo 16:9.
assert(!PreviewPolicy.accepts(preview: size(400, 300), fullImage: size(3840, 2160), requested: 400),
       "un ratio différent veut dire recadrage ou bandes noires")
assert(PreviewPolicy.drift(size(400, 300), size(4000, 3000)) == 0)
assert(PreviewPolicy.drift(size(400, 300), size(3840, 2160)) > 0.2)

assert(PreviewPolicy.accepts(preview: size(400, 300), fullImage: nil, requested: 400),
       "sans dimensions déclarées, la taille seule décide")
assert(!PreviewPolicy.accepts(preview: size(0, 0), fullImage: nil, requested: 400),
       "une vignette vide n'est jamais acceptable")

// Orientation : les quarts de tour échangent largeur et hauteur.
assert(PreviewPolicy.oriented(size(4000, 3000), exifOrientation: 6) == size(3000, 4000),
       "orientation 6 = quart de tour, dimensions échangées")
assert(PreviewPolicy.oriented(size(4000, 3000), exifOrientation: 1) == size(4000, 3000))
assert(PreviewPolicy.oriented(size(4000, 3000), exifOrientation: nil) == size(4000, 3000))
assert(PreviewPolicy.accepts(preview: size(300, 400),
                             fullImage: PreviewPolicy.oriented(size(4000, 3000), exifOrientation: 6),
                             requested: 400),
       "une photo portrait ne doit pas être rejetée à cause de l'orientation")

// MARK: - Tri

func dated(_ name: String, _ day: Int?) -> Item {
    // La date de prise de vue, la seule que le tri regarde.
    Item(path: "/a/\(name)", name: name, isDirectory: false, size: 0,
         modified: nil, mimeType: "image/jpeg",
         captureDate: day.map { Date(timeIntervalSince1970: TimeInterval($0) * 86_400) })
}

let shuffled = [dated("vieille.jpg", 10), dated("sans-date.jpg", nil),
                dated("recente.jpg", 30), dated("moyenne.jpg", 20)]

assert(shuffled.sorted(by: ItemOrder.newest.precedes).map(\.name)
    == ["recente.jpg", "moyenne.jpg", "vieille.jpg", "sans-date.jpg"],
       "plus récentes d'abord, les sans-date à la fin")

assert(shuffled.sorted(by: ItemOrder.oldest.precedes).map(\.name)
    == ["vieille.jpg", "moyenne.jpg", "recente.jpg", "sans-date.jpg"],
       "plus anciennes d'abord, les sans-date toujours à la fin")

assert(shuffled.sorted(by: ItemOrder.name.precedes).map(\.name)
    == ["moyenne.jpg", "recente.jpg", "sans-date.jpg", "vieille.jpg"])

// Une photo copiée hier mais prise on ne sait quand ne remonte pas en tête : la date de
// copie n'est pas une date de prise de vue, et la confondre mettait des photos sans date
// au-dessus de celles d'hier.
let copiéeHier = Item(path: "/a/copiee.jpg", name: "copiee.jpg", isDirectory: false, size: 0,
                      modified: Date(), mimeType: "image/jpeg")
assert(copiéeHier.timelineDate == nil, "le mtime n'entre pas dans la timeline")
assert([copiéeHier, dated("recente.jpg", 30)].sorted(by: ItemOrder.newest.precedes)
    .map(\.name) == ["recente.jpg", "copiee.jpg"],
       "une photo fraîchement copiée reste derrière une photo réellement datée")

assert([dated("b.jpg", 5), dated("a.jpg", 5)].sorted(by: ItemOrder.newest.precedes).map(\.name)
    == ["a.jpg", "b.jpg"], "à date égale, on départage par nom")

assert([dated("x.jpg", nil), dated("a.jpg", nil)].sorted(by: ItemOrder.newest.precedes).map(\.name)
    == ["a.jpg", "x.jpg"], "deux sans-date se départagent par nom")

let mixed = FolderContents([
    item("/NAS/Zèbre", dir: true), item("/NAS/Abeille", dir: true),
    dated("vieille.jpg", 10), dated("recente.jpg", 30),
], order: .newest)
assert(mixed.folders.map(\.name) == ["Abeille", "Zèbre"],
       "les dossiers restent alphabétiques, leur mtime ne veut rien dire")
assert(mixed.media.map(\.name) == ["recente.jpg", "vieille.jpg"])

let flipped = mixed.reordered(by: .oldest)
assert(flipped.media.map(\.name) == ["vieille.jpg", "recente.jpg"], "réordonner sans refetch")
assert(flipped.folders.map(\.name) == ["Abeille", "Zèbre"], "les dossiers ne bougent pas")

// MARK: - Éviction du cache disque

func entry(_ name: String, age: TimeInterval, size: Int64) -> DiskCache.Entry {
    DiskCache.Entry(url: URL(fileURLWithPath: "/tmp/\(name)"),
                    lastUsed: Date(timeIntervalSince1970: 1_000_000 - age), size: size)
}

let files = [entry("recent", age: 0, size: 100),
             entry("vieux", age: 500, size: 100),
             entry("ancien", age: 900, size: 100)]

assert(DiskCache.evictions(from: files, budget: 1000).isEmpty, "sous le budget, on ne jette rien")

let onePass = DiskCache.evictions(from: files, budget: 250)
assert(onePass.map(\.lastPathComponent) == ["ancien"],
       "on jette le moins récemment utilisé d'abord — \(onePass.map(\.lastPathComponent))")

let twoPass = DiskCache.evictions(from: files, budget: 100)
assert(twoPass.map(\.lastPathComponent) == ["ancien", "vieux"],
       "on continue jusqu'à repasser sous le budget — \(twoPass.map(\.lastPathComponent))")

assert(DiskCache.evictions(from: [], budget: 0).isEmpty, "un cache vide ne divise pas par zéro")
assert(DiskCache.key(for: "/a.jpg", size: 1, maxPixel: 400)
    != DiskCache.key(for: "/a.jpg", size: 1, maxPixel: 200),
       "la taille demandée fait partie de la clé")

// MARK: - Progression d'un lot

var job = DownloadJob(total: 4, completed: 0, currentName: "a.jpg", currentFraction: 0)
assert(job.fraction == 0 && job.position == 1)

job.currentFraction = 0.5
assert(job.fraction == 0.125, "le fichier en cours compte pour sa fraction — \(job.fraction)")

job.completed = 3
job.currentFraction = 1
assert(job.fraction == 1, "ne doit pas dépasser 1 — \(job.fraction)")
assert(job.position == 4, "la position ne dépasse pas le total")

assert(DownloadJob(total: 0, completed: 0, currentName: "", currentFraction: 0).fraction == 0,
       "un lot vide ne divise pas par zéro")

print("ok — lecture seule, envelope, chemins, classification, aperçus, dates EXIF, reprise, parcours, sections, zoom, rail, tri, éviction, progression")

try await checkIndexStore()
try await checkMigration()
try await checkFavourites()
try await checkDiscardPile()
try await checkTrash()
try await checkTrashRestore()
checkTrashTypesCannotBeForged()
try await checkTriage()
checkCardDeck()
try await checkSimilarGroups()
try await checkDuel()
try await checkDoubles()
checkFaceoff()
try await checkSearch()
try await checkNotes()
try await checkLivePhotos()
try await checkLiveIdentity()
try checkExports()
try checkInfoPanel()
try await checkVideoDate()
try await checkSync()
try await checkFolderCovers()
try await checkStatistics()
try await checkCoverageLeavesTheRootOut()
try await checkChosenDay()
try await checkMemoryDay()
try await checkSurprise()
try await checkMorningReminders()
try await checkRootIsNotItsOwnChild()
try await checkFolderExclusion()
checkVideoRange()
try await checkPlaces()
try await checkInfoPlace()

checkElapsed()
checkCartel()
checkChapter()
try await checkYearStory()
try await checkYearCards()

try await checkWidget()
