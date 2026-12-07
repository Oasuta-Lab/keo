import CoreGraphics
import Foundation

// The veil under the front page's white text, measured on images drawn here: white, black, a
// gradient, a white spot. No photograph on disk, no SwiftUI.
func checkReadableVeil() {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func image(width: Int = 400, height: Int = 300, _ paint: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        paint(context)
        return context.makeImage()!
    }
    func plain(_ gray: CGFloat) -> CGImage {
        image { $0.setFillColor(CGColor(gray: gray, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300)) }
    }
    // Core Graphics draws bottom-up: the gradient goes from black at the top of the picture to
    // white at its foot, the way a beach sits under a night sky.
    let darkTopLightFoot = image { context in
        let gradient = CGGradient(colorsSpace: space,
                                  colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1)] as CFArray,
                                  locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 300), end: CGPoint(x: 0, y: 0), options: [])
    }

    let white = ReadableVeil.tone(of: plain(1))!
    let black = ReadableVeil.tone(of: plain(0))!
    assert(white.width == ReadableVeil.side && white.height == 36,
           "la photo est réduite à \(ReadableVeil.side) cases sur le grand côté : \(white.width)×\(white.height)")
    assert(white.color(x: 3, y: 3) == SIMD3(1, 1, 1), "une image blanche reste blanche une fois réduite")

    // On white, every line reaches its ratio, and not by much: a hundredth less and one fails.
    let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    for inks in [FrontPage.Ink.top, FrontPage.Ink.caption] {
        let veil = ReadableVeil.veil(over: white, in: whole, for: inks)
        assert(veil > 0.3 && veil < 1, "sur du blanc il faut un voile franc : \(veil)")
        for ink in inks {
            let ratio = ReadableVeil.contrast(of: ink.opacity, over: SIMD3(1, 1, 1), veil: veil)
            assert(ratio >= ink.ratio, "blanc à \(ink.opacity) sur la neige voilée à \(veil) : \(ratio):1, il en faut \(ink.ratio)")
        }
        assert(inks.contains { ReadableVeil.contrast(of: $0.opacity, over: SIMD3(1, 1, 1), veil: veil - 0.01) < $0.ratio },
               "le voile est le plus léger qui suffise, pas un voile de sécurité : \(veil)")
    }

    // The large title owes 3:1, the small lines 4.5:1: alone it would need less.
    let forTitle = ReadableVeil.needed(by: FrontPage.Ink.title, over: SIMD3(1, 1, 1))
    let forEyebrow = ReadableVeil.needed(by: FrontPage.Ink.eyebrow, over: SIMD3(1, 1, 1))
    assert(forTitle > 0 && forTitle < forEyebrow,
           "le gros titre (3:1) demande moins que la petite ligne (4,5:1) : \(forTitle) contre \(forEyebrow)")

    // A night photograph is not darkened at all.
    assert(ReadableVeil.veil(over: black, in: whole, for: FrontPage.Ink.caption) == 0,
           "sur une photo noire, aucun voile")
    let night = ReadableVeil.tone(of: plain(0.12))!
    assert(ReadableVeil.veil(over: night, in: whole, for: FrontPage.Ink.caption + FrontPage.Ink.top) == 0,
           "une photo de nuit porte déjà le texte blanc : aucun voile")

    // Each block is measured where it sits: dark sky above, white sand below.
    let gradient = ReadableVeil.tone(of: darkTopLightFoot)!
    let topBand = CGRect(x: 0, y: 0, width: 1, height: 0.15)
    let footBand = CGRect(x: 0, y: 0.75, width: 1, height: 0.25)
    let overSky = ReadableVeil.veil(over: gradient, in: topBand, for: FrontPage.Ink.top)
    let overSand = ReadableVeil.veil(over: gradient, in: footBand, for: FrontPage.Ink.caption)
    assert(overSky == 0, "le haut du dégradé est sombre : la date n'a pas besoin de voile (\(overSky))")
    assert(overSand > 0.3, "le bas du dégradé est clair : la légende a besoin d'un voile (\(overSand))")

    // One bright patch under the block is enough; elsewhere it changes nothing.
    let spot = ReadableVeil.tone(of: image { context in
        context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 40, y: 20, width: 40, height: 30))
    })!
    assert(ReadableVeil.veil(over: spot, in: footBand, for: FrontPage.Ink.caption) > 0.3,
           "une tache blanche sous la légende suffit à la voiler")
    assert(ReadableVeil.veil(over: spot, in: topBand, for: FrontPage.Ink.top) == 0,
           "la tache blanche du bas ne voile pas la date")

    // scaledToFill: a landscape photo in a portrait frame loses its sides, and the bands are
    // read on what is actually shown.
    let frame = CGSize(width: 420, height: 530)
    let landscape = CGSize(width: 1600, height: 1200)
    let shown = ReadableVeil.visible(CGRect(x: 0, y: 0, width: 420, height: 530), of: landscape, filling: frame)
    assert(abs(shown.minX - 0.2028) < 0.001 && abs(shown.width - 0.5943) < 0.001
           && shown.minY == 0 && shown.height == 1,
           "le cadre portrait montre le milieu de la photo paysage : \(shown)")
    let beyond = ReadableVeil.visible(CGRect(x: 0, y: 500, width: 420, height: 80), of: landscape, filling: frame)
    assert(abs(beyond.maxY - 1) < 0.0001, "ce qui dépasse du cadre n'est pas mesuré : \(beyond)")

    // The two veils together, from the frames of the blocks.
    let veils = FrontPage.veils(over: gradient, frame: frame,
                                top: CGRect(x: 16, y: 50, width: 388, height: 60),
                                caption: CGRect(x: 16, y: 400, width: 388, height: 110))
    assert(veils.top == 0 && veils.caption > 0.3,
           "sous un ciel sombre et sur du sable clair : voile en bas seulement (\(veils))")
}
