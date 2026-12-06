import CoreGraphics
import Foundation
import Vision

/// Groups of similar photos: twins and copies without a pixel, prints chained neighbour to
/// neighbour within a folder, capture dates only, and Vision's print as Keo stores it.
func checkSimilarGroups() async throws {
    let fr = Locale(identifier: "fr_FR")
    func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let origin = Date(timeIntervalSince1970: 1_690_000_000)
    func photo(_ name: String, in folder: String = "/NAS/Photos Pauline/2023", size: Int64 = 3_000,
               at seconds: Double?, mime: String = "image/jpeg", modified: Date? = nil) -> Item {
        Item(path: "\(folder)/\(name)", name: name, isDirectory: false, size: size,
             modified: modified, mimeType: mime,
             captureDate: seconds.map { origin.addingTimeInterval($0) })
    }
    /// A unit vector at `angle` in the first plane: two of them lie 2·sin(Δ/2) apart, so the
    /// distances of the chain are chosen rather than hoped for.
    func fingerprint(_ angle: Float, aesthetics: Float? = nil, faces: Float? = nil) -> PhotoPrint {
        var vector = [Float16](repeating: 0, count: 768)
        vector[0] = Float16(cos(angle))
        vector[1] = Float16(sin(angle))
        return PhotoPrint(vector: vector, aesthetics: aesthetics, faces: faces)
    }

    // --- the distance -----------------------------------------------------------------------
    let d12 = fingerprint(0).distance(to: fingerprint(0.3))
    assert(abs(d12 - 2 * sin(0.15)) < 0.002, "distance euclidienne entre deux empreintes — \(d12)")
    assert(fingerprint(0).distance(to: fingerprint(0)) == 0, "une empreinte est à zéro d'elle-même")
    assert(fingerprint(0).distance(to: PhotoPrint(vector: [1, 0], aesthetics: nil, faces: nil)) == .infinity,
           "deux empreintes de tailles différentes ne se comparent pas")

    // --- the chain --------------------------------------------------------------------------
    let p1 = photo("IMG_1.HEIC", at: 0, mime: "image/heic")
    let p2 = photo("IMG_2.HEIC", at: 10, mime: "image/heic")
    let p3 = photo("IMG_3.HEIC", at: 40, mime: "image/heic")
    let p4 = photo("IMG_4.HEIC", at: 200, mime: "image/heic")
    let p5 = photo("IMG_5.HEIC", at: 230, mime: "image/heic")
    let p7 = photo("IMG_7.HEIC", at: 250, mime: "image/heic")
    let undated = photo("IMG_6.HEIC", at: nil, mime: "image/heic", modified: origin)
    let film = photo("IMG_2.MOV", at: 12, mime: "video/quicktime")
    let elsewhere = photo("IMG_9.HEIC", in: "/NAS/Photos Julien/2023", at: 5, mime: "image/heic")
    let prints: [PrintKey: PhotoPrint] = [
        PrintKey(p1): fingerprint(0), PrintKey(p2): fingerprint(0.3), PrintKey(p3): fingerprint(0.75),
        PrintKey(p4): fingerprint(0.85), PrintKey(p5): fingerprint(1.47), PrintKey(undated): fingerprint(0),
        PrintKey(elsewhere): fingerprint(0),
    ]
    let folder = [p5, film, p3, undated, p1, p7, p4, p2, elsewhere, p1]

    var groups = SimilarGroups.make(folder, prints: prints)
    assert(groups.count == 1 && groups[0].members == [p1, p2, p3] && groups[0].kind == .similar,
           "1-2 à 0,30 et 2-3 à 0,45 s'enchaînent de proche en proche, alors que 1-3 sont à 0,73 "
           + "— \(groups.map { $0.members.map(\.name) })")
    assert(groups[0].title == "3 photos similaires", "— \(groups[0].title)")
    assert(!groups.contains { $0.members.contains(p4) },
           "3-4 sont à 0,10 mais à 160 s : le temps désigne les candidates")
    assert(!groups.contains { $0.members.contains(undated) },
           "sans date de prise de vue, pas de chaîne, même à la date de modification identique")
    assert(!groups.contains { $0.members.contains(elsewhere) },
           "la même empreinte dans un autre dossier ne s'enchaîne pas")

    groups = SimilarGroups.make(folder, prints: prints, threshold: 0.4)
    assert(groups.map(\.members) == [[p1, p2]], "à 0,40, 2-3 (0,45) se détache — \(groups.map { $0.members.map(\.name) })")
    groups = SimilarGroups.make(folder, prints: prints, threshold: 0.65)
    assert(groups.map(\.members) == [[p4, p5], [p1, p2, p3]],
           "à 0,65, 4-5 (0,61) se forme, et les groupes vont du plus récent au plus ancien")

    let links = SimilarGroups.links(folder, prints: prints)
    assert(links.map(\.b) == [p2, p3, p5, p7] && links[3].distance == nil,
           "les voisins à 60 s au plus, la vidéo ignorée ; sans empreinte, pas de distance")
    let needed = SimilarGroups.needingPrints(folder)
    assert(Set(needed) == [p1, p2, p3, p4, p5, p7],
           "seules les photos qui ont une voisine dans le temps méritent une empreinte — \(needed.map(\.name))")

    // --- twins and copies, without a pixel --------------------------------------------------
    let heic = photo("IMG_0429.HEIC", at: 1_000, mime: "image/heic")
    let jpeg = photo("IMG_0429.JPEG", in: "/NAS/Photos Julien/2023", size: 1_900, at: 1_000.6)
    let later = photo("IMG_0430.HEIC", at: 2_000, mime: "image/heic")
    let laterCopy = photo("IMG_0430.JPEG", in: "/NAS/Photos Julien/2023", at: 2_001)
    let beach = photo("plage.jpg", in: "/NAS/Vacances", size: 4_000, at: nil)
    let beachCopy = photo("plage.jpg", in: "/NAS/Vieux disque/Vacances", size: 4_000, at: nil)
    let beachEdit = photo("plage.jpg", in: "/NAS/Retouches", size: 4_100, at: nil)
    groups = SimilarGroups.make([heic, jpeg, later, laterCopy, beach, beachCopy, beachEdit], prints: [:])
    assert(groups.count == 2, "— \(groups.map { $0.members.map(\.path) })")
    assert(groups[0].kind == .twins && groups[0].members == [heic, jpeg]
           && groups[0].title == "Même prise, 2 fichiers",
           "jumeaux : même nom sans extension, même seconde, dans deux dossiers")
    assert(groups[1].kind == .copies && Set(groups[1].members) == [beach, beachCopy]
           && groups[1].title == "2 copies probables",
           "copies : même nom et même taille, sans date ; la retouche plus lourde n'en est pas")
    assert(SimilarGroups.touching(["/NAS/Photos Julien/2023/IMG_0429.JPEG"], in: groups).map(\.members)
           == [[heic, jpeg]], "depuis la grille de l'un, le groupe vient entier, jumeau de l'autre compris")

    let burstTwin = photo("IMG_0429.HEIC", in: "/NAS/Photos Pauline/2023", at: 1_000)
    let nextShot = photo("IMG_0431.HEIC", at: 1_020, mime: "image/heic")
    groups = SimilarGroups.make([burstTwin, jpeg, nextShot],
                                prints: [PrintKey(burstTwin): fingerprint(0), PrintKey(nextShot): fingerprint(0.2)])
    assert(groups.count == 1 && groups[0].members == [burstTwin, jpeg, nextShot]
           && groups[0].kind == .similar, "un jumeau et une voisine ressemblante font un seul groupe")

    // --- what a group can free --------------------------------------------------------------
    let pair = SimilarGroups.Group(kind: .similar, members: [p1, photo("big.jpg", size: 5_000, at: 1)])
    assert(SimilarGroups.freeable(pair, protected: []) == 3_000, "on garde au moins la plus lourde")
    assert(SimilarGroups.freeable(pair, protected: ["/NAS/Photos Pauline/2023/big.jpg"]) == 3_000,
           "le favori reste, l'autre peut partir")
    assert(SimilarGroups.freeable(pair, protected: [p1.path]) == 5_000, "— protégée la petite")
    assert(flat(SimilarGroups.summary(groups: 61, bytes: 1_200_000_000, locale: fr))
           == "61 groupes · jusqu'à 1,2 Go", "— \(flat(SimilarGroups.summary(groups: 61, bytes: 1_200_000_000, locale: fr)))")
    assert(SimilarGroups.summary(groups: 0, bytes: 0) == "Aucun groupe", "rien à comparer")

    // --- Vision, as Keo calls it ------------------------------------------------------------
    func scene(_ shift: Int, palette: Double) -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        for index in 0 ..< 24 {
            let tone = Double((index * 7_919) % 97) / 97
            context.setFillColor(red: tone, green: palette, blue: 1 - tone, alpha: 1)
            context.fill(CGRect(x: (index * 53 + shift) % 380, y: (index * 31) % 280,
                                width: 50, height: 30))
        }
        return context.makeImage()!
    }
    let normalised = FeaturePrinter.normalised(scene(0, palette: 0.3))
    assert(normalised?.width == 300 && normalised?.height == 225,
           "la vignette est redessinée à 300 px de grand côté, proportions gardées")
    let original = try await FeaturePrinter.measure(scene(0, palette: 0.3))
    let nudged = try await FeaturePrinter.measure(scene(4, palette: 0.3))
    let other = try await FeaturePrinter.measure(scene(170, palette: 0.9))
    assert(original.vector.count == 768, "révision 2 : 768 valeurs — \(original.vector.count)")
    assert(original.aesthetics != nil, "le score esthétique vient avec l'empreinte")
    assert(original.distance(to: nudged) < original.distance(to: other),
           "une image à peine décalée est plus près que la même scène recomposée — "
           + "\(original.distance(to: nudged)) / \(original.distance(to: other))")
    // The study's measure, and the threshold's scale, is `computeDistance`. The Swift API's
    // `distance(to:)` is another scale: measured, it returns the square of this one.
    func legacy(_ image: CGImage) throws -> VNFeaturePrintObservation {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results!.first!
    }
    var vision: Float = 0
    try legacy(normalised!).computeDistance(&vision,
                                            to: try legacy(FeaturePrinter.normalised(scene(170, palette: 0.9))!))
    assert(abs(original.distance(to: other) - vision) < 0.002,
           "la distance calculée sur les Float16 stockés est celle de computeDistance — "
           + "\(original.distance(to: other)) / \(vision)")
    print("ok — photos similaires : jumeaux, copies, chaînage de proche en proche à 60 s, seuil, dates de prise de vue seules, empreinte Vision et sa distance")
}
