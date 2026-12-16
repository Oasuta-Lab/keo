import Foundation

// The colours Keo picks, read from the asset catalog and from Theme.swift the way Xcode will,
// then held to WCAG. A value typed by eye passes every build; this is what makes it fail.
func checkKeoColoursRead() {
    // Keyed by appearance and by Increase Contrast: "light", "dark", "light+", "dark+".
    func variants(_ name: String) -> [String: SIMD3<Double>] {
        let path = "Keo/Assets.xcassets/\(name).colorset/Contents.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let colours = root["colors"] as? [[String: Any]] else {
            assertionFailure("\(path) illisible — lance le check depuis la racine")
            return [:]
        }
        var found: [String: SIMD3<Double>] = [:]
        for entry in colours {
            let appearances = entry["appearances"] as? [[String: String]] ?? []
            let dark = appearances.contains { $0["appearance"] == "luminosity" && $0["value"] == "dark" }
            let high = appearances.contains { $0["appearance"] == "contrast" && $0["value"] == "high" }
            guard let colour = entry["color"] as? [String: Any],
                  let parts = colour["components"] as? [String: String] else { continue }
            // Xcode writes either "0xB3" or "0.702": both mean the same channel.
            func channel(_ key: String) -> Double {
                let raw = parts[key] ?? ""
                if raw.hasPrefix("0x"), let byte = UInt8(raw.dropFirst(2), radix: 16) { return Double(byte) / 255 }
                return Double(raw) ?? .nan
            }
            found[(dark ? "dark" : "light") + (high ? "+" : "")] = SIMD3(channel("red"), channel("green"), channel("blue"))
        }
        return found
    }
    func catalog(_ name: String) -> [Contrast.Appearance: SIMD3<Double>] {
        let found = variants(name)
        // One universal value would be the same colour in both appearances: the peach read
        // at 9.8:1 on black and 2.1:1 on white, and that is precisely the trap.
        assert(found["light"] != nil && found["dark"] != nil,
               "\(name) doit avoir une valeur claire et une sombre : \(found.keys.sorted())")
        var byLook: [Contrast.Appearance: SIMD3<Double>] = [:]
        byLook[.light] = found["light"]
        byLook[.dark] = found["dark"]
        return byLook
    }

    let white = SIMD3<Double>(1, 1, 1)
    assert(abs(Contrast.ratio(white, SIMD3(0, 0, 0)) - 21) < 0.01, "blanc sur noir fait 21:1")
    assert(Contrast.ratio(white, white) == 1, "une couleur sur elle-même fait 1:1")
    let peach = Contrast.colour(hex: "E9A178")!
    assert(abs(Contrast.ratio(peach, white) - 2.14) < 0.01,
           "l'ancien accent sur blanc, mesuré sur capture à 2,14:1 : \(Contrast.ratio(peach, white))")
    assert(Contrast.colour(hex: "#FFFFFF") == white && Contrast.colour(hex: "FFF") == nil,
           "six chiffres hexadécimaux, le # en option")

    let accent = catalog("AccentColor")
    let onAccent = catalog("OnAccent")
    let warning = catalog("Warning")
    for look in Contrast.Appearance.allCases {
        guard let tint = accent[look], let on = onAccent[look], let warn = warning[look] else { continue }
        // The tint is a link, a button title, a detail: running text, not a heading.
        let tinted = Contrast.worst(tint, in: look)
        assert(tinted >= Contrast.text, "accent \(look) sur le fond le moins favorable : \(tinted):1")
        let pill = Contrast.ratio(on, tint)
        assert(pill >= Contrast.text, "OnAccent sur l'accent, \(look) : \(pill):1 — c'est un compteur en .caption2")
        let warned = Contrast.worst(warn, in: look)
        assert(warned >= Contrast.text, "Theme.warning \(look) : \(warned):1")
    }
    // The grey of every date and count. Under Increase Contrast it must still exist, and
    // be further from the page than the ordinary one, or the setting would do nothing here.
    let muted = variants("Muted")
    for (key, look) in [("light", Contrast.Appearance.light), ("dark", .dark)] {
        guard let plain = muted[key], let strong = muted[key + "+"] else {
            assertionFailure("Muted doit avoir \(key) et \(key)+ (Augmenter le contraste)"); continue
        }
        let ratio = Contrast.worst(plain, in: look)
        assert(ratio >= Contrast.text, "Muted \(key) sur le fond le moins favorable : \(ratio):1")
        let raised = Contrast.worst(strong, in: look)
        assert(raised > ratio, "Augmenter le contraste doit renforcer Muted \(key) : \(raised) contre \(ratio)")
    }
    let systemGrey = Contrast.colour(hex: "8A8A8E")!
    assert(Contrast.worst(systemGrey, in: .light) < Contrast.text,
           "le gris .secondary du système, 3,4:1 sur blanc, ne passe pas : c'est ce que Muted remplace")

    // The peach stays the peach where it always read: on dark surfaces.
    assert(accent[.dark].map { ($0 * 255).rounded(.toNearestOrAwayFromZero) == SIMD3(233, 161, 120) } == true,
           "en sombre, l'accent reste la pêche E9A178")

    // Theme.swift is SwiftUI and stays out of this binary: its scrim values are read as text.
    guard let theme = try? String(contentsOfFile: "Keo/UI/Theme.swift", encoding: .utf8) else {
        assertionFailure("Keo/UI/Theme.swift illisible"); return
    }
    func scrim(_ name: String) -> Double {
        let marker = "static let \(name): Double = "
        guard let start = theme.range(of: marker)?.upperBound,
              let value = Double(theme[start...].prefix { "0123456789.".contains($0) }) else {
            assertionFailure("Theme.Scrim.\(name) introuvable"); return .nan
        }
        return value
    }
    // A pill on a photo: white .caption2 over the worst photo there is, a white sky.
    let chip = ReadableVeil.contrast(of: 1, over: white, veil: scrim("chip"))
    assert(chip >= Contrast.text, "pastille sur un ciel blanc : \(chip):1 avec chip = \(scrim("chip"))")
    assert(ReadableVeil.contrast(of: 1, over: white, veil: 0.45) < Contrast.text,
           "l'ancienne pastille à 0,45 ne passait pas : sinon ce check ne mesure rien")
    // The caption ground is at full strength from 0.4 down; a widget caption's first line
    // starts no higher than that (20 pt of padding over a one-line caption of about 38).
    assert(theme.contains("location: 0.4)"), "le dégradé de légende atteint caption à 0,4")
    let caption = ReadableVeil.contrast(of: 1, over: white, veil: scrim("caption"))
    assert(caption >= Contrast.text, "légende sur un ciel blanc : \(caption):1")
    let twoStop = ReadableVeil.contrast(of: 1, over: white, veil: scrim("caption") * 0.42)
    assert(twoStop < 3, "l'ancien dégradé à deux points laissait la première ligne à \(twoStop):1")

    // Lumière works out its tints against the inks it is given, typed in PhotoLight: they
    // must be the catalog's, or a tint would be proved readable under a colour nobody draws.
    let mutedLooks = variants("Muted")
    for (look, key) in [(Contrast.Appearance.light, "light"), (.dark, "dark")] {
        for increased in [false, true] {
            let typed = PhotoLight.inks(look, increased: increased).map(\.colour)
            let grey = mutedLooks[key + (increased ? "+" : "")]
            let expected = [PhotoLight.base(look == .light ? .dark : .light), grey, accent[look], warning[look]]
            for (ink, wanted) in zip(typed, expected) {
                guard let wanted else { assertionFailure("encre de Lumière sans valeur au catalogue"); continue }
                assert(((ink - wanted) * (ink - wanted)).max() < 0.25 / (255 * 255),
                       "PhotoLight.inks \(key)\(increased ? "+" : "") : \(ink) contre \(wanted) au catalogue")
            }
            assert(typed.count == 4, "PhotoLight.inks : texte, Muted, accent, avertissement")
        }
    }
    print("ok — les couleurs de Keo se lisent, en clair comme en sombre")
}
