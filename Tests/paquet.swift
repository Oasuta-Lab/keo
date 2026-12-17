import CoreGraphics

// The sort as a deck of prints: the line a card must cross, the way back before letting go,
// the flick, the three haptics, the flight and its fade under Reduce Motion, the deck's
// poses, and the screen's words over Lumière's dark light.
func checkCardDeck() {
    func drag(_ x: CGFloat, _ y: CGFloat = 0) -> CGSize { CGSize(width: x, height: y) }
    let line = CardDeck.threshold

    // --- arming -----------------------------------------------------------------------------
    assert(CardDeck.armed(drag(0), was: nil) == nil, "au repos, la carte ne décide rien")
    assert(CardDeck.armed(drag(line - 1), was: nil) == nil, "juste avant le seuil, rien n'est décidé")
    assert(CardDeck.armed(drag(line), was: nil) == .keep, "à droite, au seuil : garder")
    assert(CardDeck.armed(drag(-line), was: nil) == .aside, "à gauche, au seuil : mettre de côté")
    assert(CardDeck.armed(drag(line + 40, line + 80), was: nil) == nil,
           "un geste plus vertical qu'horizontal ne décide jamais")
    assert(CardDeck.armed(drag(line - 5), was: .keep) == .keep,
           "armée, la carte le reste un peu en deçà du seuil : le pouce posé sur la ligne ne vibre pas deux fois")
    assert(CardDeck.armed(drag(line - CardDeck.slack - 1), was: .keep) == nil,
           "ramenée franchement en deçà du seuil, la carte n'est plus armée")
    assert(CardDeck.armed(drag(-(line - 5)), was: .keep) == nil,
           "la marge ne vaut que du côté où la carte était armée")

    // --- haptics ----------------------------------------------------------------------------
    assert(CardDeck.feel(from: nil, to: .keep) == .edge, "franchir le seuil : un cran")
    assert(CardDeck.feel(from: .keep, to: .keep) == nil, "rester au-delà du seuil ne vibre pas à chaque image")
    assert(CardDeck.feel(from: .keep, to: nil) == nil, "revenir en deçà du seuil ne vibre pas")
    assert(CardDeck.feel(from: .keep, to: .aside) == .edge, "passer d'un côté à l'autre : un cran")
    let feels: [CardDeck.Feel] = [.grip, .edge, .drop]
    assert(zip(feels, feels.dropFirst()).allSatisfy { $0.intensity < $1.intensity },
           "la prise, le seuil puis le dépôt, du plus léger au plus net")
    assert(feels.allSatisfy { $0.intensity > 0 && $0.intensity <= 0.8 },
           "des haptiques sobres : jamais la pleine force du moteur")

    // --- letting go -------------------------------------------------------------------------
    assert(CardDeck.release(translation: drag(line + 10), predicted: drag(line + 30), armed: .keep)
           == .send(.keep), "lâchée au-delà du seuil, la carte part à droite")
    assert(CardDeck.release(translation: drag(-line - 10), predicted: drag(-line - 10), armed: .aside)
           == .send(.aside), "lâchée immobile au-delà du seuil, la carte part à gauche")
    assert(CardDeck.release(translation: drag(line + 10), predicted: drag(20), armed: .keep) == .settle,
           "armée mais relancée vers le milieu : rien n'est décidé, c'est l'annulation à la main")
    assert(CardDeck.release(translation: drag(line + 10), predicted: drag(-200), armed: .keep) == .settle,
           "armée à droite mais jetée à gauche : rien n'est décidé")
    assert(CardDeck.release(translation: drag(60), predicted: drag(60), armed: nil) == .settle,
           "lâchée avant le seuil sans élan, la carte revient sur le paquet")
    assert(CardDeck.release(translation: drag(60), predicted: drag(CardDeck.flick + 20), armed: nil)
           == .send(.keep), "une chiquenaude franche avant le seuil décide aussi")
    assert(CardDeck.release(translation: drag(-60), predicted: drag(-CardDeck.flick - 20), armed: nil)
           == .send(.aside), "la chiquenaude vaut des deux côtés")
    assert(CardDeck.release(translation: drag(10), predicted: drag(CardDeck.flick + 20), armed: nil)
           == .settle, "un effleurement ne décide pas, même vif : le pouce doit avoir pris la carte")
    assert(CardDeck.release(translation: drag(-60), predicted: drag(CardDeck.flick + 20), armed: nil)
           == .settle, "une chiquenaude à contresens ne décide rien")
    assert(CardDeck.release(translation: drag(60, 200), predicted: drag(CardDeck.flick + 20, 600),
                            armed: nil) == .settle, "une chiquenaude vers le bas ne décide rien")

    // --- the stamp and the tilt -------------------------------------------------------------
    assert(CardDeck.lean(drag(0)) == 0 && CardDeck.lean(drag(line / 2)) == 0.5
           && CardDeck.lean(drag(-line * 3)) == -1, "le tampon grandit avec le geste, jusqu'au seuil")
    assert(CardDeck.tilt(drag(1_000), reduceMotion: false) == CardDeck.maximumLean
           && CardDeck.tilt(drag(-1_000), reduceMotion: false) == -CardDeck.maximumLean,
           "la carte penche, jamais plus de \(CardDeck.maximumLean)°")
    assert(CardDeck.tilt(drag(200), reduceMotion: true) == 0, "Réduire les animations : la carte ne penche pas")

    // --- the flight -------------------------------------------------------------------------
    let width: CGFloat = 393
    guard case .fly(let right) = CardDeck.departure(.keep, from: drag(150, 40), width: width,
                                                    reduceMotion: false),
          case .fly(let left) = CardDeck.departure(.aside, from: drag(-150, -900), width: width,
                                                   reduceMotion: false)
    else { return assertionFailure("sans Réduire les animations, la carte s'envole") }
    assert(right.width > width && left.width < -width, "la carte sort de l'écran, du côté de sa décision")
    assert(right.height > 0, "elle continue vers le bas si le pouce descendait")
    assert(abs(left.height) <= abs(left.width) / 3, "elle sort par le côté, jamais par le haut")
    assert(CardDeck.departure(.keep, from: drag(150), width: width, reduceMotion: true) == .fade,
           "Réduire les animations : pas de vol, un fondu")
    guard case .fly(let back) = CardDeck.arrival(.aside, width: width, reduceMotion: false) else {
        return assertionFailure("annuler ramène la carte")
    }
    assert(back.width < -width && back.height == 0, "annulée, la carte revient par la gauche, d'où elle était partie")
    assert(CardDeck.arrival(.keep, width: width, reduceMotion: true) == .fade,
           "Réduire les animations : la carte annulée revient en fondu")

    // --- the deck ---------------------------------------------------------------------------
    let top = CardDeck.pose(depth: 0, order: 7)
    assert(top == CardDeck.Pose(y: 0, scale: 1, degrees: 0), "la carte du dessus est droite : la photo se lit à plat")
    let under = (1..<CardDeck.visible).map { CardDeck.pose(depth: $0, order: 7 + $0) }
    assert(zip([top] + under, under).allSatisfy { $0.y < $1.y && $0.scale > $1.scale },
           "plus bas dans le paquet, plus bas et plus petit")
    assert(under.allSatisfy { abs($0.degrees) > 1 && abs($0.degrees) <= 4 },
           "les tirages dessous sont légèrement tournés, jamais de travers")
    assert(under[0].degrees * under[1].degrees < 0, "deux tirages voisins ne sont jamais tournés du même côté")
    assert(CardDeck.pose(depth: 2, order: 9).degrees.sign == CardDeck.pose(depth: 1, order: 9).degrees.sign,
           "un tirage garde son sens en remontant le paquet")

    // --- the words over Lumière --------------------------------------------------------------
    // The sort is dark in every appearance, on the viewer's light. Its words are white or Muted,
    // which Lumière already holds; the new ground is the white of the capsules and of the undo's
    // circle laid over that light: white words at 5:1, the undo's glyph at 3.5:1.
    let white = SIMD3<Double>(1, 1, 1)
    var seed: UInt64 = 0x50415155
    func random() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }
    var worst = Double.infinity
    var lights: [PhotoLight.Light] = []
    let steps = stride(from: 0.0, through: 1.0, by: 1.0 / 8).map { $0 }
    for r in steps { for g in steps { for b in steps {
        lights.append(PhotoLight.Light(top: SIMD3(r, g, b), middle: SIMD3(r, g, b), bottom: SIMD3(r, g, b)))
    } } }
    for _ in 0..<2000 {
        lights.append(PhotoLight.Light(top: SIMD3(random(), random(), random()),
                                       middle: SIMD3(random(), random(), random()),
                                       bottom: SIMD3(random(), random(), random())))
    }
    for light in lights {
        for increased in [false, true] {
            let palette = PhotoLight.palette(for: light, .dark, increased: increased)
            let grounds = [PhotoLight.base(.dark), palette.top, palette.bottom,
                           PhotoLight.envelope([palette.top, palette.middle, palette.bottom], .dark)]
            for ground in grounds {
                let pill = PhotoLight.mix(ground, white, CardDeck.capsule)
                let words = PhotoLight.contrast(of: PhotoLight.Ink(colour: white, ratio: PhotoLight.text), over: pill)
                worst = min(worst, words)
                assert(words >= PhotoLight.text,
                       "« Mettre de côté » sur sa capsule, sur la lumière d'une photo : \(words):1")
                for ink in PhotoLight.inks(.dark, increased: increased).prefix(2) {
                    assert(PhotoLight.contrast(of: ink, over: ground) >= PhotoLight.text,
                           "le titre et la date du tri sur la lumière d'une photo")
                }
            }
        }
    }
    print("ok — paquet : seuil \(Int(line)) pt, \(lights.count) lumières balayées, "
        + "capsule blanche au pire à \(String(format: "%.2f", worst).replacingOccurrences(of: ".", with: ",")):1")
}
