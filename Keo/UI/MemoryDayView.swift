import SwiftUI

/// « Ce jour-là » as a screen: one year's photos in the grid, the other years in a row above.
///
/// Changing year changes what is on screen, it does not push: the stack stays one level deep,
/// so Back always lands on Home, and no destination is declared here (CLAUDE.md §5).
///
/// Years are chips rather than a horizontal swipe. Since iOS 26 a swipe to the right from
/// anywhere on the content is Back, so a swipe meaning « the year before » would fight the
/// system for the same gesture — and lose the reader on the way. The chips are the ones Home
/// already shows on the photograph, drawn for a plain page.
struct MemoryDayView: View {
    let client: FreeboxClient
    let opened: MemoryDay

    @Environment(\.colorScheme) private var colorScheme
    @State private var pages: DayPages?
    @State private var year: Int

    init(client: FreeboxClient, opened: MemoryDay) {
        self.client = client
        self.opened = opened
        _year = State(initialValue: opened.year)
    }

    var body: some View {
        Group {
            if let pages {
                BrowserView(client: client,
                            source: .results(title: opened.title(year),
                                             items: pages.items(in: year)),
                            fixedOrder: .oldest)
                    // A fresh grid per year: where the reader had scrolled to, and what they
                    // had selected, belong to the year they left.
                    .id(year)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(opened.title(year))
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let pages, pages.years.count > 1 {
                selector(pages)
            }
        }
        .task { await load() }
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
            .onChange(of: year) { _, now in
                withAnimation(.snappy) { proxy.scrollTo(now, anchor: .center) }
            }
        }
        .background(.bar)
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

    /// Solid black or white, not `.primary`: over the bar's material `.primary` is drawn
    /// vibrant, and the chosen year came out a grey that read as disabled.
    private var ink: (solid: Color, opposite: Color) {
        colorScheme == .dark ? (.white, .black) : (.black, .white)
    }

    private func chip(_ candidate: Int) -> some View {
        let on = candidate == year
        return Button { year = candidate } label: {
            Text(String(candidate))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(on ? AnyShapeStyle(ink.opposite) : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(on ? AnyShapeStyle(ink.solid)
                                : AnyShapeStyle(.quaternary.opacity(0.6)), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
