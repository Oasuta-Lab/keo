import CoreGraphics
import Foundation

/// The light of a photograph: the colour Home and the viewer take from the picture on screen.
///
/// Lumière, the direction the owner chose in December 2026, gives the screens around a photo
/// its colour, in halos, glass and the tint of the ground. That puts words on a ground that
/// changes with every photo, so legibility stops being a property of the catalog that a check
/// reads once: it has to hold for any picture, at run time. So the choice is made here, away
/// from SwiftUI, and only ever in one direction: a colour too vivid, or too close to the text,
/// is pulled towards the plain page, never the text towards the colour.
///
/// Read from `ReadableVeil.Tone`, the few dozen patches the front page already measures its
/// veils on: the thumbnail on screen, never the original.
enum PhotoLight {

    /// What Lumière owes, with a margin over WCAG's 4.5:1 and 3:1. The study's mock-up clamped
    /// its tint until Muted sat at 4.51:1, which left nothing for a screen, a material or a
    /// rounding to eat into.
    static let text = 5.0
    static let large = 3.5

    // MARK: The photograph's colours

    /// The dominant colour of the top, middle and bottom thirds of a photograph, encoded sRGB.
    /// Three, because a beach is a blue sky over yellow sand, and one average of the two is
    /// a grey neither of them is.
    struct Light: Equatable, Sendable {
        let top: SIMD3<Double>
        let middle: SIMD3<Double>
        let bottom: SIMD3<Double>
    }

    static func light(of tone: ReadableVeil.Tone) -> Light {
        let third = max(tone.height / 3, 1)
        let rows = [0..<third,
                    min(third, tone.height - 1)..<max(min(2 * third, tone.height), min(third, tone.height - 1) + 1),
                    min(2 * third, tone.height - 1)..<tone.height]
        let colours = rows.map { dominant(of: tone, rows: $0) }
        return Light(top: colours[0], middle: colours[1], bottom: colours[2])
    }

    /// Hue sectors of 30°: wide enough for a sky's blue to land in one, narrow enough that a
    /// red and a blue never share it.
    private static let sectors = 12

    /// Below this chroma a patch is grey to the eye, and its hue is the noise of the sensor
    /// and of the JPEG.
    private static let colourful = 0.03

    /// The colour most of a band is, rather than the average of all of it. Each patch votes
    /// for its hue with its chroma, so a red coat in a grey street outweighs the street's
    /// slight blue cast, and the three most voted neighbouring sectors give the colour. A band
    /// where hardly anything has a hue is grey, and its average grey is what it gets.
    static func dominant(of tone: ReadableVeil.Tone, rows: Range<Int>) -> SIMD3<Double> {
        var votes = [Double](repeating: 0, count: sectors)
        var patches: [(lab: SIMD3<Double>, sector: Int, weight: Double)] = []
        var sum = SIMD3<Double>(repeating: 0)
        var count = 0
        var hued = 0
        for y in rows where y >= 0 && y < tone.height {
            for x in 0..<tone.width {
                let colour = tone.color(x: x, y: y)
                sum += colour
                count += 1
                let lab = oklab(colour)
                let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
                guard chroma >= colourful else { continue }
                hued += 1
                // A hue on a near-black or near-white patch says little about the picture.
                let presence = min(lab.x, 1 - lab.x) * 2
                let weight = chroma * max(presence, 0.1)
                let angle = atan2(lab.z, lab.y)
                let sector = Int(((angle + .pi) / (2 * .pi) * Double(sectors)).rounded(.down)) % sectors
                votes[sector] += weight
                patches.append((lab, sector, weight))
            }
        }
        guard count > 0 else { return SIMD3(repeating: 0.5) }
        let average = sum / Double(count)
        // Fewer than one patch in eight with a hue: a grey photograph, a snowfield, a night.
        guard Double(hued) / Double(count) >= 0.125 else { return average }
        var best = 0
        var most = -1.0
        for s in 0..<sectors {
            let window = votes[(s + sectors - 1) % sectors] + votes[s] + votes[(s + 1) % sectors]
            if window > most { most = window; best = s }
        }
        let chosen: Set<Int> = [(best + sectors - 1) % sectors, best, (best + 1) % sectors]
        var lab = SIMD3<Double>(repeating: 0)
        var total = 0.0
        for patch in patches where chosen.contains(patch.sector) {
            lab += patch.lab * patch.weight
            total += patch.weight
        }
        guard total > 0 else { return average }
        return srgb(oklab: lab / total)
    }

