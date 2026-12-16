import SwiftUI

/// What a sort is about: the photos of a grid, or the whole library from the home screen.
struct TriageRequest: Identifiable {
    enum Scope {
        /// In the grid's order, the pile's hidden items included so they count as done.
        case items([Item])
        case library
    }

    let id = UUID()
    let title: String
    let scope: Scope
}

/// Sorting photo by photo, full screen on black. It only fills the « À supprimer » pile: the
/// one way to the NAS stays the pile's own button, with its confirmation, offered in the recap.
///
/// Presented as a `fullScreenCover`, like the viewer: no destination is declared here.
struct TriageView: View {
    let client: FreeboxClient
    let request: TriageRequest

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var undoer: Undoer

    @State private var series: TriageSeries?
    @State private var reachable = false
    /// One write at a time: a second tap while the first decision is being written would
    /// decide on a photo the reader has not seen yet.
    @State private var busy = false
    @State private var showingRecap = false
    @State private var enlarged = false
    @State private var drag: CGSize = .zero
    /// The haptic's trigger: decisions only, never an undo.
    @State private var decisionsMade = 0
    @State private var touchedPile = false
    @State private var pileKeys: Set<DiscardKey> = []
    @State private var pileTotals: (count: Int, bytes: Int64) = (0, 0)
    @State private var failure: String?

