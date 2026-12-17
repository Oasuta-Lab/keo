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

/// Sorting photo by photo, full screen on the viewer's dark light. It only fills the « À
/// supprimer » pile: the one way to the NAS stays the pile's own button, with its
/// confirmation, offered in the recap.
///
/// The photos are a deck of prints: the one on top is thrown to a side, the next ones lie
/// under it. What the hand means lives in `CardDeck`; this view only draws it.
///
/// Presented as a `fullScreenCover`, like the viewer: no destination is declared here.
struct TriageView: View {
    let client: FreeboxClient
    let request: TriageRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorContrast
    @EnvironmentObject private var undoer: Undoer

    @State private var series: TriageSeries?
    @State private var reachable = false
    /// One write at a time: a second tap while the first decision is being written would
    /// decide on a photo the reader has not seen yet.
    @State private var busy = false
    /// The top card is on its way off the table: nothing else may be decided meanwhile.
    @State private var flying = false
    @State private var showingRecap = false
    @State private var enlarged = false
    @State private var drag: CGSize = .zero
    @State private var gripping = false
    @State private var armed: CardDeck.Side?
    /// Where an undone card comes back from, read by its insertion.
    @State private var returning: CGSize?
    @State private var deckWidth: CGFloat = 393
    /// The haptics' triggers: Keo's three, and none for an undo.
    @State private var grips = 0
    @State private var edges = 0
    @State private var drops = 0
    /// Every ten photos decided, a notch in place of the drop; `best` is the furthest the run
    /// has gone, so a ten reached again after an undo stays quiet.
    @State private var notches = 0
    @State private var best = 0
    @State private var touchedPile = false
    @State private var pileKeys: Set<DiscardKey> = []
    @State private var pileTotals: (count: Int, bytes: Int64) = (0, 0)
    /// The light on screen: the last one read, kept until the next photo has given its own, so
    /// the ground fades from one light to the next instead of dropping to black between them.
    @State private var light: PhotoLight.Light?
    @State private var failure: String?

    private static let lookahead = 6