    // MARK: Inks

    /// A colour drawn on a ground: opaque text, or a white made translucent, as the viewer's
    /// caption is. Blended the way the screen composites, on encoded values.
    struct Ink: Equatable, Sendable {
        let colour: SIMD3<Double>
        var opacity: Double = 1
        let ratio: Double
    }

    static func contrast(of ink: Ink, over ground: SIMD3<Double>) -> Double {
        let drawn = ink.colour * ink.opacity + ground * (1 - ink.opacity)
        return Contrast.ratio(drawn, ground)
    }

    /// The text colours of Home in each appearance: `.primary`, then the catalog's Muted,
    /// AccentColor and Warning, which `checkKeoColoursRead` holds to the catalog. All are
    /// running text, so all owe `text`; a heading or a glyph in the same colour owes less.
    static func inks(_ appearance: Contrast.Appearance, increased: Bool) -> [Ink] {
        let hexes = switch (appearance, increased) {
        case (.light, false): ["000000", "636366", "A54209", "9C4E00"]
        case (.light, true): ["000000", "48484A", "A54209", "9C4E00"]
        case (.dark, false): ["FFFFFF", "98989F", "E9A178", "FF9F0A"]
        case (.dark, true): ["FFFFFF", "C7C7CC", "E9A178", "FF9F0A"]
        }
        return hexes.compactMap(Contrast.colour(hex:)).map { Ink(colour: $0, ratio: text) }
    }

    /// The viewer's chrome, always dark: the name in white, the date in a white at 0.85, the
    /// white glyphs, and the tint of a heart that is on.
    static let chrome: [Ink] = [
        Ink(colour: SIMD3(1, 1, 1), ratio: text),
        Ink(colour: SIMD3(1, 1, 1), opacity: caption, ratio: text),
        Ink(colour: SIMD3(1, 1, 1), ratio: large),
        Ink(colour: Contrast.colour(hex: "E9A178") ?? SIMD3(1, 1, 1), ratio: large),
    ]

    /// The white of the viewer's date, under its name.
    static let caption = 0.85

    static func base(_ appearance: Contrast.Appearance) -> SIMD3<Double> {
        appearance == .light ? SIMD3(1, 1, 1) : SIMD3(0, 0, 0)
    }

    static func reads(_ ground: SIMD3<Double>, _ inks: [Ink]) -> Bool {
        inks.allSatisfy { contrast(of: $0, over: ground) >= $0.ratio }
    }

    // MARK: The tint of the screen

    /// The three halo colours at full strength, and the colour of a raised card. Everything
    /// drawn under text on these screens is the page's plain colour, these colours, or a blend
    /// of them, so the check can bound every blend by the envelope they span.
    struct Palette: Hashable, Sendable {
        let top: SIMD3<Double>
        let middle: SIMD3<Double>
        let bottom: SIMD3<Double>
        /// Light: the page's white, laid as glass over the halos. Dark: the middle tint, a
        /// little lighter than the ground around it, the way a raised level is in the dark.
        let card: SIMD3<Double>

        /// Before a photo has given its light, or with none to give: the light of a grey
        /// photo, so the cards still stand off the page instead of vanishing into its white.
        static func plain(_ appearance: Contrast.Appearance, increased: Bool) -> Palette {
            let grey = SIMD3<Double>(repeating: 0.5)
            return palette(for: Light(top: grey, middle: grey, bottom: grey), appearance,
                           increased: increased)
        }
    }