    private static let threshold: CGFloat = 110
    private static let lookahead = 6

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let series {
                if series.total == 0 || series.pending.isEmpty {
                    nothingToSort(series)
                } else if showingRecap || series.isFinished {
                    recap(series)
                } else {
                    sorting(series)
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .preferredColorScheme(.dark)
        .background(ShakeCatcher { undo() })
        .sensoryFeedback(.selection, trigger: decisionsMade)
        .task { await start() }
        .onChange(of: undoer.revision) { _, _ in Task { await readPile() } }
        .onDisappear { if touchedPile { undoer.changed() } }
        .alert("Tri", isPresented: Binding(get: { failure != nil },
                                           set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: Sorting

    private func sorting(_ series: TriageSeries) -> some View {
        VStack(spacing: 0) {
            topBar(series)
            if series.decisions.isEmpty, let preamble = series.preamble() {
                Text(preamble)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
            }
            if let item = series.current {
                // The question the screen asks, so the two buttons read as its answers.
                // Bounded: at the largest sizes it would push the photo off the screen.
                Text("On la garde ?")
                    .font(.system(.largeTitle, design: .rounded, weight: .black))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                TriagePhoto(item: item, client: client, reachable: reachable,
                            enlarged: $enlarged, drag: drag, threshold: Self.threshold)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gesture(swipe, including: enlarged ? .subviews : .all)
                    .accessibilityAction(named: "Mettre de côté") { decide(.discard) }
                    .accessibilityAction(named: "Garder") { decide(.keep) }
                caption(item)
            }
            bottomBar(series)
        }
    }

    private func topBar(_ series: TriageSeries) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Fermer")
            Spacer()
            VStack(spacing: 2) {
                // Two lines rather than one: at AX3 « Toutes les photos » came out as
                // « Toutes le… » between the close button and « Terminer ».
                Text(series.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(series.progressLabel())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Terminer") { showingRecap = true }
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    /// The capture date only — the modification date on a NAS is the copy date — told as a
    /// memory, then the weight, which is what the decision frees.
    private func caption(_ item: Item) -> some View {
        VStack(spacing: 2) {
            Text(item.captureDate.map { HumanDate.story($0) } ?? "Date de prise de vue inconnue")
                .font(.headline)
                .fontDesign(.rounded)
                .foregroundStyle(.white)
            Text(item.size.formatted(.byteCount(style: .file)))
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        // The photo gives way rather than the date: at AX3 the day was cut to « Un dimanche… ».
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// Heaviest gesture on the left, as everywhere in Keo; the undo between, under the
    /// resting thumb. The two answers in words and in Keo's accent rather than the system's
    /// red and green: « Mettre de côté » is what the button does — nothing leaves the NAS
    /// before the pile's own button — and a red trash can said otherwise.
    ///
    /// Side by side while the words fit; at the largest sizes, stacked, « Garder » on top
    /// where the thumb rests.
    private func bottomBar(_ series: TriageSeries) -> some View {
        let aside = Button { decide(.discard) } label: {
            Text("Mettre de côté")
                // Beside the undo at AX3 the words had 260 pt and came out « Mettre de c… ».
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(.white.opacity(0.14), in: Capsule())
        }
        let keep = Button { decide(.keep) } label: {
            Text("Garder")
                .foregroundStyle(Color("OnAccent"))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accentColor, in: Capsule())
        }
        let back = Button { undo() } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .background(.white.opacity(0.14), in: Circle())
        }
        .accessibilityLabel("Annuler la dernière décision")
        .disabled(series.decisions.isEmpty)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                aside
                back
                keep
            }
            VStack(spacing: 10) {
                keep
                HStack(spacing: 10) {
                    aside
                    back
                }
            }
        }
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard !busy else { return }
                drag = value.translation
            }
            .onEnded { value in
                guard !busy else { return }
                let x = value.translation.width
                guard abs(x) > Self.threshold else {
                    withAnimation(.snappy) { drag = .zero }
                    return
                }
                withAnimation(.easeIn(duration: 0.18)) {
                    drag = CGSize(width: x > 0 ? 700 : -700, height: value.translation.height)
                }
                decide(x > 0 ? .keep : .discard)
            }
    }

    // MARK: Recap

    private func recap(_ series: TriageSeries) -> some View {
        TriageRecap(client: client, finished: series.isFinished, line: series.recap(),
                    preamble: series.preamble(), discarded: series.discarded,
                    canUndo: !series.decisions.isEmpty, busy: busy, reachable: reachable,
                    pileKeys: pileKeys, pileTotals: pileTotals,
                    undo: undo, resume: { showingRecap = false }, rescue: rescue,
                    close: { dismiss() })
    }

    private func nothingToSort(_ series: TriageSeries) -> some View {
        EmptyPage(title: series.total == 0 && series.waiting == 0 ? "Rien à trier."
                                                                   : "Tout est trié.",
                  lead: series.preamble() ?? "Ce que tu as gardé ou mis de côté ne revient pas "
                      + "dans le tri.") {
            Button("Fermer") { dismiss() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color("OnAccent"))
        }
        .foregroundStyle(.white)
    }

    // MARK: Work

    private func start() async {
        async let home = client.answers()
        let candidates: [Item]
        switch request.scope {
        case .items(let items):
            candidates = items
        case .library:
            let store = IndexStore.shared
            let shown = (try? await store.recentMedia(under: FreeboxClient.rootPath,
                                                      limit: 1_000_000, kinds: [.image])) ?? []
            let pile = (try? await store.discards()) ?? []
            candidates = shown + pile
        }
        reachable = await home
        let available = reachable ? nil
            : await ThumbnailPipeline.shared.cached(among: candidates)
        do {
            series = try await TriageSeries.load(title: request.title, candidates: candidates,
                                                 store: .shared, available: available)
        } catch {
            failure = "L'index n'a pas pu être lu."
            series = TriageSeries.make(title: request.title, candidates: [], favourites: [],
                                       kept: [], pile: [])
        }
        trace("triage start title=\(request.title) pending=\(series?.pending.count ?? 0) "
            + "done=\(series?.alreadyDone ?? 0) waiting=\(series?.waiting ?? 0) home=\(reachable)")
        await readPile()
        prefetch()
    }

    private func readPile() async {
        pileKeys = (try? await IndexStore.shared.discardKeys()) ?? []
        pileTotals = (try? await IndexStore.shared.discardTotals()) ?? (0, 0)
    }

    private func prefetch() {
        guard let upcoming = series?.upcoming(Self.lookahead), !upcoming.isEmpty else { return }
        let client = client
        Task { await ThumbnailPipeline.shared.prefetch(upcoming, client: client) }
    }

    private func decide(_ choice: TriageSeries.Choice) {
        guard !busy, let item = series?.current else { return }
        busy = true
        Task {
            do {
                let added = try await TriageSeries.write(choice, item, store: .shared)
                if series?.current == item {
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) {
                        series?.decide(choice, added: added)
                        drag = .zero
                        enlarged = false
                    }
                    decisionsMade += 1
                    if choice == .discard { touchedPile = true }
                    prefetch()
                }
            } catch {
                trace("triage write FAILED \(error)")
                failure = "La décision n'a pas pu être enregistrée."
                withAnimation(.snappy) { drag = .zero }
            }
            busy = false
        }
    }

    private func undo() {
        guard !busy, let last = series?.decisions.last else { return }
        busy = true
        Task {
            do {
                try await TriageSeries.unwrite(last, store: .shared)
                series?.undo()
                if last.choice == .discard { touchedPile = true }
                showingRecap = false
                drag = .zero
                await readPile()
            } catch {
                trace("triage undo FAILED \(error)")
                failure = "La décision n'a pas pu être annulée."
            }
            busy = false
        }
    }

    private func rescue(_ item: Item) {
        guard !busy,
              let before = series?.decisions.first(where: { $0.item == item
                                                            && $0.choice == .discard })
        else { return }
        busy = true
        Task {
            do {
                try await TriageSeries.writeRescue(before, store: .shared)
                series?.rescue(item)
                touchedPile = true
                await readPile()
            } catch {
                trace("triage rescue FAILED \(error)")
                failure = "La photo n'a pas pu être repêchée."
            }
            busy = false
        }
    }
}

/// The end of a sort, shared by the photo-by-photo sort and the duel: what was kept and set
/// aside, the photos to rescue, then the pile's own way to the trash when the box answers.
struct TriageRecap: View {
    let client: FreeboxClient
    let finished: Bool
    /// « 38 gardées, 14 à supprimer, 410 Mo ».
    let line: String
    let preamble: String?
    /// Set aside in this session, in order.
    let discarded: [Item]
    let canUndo: Bool
    let busy: Bool
    let reachable: Bool
    let pileKeys: Set<DiscardKey>
    let pileTotals: (count: Int, bytes: Int64)
    /// The duel of copies hands videos here: the words follow.
    var videos = false
    let undo: () -> Void
    let resume: () -> Void
    let rescue: (Item) -> Void
    let close: () -> Void

    var body: some View {
        let rescuable = discarded.filter { pileKeys.contains(DiscardKey($0)) }
        return VStack(spacing: 0) {
            HStack {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Fermer")
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(finished ? "Série terminée" : "Tri en pause")
                        .font(.title2.bold())
                    Text(line).font(.headline)
                    if let preamble {
                        Text(preamble).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    if !rescuable.isEmpty {
                        Text(videos
                             ? "Touche une vidéo pour la repêcher : elle sort de la pile et ne "
                               + "sera plus proposée."
                             : "Touche une photo pour la repêcher : elle sort de la pile et "
                               + "ne sera plus proposée.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 2)],
                                  spacing: 2) {
                            ForEach(rescuable) { item in
                                Button { rescue(item) } label: {
                                    Thumb(item: item, client: client, selected: nil,
                                          lookahead: [])
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Repêcher \(item.name)")
                            }
                        }
                    } else if !discarded.isEmpty {
                        Text(videos ? "Les vidéos écartées ne sont plus dans la pile."
                                    : "Les photos écartées ne sont plus dans la pile.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                    HStack(spacing: 12) {
                        if canUndo {
                            Button { undo() } label: {
                                Label("Annuler la dernière", systemImage: "arrow.uturn.backward")
                            }
                            .disabled(busy)
                        }
                        if !finished {
                            Button("Reprendre le tri") { resume() }
                                .buttonStyle(.borderedProminent)
                                .foregroundStyle(Color("OnAccent"))
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .foregroundStyle(.white)

            VStack(spacing: 6) {
                if pileTotals.count > 0 {
                    if pileTotals.count > rescuable.count {
                        Text("La pile « À supprimer » compte "
                           + DiscardPile.summary(count: pileTotals.count, bytes: pileTotals.bytes)
                           + " en tout, et part en un seul lot.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    if reachable {
                        TrashBar(client: client)
                    } else {
                        Text("Rien ne bouge sur le NAS : les photos restent dans la pile "
                           + "« À supprimer » jusqu'au retour à la maison.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                }
                Button("Fermer") { close() }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.bottom, 8)
        }
    }
}

/// The photo on screen: the grid thumbnail at once, the original once the box sends it — at
/// home only, since away from home only the thumbnail exists. Touched, it fills the screen
/// and zooms like the viewer.
private struct TriagePhoto: View {
    let item: Item
    let client: FreeboxClient
    let reachable: Bool
    @Binding var enlarged: Bool
    let drag: CGSize
    let threshold: CGFloat

    @State private var image: UIImage?
    @State private var zoomed = false

    private var leaning: CGFloat { max(-1, min(1, drag.width / threshold)) }

    var body: some View {
        ZStack {
            if let image {
                if enlarged {
                    ZoomableImage(image: image, zoomed: $zoomed)
                        .ignoresSafeArea(edges: .horizontal)
                        .overlay(alignment: .topTrailing) {
                            Button { enlarged = false } label: {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(.black.opacity(0.4), in: Circle())
                            }
                            .accessibilityLabel("Réduire")
                            .padding(12)
                        }
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay { verdict }
                        .padding(.horizontal, 12)
                        .offset(x: drag.width, y: drag.height * 0.2)
                        .rotationEffect(.degrees(Double(drag.width) / 25))
                        .onTapGesture { enlarged = true }
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name + (item.captureDate.map { ", " + HumanDate.story($0) } ?? ""))
        .accessibilityAddTraits(.isImage)
        .accessibilityHint("Glisse à gauche pour la mettre de côté, à droite pour la garder")
        .task(id: item.path) {
            let preview = Task { @MainActor in
                guard let thumb = await ThumbnailPipeline.shared.thumbnail(for: item,
                                                                           client: client),
                      image == nil else { return }
                image = thumb
            }
            defer { preview.cancel() }
            guard reachable, let file = try? await client.download(item.path) else { return }
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            if let full = ImageDecoding.downsample(fileAt: file, maxPixel: 2400),
               !Task.isCancelled {
                image = full
            }
        }
    }

    /// The word the gesture is about to say, growing with the drag.
    @ViewBuilder
    private var verdict: some View {
        if leaning < 0 {
            stamp("De côté", ink: .black, ground: .white).opacity(Double(-leaning))
        } else if leaning > 0 {
            stamp("Gardée", ink: Color("OnAccent"), ground: .accentColor).opacity(Double(leaning))
        }
    }

    /// Filled, the two colours of its button: a coloured word over a photograph has no
    /// contrast to promise, the photo can be any colour, while ink on its own ground keeps
    /// the button's.
    private func stamp(_ word: String, ink: Color, ground: Color) -> some View {
        Text(word.uppercased())
            .font(.title.weight(.heavy))
            .fontDesign(.rounded)
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(ground, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct VerticalGlyphLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.title2)
            // Never broken inside a word: « Suppri-mer » at AX3. Three of these share the
            // width, and each fits whole even at the largest size.
            configuration.title.font(.caption.weight(.semibold)).fixedSize()
        }
        .frame(minWidth: 64, minHeight: 56)
        .contentShape(Rectangle())
    }
}

extension LabelStyle where Self == VerticalGlyphLabelStyle {
    static var verticalGlyph: VerticalGlyphLabelStyle { VerticalGlyphLabelStyle() }
}
