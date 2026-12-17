import SwiftUI

/// « Ton année »: one calendar year told from the index, in the style of the chapters — the
/// year in big, its figures, then the months that stand out, the busiest day, the folders, the
/// places, the first and the last photo. Every sentence comes from `YearStory`, which leaves
/// out what it cannot vouch for.
///
/// Always presented as a cover, from Home or from the statistics, and the root of its own
/// stack: the grids it opens are pushed onto that stack, through destinations declared here
/// once (`PushTargets`), never in the view that pushes (CLAUDE.md §5).
///
/// Read from the index alone. The only thing that leaves the phone is a handful of positions
/// for the geocoder, as on the front page, and nothing goes to the NAS but thumbnail reads.
struct YearView: View {
    let client: FreeboxClient
    /// The year to open on; `nil` lets `YearStory.defaultYear` choose.
    var opening: Int?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var path = NavigationPath()
    @State private var tallies: [YearTally] = []
    @State private var complete = false
    @State private var year: Int?
    @State private var items: [Item] = []
    @State private var favourites: Set<Item.ID> = []
    @State private var towns: [Item.ID: String] = [:]
    @State private var story: YearStory.Story?
    @State private var loaded = false
    @State private var light: PhotoLight.Light?

    /// The cover of the book: big, scaled with the text, capped so that at AX3 the figures
    /// still start on the first screen.
    @ScaledMetric(relativeTo: .largeTitle) private var yearSize: CGFloat = 96
    @ScaledMetric(relativeTo: .title) private var figureSize: CGFloat = 34
    @ScaledMetric(relativeTo: .body) private var thumbSide: CGFloat = 76

    private var palette: PhotoLight.Palette {
        PhotoLight.palette(for: light, colorScheme, colorContrast)
    }

    private var look: Contrast.Appearance { Contrast.Appearance(colorScheme) }

    var body: some View {
        NavigationStack(path: $path) {
            page.modifier(PushTargets(client: client, declare: true))
        }
        // A cover inherits the presenting view's environment: without this, the pushes below
        // would land in Home's stack, behind the cover.
        .environment(\.stackPath, $path)
    }

