import CoreGraphics
import Foundation

// Lumière's colour, taken from images drawn here — a vivid one, a grey one, snow, a night,
// two colours side by side, a beach — then the whole colour space swept to show that no photo
// brings a word of Home or of the viewer under 5:1, or a heading or a glyph under 3.5:1.
func checkPhotoLight() {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func image(_ paint: (CGContext) -> Void) -> ReadableVeil.Tone {
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        paint(context)
        return ReadableVeil.tone(of: context.makeImage()!)!
    }
    func fill(_ context: CGContext, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) {
        context.setFillColor(CGColor(colorSpace: space, components: [r, g, b, 1])!)
        context.fill(rect)
    }
    let whole = CGRect(x: 0, y: 0, width: 400, height: 300)
    func hue(_ colour: SIMD3<Double>) -> Double {
        let lab = PhotoLight.oklab(colour)
        return atan2(lab.z, lab.y) * 180 / .pi
    }
    func chroma(_ colour: SIMD3<Double>) -> Double {
        let lab = PhotoLight.oklab(colour)
        return (lab.y * lab.y + lab.z * lab.z).squareRoot()
    }
    func apart(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
    func hex(_ c: SIMD3<Double>) -> String {
        let v = (c * 255).rounded(.toNearestOrAwayFromZero)
        return String(format: "%02X%02X%02X", Int(v.x), Int(v.y), Int(v.z))
    }
    let looks: [(Contrast.Appearance, Bool, String)] = [
        (.light, false, "clair"), (.light, true, "clair, contraste accru"),
        (.dark, false, "sombre"), (.dark, true, "sombre, contraste accru"),
    ]

    // OKLab goes there and back.
    for colour in [SIMD3<Double>(1, 0, 0), SIMD3(0.2, 0.6, 0.9), SIMD3(0.5, 0.5, 0.5), SIMD3(1, 1, 1)] {
        let back = PhotoLight.srgb(oklab: PhotoLight.oklab(colour))
        assert(((back - colour) * (back - colour)).max() < 0.002 * 0.002, "OKLab aller-retour : \(colour) devient \(back)")
    }
    assert(abs(PhotoLight.oklab(SIMD3(1, 1, 1)).x - 1) < 0.001, "le blanc a une clarté de 1 en OKLab")

    // A vivid photo: its hue leads, pale in light, deep in dark, and never as vivid as itself.
    let vivid = PhotoLight.light(of: image { fill($0, 0.95, 0.45, 0.05, whole) })
    assert(apart(hue(vivid.middle), hue(SIMD3(0.95, 0.45, 0.05))) < 5,
           "photo orange vif : la couleur dominante est l'orange (\(hex(vivid.middle)))")
    for (look, increased, name) in looks {
        let palette = PhotoLight.palette(for: vivid, look, increased: increased)
        assert(apart(hue(palette.middle), hue(vivid.middle)) < 25,
               "photo orange, \(name) : la teinte garde la couleur de la photo (\(hex(palette.middle)))")
        assert(chroma(palette.middle) > 0.01 && chroma(palette.middle) <= 0.0605,
               "photo orange, \(name) : une teinte, pas une affiche (chroma \(chroma(palette.middle)))")
        let lum = ReadableVeil.luminance(palette.middle)
        assert(look == .light ? lum > 0.8 : lum < 0.03,
               "photo orange, \(name) : pâle en clair, profonde en sombre (\(hex(palette.middle)))")
        // The big year keeps the photograph's colour, deep in light and pale in dark.
        let title = PhotoLight.title(palette, look)
        assert(apart(hue(title), hue(vivid.middle)) < 30 && chroma(title) > 0.05,
               "photo orange, \(name) : l'année en grand est orangée (\(hex(title)))")
        let titleLum = ReadableVeil.luminance(title)
        assert(look == .light ? titleLum < 0.2 : titleLum > 0.4,
               "photo orange, \(name) : l'année est foncée en clair, claire en sombre (\(hex(title)))")
        // Over a photo the glass of the bars is almost opaque, never fully transparent.
        let veil = PhotoLight.veil(palette, look, increased: increased)
        assert(veil > 0.8 && veil <= 1, "photo orange, \(name) : verre des grilles à \(veil)")
    }

    // A grey photo gives a grey light, not a hue made of noise.
    let grey = PhotoLight.light(of: image { context in
        fill(context, 0.48, 0.48, 0.5, whole)
        fill(context, 0.6, 0.6, 0.6, CGRect(x: 0, y: 0, width: 200, height: 150))
    })
    for (look, increased, name) in looks {
        let palette = PhotoLight.palette(for: grey, look, increased: increased)
        assert(chroma(palette.top) < 0.012 && chroma(palette.bottom) < 0.012,
               "photo presque grise, \(name) : teinte neutre (\(hex(palette.top)), \(hex(palette.bottom)))")
    }

    // Snow: nearly white with a cold cast. In light the tint stays near white; in dark the
    // same photo still gives a ground white text reads on.
    let snow = PhotoLight.light(of: image { context in
        fill(context, 0.96, 0.97, 1, whole)
        fill(context, 0.82, 0.87, 0.95, CGRect(x: 0, y: 0, width: 400, height: 90))
    })
    let snowLight = PhotoLight.palette(for: snow, .light, increased: false)
    let snowDark = PhotoLight.palette(for: snow, .dark, increased: false)
    assert(ReadableVeil.luminance(snowLight.bottom) > 0.83,
           "neige en clair : un fond presque blanc (\(hex(snowLight.bottom)))")
    assert(PhotoLight.reads(snowDark.top, PhotoLight.inks(.dark, increased: false)),
           "neige en sombre : la teinte reste sombre sous du texte blanc (\(hex(snowDark.top)))")

    // Night: a black sky over a street of orange lamps. Its light is the lamps', kept deep.
    let night = PhotoLight.light(of: image { context in
        fill(context, 0.04, 0.04, 0.06, whole)
        for x in stride(from: 0, to: 400, by: 80) {
            fill(context, 0.9, 0.55, 0.15, CGRect(x: CGFloat(x), y: 0, width: 40, height: 100))
        }
    })
    assert(apart(hue(night.bottom), hue(SIMD3(0.9, 0.55, 0.15))) < 20,
           "photo de nuit : la lumière des lampes donne la couleur du bas (\(hex(night.bottom)))")
    let pitch = PhotoLight.light(of: image { fill($0, 0.03, 0.03, 0.03, whole) })
    assert(chroma(pitch.middle) < 0.01, "une photo noire n'invente pas de couleur")

    // Two colours side by side: one of them, never the muddy purple between.
    let red = SIMD3<Double>(0.85, 0.1, 0.1), blue = SIMD3<Double>(0.1, 0.25, 0.85)
    let halves = PhotoLight.light(of: image { context in
        fill(context, red.x, red.y, red.z, CGRect(x: 0, y: 0, width: 200, height: 300))
        fill(context, blue.x, blue.y, blue.z, CGRect(x: 200, y: 0, width: 200, height: 300))
    })
    assert(min(apart(hue(halves.middle), hue(red)), apart(hue(halves.middle), hue(blue))) < 15,
           "photo bicolore rouge et bleu : l'une des deux couleurs, pas leur moyenne (\(hex(halves.middle)))")
    // A beach: Core Graphics draws bottom-up, so the sky is the upper half of the rectangle.
    let beach = PhotoLight.light(of: image { context in
        fill(context, 0.3, 0.55, 0.9, CGRect(x: 0, y: 150, width: 400, height: 150))
        fill(context, 0.92, 0.8, 0.5, CGRect(x: 0, y: 0, width: 400, height: 150))
    })
    assert(apart(hue(beach.top), hue(SIMD3(0.3, 0.55, 0.9))) < 15
           && apart(hue(beach.bottom), hue(SIMD3(0.92, 0.8, 0.5))) < 15,
           "plage : le ciel en haut, le sable en bas (\(hex(beach.top)), \(hex(beach.bottom)))")

    let plain = PhotoLight.Palette.plain(.light, increased: false)
    assert(plain.card == SIMD3(1, 1, 1) && ReadableVeil.luminance(plain.middle) < 0.99
           && chroma(plain.middle) < 0.01,
           "sans photo, un halo gris neutre sous des cartes blanches : \(hex(plain.middle))")

    // The plain page is the place every pull ends on: every ink must read there.
    for (look, increased, name) in looks {
        assert(PhotoLight.reads(PhotoLight.base(look), PhotoLight.inks(look, increased: increased)),
               "\(name) : chaque encre doit tenir \(PhotoLight.text):1 sur la page nue")
    }

    // The sweep. Uniform photos on a grid of the sRGB cube, then random photos of three bands,
    // each composed the way the screen does it: the page, three halos at any strength over one
    // another, a card of glass at any opacity, and the fade from one photo's light to the
    // next. Every ink of the appearance, over every one of those grounds.
    var worst = (ratio: Double.infinity, what: "")
    var worstLarge = Double.infinity
    var worstVeil = Double.infinity
    var worstTitle = Double.infinity
    func record(_ ink: PhotoLight.Ink, _ ground: SIMD3<Double>, _ why: String) {
        let ratio = PhotoLight.contrast(of: ink, over: ground)
        if why.hasPrefix("verre des grilles") { worstVeil = min(worstVeil, ratio) }
        if why.hasPrefix("titre de") { worstTitle = min(worstTitle, ratio) }
        if ink.ratio < PhotoLight.text {
            worstLarge = min(worstLarge, ratio)
        } else if ratio < worst.ratio {
            worst = (ratio, "\(hex(ink.colour))\(ink.opacity < 1 ? " à \(ink.opacity)" : "") sur \(hex(ground)), \(why)")
        }
        assert(ratio >= ink.ratio,
               "\(hex(ink.colour)) sur \(hex(ground)) : \(ratio):1, il faut \(ink.ratio) — \(why)")
    }
    var seed: UInt64 = 0x4B454F
    func random() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }
    func randomColour() -> SIMD3<Double> { SIMD3(random(), random(), random()) }
    func screen(_ palette: PhotoLight.Palette, _ look: Contrast.Appearance) -> [SIMD3<Double>] {
        var grounds = [PhotoLight.envelope([palette.top, palette.middle, palette.bottom], look)]
        for _ in 0..<4 {
            var ground = PhotoLight.base(look)
            let tints = [palette.top, palette.middle, palette.bottom]
            let first = Int(random() * 3) % 3
            for tint in tints[first...] + tints[..<first] {
                ground = PhotoLight.mix(ground, tint, random())
            }
            grounds.append(ground)
            grounds.append(PhotoLight.mix(ground, palette.card, random()))
        }
        return grounds
    }
    var photos = 0
    var previous: [Contrast.Appearance: [SIMD3<Double>]] = [:]
    let steps = stride(from: 0.0, through: 1.0, by: 1.0 / 16).map { $0 }
    var lights: [PhotoLight.Light] = []
    for r in steps { for g in steps { for b in steps {
        let c = SIMD3(r, g, b)
        lights.append(PhotoLight.Light(top: c, middle: c, bottom: c))
    } } }
    for _ in 0..<6000 {
        lights.append(PhotoLight.Light(top: randomColour(), middle: randomColour(), bottom: randomColour()))
    }
    for light in lights {
        photos += 1
        for (look, increased, name) in looks {
            let palette = PhotoLight.palette(for: light, look, increased: increased)
            let inks = PhotoLight.inks(look, increased: increased)
            let grounds = screen(palette, look)
            let why = "photo \(hex(light.top))/\(hex(light.middle))/\(hex(light.bottom)), \(name)"
            for ground in grounds { for ink in inks { record(ink, ground, why) } }
            if !increased, let before = previous[look] {
                for (a, b) in zip(before, grounds) {
                    for t in stride(from: 0.1, through: 0.9, by: 0.1) {
                        for ink in inks { record(ink, PhotoLight.mix(a, b, t), "en fondu, \(why)") }
                    }
                }
            }
            if !increased { previous[look] = grounds }
            // The grids' glass, over the photograph hardest on this appearance's text and over
            // any other, and the big title of « Ce jour-là » over every ground of the page.
            let veil = PhotoLight.veil(palette, look, increased: increased)
            assert(veil > 0 && veil <= 1, "verre des grilles : opacité \(veil)")
            for under in [PhotoLight.worst(under: look), randomColour(), randomColour()] {
                for ink in inks {
                    record(ink, PhotoLight.mix(under, palette.card, veil), "verre des grilles, \(why)")
                }
            }
            let title = PhotoLight.Ink(colour: PhotoLight.title(palette, look), ratio: PhotoLight.large)
            for ground in grounds + [PhotoLight.base(look)] {
                record(title, ground, "titre de « Ce jour-là », \(why)")
            }
            // The viewer is dark whatever the appearance: its glass, over the whitest photo.
            if look == .dark {
                for tint in [palette.top, palette.bottom] {
                    let opacity = PhotoLight.glass(tint)
                    assert(opacity > 0 && opacity <= 1, "verre de la visionneuse : opacité \(opacity)")
                    for under in [SIMD3<Double>(1, 1, 1), randomColour()] {
                        for ink in PhotoLight.chrome {
                            record(ink, PhotoLight.mix(under, tint, opacity), "verre de la visionneuse, \(why)")
                        }
                    }
                }
            }
        }
    }
    assert(photos > 10000, "le balayage couvre plus de dix mille photos : \(photos)")
    func french(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }

    // The front page's white text is held to the same floors.
    for ink in FrontPage.Ink.top + FrontPage.Ink.caption {
        assert(ink.ratio >= PhotoLight.large, "la une : chaque ligne doit au moins \(PhotoLight.large):1")
    }
    assert(FrontPage.Ink.date.ratio >= PhotoLight.text && FrontPage.Ink.detail.ratio >= PhotoLight.text,
           "la une : le texte courant doit \(PhotoLight.text):1")

    // One light per photo, kept: asked again, it is the same; past the capacity, the oldest goes.
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        let cache = PhotoLight.Cache(capacity: 2)
        await cache.keep(vivid, for: "/NAS/a.jpg")
        await cache.keep(grey, for: "/NAS/b.jpg")
        let again = await cache.light(for: "/NAS/a.jpg")
        assert(again == vivid, "la lumière d'une photo est gardée en cache")
        await cache.keep(snow, for: "/NAS/c.jpg")
        let gone = await cache.light(for: "/NAS/a.jpg")
        let kept = await cache.light(for: "/NAS/c.jpg")
        assert(gone == nil && kept == snow, "au-delà de la capacité, la plus ancienne sort du cache")
        semaphore.signal()
    }
    semaphore.wait()
    print("ok — lumière : \(photos) photos balayées, pire texte à \(french(worst.ratio)):1 (\(worst.what)), pire glyphe à \(french(worstLarge)):1 ; verre des grilles : pire texte à \(french(worstVeil)):1 ; année de « Ce jour-là » : pire à \(french(worstTitle)):1")
}
