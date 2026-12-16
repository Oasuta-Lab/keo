import SwiftUI

/// « Ce jour-là » as a screen: one year's photos in the grid, under the year in big and the
/// other years in a row of chips.
///
/// Changing year changes what is on screen, it does not push: the stack stays one level deep,
/// so Back always lands on Home, and no destination is declared here (CLAUDE.md §5).
///
/// Years are chips rather than a horizontal swipe. Since iOS 26 a swipe to the right from
/// anywhere on the content is Back, so a swipe meaning « the year before » would fight the
/// system for the same gesture — and lose the reader on the way. The chips are the ones Home
/// shows on the photograph, in glass over the photograph's light.
///
/// The page takes the light of the year's first photo, the one its morning starts on. The
/// field is drawn here rather than by the grid, which is rebuilt with every year: kept, it lets
/// one year's light fade in over the last one's.
struct MemoryDayView: View {
    let client: FreeboxClient
    let opened: MemoryDay

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast
    @State private var pages: DayPages?
    @State private var year: Int
    /// The last year's light stays on until the next one has been read.
    @State private var light: PhotoLight.Light?
    /// Big, and scaled with the text, like Home's caption: the year is what this page is.
    @ScaledMetric(relativeTo: .largeTitle) private var yearSize: CGFloat = 72

    init(client: FreeboxClient, opened: MemoryDay) {
        self.client = client
        self.opened = opened
        _year = State(initialValue: opened.year)
    }

    private var palette: PhotoLight.Palette {
        PhotoLight.palette(for: light, colorScheme, colorContrast)
    }

    private var cover: Item? {
        pages?.items(in: year).first { $0.kind == .image }
    }

    var body: some View {
        Group {
            if let pages {
                BrowserView(client: client,
                            source: .results(title: opened.heading, items: pages.items(in: year)),
                            fixedOrder: .oldest,
                            lit: palette,
                            masthead: AnyView(masthead(pages)))
                    // A fresh grid per year: where the reader had scrolled to, and what they
                    // had selected, belong to the year they left.
                    .id(year)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(opened.heading)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .background {
            LightField(palette: palette, base: PhotoLight.base(Contrast.Appearance(colorScheme)),
                       layout: .home)
                .ignoresSafeArea()
        }
        .task { await load() }
        .task(id: cover?.path) {
            guard let cover, let read = await PhotoLight.read(cover, client: client),
                  !Task.isCancelled else { return }
            light = read
        }
    }

    private func load() async {
        // Uncapped, unlike Home's card: its cap keeps the newest photos, so the oldest year
        // it reaches is cut at the bottom of the list — and here, read from the morning, that
        // year would start at noon.
        let found = (try? await IndexStore.shared.memories(on: opened.day, before: Date(),
                                                           limit: .max)) ?? []
        let loaded = DayPages(found)
        if let landing = loaded.landing(on: year) { year = landing }
        pages = loaded
    }

    /// The year, what that day was, and the other years. In the grid's scroll, the way the
    /// mock-up lays it out: a page that starts with its title, not a bar that stays.
    private func masthead(_ pages: DayPages) -> some View {
        let items = pages.items(in: year)
        let look = Contrast.Appearance(colorScheme)
        return VStack(alignment: .leading, spacing: 6) {
            Text(String(year))
                .font(.system(size: yearSize, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color(light: PhotoLight.title(palette, look)))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                // Clear of the timeline rail's year label, drawn over the top trailing corner.
                .padding(.trailing, 56)
                .accessibilityAddTraits(.isHeader)
            if let first = items.first?.captureDate {
                Text(HumanDate.dayLine(first, count: items.count))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            if pages.years.count > 1 {
                selector(pages)
                    .padding(.top, 6)
                    .padding(.horizontal, -16)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selector(_ pages: DayPages) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(pages.years, id: \.self) { candidate in
                        chip(candidate).id(candidate)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(year, anchor: .center) }
        }
        // One adjustable element, the way VoiceOver reads a picker: swipe up for the year
        // after, down for the year before, rather than a dozen buttons to step through
        // before reaching the photos.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Année")
        .accessibilityValue(String(year))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if let next = pages.year(after: year) { year = next }
            case .decrement: if let previous = pages.year(before: year) { year = previous }
            @unknown default: break
            }
        }
    }

    /// Solid black or white, as on Home where the year on screen is the white chip: the year
    /// chosen stands out of the glass the others are made of.
    private var ink: (solid: Color, opposite: Color) {
        colorScheme == .dark ? (.white, .black) : (.black, .white)
    }

    @ViewBuilder
    private func chip(_ candidate: Int) -> some View {
        let on = candidate == year
        Button { year = candidate } label: {
            let label = Text(String(candidate))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            Group {
                if on {
                    label
                        .foregroundStyle(ink.opposite)
                        .background(ink.solid, in: RoundedRectangle(cornerRadius: LightField.pillRadius,
                                                                     style: .continuous))
                } else {
                    label
                        .foregroundStyle(ink.solid)
                        .lightPill(palette)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