    /// How far a tint may go: pale in light, deep in dark, and never more saturated than a
    /// wash. A photo's own red at full chroma behind a page of text is a poster, not a light.
    private static func wish(for colour: SIMD3<Double>, _ appearance: Contrast.Appearance) -> SIMD3<Double> {
        let lab = oklab(colour)
        let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        let ceiling = appearance == .light ? 0.05 : 0.06
        let kept = chroma > 0 ? min(chroma, ceiling) / chroma : 0
        let lightness = appearance == .light ? 0.95 : 0.27
        return srgb(oklab: SIMD3(lightness, lab.y * kept, lab.z * kept))
    }

    /// The tints are chosen two hundredths above what the text owes. The screen fades from one
    /// photo's light to the next channel by channel, and halfway between two pale tints of
    /// opposite hues the ground is a shade darker than either: the sweep found Muted at
    /// 4.999:1 there with no allowance.
    static let fade = 1.02

    static func palette(for light: Light, _ appearance: Contrast.Appearance, increased: Bool) -> Palette {
        let inks = inks(appearance, increased: increased).map {
            Ink(colour: $0.colour, opacity: $0.opacity, ratio: $0.ratio * fade)
        }
        let base = base(appearance)
        let wishes = [light.top, light.middle, light.bottom].map { wish(for: $0, appearance) }
        var tints = wishes.map { pull($0, towards: base, until: { reads($0, inks) }) }
        // Overlapping halos blend channel by channel, so the darkest blend in light (the
        // lightest in dark) is the per-channel extreme of the three. Pulled together until it
        // reads too.
        let fine = { (tints: [SIMD3<Double>]) in reads(envelope(tints, appearance), inks) }
        if !fine(tints) {
            let start = tints
            var low = 0.0, high = 1.0
            while high - low > 0.001 {
                let mid = (low + high) / 2
                if fine(start.map { mix($0, base, mid) }) { high = mid } else { low = mid }
            }
            tints = start.map { mix($0, base, high) }
        }
        return Palette(top: tints[0], middle: tints[1], bottom: tints[2],
                       card: appearance == .light ? base : tints[1])
    }

    /// The per-channel extreme of the colours, towards the text: what any blend of them with
    /// the page can reach at worst.
    static func envelope(_ colours: [SIMD3<Double>], _ appearance: Contrast.Appearance) -> SIMD3<Double> {
        colours.reduce(base(appearance)) { appearance == .light ? pointwiseMin($0, $1) : pointwiseMax($0, $1) }
    }

    /// The least step from `colour` towards `base` at which `fine` holds. On the way to the
    /// page's white every channel rises, and on the way to black every channel falls, so the
    /// luminance moves one way only and halving finds the step.
    static func pull(_ colour: SIMD3<Double>, towards base: SIMD3<Double>,
                     until fine: (SIMD3<Double>) -> Bool) -> SIMD3<Double> {
        if fine(colour) { return colour }
        var low = 0.0, high = 1.0
        while high - low > 0.001 {
            let mid = (low + high) / 2
            if fine(mix(colour, base, mid)) { high = mid } else { low = mid }
        }
        return mix(colour, base, high)
    }

