import SwiftUI

extension Color {
    /// An encoded sRGB colour worked out by `PhotoLight`.
    init(light: SIMD3<Double>) {
        self.init(.sRGB, red: light.x, green: light.y, blue: light.z)
    }
}

/// The ground of a Lumière screen: the page's plain colour and the photograph's light in halos
/// over it. Only the photograph's own colours, at any strength, over the plain page: that is
/// the blend `checkPhotoLight` bounds, so nothing else may be painted here.
///
/// A new photo's light fades in over the old one rather than the colours being interpolated:
/// a fade is the blend the check sweeps. With Reduce Motion it simply changes.
struct LightField: View {
    enum Layout {
        /// Three halos down the page, the way the photograph's thirds lie.
        case home
        /// Only above and below: behind the photo itself the viewer keeps its black.
        case viewer
    }

    let palette: PhotoLight.Palette
    let base: SIMD3<Double>
    let layout: Layout

    /// The corner of a pill of glass, and of the solid one beside it: half its height at the
    /// default text size, so a capsule there.
    static let pillRadius: CGFloat = 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color(light: base)
            halos(palette)
                .id(palette)
                .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: layout == .home ? 1 : 0.6), value: palette)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func halos(_ palette: PhotoLight.Palette) -> some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height)
            ZStack {
                switch layout {
                case .home:
                    halo(palette.top, at: UnitPoint(x: 0.1, y: 0.05), radius: reach * 0.55)
                    halo(palette.middle, at: UnitPoint(x: 1, y: 0.5), radius: reach * 0.5)
                    halo(palette.bottom, at: UnitPoint(x: 0.15, y: 1), radius: reach * 0.55)
                case .viewer:
                    halo(palette.top, at: UnitPoint(x: 0.5, y: -0.05), radius: reach * 0.45)
                    halo(palette.bottom, at: UnitPoint(x: 0.5, y: 1.05), radius: reach * 0.45)
                }
            }
        }
    }

    private func halo(_ colour: SIMD3<Double>, at centre: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [Color(light: colour), Color(light: colour).opacity(0)],
                       center: centre, startRadius: 0, endRadius: radius)
    }
}

/// A raised block on a Lumière ground. In light, the page's white laid as glass over the halos,
/// so the halo shows through and the block only ever gets lighter than the ground under it. In
/// dark, the middle tint, a level up from the black around it. Opaque under Reduce Transparency
/// and Increase Contrast, with an edge that shows under the latter.
struct LightCard: ViewModifier {
    let palette: PhotoLight.Palette
    let radius: CGFloat

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var opaque: Bool { reduceTransparency || contrast == .increased }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(Color(light: palette.card).opacity(opaque ? 1 : scheme == .dark ? 0.85 : 0.62))
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? AnyShapeStyle(Color(.separator))
                                   : scheme == .dark ? AnyShapeStyle(.white.opacity(0.08))
                                   : AnyShapeStyle(.black.opacity(0.06)),
                                   lineWidth: contrast == .increased ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}

/// Glass over a grid: a bar or a pill that photographs scroll under. The card's colour at
/// `PhotoLight.veil`, so the text on it reads over the blackest photo in light and the whitest
/// in dark. No material under it: a material makes `.primary` vibrant, a colour no check can
/// bound, and at the veil's opacity the blur hardly showed anyway. Opaque under Reduce
/// Transparency and Increase Contrast; a pill gets an edge under the latter.
struct LightGlass<S: Shape>: ViewModifier {
    let palette: PhotoLight.Palette
    let shape: S
    let outlined: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var opaque: Bool { reduceTransparency || contrast == .increased }

    func body(content: Content) -> some View {
        let veil = opaque ? 1 : PhotoLight.veil(palette, Contrast.Appearance(scheme),
                                                 increased: contrast == .increased)
        content
            .background { shape.fill(Color(light: palette.card).opacity(veil)) }
            .overlay {
                if outlined, contrast == .increased {
                    shape.stroke(Color(.separator), lineWidth: 1).allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func lightCard(_ palette: PhotoLight.Palette, radius: CGFloat) -> some View {
        modifier(LightCard(palette: palette, radius: radius))
    }

    /// A bar across the screen, under the navigation bar or above the grid.
    func lightBar(_ palette: PhotoLight.Palette) -> some View {
        modifier(LightGlass(palette: palette, shape: Rectangle(), outlined: false))
    }

    /// A capsule while it holds one line; at the largest text sizes, where a period wraps
    /// onto three, a rounded block rather than an oval.
    func lightPill(_ palette: PhotoLight.Palette) -> some View {
        modifier(LightGlass(palette: palette, shape: RoundedRectangle(cornerRadius: LightField.pillRadius,
                                                                       style: .continuous),
                            outlined: true))
    }
}

extension PhotoLight {
    /// The light of a photograph, from its thumbnail: almost always already decoded by the
    /// grid, never the original. Kept by path, so the next screen asking for it has it at once.
    static func read(_ item: Item, client: FreeboxClient) async -> Light? {
        if let kept = await Cache.shared.light(for: item.path) { return kept }
        guard let thumb = await ThumbnailPipeline.shared.thumbnail(for: item, client: client),
              let cgImage = thumb.cgImage, !Task.isCancelled else { return nil }
        guard let light = await Task.detached(priority: .userInitiated, operation: {
            ReadableVeil.tone(of: cgImage).map(PhotoLight.light(of:))
        }).value else { return nil }
        await Cache.shared.keep(light, for: item.path)
        return light
    }

    /// A screen's palette, from the light it was given or the plain one while it has none.
    static func palette(for light: Light?, _ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Palette {
        let look = Contrast.Appearance(scheme)
        let increased = contrast == .increased
        guard let light else { return .plain(look, increased: increased) }
        return palette(for: light, look, increased: increased)
    }
}

extension Contrast.Appearance {
    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}