    private var page: some View {
        Group {
            if let story {
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        cover(story)
                        VStack(alignment: .leading, spacing: 32) {
                            masthead(story)
                            if !complete { coverage }
                            months(story)
                            busiest(story)
                            folders(story)
                            places(story)
                            ends(story)
                            remarks(story)
                            colophon
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 32)
                }
                .id(story.year)
                .transition(.opacity)
            } else if loaded {
                EmptyPage(title: "Pas encore d'année à raconter",
                          lead: "Une année se raconte à partir de \(YearStory.minimum) photos datées.",
                          hint: "Elles viennent avec l'indexation : les dates de prise de vue, "
                              + "jamais celles de la copie sur la Freebox.")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            LightField(palette: palette, base: PhotoLight.base(look), layout: .home)
                .ignoresSafeArea()
        }
        .navigationTitle(story.map { "Ton année \(String($0.year))" } ?? "Ton année")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Fermer", systemImage: "xmark") { dismiss() }
            }
            if YearStory.years(tallies).count > 1, let year {
                ToolbarItem(placement: .primaryAction) { picker(year) }
            }
        }
        .task { await loadTallies() }
        .task(id: year) { await loadYear() }
        .task(id: story?.cover?.path) {
            guard let cover = story?.cover, let read = await PhotoLight.read(cover, client: client),
                  !Task.isCancelled else { return }
            light = read
        }
    }

    // MARK: Pieces

    private func picker(_ shown: Int) -> some View {
        Menu {
            Picker("Année", selection: Binding(get: { shown }, set: { year = $0 })) {
                ForEach(YearStory.years(tallies), id: \.self) { candidate in
                    Text(String(candidate)).tag(candidate)
                }
            }
        } label: {
            Label("Choisir l'année", systemImage: "calendar")
        }
        .accessibilityValue(String(shown))
    }

    @ViewBuilder
    private func cover(_ story: YearStory.Story) -> some View {
        if let item = story.cover {
            CoverPhoto(item: item, client: client)
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .clipped()
        }
    }

    /// One header for VoiceOver: the year, said once, then its figures.
    private func masthead(_ story: YearStory.Story) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(story.ongoing ? "TON ANNÉE, JUSQU'ICI" : "TON ANNÉE")
                    .font(.caption.weight(.semibold))
                    .tracking(1)
                    .foregroundStyle(Theme.muted)
                Text(String(story.year))
                    .font(.system(size: min(yearSize, 120), weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color(light: PhotoLight.title(palette, look)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            figures(story)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ton année \(String(story.year)). " + story.headline)
        .accessibilityAddTraits(.isHeader)
    }

    /// Two columns while they fit, one at the accessibility sizes.
    private func figures(_ story: YearStory.Story) -> some View {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                        count: columns),
                         alignment: .leading, spacing: 14) {
            ForEach(story.figures, id: \.self) { figure in
                VStack(alignment: .leading, spacing: 0) {
                    Text(figure.value)
                        .font(.system(size: min(figureSize, 52), weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(figure.label)
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private var coverage: some View {
        Label("L'indexation n'a pas encore tout lu : ce récit ne porte que sur ce qu'elle a vu, "
            + "et ne compare rien.", systemImage: "square.stack.3d.up")
            .font(.footnote)
            .foregroundStyle(Theme.muted)
    }

    private func sectionHead(_ title: String, chapo: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold()).fontDesign(.rounded)
            if let chapo {
                Text(chapo)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func months(_ story: YearStory.Story) -> some View {
        if !story.months.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionHead(story.months.count > 1 ? "Les mois forts" : "Le mois fort",
                            chapo: story.months.count > 1
                                ? "Ceux qui tiennent bien plus que leur part de l'année."
                                : "Celui qui tient bien plus que sa part de l'année.")
                VStack(spacing: 0) {
                    ForEach(Array(story.months.enumerated()), id: \.element.id) { index, month in
                        if index > 0 { Divider().padding(.leading, 16) }
                        row(title: month.title, text: month.sentence, cover: month.cover) {
                            path.append(BrowserSource.results(
                                title: "\(month.title) \(String(story.year))", items: month.items))
                        }
                    }
                }
                .lightCard(palette, radius: Theme.Radius.panel)
            }
        }
    }

    @ViewBuilder
    private func busiest(_ story: YearStory.Story) -> some View {
        if let day = story.busiest {
            VStack(alignment: .leading, spacing: 12) {
                sectionHead("Le jour le plus photographié")
                row(title: day.title, text: day.sentence, cover: day.cover) {
                    path.append(BrowserSource.results(title: day.title, items: day.items))
                }
                .lightCard(palette, radius: Theme.Radius.panel)
            }
        }
    }

    @ViewBuilder
    private func folders(_ story: YearStory.Story) -> some View {
        if !story.folders.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionHead("Tes dossiers de l'année")
                VStack(spacing: 0) {
                    ForEach(Array(story.folders.enumerated()), id: \.element.id) { index, folder in
                        if index > 0 { Divider().padding(.leading, 16) }
                        row(title: folder.name, text: folder.detail, cover: folder.cover) {
                            path.append(BrowserSource.folder(path: folder.path, title: folder.name))
                        }
                    }
                }
                .lightCard(palette, radius: Theme.Radius.panel)
            }
        }
    }

    @ViewBuilder
    private func places(_ story: YearStory.Story) -> some View {
        if let places = story.places {
            VStack(alignment: .leading, spacing: 8) {
                sectionHead("Tes lieux")
                Text(places.towns)
                    .font(.title3.weight(.semibold))
                    .fontDesign(.rounded)
                    .fixedSize(horizontal: false, vertical: true)
                Text(places.basis)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func ends(_ story: YearStory.Story) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHead("La première, la dernière")
            VStack(spacing: 0) {
                ForEach([story.first, story.last], id: \.label) { moment in
                    if moment.label != story.first.label { Divider().padding(.leading, 16) }
                    row(title: moment.label, text: moment.when, cover: moment.item) {
                        path.append(BrowserSource.results(title: moment.when, items: moment.day))
                    }
                }
            }
            .lightCard(palette, radius: Theme.Radius.panel)
        }
    }

    @ViewBuilder
    private func remarks(_ story: YearStory.Story) -> some View {
        if !story.remarks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(story.remarks, id: \.self) { remark in
                    Text(remark)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var colophon: some View {
        Text("Composé sur ce téléphone, depuis l'index de Keo et les dates de prise de vue. "
           + "Rien n'a été écrit sur la Freebox.")
            .font(.footnote)
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
    }

    /// A thumbnail beside its title and sentence; under them at the accessibility sizes, where
    /// a column of 120 pt leaves three words a line.
    private func row(title: String, text: String, cover: Item,
                     open: @escaping () -> Void) -> some View {
        Button(action: open) {
            let side = min(thumbSide, 120)
            let thumb = Thumb(item: cover, client: client, selected: nil, lookahead: [])
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tight, style: .continuous))
                .accessibilityHidden(true)
            let words = VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).fontDesign(.rounded).foregroundStyle(.primary)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) { thumb; words }
                } else {
                    HStack(alignment: .center, spacing: 14) { thumb; words }
                }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: Work

    private func loadTallies() async {
        let summary = try? await IndexStore.shared.homeSummary()
        tallies = summary?.years ?? []
        complete = summary.map { !$0.isPartial } ?? false
        if year == nil { year = opening ?? YearStory.defaultYear(tallies) }
        if year == nil { loaded = true }
    }

    private func loadYear() async {
        guard let year else { return }
        let read = (try? await IndexStore.shared.yearMedia(year)) ?? (items: [], favourites: [])
        guard year == self.year else { return }
        items = read.items
        favourites = read.favourites
        towns = [:]
        compose()
        loaded = true
        guard let first = story else { return }
        // The towns come after: the page is whole without them, and a place named late is
        // better than a page held back for the geocoder.
        var named: [Item.ID: String] = [:]
        for spot in YearStory.spots(of: first, in: items) {
            let lookup = await PlaceNamer.shared.name(latitude: spot.latitude, longitude: spot.longitude)
            guard !Task.isCancelled else { return }
            if case .named(let label) = lookup, let town = Chapter.town(of: label) {
                for member in spot.members { named[member] = town }
            }
        }
        guard !named.isEmpty, year == self.year else { return }
        towns = named
        compose()
    }

    private func compose() {
        guard let year else { return }
        let composed = YearStory.compose(items, year: year, favourites: favourites, towns: towns,
                                         years: tallies, complete: complete)
        if reduceMotion || story?.year == composed?.year {
            story = composed
        } else {
            withAnimation(.easeOut(duration: 0.25)) { story = composed }
        }
    }
}

/// What opens « Ton année » as a cover. A fresh identity per tap, so asking again for the same
/// year after closing it opens it again.
struct YearRequest: Identifiable {
    var year: Int?
    let id = UUID()
}

/// The year's cover, edge to edge: the quick thumbnail first, then a sharper one, like the
/// front page's photograph. Decoration for VoiceOver: the page says what the year was.
private struct CoverPhoto: View {
    let item: Item
    let client: FreeboxClient

    private static let side: CGFloat = 1600
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: item.path) {
                if let quick = await ThumbnailPipeline.shared.thumbnail(for: item, client: client),
                   !Task.isCancelled {
                    image = quick
                }
                guard let sharp = await ThumbnailPipeline.shared.thumbnail(for: item, client: client,
                                                                          maxPixel: Self.side),
                      !Task.isCancelled else { return }
                image = sharp
            }
    }
}