    static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        a + (b - a) * t
    }

    // MARK: Glass in the viewer

    /// The least opacity at which `tint`, laid over a photograph, carries every ink of the
    /// viewer's chrome. Measured over white, the brightest photo there is, so it holds over
    /// any: whatever the material under the tint has made of the picture, it is no brighter.
    /// Dark inks are measured over black instead, the darkest photo there is.
    static func glass(_ tint: SIMD3<Double>, for inks: [Ink] = chrome,
                      over worst: SIMD3<Double> = SIMD3(1, 1, 1)) -> Double {
        guard !reads(worst, inks) else { return 0 }
        if !reads(tint, inks) { return 1 }
        var low = 0.0, high = 1.0
        while high - low > 0.001 {
            let mid = (low + high) / 2
            if reads(mix(worst, tint, mid), inks) { high = mid } else { low = mid }
        }
        return high
    }

    // MARK: Glass over a grid

    /// The opacity of the glass a grid's bars and pills are made of: the card's colour, as
    /// little of it as keeps the page's text readable over any photograph scrolling under it.
    /// With the fade's allowance, since the card changes colour with the light in dark.
    static func veil(_ palette: Palette, _ appearance: Contrast.Appearance, increased: Bool) -> Double {
        let inks = inks(appearance, increased: increased).map {
            Ink(colour: $0.colour, opacity: $0.opacity, ratio: $0.ratio * fade)
        }
        return glass(palette.card, for: inks, over: worst(under: appearance))
    }

    /// The photograph text has the hardest time on: black under dark text, white under light.
    static func worst(under appearance: Contrast.Appearance) -> SIMD3<Double> {
        appearance == .light ? SIMD3(0, 0, 0) : SIMD3(1, 1, 1)
    }

    // MARK: The title of a page

    /// The colour of a page's big title: the photograph's hue, deep in light and pale in dark,
    /// held to the large text's floor over every ground the halos can make. The hue is read
    /// from the middle tint, which already carries the photograph's; a grey photo gives a grey.
    static func title(_ palette: Palette, _ appearance: Contrast.Appearance) -> SIMD3<Double> {
        let lab = oklab(palette.middle)
        let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        let scale = chroma > 0.002 ? 0.12 / chroma : 0
        let wish = srgb(oklab: SIMD3(appearance == .light ? 0.42 : 0.86, lab.y * scale, lab.z * scale))
        let ink = appearance == .light ? SIMD3<Double>(0, 0, 0) : SIMD3<Double>(1, 1, 1)
        let grounds = [base(appearance), envelope([palette.top, palette.middle, palette.bottom], appearance)]
        let floor = large * fade
        return pull(wish, towards: ink) { colour in
            grounds.allSatisfy { Contrast.ratio(colour, $0) >= floor }
        }
    }

    // MARK: Cache

    /// One light per photograph, by path: Home and the viewer ask for the same covers again on
    /// every turn and every page, and a light never changes for a file that has not.
    actor Cache {
        static let shared = Cache()

        private let capacity: Int
        private var lights: [String: Light] = [:]
        private var order: [String] = []

        init(capacity: Int = 512) {
            self.capacity = capacity
        }

        func light(for path: String) -> Light? {
            lights[path]
        }

        func keep(_ light: Light, for path: String) {
            if lights.updateValue(light, forKey: path) == nil {
                order.append(path)
            }
            while order.count > capacity {
                lights[order.removeFirst()] = nil
            }
        }
    }

    // MARK: OKLab

    /// Björn Ottosson's OKLab, where a lightness and a chroma mean what the eye sees: the
    /// space a tint is chosen in. Encoded sRGB in, (L, a, b) out.
    static func oklab(_ srgb: SIMD3<Double>) -> SIMD3<Double> {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(srgb.x), g = linear(srgb.y), b = linear(srgb.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// Back to encoded sRGB. A colour outside the screen's gamut keeps its lightness and hue
    /// and loses chroma until it fits, rather than being clipped into another hue.
    static func srgb(oklab lab: SIMD3<Double>) -> SIMD3<Double> {
        func linear(_ lab: SIMD3<Double>) -> SIMD3<Double> {
            let l = pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3)
            let m = pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3)
            let s = pow(lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z, 3)
            return SIMD3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                         -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                         -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        }
        func fits(_ rgb: SIMD3<Double>) -> Bool {
            rgb.min() >= -0.0001 && rgb.max() <= 1.0001
        }
        var rgb = linear(lab)
        if !fits(rgb) {
            var low = 0.0, high = 1.0
            while high - low > 0.0005 {
                let mid = (low + high) / 2
                if fits(linear(SIMD3(lab.x, lab.y * mid, lab.z * mid))) { low = mid } else { high = mid }
            }
            rgb = linear(SIMD3(lab.x, lab.y * low, lab.z * low))
        }
        func encode(_ c: Double) -> Double {
            let c = min(max(c, 0), 1)
            return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        return SIMD3(encode(rgb.x), encode(rgb.y), encode(rgb.z))
    }
}
