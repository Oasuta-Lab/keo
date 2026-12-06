import Foundation

/// Ce qui quitte le NAS pour un partage ou un enregistrement, et ce qui reste sur l'appareil
/// ensuite : rien, et jamais plus que les dossiers de téléchargement eux-mêmes.
func checkExports() throws {
    func file(_ name: String, _ mime: String) -> Item {
        Item(path: "/NAS/Photos/\(name)", name: name, isDirectory: false, size: 3_000,
             modified: nil, mimeType: mime)
    }
    let still = file("IMG_4821.HEIC", "image/heic")
    let clip = file("IMG_4821.MOV", "video/quicktime")
    let plain = file("IMG_0001.JPG", "image/jpeg")
    let movie = file("Vacances.MOV", "video/quicktime")
    let folder = Item(path: "/NAS/Photos/2024", name: "2024", isDirectory: true, size: 0,
                      modified: nil, mimeType: nil)
    let companions = [still.id: clip]

    // --- le plan ----------------------------------------------------------------------
    let photos = ExportPlan([still, plain, movie], companions: companions, toPhotos: true)
    assert(photos.entries.map(\.item) == [still, plain, movie], "l'ordre choisi est gardé")
    assert(photos.entries[0].pairedVideo == clip,
           "vers Photos, une Live Photo emporte sa vidéo pour redevenir une Live Photo")
    assert(photos.entries[1].pairedVideo == nil && photos.entries[2].pairedVideo == nil,
           "une photo ou une vidéo seule n'emporte rien d'autre")

    let shared = ExportPlan([still, plain], companions: companions, toPhotos: false)
    assert(shared.entries.allSatisfy { $0.pairedVideo == nil },
           "la feuille de partage reçoit la photo seule : à AirDrop ou Messages, la paire "
           + "arriverait en deux pièces")

    let stray = ExportPlan([still, clip, still, folder], companions: companions, toPhotos: true)
    assert(stray.entries.map(\.item) == [still],
           "la vidéo cachée n'est pas exportée en double, ni un doublon, ni un dossier — "
           + "\(stray.entries.map(\.item.name))")

    let odd = ExportPlan([still], companions: [still.id: plain], toPhotos: true)
    assert(odd.entries[0].pairedVideo == nil, "un compagnon qui n'est pas une vidéo est ignoré")

    let onVideo = ExportPlan([movie], companions: [movie.id: clip], toPhotos: true)
    assert(onVideo.entries[0].pairedVideo == nil, "une vidéo n'a pas de vidéo appariée")

    // --- le nettoyage, sur un vrai disque ---------------------------------------------
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("keo-exports-\(UUID())")
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }

    func download(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("octets".utf8).write(to: url)
        return url
    }

    let first = try download("IMG_4821.HEIC")
    TemporaryDownloads.discard(first, under: root)
    assert(!manager.fileExists(atPath: first.deletingLastPathComponent().path),
           "le dossier du téléchargement part avec le fichier")

    let keep = root.appendingPathComponent("Garder", isDirectory: true)
    try manager.createDirectory(at: keep, withIntermediateDirectories: true)
    let kept = keep.appendingPathComponent("photo.jpg")
    try Data("octets".utf8).write(to: kept)
    TemporaryDownloads.discard(kept, under: root)
    assert(manager.fileExists(atPath: kept.path),
           "un dossier qui ne porte pas un nom d'UUID n'est jamais supprimé")

    let deeper = root.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: deeper, withIntermediateDirectories: true)
    let nested = deeper.appendingPathComponent("photo.jpg")
    try Data("octets".utf8).write(to: nested)
    TemporaryDownloads.discard(nested, under: root)
    assert(manager.fileExists(atPath: nested.path),
           "seuls les dossiers posés directement dans le dossier temporaire sont concernés")

    let loose = root.appendingPathComponent("\(UUID().uuidString)")
    try Data("octets".utf8).write(to: loose)
    let left = try download("IMG_0001.JPG")
    let other = try download("Vacances.MOV")
    TemporaryDownloads.sweep(root)
    assert(!manager.fileExists(atPath: left.path) && !manager.fileExists(atPath: other.path),
           "au lancement, les restes d'une session interrompue disparaissent")
    assert(manager.fileExists(atPath: kept.path), "le balayage épargne ce qui n'est pas à lui")
    assert(manager.fileExists(atPath: loose.path),
           "un fichier au nom d'UUID n'est pas un dossier de téléchargement")

    print("ok — partage et enregistrement : plan, Live Photo vers Photos, nettoyage")
}