    private var locked: Bool { busy || flying }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LightField(palette: palette, base: PhotoLight.base(.dark), layout: .viewer)
                .ignoresSafeArea()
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
        .sensoryFeedback(.impact(flexibility: .soft, intensity: CardDeck.Feel.grip.intensity),
                         trigger: grips)
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: CardDeck.Feel.edge.intensity),
                         trigger: edges)
        .sensoryFeedback(.impact(flexibility: .solid, intensity: CardDeck.Feel.drop.intensity),
                         trigger: drops)
        .sensoryFeedback(.success, trigger: notches)
        .task { await start() }
        .task(id: series?.current?.id) { await readLight() }
        .onChange(of: undoer.revision) { _, _ in Task { await readPile() } }
        .onDisappear { if touchedPile { undoer.changed() } }
        .alert("Tri", isPresented: Binding(get: { failure != nil },
                                           set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    /// Always the dark light, like the viewer's: the sort is dark in every appearance. Plain
    /// black until the top photo has given its own.
    private var palette: PhotoLight.Palette {
        guard !showingRecap, series?.current != nil, let light
        else { return PhotoLight.Palette(top: .zero, middle: .zero, bottom: .zero, card: .zero) }
        return PhotoLight.palette(for: light, .dark, increased: colorContrast == .increased)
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
                deck(series, top: item)
                    // The prints beneath reach lower than the top one: their room is kept, so
                    // the run's line under the deck never lands on a white margin.
                    .padding(.bottom, CardDeck.pose(depth: CardDeck.visible - 1, order: 0).y)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { deckWidth = $0 }
                if let run = CardDeck.run(series.decisions.count) {
                    Text(run)
                        .font(.system(.title3, design: .rounded, weight: .black))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(.white)
                        .contentTransition(reduceMotion ? .opacity
                                           : .numericText(value: Double(series.decisions.count)))
                        .transition(.opacity)
                }
                caption(item)
            }
            bottomBar(series)
        }
    }

    /// The top card and the two under it. Each card keeps its identity as it rises, so its
    /// pose animates; under Reduce Motion the whole deck is one view per top card instead,
    /// and only fades.
    private func deck(_ series: TriageSeries, top: Item) -> some View {
        let cards = enlarged ? [top] : [top] + series.upcoming(CardDeck.visible - 1)
        return ZStack {
            ForEach(Array(cards.enumerated()).reversed(), id: \.element.id) { depth, item in
                let pose = CardDeck.pose(depth: depth, order: series.position + depth)
                let onTop = depth == 0
                TriageCard(item: item, client: client, reachable: reachable, onTop: onTop,
                           enlarged: $enlarged, lean: onTop ? CardDeck.lean(drag) : 0)
                    .scaleEffect(pose.scale)
                    .rotationEffect(.degrees(pose.degrees
                        + (onTop ? CardDeck.tilt(drag, reduceMotion: reduceMotion) : 0)))
                    .offset(x: onTop ? drag.width : 0, y: pose.y + (onTop ? drag.height * 0.2 : 0))
                    .allowsHitTesting(onTop)
                    // Every gesture has its action, for VoiceOver and Switch Control. Only the top
                    // card is heard; the actions sit on every card so that a card rising to the
                    // top keeps its identity, and its image, instead of being rebuilt.
                    .accessibilityHidden(!onTop)
                    .accessibilityAction(named: "Mettre de côté") { send(.aside) }
                    .accessibilityAction(named: "Garder") { send(.keep) }
                    .transition(onTop && returning != nil
                                ? .asymmetric(insertion: .offset(returning ?? .zero), removal: .opacity)
                                : .opacity)
                    .zIndex(Double(-depth))
            }
        }
        .gesture(swipe, including: enlarged ? .subviews : .all)
        .id(reduceMotion ? top.id : "paquet")
        .transition(.opacity)
    }

    /// Close, the series and « Terminer » on one line while every word fits whole. Otherwise
    /// the two buttons share a line and the series takes the whole width under them: squeezed
    /// between the buttons at AX3 it came out « Toute… », and the button « Termi-ner ».
    private func topBar(_ series: TriageSeries) -> some View {
        let close = Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Fermer")
        let finish = Button("Terminer") { showingRecap = true }
            .font(.body.weight(.semibold))
            .fixedSize()
            .frame(minWidth: 44, minHeight: 44)
        return ViewThatFits(in: .horizontal) {
            HStack {
                close
                Spacer()
                heading(series).fixedSize()
                Spacer()
                finish
            }
            VStack(spacing: 2) {
                HStack {
                    close
                    Spacer()
                    finish
                }
                heading(series)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
            }
        }
        // Past AX3 the bar would only take the photo's room: AX3 is the size it must hold.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    /// The series and where the sort stands in it, heard as one heading.
    private func heading(_ series: TriageSeries) -> some View {
        VStack(spacing: 2) {
            Text(series.title).font(.headline).lineLimit(3).multilineTextAlignment(.center)
            Text(series.progressLabel())
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
    /// where the thumb rests. A button throws the card the way the thumb would.
    private func bottomBar(_ series: TriageSeries) -> some View {
        let aside = Button { send(.aside) } label: {
            Text("Mettre de côté")
                // Beside the undo at AX3 the words had 260 pt and came out « Mettre de c… ».
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(.white.opacity(CardDeck.capsule), in: Capsule())
        }
        let keep = Button { send(.keep) } label: {
            Text("Garder")
                .foregroundStyle(Color("OnAccent"))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accentColor, in: Capsule())
        }
        let back = Button { undo() } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .background(.white.opacity(CardDeck.capsule), in: Circle())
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
        .disabled(locked)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard !locked else { return }
                if !gripping {
                    gripping = true
                    grips += 1
                }
                drag = value.translation
                let now = CardDeck.armed(value.translation, was: armed)
                if CardDeck.feel(from: armed, to: now) == .edge { edges += 1 }
                armed = now
            }
            .onEnded { value in
                defer {
                    gripping = false
                    armed = nil
                }
                guard !locked else { return }
                switch CardDeck.release(translation: value.translation,
                                        predicted: value.predictedEndTranslation, armed: armed) {
                case .settle:
                    withAnimation(reduceMotion ? nil : .snappy) { drag = .zero }
                case .send(let side):
                    send(side, from: value.translation)
                }
            }
    }

    /// Off the table, then written: the card is already gone when the next one rises, so
    /// the decision reads as the throw itself.
    private func send(_ side: CardDeck.Side, from translation: CGSize = .zero) {
        guard !locked, series?.current != nil else { return }
        let choice: TriageSeries.Choice = side == .keep ? .keep : .discard
        switch CardDeck.departure(side, from: translation, width: deckWidth,
                                  reduceMotion: reduceMotion) {
        case .fade:
            decide(choice)
        case .fly(let away):
            flying = true
            withAnimation(.easeIn(duration: 0.2)) {
                drag = away
            } completion: {
                flying = false
                decide(choice)
            }
        }
    }

    // MARK: Recap

    private func recap(_ series: TriageSeries) -> some View {
        TriageRecap(client: client, finished: series.isFinished, line: series.recap(),
                    preamble: series.preamble(), kept: series.kept, discarded: series.discarded,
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

    /// From the thumbnail the deck already shows, never the original.
    private func readLight() async {
        guard let current = series?.current,
              let read = await PhotoLight.read(current, client: client), !Task.isCancelled
        else { return }
        light = read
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
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .snappy(duration: 0.3)) {
                        series?.decide(choice, added: added)
                        drag = .zero
                        enlarged = false
                    }
                    let decided = series?.decisions.count ?? 0
                    if CardDeck.notches(decided, best: best) {
                        notches += 1
                    } else {
                        drops += 1
                    }
                    best = max(best, decided)
                    if choice == .discard { touchedPile = true }
                    prefetch()
                }
            } catch {
                trace("triage write FAILED \(error)")
                failure = "La décision n'a pas pu être enregistrée."
                withAnimation(reduceMotion ? nil : .snappy) { drag = .zero }
            }
            busy = false
        }
    }

    private func undo() {
        guard !locked, let last = series?.decisions.last else { return }
        busy = true
        Task {
            do {
                try await TriageSeries.unwrite(last, store: .shared)
                let side: CardDeck.Side = last.choice == .keep ? .keep : .aside
                if case .fly(let from) = CardDeck.arrival(side, width: deckWidth,
                                                          reduceMotion: reduceMotion) {
                    returning = from
                }
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .snappy(duration: 0.35)) {
                    series?.undo()
                    showingRecap = false
                    drag = .zero
                } completion: {
                    returning = nil
                }
                if last.choice == .discard { touchedPile = true }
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
    /// Kept in this session, in order: a finished series opens them in a fan.
    var kept: [Item] = []
    /// Set aside in this session, in order.
    let discarded: [Item]
    let canUndo: Bool
    let busy: Bool
    let reachable: Bool
    let pileKeys: Set<DiscardKey>
    let pileTotals: (count: Int, bytes: Int64)
    /// The duel of copies hands videos here: the words follow.
    var videos = false
    /// The page's title, finished or paused, and the way back in.
    var words = Words(finished: "Série terminée", paused: "Tri en pause", resume: "Reprendre le tri")
    let undo: () -> Void
    let resume: () -> Void
    let rescue: (Item) -> Void
    let close: () -> Void

    struct Words {
        let finished: String
        let paused: String
        let resume: String
    }

    /// As large as an empty page's title, and bounded the same way.
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 38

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
                    if finished && !kept.isEmpty {
                        KeptFan(items: CardDeck.fanned(kept), total: kept.count, client: client)
                    }
                    Text(finished ? words.finished : words.paused)
                        .font(.system(size: min(titleSize, 56), weight: .black, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text(line).font(.title3)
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
                            Button(words.resume) { resume() }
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

/// One print of the deck: the photo in a white margin, with a shadow on the table. The grid
/// thumbnail at once; on top, the original once the box sends it — at home only, since away
/// from home only the thumbnail exists. The top card, touched, fills the screen and zooms
/// like the viewer.
private struct TriageCard: View {
    let item: Item
    let client: FreeboxClient
    let reachable: Bool
    let onTop: Bool
    @Binding var enlarged: Bool
    /// -1 to 1: how far the thumb has taken the card towards a side.
    let lean: Double

    @State private var image: UIImage?
    @State private var zoomed = false

    var body: some View {
        ZStack {
            if let image {
                if enlarged && onTop {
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
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .overlay { verdict }
                        .modifier(Print())
                        .padding(.horizontal, 28)
                        .onTapGesture { if onTop { enlarged = true } }
                }
            } else if onTop {
                ProgressView().tint(.white)
            } else {
                Color(white: 0.16)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .modifier(Print())
                    .padding(.horizontal, 28)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name + (item.captureDate.map { ", " + HumanDate.story($0) } ?? ""))
        .accessibilityAddTraits(.isImage)
        .accessibilityHint("Glisse à gauche pour la mettre de côté, à droite pour la garder")
        .task(id: "\(item.path)|\(onTop)") {
            let preview = Task { @MainActor in
                guard image == nil,
                      let thumb = await ThumbnailPipeline.shared.thumbnail(for: item, client: client),
                      image == nil else { return }
                image = thumb
            }
            defer { preview.cancel() }
            guard onTop, reachable, let file = try? await client.download(item.path) else { return }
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
        if lean < 0 {
            stamp("De côté", ink: .black, ground: .white).opacity(-lean)
        } else if lean > 0 {
            stamp("Gardée", ink: Color("OnAccent"), ground: .accentColor).opacity(lean)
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

/// The end of a finished series: the prints kept, opening like a hand of cards. Where each
/// one lies is `CardDeck.spread`'s; under Reduce Motion the fan is laid out open, flat, and
/// nothing travels.
private struct KeptFan: View {
    let items: [Item]
    let total: Int
    let client: FreeboxClient

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scaledCard: CGFloat = 92
    @State private var open = false
    @State private var width: CGFloat = 360

    /// Bigger with the text, but not past the point where seven no longer make a hand, nor
    /// where the recap's words lose their room at AX3.
    private var card: CGFloat { min(scaledCard, 108) }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let place = CardDeck.spread(index, of: items.count, width: width,
                                            card: CGSize(width: card + 14, height: card * 4 / 3 + 14),
                                            open: open, reduceMotion: reduceMotion)
                FanPrint(item: item, client: client, width: card)
                    .rotationEffect(.degrees(place.degrees))
                    .offset(x: place.x, y: place.y)
                    .zIndex(Double(index))
            }
        }
        .padding(.top, 16)
        // The turned prints and the fall of the outer ones, below the print's own height.
        .frame(maxWidth: .infinity, minHeight: card * 4 / 3 + 14 + card * 0.8, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            guard !reduceMotion else {
                open = true
                return
            }
            withAnimation(.spring(duration: 0.7, bounce: 0.15).delay(0.25)) { open = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("En éventail, " + Plural.count(total, "photo gardée", "photos gardées"))
        .accessibilityAddTraits(.isImage)
    }
}

private struct FanPrint: View {
    let item: Item
    let client: FreeboxClient
    let width: CGFloat

    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.16)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: width, height: width * 4 / 3)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .modifier(Print())
            .task(id: item.path) {
                image = await ThumbnailPipeline.shared.thumbnail(for: item, client: client)
            }
    }
}

/// A photographic print: a white margin and a shadow, so the deck reads as paper on a table
/// rather than pictures floating in the dark.
struct Print: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(7)
            .background(.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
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
