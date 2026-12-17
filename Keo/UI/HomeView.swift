import SwiftUI

/// Where the app speaks first.
///
/// Opening Keo used to drop you into a folder listing titled with a hostname. That listing is
/// the best folder browser a Freebox will ever have — fifteen years of someone's own
/// organisation — but it was never a home. It stays, one tab over; this is the room that
/// answers "what is in here, and what do I want right now".
///
/// Everything below comes from the local index. The box can be off all day and this screen
/// never blinks — which is the point, since the NAS is on the home network and the phone is
/// not, most of the day.
struct HomeView: View {
    let client: FreeboxClient
    let boxName: String
    /// A day a notification asked for. Taken into `dayChoice` and cleared, so it is a
    /// catch-up like any other and today comes back on its own the next day.
    @Binding var askedDay: MonthDay?

    @EnvironmentObject private var indexer: Indexer
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var undoer: Undoer
    /// Content that moves on its own has to be something the reader can opt out of.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stackPath) private var stackPath

    @State private var summary: HomeSummary?
    @State private var pins: [Item] = []
    /// Pinned folders the index no longer finds on the NAS — same doctrine as the favourites:
    /// said out loud, never purged behind the owner's back.
    @State private var missingPins: [Item] = []
    /// The pins' statistics, and the latest moment's: one query for both.
    @State private var folderStats: [String: FolderStats] = [:]
    @State private var pinCovers: [String: [Item]] = [:]
    @State private var recent: [Item] = []
    /// What has arrived since Keo started watching. Empty while nothing has, and then the
    /// shelf does not show — an empty section on a home screen is a broken promise.
    @State private var arrivals: [Item] = []
    /// How many of them had not been shown yet. Read before the shelf appears, so the figure
    /// survives the very visit that clears it.
    @State private var unseenArrivals = 0
    /// The "À supprimer" pile, counted. Its row only exists while something is in it.
    @State private var pile: (count: Int, bytes: Int64) = (0, 0)
    @State private var triage: TriageRequest?
    @State private var duel: DuelRequest?
    @State private var mapping: PlacesRequest?
    /// The photo « Surprends-moi » landed on, open over the page.
    @State private var surprise: Item?
    @State private var surpriseAnchor: Item.ID?
    @State private var throwing = false
    /// Photos the map can show, or nil until counted.
    @State private var placed: Int?
    /// « 61 groupes · jusqu'à 1,2 Go », or nil until computed.
    @State private var similar: String?
    /// « 182 groupes · jusqu'à 18,2 Go », or nil while unknown or once no copy is left.
    @State private var videoCopies: String?
    /// The *year* on screen, not a page index. Identity and selection used to disagree: the
    /// pages were identified by year but selected by position, so a year set rebuilt under
    /// the carousel — which happens on every indexing batch — left the two naming different
    /// pages. Zero matches no year and falls back to the first page; `load()` snaps it to a
    /// real year as soon as there is one.
    @State private var memoryYear = 0
    /// Another day than today, for the day that was missed. Held here and nowhere else: the
    /// next launch, or the next day, opens on today again.
    @State private var dayChoice: DayChoice?
    /// The chosen day's memories. Today's come with the summary.
    @State private var chosenMemories: [Item] = []
    @State private var pickingDay = false
    /// The morning notification: `nil` until the owner has answered the invitation once.
    @State private var mornings: Bool?
    /// Whether `mornings` has been read yet: until then `nil` means "not known", not "never
    /// answered", and the invitation would flash in on every launch.
    @State private var morningsKnown = false
    @State private var stoppingMornings = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// Advances once per auto-turn, and indexes into each year's photos — so a year that
    /// comes back round does not come back with the same picture.
    @State private var rotation = 0
    /// Each cover's photograph reduced to a grid, keyed by path, as its thumbnail arrives:
    /// what the veils under the text are measured on.
    @State private var tones: [String: ReadableVeil.Tone] = [:]
    /// The same covers' light, which tints the page under the photograph (Lumière).
    @State private var lights: [String: PhotoLight.Light] = [:]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast
    @State private var heroSize: CGSize = .zero
    @State private var topBlock: CGRect = .zero
    @State private var captionBlock: CGRect = .zero
    /// When the memory on screen took its turn. The progress bar is read from the clock
    /// rather than animated: an animation that a swipe interrupts has to be unwound before it
    /// can restart, and that unwinding is exactly what read as the bar being slow to resume.
    @State private var turnStarted = Date()
    /// The logo's trapdoor. Nothing secret inside — just nothing that deserves a permanent
    /// line on the one page the owner looks at every day.
    @State private var knocks = 0
    @State private var lastKnock = Date.distantPast
    @State private var showingStamp = false

    /// How long a memory holds the card.
    private static let turnEvery: TimeInterval = 6

    /// How far through its turn the memory on screen is, from 0 to 1.
    static func turnFraction(since start: Date, now: Date) -> CGFloat {
        let elapsed = now.timeIntervalSince(start)
        return min(max(elapsed / turnEvery, 0), 1)
    }

    /// Height of the screen, for the photograph's share of it.
    @State private var viewport: CGFloat = 0
    /// The page runs under the status bar; what it covers, so the headers can clear it.
    @State private var statusBar: CGFloat = 0
    /// Light status bar while the photograph is under it — see `FrontPage.statusBarOnPhoto`.
    @State private var statusBarOnPhoto = false
    /// The mark stands in for a letter of the wordmark, which grows with the text: a mark that
    /// stayed at 24 pt ended smaller than the « eo » beside it.
    @ScaledMetric(relativeTo: .largeTitle) private var markHeight: CGFloat = 24
    /// The round buttons on the photograph. 38 pt drawn, 44 pt to the finger.
    @ScaledMetric(relativeTo: .body) private var bubble: CGFloat = 38
    /// The memory's year, the une's title. Scaled with the text but capped: at AX3 it would
    /// otherwise push the sentence under it off the photograph.
    @ScaledMetric(relativeTo: .largeTitle) private var heroYear: CGFloat = 88
    /// The town most of the shown year's photos were taken in, keyed by photo: what
    /// `Chapter.opening` reads. Empty until named, and the sentence simply has no place.
    @State private var towns: [Item.ID: String] = [:]
    @State private var showingIndexing = false
    /// Signing out drops a key that iCloud shares with the owner's other devices, so it is
    /// not a local undoable thing.
    @State private var signingOut = false
    @State private var disk: (total: Int64, free: Int64, seen: Date)?
    /// « Tes années »: one card per year the story can tell, from `IndexStore.yearShelves`.
    @State private var yearCards: [YearCards.Card] = []
    @State private var yearRequest: YearRequest?

    /// Position of the selected year, for the auto-turn. Falls back to the first
    /// page, which is also what the carousel shows while the selection matches no year.
    private var shownIndex: Int {
        memoriesByYear.firstIndex { $0.year == memoryYear } ?? 0
    }

    /// The page on screen. Looked up by year, never by a stored index: the list is rebuilt
    /// whenever the index moves, and a stale position would name another year's page.
    private var shown: FrontPage.Year? {
        let years = memoriesByYear
        guard !years.isEmpty else { return nil }
        return years[shownIndex]
    }

    private func subtitle(for group: FrontPage.Year) -> String {
        let photos = group.items.count { $0.kind == .image }
        let videos = group.items.count { $0.kind == .video }
        // Memories are photos and videos only; « élément » stays for anything else that
        // would slip in, rather than a count that leaves it out.
        let count = photos + videos == group.items.count
            ? Plural.media(photos: photos, videos: videos)
            : Undoer.count(group.items.count, "élément", "éléments")
        guard let day = group.items.first?.captureDate else { return count }
        return "\(HumanDate.story(day)) · \(count)"
    }

    /// The day the card is about, `nil` for today.
    private var shownDay: MonthDay? { dayChoice?.shown() }

    private var memoriesByYear: [FrontPage.Year] {
        guard let summary else { return [] }
        return FrontPage.years(of: shownDay == nil ? summary.memories : chosenMemories)
    }

    /// What leads the page, read from what is already loaded: the memories come with the
    /// summary, the latest photos with their shelf. No query of its own.
    private var lead: FrontPage.Lead {
        FrontPage.lead(years: memoriesByYear, recent: recent)
    }

    /// A floor, not a height: six tenths of the screen, so « Épinglés » still peeks out under
    /// the photograph on arrival. At the largest text sizes the caption needs more, and the
    /// photograph grows with it rather than covering it.
    private var heroHeight: CGFloat { max(viewport * 0.6, 400) }

    private var nothingLine: String {
        shownDay.map { "Rien le \($0.label) dans les années passées" }
            ?? "Rien ce jour-là dans les années passées"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                top
                LazyVStack(alignment: .leading, spacing: 28) {
                    if let summary, summary.isEmpty {
                        WelcomeCard(reachable: store.client != nil, palette: palette) {
                            indexer.start(client: client)
                        }
                    } else {
                        if summary != nil, morningsKnown, mornings == nil { invitation }
                        pinned
                        years
                        tidy
                        latest
                        places
                        arrived
                    }
                    library
                    if let colophon = summary.flatMap({ FrontPage.colophon($0.years) }) {
                        Text(colophon)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                    // The one screen that asks to be reassured: this is the room you come to to
                    // see that everything is in its place.
                    SyncFootnote(reassures: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }
        }
        .background {
            LightField(palette: palette, base: PhotoLight.base(Contrast.Appearance(colorScheme)),
                       layout: .home)
                .ignoresSafeArea()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
        // The photograph goes up under the status bar, so the page does too, and each of the
        // two headers puts back the inset itself. Read outside: inside, there is none left.
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { statusBar = $0 }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            FrontPage.statusBarOnPhoto(lead, photoHeight: heroSize.height, statusBar: statusBar,
                                       scrolled: geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, onPhoto in
            statusBarOnPhoto = onPhoto
        }
        // The bar is hidden, but its scheme is still what the status bar follows.
        .toolbarColorScheme(statusBarOnPhoto ? .dark : nil, for: .navigationBar)
        // Drawn in the content rather than as a navigation title: a large title renders on
        // its own line below the bar, so the logo could only ever sit above the word, never
        // beside it.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .modifier(PushTargets(client: client, declare: true))
        .sheet(isPresented: $showingIndexing) { IndexingView(client: client) }
        .sheet(isPresented: $pickingDay) {
            DayPicker(initial: shownDay ?? MonthDay(Date())) { picked in
                dayChoice = picked.map { DayChoice(day: $0, madeOn: Date()) }
            }
        }
        .confirmationDialog("Ne plus rappeler « Ce jour-là » chaque matin ?",
                            isPresented: $stoppingMornings, titleVisibility: .visible) {
            Button("Ne plus me rappeler") {
                Task {
                    await MorningNotifications.disable()
                    mornings = false
                }
            }
            Button("Annuler", role: .cancel) {}
        }
        .fullScreenCover(item: $triage) { request in
            TriageView(client: client, request: request)
        }
        // A duel can end with everything kept, which touches no pile and so no revision.
        .fullScreenCover(item: $duel, onDismiss: { Task { await load() } }) { request in
            DuelView(client: client, request: request)
        }
        // A cover, like every viewer: nothing is pushed, so no destination is declared.
        .fullScreenCover(item: $surprise) { start in
            ViewerView(client: client, items: [start], start: start, anchor: $surpriseAnchor) { shown in
                var dice = SystemRandomNumberGenerator()
                return try? await Surprise.photo(in: IndexStore.shared, after: shown, using: &dice)
            }
        }
        // A cover, like the sort and the duel: the map is the root of its own stack.
        // A cover, the root of its own stack, like the map.
        .fullScreenCover(item: $yearRequest) { request in
            YearView(client: client, opening: request.year)
        }
        .fullScreenCover(item: $mapping, onDismiss: { Task { await countPlaced() } }) { _ in
            PlacesMapView(client: client)
        }
        // Centred, like the rest of the app's questions — see `CollectionsView`.
        .alert("Se déconnecter de la Freebox ?", isPresented: $signingOut) {
            Button("Se déconnecter", role: .destructive) { store.signOut() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'autorisation est partagée par iCloud : tes autres appareils la perdent "
               + "aussi, et il faudra réappuyer sur ✓ sur la face avant de la Freebox.")
        }
        .task { await load() }
        // On every return, not once: the answer that matters may have just been given in
        // Settings.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            mornings = await MorningNotifications.state()
            morningsKnown = true
        }
        .onChange(of: askedDay, initial: true) { _, asked in
            guard let asked else { return }
            dayChoice = DayChoice(day: asked, madeOn: Date())
            askedDay = nil
            // A choice of today shows the summary's memories, and Home left open overnight
            // still holds yesterday's.
            Task { await load() }
        }
        .onChange(of: dayChoice) { _, _ in
            chosenMemories = []
            Task { await loadShownDay() }
        }
        .onChange(of: undoer.revision) { _, _ in Task { await load() } }
        .onChange(of: indexer.state.isRunning) { _, _ in Task { await load() } }
        // Pulling down means "go and look". It used to only re-read the local index: the
        // gesture promised to fetch something new and went nowhere. It now starts a
        // discovery — a walk that lists without reading any date — and hands back control
        // right away: the state shows in the « Indexation » row, which is built for that,
        // rather than holding the spring for the whole walk.
        .refreshable {
            await load()
            guard !indexer.state.isRunning else { return }
            indexer.start(client: client, scope: .discover)
        }
    }

    /// Through the path the stack publishes, never through a destination of its own: this
    /// screen and `StatsView` push into the same stack, and a second declaration for
    /// `BrowserSource` is what rebuilds the one already on screen.
    private func push(_ source: BrowserSource) {
        stackPath?.wrappedValue.append(source)
    }

    // MARK: Front page

    /// The photograph of the day, edge to edge and up under the status bar, with the date and
    /// the name laid on it. What makes the screen beautiful is the owner's own photo, not a
    /// decor: the README's "system skeleton, personal flesh", taken to the top of the page.
    @ViewBuilder
    private var top: some View {
        if summary == nil {
            // Held open at the photograph's height while the index answers, a few
            // milliseconds: without it the page would open on the plain header and jump.
            Color.clear.frame(height: heroHeight)
        } else if summary?.isEmpty == true {
            plainTop
        } else {
            switch lead {
            case .memories: hero(moment: nil)
            case .moment(let moment): hero(moment: moment)
            case .plain: plainTop
            }
        }
    }

    /// Only when there is no photo at all to lead with: a first launch, or a library of
    /// documents. The header of old, without the ring, which now lives in « Bibliothèque ».
    private var plainTop: some View {
        VStack(alignment: .leading, spacing: 12) {
            topBar(onPhoto: false)
            if summary?.isEmpty == false {
                Text(nothingLine)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                if shownDay != nil { backToToday(onPhoto: false) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, statusBar + 4)
    }

    /// The date rides above the name as an eyebrow, in the same treatment « CE JOUR-LÀ » wears
    /// lower down — so the screen opens on one typographic idea instead of two.
    ///
    /// No tile: the icon is already on the phone's home screen, one gesture away, and repeating
    /// it here is a habit from the web. The round buttons are siblings of the photograph,
    /// not part of it: inside the element that opens the year, VoiceOver would merge them away.
    private func topBar(onPhoto: Bool) -> some View {
        // Three round buttons beside the date leave it a column of a few letters at the
        // largest sizes (« ME / RCR / EDI »): when they do not fit beside it, they go under
        // the logotype, in a row of their own.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
                masthead(onPhoto: onPhoto)
                Spacer(minLength: 8)
                roundButtons(onPhoto: onPhoto)
            }
            VStack(alignment: .leading, spacing: 12) {
                masthead(onPhoto: onPhoto)
                HStack(spacing: 8) { roundButtons(onPhoto: onPhoto) }
            }
        }
        // Closes on its own: the trapdoor is for the day you wonder which build is in your
        // hand, not a box to untick.
        .task(id: showingStamp) {
            guard showingStamp else { return }
            try? await Task.sleep(for: .seconds(8))
            withAnimation(.snappy) { showingStamp = false }
        }
    }

    private func masthead(onPhoto: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Self.today)
                .font(.caption2.weight(.semibold))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(onPhoto ? AnyShapeStyle(.white.opacity(FrontPage.Ink.date.opacity))
                                         : AnyShapeStyle(Theme.muted))
                .fixedSize(horizontal: false, vertical: true)
            logotype
                .foregroundStyle(onPhoto ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
            if showingStamp {
                Text(BuildStamp.text)
                    .font(.caption2.monospaced())
                    .foregroundStyle(onPhoto ? AnyShapeStyle(.white.opacity(FrontPage.Ink.date.opacity))
                                             : AnyShapeStyle(.tertiary))
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func roundButtons(onPhoto: Bool) -> some View {
        if summary?.isEmpty == false {
            // A round button beside the two of « Ce jour-là » rather than a row lower
            // down: a game with the whole library, at the top of the page opened every
            // day, as quiet as the bell.
            Button { throwDice() } label: {
                round("dice", onPhoto: onPhoto)
            }
            .buttonStyle(.plain)
            .disabled(throwing)
            .accessibilityLabel("Surprends-moi")
            .accessibilityHint("Ouvre une photo au hasard, d'une année au hasard")
            Button { pickingDay = true } label: {
                round("calendar", onPhoto: onPhoto)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shownDay.map { "Jour affiché : \($0.label)" }
                                ?? "Choisir un autre jour")
            .accessibilityHint("Revoir les souvenirs d'un autre jour de l'année")
            morningBell(onPhoto: onPhoto)
        }
    }

    /// The mark stands in for the K — the mark itself, bays and all, not a simplified cut of
    /// it. The whole word wears one colour: a logo whose letters change colour halfway reads
    /// as two objects beside each other rather than one name.
    ///
    /// Sized to Montserrat's cap height (about 0.7 em) and sat on the baseline, so the three
    /// letters share one line.
    private var logotype: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            CageMark.Filled(height: markHeight)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            Text("eo").font(.wordmark(size: 34))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keo")
        .onTapGesture(perform: knock)
    }

    /// Dark glass on the photograph, as the year chips were; a quiet fill on the plain page.
    private func round(_ symbol: String, onPhoto: Bool) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(onPhoto ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: bubble, height: bubble)
            .background(onPhoto ? AnyShapeStyle(.black.opacity(Theme.Scrim.chip))
                                : AnyShapeStyle(.quaternary.opacity(0.6)), in: Circle())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func throwDice() {
        guard !throwing else { return }
        throwing = true
        Task {
            defer { throwing = false }
            var dice = SystemRandomNumberGenerator()
            surprise = try? await Surprise.photo(in: IndexStore.shared, using: &dice)
        }
    }

    private func backToToday(onPhoto: Bool) -> some View {
        Button { dayChoice = nil } label: {
            Label("Revenir à aujourd'hui", systemImage: "arrow.uturn.backward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(onPhoto ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(onPhoto ? AnyShapeStyle(.black.opacity(Theme.Scrim.chip))
                                    : AnyShapeStyle(.quaternary.opacity(0.6)), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// `moment` is `nil` for « Ce jour-là », and names the folder to lead with on a day
    /// without memories.
    private func hero(moment: FrontPage.Moment?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar(onPhoto: true)
                .accessibilitySortPriority(3)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.heroSpace)) } action: {
                    topBlock = $0
                }
            Spacer(minLength: 96)
            VStack(alignment: .leading, spacing: 0) {
                caption(moment: moment)
                if shownDay != nil {
                    backToToday(onPhoto: true)
                        .padding(.top, 12)
                        .accessibilitySortPriority(1)
                }
                if moment == nil, memoriesByYear.count > 1 {
                    yearPills
                        .padding(.top, 14)
                        .accessibilitySortPriority(1)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.heroSpace)) } action: {
                captionBlock = $0
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, statusBar + 4)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, minHeight: heroHeight, alignment: .topLeading)
        .background {
            ZStack {
                if let moment {
                    HeroPhoto(item: moment.cover, client: client, onTone: keepTone)
                } else {
                    carousel
                }
                veils(moment: moment)
                    .allowsHitTesting(false)
            }
            // The text and the buttons above let taps through, so this opens what is on
            // screen while the carousel keeps its own swipe.
            .contentShape(Rectangle())
            .onTapGesture { open(moment) }
            // One element for the photograph and its caption, separate from the buttons.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(photoLabel(moment))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(moment == nil ? "Ouvre les photos de cette année" : "Ouvre le dossier")
            .accessibilityAction { open(moment) }
            .accessibilitySortPriority(2)
        }
        .coordinateSpace(.named(Self.heroSpace))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { heroSize = $0 }
        .accessibilityElement(children: .contain)
        // Restarted by its own id on every change, so a manual swipe or a tapped year gets the
        // full dwell instead of being cut short by a timer that had kept running underneath.
        .task(id: shown?.items.map(\.id)) {
            guard moment == nil, let shown else { return }
            await nameTowns(of: shown)
        }
        .task(id: memoryYear) {
            guard moment == nil, memoriesByYear.count > 1, !reduceMotion else { return }
            turnStarted = Date()
            try? await Task.sleep(for: .seconds(Self.turnEvery))
            guard !Task.isCancelled else { return }
            // Read at wake time, not captured before the sleep: the set of years may
            // have been rebuilt while the photograph was holding its turn.
            let years = memoriesByYear
            guard !years.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.5)) {
                rotation += 1
                memoryYear = years[(shownIndex + 1) % years.count].year
            }
        }
    }

    private static let heroSpace = "hero"

    private func keepTone(_ path: String, _ tone: ReadableVeil.Tone, _ light: PhotoLight.Light) {
        tones[path] = tone
        lights[path] = light
        Task { await PhotoLight.Cache.shared.keep(light, for: path) }
    }

    /// The photograph on screen: the moment's cover, or the year's in turn.
    private var heroCover: Item? {
        switch lead {
        case .memories: shown.flatMap { Self.cover(of: $0.items, at: rotation) }
        case .moment(let moment): moment.cover
        case .plain: nil
        }
    }

    /// The light of the photograph on screen, made safe for this appearance's text. The plain
    /// grey one until its thumbnail has been measured, and on a page without a photograph.
    private var palette: PhotoLight.Palette {
        let look = Contrast.Appearance(colorScheme)
        let increased = colorContrast == .increased
        guard summary?.isEmpty == false, let cover = heroCover, let light = lights[cover.path] else {
            return .plain(look, increased: increased)
        }
        return PhotoLight.palette(for: light, look, increased: increased)
    }

    private func measuredVeils(moment: FrontPage.Moment?) -> FrontPage.Veils? {
        guard let cover = heroCover, let tone = tones[cover.path], heroSize.height > 0 else { return nil }
        // From the top edge: the status bar is white text on the photograph too.
        let top = CGRect(x: 0, y: 0, width: heroSize.width, height: topBlock.maxY)
        return FrontPage.veils(over: tone, frame: heroSize, top: top, caption: captionBlock)
    }

    /// Two veils, one per block of text, each as dark as its block needs over the part of the
    /// photograph under it and no darker: full strength across the block, fading beyond it so
    /// the photograph keeps its middle. Until the thumbnail is measured, the fixed gradients
    /// of before.
    @ViewBuilder
    private func veils(moment: FrontPage.Moment?) -> some View {
        if let measured = measuredVeils(moment: moment) {
            let height = heroSize.height
            let topEnd = min(topBlock.maxY / height, 1)
            let captionStart = max(min(captionBlock.minY / height, 1), 0)
            ZStack {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: topEnd),
                                       .init(color: .clear, location: min(topEnd + 0.2, 1))],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(measured.top)
                LinearGradient(stops: [.init(color: .clear, location: max(captionStart - 0.2, 0)),
                                       .init(color: .black, location: captionStart),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(measured.caption)
            }
            .animation(.easeInOut(duration: 0.4), value: measured)
        } else {
            LinearGradient(colors: [.black.opacity(Theme.Scrim.chip), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
            LinearGradient(colors: [.black.opacity(Theme.Scrim.caption), .clear],
                           startPoint: .bottom, endPoint: .center)
        }
    }

    private func open(_ moment: FrontPage.Moment?) {
        if let moment {
            push(.folder(path: moment.path, title: moment.name))
        } else {
            openShownYear()
        }
    }

    private func photoLabel(_ moment: FrontPage.Moment?) -> String {
        if let moment {
            return "Dernier moment : \(moment.title), \(momentSubtitle(moment)). \(nothingLine)"
        }
        guard let shown else { return "Ce jour-là" }
        // The year once, in the title, and not again as a figure before the sentence.
        return "\(title(of: shown.year)), \(ago(shown).lowercased()). "
            + (opening(shown) ?? subtitle(for: shown))
    }

    /// « Il y a trois ans, jour pour jour »: only today's memories are the same day to the
    /// day; a day picked in the calendar is not.
    private func ago(_ group: FrontPage.Year) -> String {
        let since = HumanDate.yearsAgo(from: group.items.first?.captureDate ?? Date())
        return shownDay == nil ? since + ", jour pour jour" : since
    }

    private func opening(_ group: FrontPage.Year) -> String? {
        Chapter.opening(group.items, towns: towns)
    }

    private func nameTowns(of group: FrontPage.Year) async {
        let named = await Chapter.towns(of: group.items)
        guard !Task.isCancelled else { return }
        towns = named
    }

    /// « Vendredi · 14 éléments ». The count comes with the pins' statistics, and is left out
    /// rather than guessed while it has not.
    private func momentSubtitle(_ moment: FrontPage.Moment) -> String {
        let when = moment.cover.captureDate.map { FrontPage.when($0) }
        let count = folderStats[moment.path]?.mediaCount.map {
            Plural.count($0, "élément", "éléments")
        }
        return [when, count].compactMap { $0 }.joined(separator: " · ")
    }

    /// Only the photograph slides. The caption is chrome over the carousel, not a passenger
    /// in it — riding along, it reads as part of the image and the eye has to re-find it on
    /// every swipe.
    private var carousel: some View {
        TabView(selection: $memoryYear) {
            // Identified *and* tagged by year, so identity and selection can never disagree
            // when the set of years changes under the carousel.
            ForEach(memoriesByYear, id: \.year) { group in
                Color.clear
                    .overlay {
                        if let cover = Self.cover(of: group.items, at: rotation) {
                            HeroPhoto(item: cover, client: client, onTone: keepTone)
                        }
                    }
                    .clipped()
                    .ignoresSafeArea()
                    .tag(group.year)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func caption(moment: FrontPage.Moment?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let moment {
                eyebrow("DERNIER MOMENT")
                Text(moment.title)
                    .font(.largeTitle.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.white)
                Text(momentSubtitle(moment))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(FrontPage.Ink.detail.opacity))
                Text(nothingLine)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(FrontPage.Ink.detail.opacity))
                    .padding(.top, 8)
            } else if let shown {
                eyebrow(shownDay.map { "LE \($0.label.uppercased())" } ?? "CE JOUR-LÀ")
                Text(String(shown.year))
                    .font(.system(size: min(heroYear, 112), weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    // The rounded black sits high in its line box: without this the eyebrow
                    // floats a long way above the figure.
                    .padding(.top, -8)
                Text(ago(shown))
                    .font(.title3.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.white)
                Text(opening(shown) ?? subtitle(for: shown))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(FrontPage.Ink.detail.opacity))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 6)
        .contentTransition(.opacity)
        .allowsHitTesting(false)
        // Said by the photograph's own element, which is the one that acts.
        .accessibilityHidden(true)
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .tracking(1)
            .foregroundStyle(.white.opacity(FrontPage.Ink.eyebrow.opacity))
    }

    /// The years, to be touched. The dots they replace could not be: going back to 2016
    /// took three swipes, or eighteen seconds of waiting. The selection was already the year
    /// itself (`memoryYear`), not a position, so a chip simply sets it.
    private var yearPills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Array(memoriesByYear.enumerated()), id: \.element.year) { index, group in
                    yearChip(group.year, turn: FrontPage.turn(of: index, shown: shownIndex))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func yearChip(_ year: Int, turn: FrontPage.Turn) -> some View {
        let on = turn == .current
        return Button {
            withAnimation(.easeInOut(duration: 0.4)) { memoryYear = year }
        } label: {
            Text(String(year))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(on ? Color.black : Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(on ? AnyShapeStyle(.white)
                               : AnyShapeStyle(.black.opacity(Theme.Scrim.chip)),
                            in: Capsule())
                .overlay { contour(turn) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(year))
        .accessibilityValue(on ? "en cours" : "")
        .accessibilityHint("Afficher les souvenirs de cette année")
    }

    /// The turn drawn around the chips: the year on screen fills its contour as its time runs
    /// out, the years already shown keep theirs, quieter, the ones to come have none. Around
    /// the chip rather than inside it, so the year itself stays plain to read. The contour is
    /// read from the clock rather than animated: an animation that a swipe interrupts has to
    /// be unwound before it can restart. With Reduce Motion nothing turns, so the year on
    /// screen simply wears a full contour.
    @ViewBuilder
    private func contour(_ turn: FrontPage.Turn) -> some View {
        Group {
            switch turn {
            case .seen:
                ChipContour().stroke(.white.opacity(0.5), lineWidth: 1.5)
            case .current where reduceMotion:
                ChipContour().stroke(.white, lineWidth: 2)
            case .current:
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    ChipContour()
                        .trim(from: 0, to: Self.turnFraction(since: turnStarted, now: context.date))
                        .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            case .ahead:
                EmptyView()
            }
        }
        .padding(-3.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    /// Ten taps on the logo. The count resets to zero as soon as a tap keeps it waiting:
    /// without that, ten absent-minded presses spread over a week would eventually open the
    /// trapdoor, and a trapdoor that opens by itself is a bug.
    private func knock() {
        let now = Date()
        knocks = now.timeIntervalSince(lastKnock) < 1.5 ? knocks + 1 : 1
        lastKnock = now
        guard knocks >= 10 else { return }
        knocks = 0
        withAnimation(.snappy) { showingStamp = true }
    }

    /// Which of a year's photos to show on the `rotation`-th turn.
    ///
    /// A year with three photos and a rotation of seven shows its second — the wrap is what
    /// makes a short year keep cycling rather than stick on its last picture.
    static func cover(of items: [Item], at rotation: Int) -> Item? {
        guard !items.isEmpty else { return nil }
        return items[rotation % items.count]
    }

    private func openShownYear() {
        guard let shown else { return }
        push(.memories(memoryDay(shown.year)))
    }

    /// The day on the card, for the screen that opens on it.
    private func memoryDay(_ year: Int) -> MemoryDay {
        MemoryDay(day: shownDay ?? MonthDay(Date()), chosen: shownDay != nil, year: year)
    }

    private func title(of year: Int) -> String {
        memoryDay(year).title(year)
    }

    private static var today: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        let text = formatter.string(from: Date())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Morning reminder

    /// Asked once, under the photograph the notification is about: whatever the answer, the
    /// line gives way to the bell on the photograph, which is where it is changed later.
    private var invitation: some View {
        Button(action: startMornings) {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.body)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Me le rappeler chaque matin")
                        .font(.subheadline.weight(.semibold))
                    Text("Une notification à 9 h les jours où il y a des souvenirs")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func morningBell(onPhoto: Bool) -> some View {
        Button {
            if mornings == true { stoppingMornings = true } else { startMornings() }
        } label: {
            round(mornings == true ? "bell.fill" : mornings == false ? "bell.slash" : "bell",
                  onPhoto: onPhoto)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mornings == true ? "Rappel du matin activé"
                            : mornings == false ? "Rappel du matin désactivé" : "Rappel du matin")
        .accessibilityHint(mornings == true ? "Arrêter la notification de 9 h"
                           : "Recevoir une notification à 9 h les jours où il y a des souvenirs")
    }
    /// A refusal already recorded by iOS cannot be asked again from the app: only Settings
    /// can lift it, so that is where the tap goes.
    private func startMornings() {
        Task {
            switch await MorningNotifications.enable() {
            case .on: mornings = true
            case .refused: mornings = false
            case .blockedInSettings:
                mornings = false
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            }
        }
    }

    /// A section's title and the sentence under it, read by VoiceOver as one header: the
    /// chapô says what the section is, so it belongs with the title rather than after it.
    private func sectionHead(_ title: String, chapo: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.bold()).fontDesign(.rounded)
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

    // MARK: Pinned

    @ViewBuilder
    private var pinned: some View {
        // The section also stands when *every* pin is missing: hiding it with the shelf
        // would hide the very line that explains where the pins went.
        if !pins.isEmpty || !missingPins.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("Tes dossiers", chapo: FrontPage.pinsLine(pins.count))
                if !pins.isEmpty {
                    ScrollView(.horizontal) {
                        // `HStack`, not `LazyHStack`: a lazy stack only measures what it has
                        // materialised, so the row took the height of the first visible card —
                        // the shortest — and cropped the bottom of the next ones, which carry
                        // one more line as soon as the index knows their weight and their
                        // period. There are a handful of pins: laziness bought nothing.
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(pins) { folder in
                                NavigationLink(value: BrowserSource.folder(folder)) {
                                    FolderCard(folder: folder, stats: folderStats[folder.path],
                                               covers: pinCovers[folder.path] ?? [],
                                               client: client, width: 150, filled: false)
                                        .lightCard(palette, radius: Theme.Radius.card)
                                }
                                .buttonStyle(.plain)
                                // Pinning happens in Parcourir by long press; unpinning had no
                                // gesture at all from the shelf the pins actually live on.
                                .contextMenu {
                                    // No destructive role: unpinning undoes with a shake, and
                                    // the same gesture in Parcourir carries none. Two different
                                    // reds for the same verb was the screen deciding the gravity
                                    // instead of the action.
                                    Button("Désépingler", systemImage: "pin.slash") {
                                        unpin(folder)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 1)
                    }
                    .scrollIndicators(.hidden)
                }
                if !missingPins.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "questionmark.folder")
                            .foregroundStyle(Theme.warning)
                        Text(missingPins.count == 1
                             ? "1 dossier épinglé introuvable sur le NAS"
                             : "\(missingPins.count) dossiers épinglés introuvables sur le NAS")
                            .font(.footnote.weight(.medium))
                        Spacer()
                        Button("Retirer") { dropMissingPins() }
                            .font(.footnote.weight(.medium))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
        } else if summary?.isEmpty == false {
            Text("Épingle un dossier — appui long dans Parcourir — pour le garder ici.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
    }

    /// Mirrors `BrowserView.dropMissing`: removing a vanished pin stays a deliberate tap.
    private func dropMissingPins() {
        let doomed = missingPins
        Task {
            for folder in doomed {
                try? await IndexStore.shared.setShortcut(folder, false)
            }
            await load()
        }
    }

    // MARK: Latest photos

    @ViewBuilder
    private var latest: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("Dernières photos",
                            chapo: recent.first?.captureDate.map { FrontPage.latestLine($0) })
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 3) {
                        ForEach(recent) { item in
                            Button {
                                push(.results(title: "Dernières photos", items: recent))
                            } label: {
                                Thumb(item: item, client: client, selected: nil, lookahead: [])
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tight,
                                                                style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: Places

    /// Right under « Dernières photos »: another way of looking at the whole library, not a
    /// tool, so neither in « Ranger » nor among the machinery. A row rather than a sixth tab:
    /// the tab bar holds five destinations by the owner's choice.
    @ViewBuilder
    private var places: some View {
        if summary?.isEmpty == false {
            VStack(alignment: .leading, spacing: 10) {
                Text("Lieux").font(.title3.bold()).fontDesign(.rounded)
                Button { mapping = PlacesRequest() } label: {
                    LibraryRow(icon: "map", title: "Carte", detail: placesDetail)
                }
                .buttonStyle(.plain)
                .lightCard(palette, radius: Theme.Radius.panel)
            }
        }
    }

    /// Before the first reread, no photo is known to have a position yet: it says where they
    /// come from rather than « 0 photo située », which would read as a verdict.
    private var placesDetail: String {
        guard let placed else { return "…" }
        return placed > 0 ? Plural.count(placed, "photo située", "photos situées")
                          : "Lieux lus à l'ouverture"
    }

    private func countPlaced() async {
        placed = try? await IndexStore.shared.placedCount()
    }

    // MARK: Recent arrivals

    /// What the NAS has received since last time, all kinds together.
    ///
    /// A list, not a strip of thumbnails: this is the only place on the home screen where a
    /// document can appear, and a document has no image to show. The row leads to the file's
    /// home folder, which is the question you ask on seeing something arrive — "where did
    /// that land?".
    @ViewBuilder
    private var arrived: some View {
        if !arrivals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Derniers ajouts").font(.title3.bold()).fontDesign(.rounded)
                    // The one place in the app that announces a document's arrival: « N
                    // fichiers à lire » only speaks of dates, and a document has none.
                    if unseenArrivals > 0 {
                        Text(unseenArrivals.formatted())
                            .font(.caption2.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(Color("OnAccent"))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.tint, in: Capsule())
                            .accessibilityLabel(
                                Plural.count(unseenArrivals, "nouvel élément", "nouveaux éléments"))
                    }
                }
                VStack(spacing: 0) {
                    let shown = Array(arrivals.prefix(Self.shownArrivals))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                        Button {
                            if let parent = BrowserSource.parent(of: item) { push(parent) }
                        } label: {
                            LibraryRow(icon: Self.glyph(for: item.kind),
                                       title: item.name,
                                       detail: BrowserSource.parent(of: item).map { FolderName.spoken($0.title) })
                        }
                        .buttonStyle(.plain)
                        if index < shown.count - 1 || arrivals.count > shown.count {
                            Divider().padding(.leading, 56)
                        }
                    }
                    // Only when there really is more: a « Voir tout » that opens the same
                    // five lines is a door that leads nowhere.
                    if arrivals.count > Self.shownArrivals {
                        Button {
                            Task { await openAllArrivals() }
                        } label: {
                            LibraryRow(icon: "ellipsis", title: "Voir tout", detail: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .lightCard(palette, radius: Theme.Radius.panel)
            }
            // The marker advances once the shelf has been shown. The figure displayed,
            // though, comes from a read made earlier: the badge thus stays visible through
            // this visit and only comes back on the next arrival.
            .task(id: arrivals.first?.id) { try? await IndexStore.shared.markArrivalsSeen() }
        }
    }

    /// Five rows: enough to see what has just arrived, few enough that the section stays a
    /// piece of news and not a list.
    private static let shownArrivals = 5

    /// The full list, fetched at the moment of the gesture rather than kept in memory: no
    /// loading two hundred rows on every opening of the home screen for a button nobody
    /// touches most of the time.
    private func openAllArrivals() async {
        let all = (try? await IndexStore.shared.recentlyAdded(under: FreeboxClient.rootPath,
                                                              limit: 200)) ?? arrivals
        guard !all.isEmpty else { return }
        push(.results(title: "Derniers ajouts", items: all))
    }

    private static func glyph(for kind: Item.Kind) -> String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .folder: return "folder"
        case .other: return "doc"
        }
    }

    // MARK: Tidy

    /// The gestures of the week, just under the pins. They used to sit at the bottom of the
    /// page, in « Bibliothèque », among settings touched once a month: « Trier » was 1300 pt
    /// down, nearly the whole page away.
    @ViewBuilder
    private var tidy: some View {
        if summary?.isEmpty == false {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("Ranger", chapo: "Photo par photo, ou en comparant celles qui se "
                            + "ressemblent. Rien ne part dans la corbeille sans ton feu vert.")
                VStack(spacing: 0) {
                    // A cover, like the viewer: nothing is pushed, so no destination is declared.
                    Button {
                        triage = TriageRequest(title: "Toutes les photos", scope: .library)
                    } label: {
                        LibraryRow(icon: "rectangle.stack", title: "Trier",
                                   detail: "Photo par photo")
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 52)
                    // Between the two: the same gesture as sorting, and it fills the same pile.
                    Button {
                        duel = DuelRequest(title: "Photos similaires", scope: .library)
                    } label: {
                        LibraryRow(icon: "rectangle.on.rectangle",
                                   title: "Comparer les photos similaires",
                                   detail: similar ?? "…")
                    }
                    .buttonStyle(.plain)
                    // Only while there is something to tidy, like « À supprimer ».
                    if let videoCopies {
                        Divider().padding(.leading, 52)
                        Button {
                            duel = DuelRequest(title: "Vidéos en double", scope: .videoCopies)
                        } label: {
                            LibraryRow(icon: "film.stack", title: "Vidéos en double",
                                       detail: videoCopies)
                        }
                        .buttonStyle(.plain)
                    }
                    if pile.count > 0 {
                        Divider().padding(.leading, 52)
                        // Pushed through the stack's path, like every grid: the destination is
                        // declared once, at the root (`PushTargets`).
                        Button { push(.discards) } label: {
                            LibraryRow(icon: "trash", title: "À supprimer",
                                       detail: DiscardPile.summary(count: pile.count,
                                                                   bytes: pile.bytes))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .lightCard(palette, radius: Theme.Radius.panel)
            }
        }
    }

    // MARK: Your years

    /// Right under the pins, all year: the une already speaks of one day across the years, and
    /// the pins are what the owner opens every day, so the shelf comes next rather than between
    /// the two — two rows of years one under the other would read as the same thing twice.
    /// The year ending leads it in December, the year just finished in January (`YearCards`).
    @ViewBuilder
    private var years: some View {
        if !yearCards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("Tes années", chapo: "Chaque année racontée, composée depuis tes photos.")
                ScrollView(.horizontal) {
                    // `HStack`, as for the pins: the cards take the height of the tallest, and a
                    // lazy stack only measures the ones it has drawn.
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(yearCards) { card in
                            YearShelfCard(card: card, client: client, palette: palette) {
                                yearRequest = YearRequest(year: card.year)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 1)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    /// Cached in the store on the database's change count: most reloads of Home read nothing.
    private func loadYears() async {
        let started = Date()
        let shelves = (try? await IndexStore.shared.yearShelves(busiestFloor: YearStory.busiestDayFloor)) ?? []
        yearCards = YearCards.cards(shelves)
        trace("home: \(shelves.count) years read in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    }

    // MARK: Library

    /// Every row is plain. A link and a menu tint their label, and `.primary` inside them
    /// resolves to the accent: « Vérifié il y a 2 h » stood at 1.37:1 on the card, beside
    /// rows in the text colour. The glyphs keep the accent on their own.
    private var library: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Bibliothèque").font(.title3.bold()).fontDesign(.rounded)
            VStack(spacing: 0) {
                // The machinery used to be in the sort menu of every folder. It belongs in
                // one room, where its state is visible at a glance instead of being
                // rediscovered — that is the difference between a gallery and a console.
                NavigationLink {
                    IndexingView(client: client, standalone: false)
                } label: {
                    LibraryRow(icon: "square.stack.3d.up", title: "Indexation",
                               detail: indexing.text, warning: indexing.warning)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 52)
                NavigationLink {
                    StatsView(client: client, standalone: false)
                } label: {
                    LibraryRow(icon: "chart.bar", title: "Statistiques", detail: nil)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 52)
                if let storage = storageRow {
                    storage
                    Divider().padding(.leading, 52)
                }
                Menu {
                    Button("Déconnexion", systemImage: "rectangle.portrait.and.arrow.right",
                           role: .destructive) { signingOut = true }
                } label: {
                    LibraryRow(icon: "externaldrive.connected.to.line.below",
                               title: "Freebox", detail: boxName, chevron: false)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
            }
            .lightCard(palette, radius: Theme.Radius.panel)
        }
    }

    /// What is left on the NAS, as a ring. It sat beside the logotype, where it took the best
    /// place on the page for a state that barely moves in a week, and at the largest text
    /// sizes ran over the date. With the photograph at the top, it joins the machinery.
    private var storageRow: AnyView? {
        guard let disk, disk.total > 0 else { return nil }
        let used = Double(disk.total - disk.free) / Double(disk.total)
        let usedText = (disk.total - disk.free).formatted(.byteCount(style: .file))
        let totalText = disk.total.formatted(.byteCount(style: .file))
        return AnyView(
            LibraryRow(icon: "", title: "Stockage", detail: usedText + " sur " + totalText,
                       warning: nearlyFull, chevron: false, ring: used)
                // Colour alone says nothing here: the value carries the whole sentence.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Stockage")
                .accessibilityValue(usedText + " utilisés sur " + totalText + ", dont "
                                    + weightLabel + " lus par Keo"
                                    + (nearlyFull ? ". Le disque est presque plein." : ""))
        )
    }

    /// The ring needs a capacity, and the capacity lives on the box. Keo is LAN-only, so
    /// fetching it on sight would leave the ring blank every time the owner is out — which is
    /// most of the day. It is therefore read when the phone is home and remembered: the box
    /// does not sleep, the phone leaves.
    /// Under a tenth left. Below this the ring and its figure both change.
    private var nearlyFull: Bool {
        guard let disk, disk.total > 0 else { return false }
        return Double(disk.free) / Double(disk.total) < 0.1
    }

    private var weightLabel: String {
        guard let summary, summary.bytes > 0 else { return "—" }
        let size = summary.bytes.formatted(.byteCount(style: .file))
        return summary.unweighed > 0 ? "au moins \(size)" : size
    }

    /// The order of precedence lives in `IndexingLine`, outside SwiftUI, where it can be
    /// checked. Here there is only the gathering.
    private var indexing: (text: String, warning: Bool) {
        guard let summary else { return ("…", false) }
        return IndexingLine.detail(IndexingLine.Facts(
            running: indexer.state.isRunning && !indexer.isStalled,
            paused: indexer.state.isPaused || indexer.isStalled,
            datesRead: indexer.state.progress?.datesRead ?? 0,
            empty: summary.isEmpty,
            unreachable: indexer.lastPass?.unreachable ?? 0,
            unread: summary.unreadFiles,
            lastRun: indexer.lastRun
        ))
    }

    // MARK: Work

    private func unpin(_ folder: Item) {
        Task {
            try? await IndexStore.shared.setShortcut(folder, false)
            await load()
            undoer.record("« \(folder.name) » désépinglé") {
                try? await IndexStore.shared.setShortcut(folder, true)
            }
        }
    }

    /// Only the card: changing the day has no business re-reading the pins or asking the box
    /// for its disk.
    private func loadShownDay() async {
        if let day = shownDay {
            let found = (try? await IndexStore.shared.memories(on: day)) ?? []
            // Two quick picks race: only the day still asked for may fill the card.
            guard day == shownDay else { return }
            chosenMemories = found
        }
        // Snap an unmatched selection — first launch, a year gone from the index, or a day
        // whose years are not the last one's — onto a page that exists, so the dots and the
        // caption never describe a phantom.
        if !memoriesByYear.contains(where: { $0.year == memoryYear }) {
            memoryYear = memoriesByYear.first?.year ?? 0
        }
    }

    private func load() async {
        // Photos, not media: the shelf is called « Dernières photos », and a video under
        // that title is content that does not match its billing. Read before the summary:
        // on a day without memories they choose the front page, and arriving after it they
        // made the page open on the plain header and jump.
        recent = (try? await IndexStore.shared.recentMedia(under: FreeboxClient.rootPath,
                                                           limit: 12, kinds: [.image])) ?? []
        summary = try? await IndexStore.shared.homeSummary()
        await loadShownDay()
        // The shelf shows what the index can still vouch for; a pinned folder it no longer
        // finds goes to the banner instead of standing as a dead card. Same mechanism —
        // `resolveFolders` — the favourites already use through `resolve`.
        let shortcuts = (try? await IndexStore.shared.shortcuts()) ?? []
        let verdict = try? await IndexStore.shared.resolveFolders(shortcuts)
        pins = verdict?.present ?? shortcuts
        missingPins = verdict?.missing ?? []
        let paths = pins.map(\.path)
        // The latest moment's folder rides along: its count is said on the front page, and
        // whether it leads today or not depends on a day the owner may change at any time.
        var counted = paths
        if case .moment(let moment) = FrontPage.lead(years: [], recent: recent) {
            counted.append(moment.path)
        }
        await loadYears()
        folderStats = (try? await IndexStore.shared.stats(for: counted)) ?? [:]
        pinCovers = (try? await IndexStore.shared.covers(for: paths, limit: 3)) ?? [:]
        // One more than the five shown: that is what says whether there is more, without a
        // second query just to count.
        arrivals = (try? await IndexStore.shared.recentlyAdded(under: FreeboxClient.rootPath,
                                                               limit: Self.shownArrivals + 1)) ?? []
        unseenArrivals = (try? await IndexStore.shared.unseenArrivals()) ?? 0
        if let totals = try? await IndexStore.shared.discardTotals() { pile = totals }
        await countPlaced()
        disk = try? await IndexStore.shared.capacity()
        // Off the main actor: grouping the whole library is a pure pass over every photo.
        let threshold = SimilarTuning.threshold
        let tidy = await Task.detached(priority: .utility) { () -> (String, String?)? in
            guard let library = try? await SimilarLibrary.load() else { return nil }
            return (library.summary(threshold: threshold), library.videoSummary())
        }.value
        similar = tidy?.0
        videoCopies = tidy?.1

        // Refreshed in the background, and only when the box answers. A failure here is not
        // worth a word on screen: the remembered figure stays, and it is still true.
        if let fresh = try? await client.storage() {
            try? await IndexStore.shared.rememberCapacity(total: fresh.total, free: fresh.free)
            disk = try? await IndexStore.shared.capacity()
        }
    }
}

// MARK: - Pieces

private struct LibraryRow: View {
    let icon: String
    let title: String
    var detail: String?
    var warning = false
    var chevron = true
    /// The storage row draws how full the disk is where the others have a glyph.
    var ring: Double?

    /// Grows with the text: at 28 pt fixed, the glyph outgrew its frame and ran into the title.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        HStack(spacing: 12) {
            leading
                .frame(width: iconWidth)
            // The detail goes under the title whenever the two do not fit on one line. Side
            // by side they fought for it and both lost: « Indexa-tion » hyphenated, the detail
            // cut to « Vérifié il y… », and « Comparer les photos similaires » leaves no room
            // for its count even at the default size.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(title).foregroundStyle(.primary).fixedSize()
                    Spacer(minLength: 8)
                    detailText.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    detailText
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var detailText: some View {
        if let detail {
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(warning ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(Theme.muted))
        }
    }

    @ViewBuilder
    private var leading: some View {
        if let ring {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: ring)
                    .stroke(warning ? Theme.warning : Color.accentColor,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(4)
        } else {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.tint)
        }
    }
}

/// One year on Home's shelf: its cover with the year in big on it, and the line under it.
/// One element for VoiceOver, which reads `Card.spoken`. Nothing moves: the photograph simply
/// replaces the grey once it is there, so Reduce Motion has nothing to stop.
private struct YearShelfCard: View {
    let card: YearCards.Card
    let client: FreeboxClient
    let palette: PhotoLight.Palette
    let open: () -> Void

    /// Scaled with the text and capped: at AX3 an uncapped year fills the card and the
    /// card fills the screen.
    @ScaledMetric(relativeTo: .largeTitle) private var yearSize: CGFloat = 40
    @ScaledMetric(relativeTo: .largeTitle) private var leadYearSize: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 168
    @ScaledMetric(relativeTo: .body) private var leadWidth: CGFloat = 264

    @State private var image: UIImage?
    @State private var tone: ReadableVeil.Tone?
    @State private var photoSize: CGSize = .zero
    @State private var yearBlock: CGRect = .zero

    private static let space = "yearCard"

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                photo
                words
            }
            .frame(width: card.featured ? min(leadWidth, 340) : min(width, 300))
            .frame(maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .lightCard(palette, radius: Theme.Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Ouvre « Ton année »")
        .accessibilityAction { open() }
    }

    /// Grows to the height of the tallest card, so the shelf stays a straight line; the
    /// featured card's floor is what makes it larger.
    private var photo: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .clipped()
            LinearGradient(stops: veilStops, startPoint: .top, endPoint: .bottom)
                .opacity(YearCards.veil(over: tone, frame: photoSize, year: yearBlock))
                .allowsHitTesting(false)
            Text(String(card.year))
                .font(.system(size: card.featured ? min(leadYearSize, 76) : min(yearSize, 56),
                              weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                    yearBlock = $0
                }
        }
        .frame(maxWidth: .infinity, minHeight: card.featured ? 200 : 140, maxHeight: .infinity)
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { photoSize = $0 }
        .task(id: card.cover?.path) { await load() }
    }

    /// Full strength from the top of the year down, fading above it so the photograph keeps
    /// its upper part.
    private var veilStops: [Gradient.Stop] {
        let start = photoSize.height > 0 ? max(min(yearBlock.minY / photoSize.height, 1), 0) : 0
        return [.init(color: .clear, location: max(start - 0.25, 0)),
                .init(color: .black, location: start),
                .init(color: .black, location: 1)]
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let eyebrow = card.eyebrow {
                Text(eyebrow)
                    .font(.caption2.weight(.semibold))
                    .tracking(1)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(card.line)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        guard let cover = card.cover,
              let quick = await ThumbnailPipeline.shared.thumbnail(for: cover, client: client),
              !Task.isCancelled else { return }
        image = quick
        if let cgImage = quick.cgImage {
            tone = await Task.detached(priority: .utility) { ReadableVeil.tone(of: cgImage) }.value
        }
        // The featured card is twice as wide as the grid's thumbnail is sharp.
        guard card.featured,
              let sharp = await ThumbnailPipeline.shared.thumbnail(for: cover, client: client, maxPixel: 1000),
              !Task.isCancelled else { return }
        image = sharp
    }
}

/// A capsule drawn from the middle of its top edge, clockwise, so a trim of it fills the way
/// a clock's hand turns. `Capsule`'s own path starts elsewhere, and its trim would set off
/// from a corner.
private struct ChipContour: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addRelativeArc(center: CGPoint(x: rect.maxX - radius, y: rect.midY), radius: radius,
                            startAngle: .degrees(-90), delta: .degrees(180))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addRelativeArc(center: CGPoint(x: rect.minX + radius, y: rect.midY), radius: radius,
                            startAngle: .degrees(90), delta: .degrees(180))
        path.closeSubpath()
        return path
    }
}

/// A photograph the width of the screen. The grid's thumbnail comes first — usually already
/// on disk, so the page never opens on an empty rectangle — and a sharper one replaces it:
/// 400 px stretched over 1260 is visibly soft. Without the box the first one simply stays.
private struct HeroPhoto: View {
    let item: Item
    let client: FreeboxClient
    /// The first thumbnail to arrive, reduced to the grid the veils are measured on. Never the
    /// original: the 400 px one is already decoded, and a few dozen patches is all it takes.
    let onTone: (String, ReadableVeil.Tone, PhotoLight.Light) -> Void

    /// Long side, in pixels: a landscape photo filling a portrait frame of 420 × 530 pt at 3x.
    private static let side: CGFloat = 1600

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    CageMark.Filled(height: 30)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: item.path) {
                var measured = false
                if let quick = await ThumbnailPipeline.shared.thumbnail(for: item, client: client) {
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.18)) { image = quick }
                    measured = await measure(quick)
                }
                guard let sharp = await ThumbnailPipeline.shared.thumbnail(
                    for: item, client: client, maxPixel: Self.side),
                      !Task.isCancelled else { return }
                image = sharp
                if !measured { _ = await measure(sharp) }
            }
    }

    private func measure(_ image: UIImage) async -> Bool {
        guard let cgImage = image.cgImage,
              let measured = await Task.detached(priority: .userInitiated, operation: {
                  ReadableVeil.tone(of: cgImage).map { ($0, PhotoLight.light(of: $0)) }
              }).value,
              !Task.isCancelled else { return false }
        onTone(item.path, measured.0, measured.1)
        return true
    }
}
/// The first launch, when the app has nothing of the owner's to show. One of the three places
/// the mark is allowed — never on a screen that has photos on it, where the photos win.
private struct WelcomeCard: View {
    let reachable: Bool
    let palette: PhotoLight.Palette
    let start: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            CageMark.Filled(height: 64).foregroundStyle(.tint)
            Text("Bienvenue dans Keo").font(.title3.bold())
            Text("Keo n'a encore rien vu de ta bibliothèque. Une première lecture construit "
               + "son index : les vraies dates de prise de vue, la timeline, la recherche — "
               + "tout ce qui marche ensuite même sans la box.")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)

            if reachable {
                Button("Lancer la première lecture", action: start)
                    // The label colour SwiftUI picks for a prominent button is white, made for a
                    // dark fill. On the peach of the dark appearance white falls to 2.1:1 —
                    // `OnAccent` flips with the appearance.
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color("OnAccent"))
                    .controlSize(.large)
            } else {
                // Absence of the box is Tuesday, not a failure. No error styling.
                Text("La Freebox est injoignable — Keo lira ta bibliothèque dès qu'il la "
                   + "retrouvera.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .lightCard(palette, radius: Theme.Radius.panel)
    }
}

/// Two wheels, day then month, in the order the day is said in French — and no year, which
/// is the whole point: « Ce jour-là » spans them all.
///
/// Not a `DatePicker`: bound to a `Date`, it lives in the current year and cannot offer
/// 29 February three years out of four.
private struct DayPicker: View {
    let choose: (MonthDay?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var day: MonthDay

    init(initial: MonthDay, choose: @escaping (MonthDay?) -> Void) {
        self.choose = choose
        _day = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 12) {
            // At the largest sizes the three ran over one another on one line: the title
            // then takes a line of its own above the two buttons.
            ViewThatFits(in: .horizontal) {
                HStack {
                    cancel
                    Spacer()
                    title
                    Spacer()
                    show
                }
                VStack(spacing: 8) {
                    title
                    HStack {
                        cancel
                        Spacer()
                        show
                    }
                }
            }
            HStack(spacing: 0) {
                Picker("Jour", selection: Binding(get: { day.day },
                                                  set: { day = day.with(day: $0) })) {
                    ForEach(Array(1...MonthDay.days(in: day.month)), id: \.self) { number in
                        Text(number == 1 ? "1er" : "\(number)").tag(number)
                    }
                }
                Picker("Mois", selection: Binding(get: { day.month },
                                                  set: { day = day.with(month: $0) })) {
                    ForEach(Array(1...12), id: \.self) { month in
                        Text(MonthDay.monthNames[month - 1]).tag(month)
                    }
                }
            }
            .pickerStyle(.wheel)
            Button("Aujourd'hui") {
                choose(nil)
                dismiss()
            }
        }
        .padding(20)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var title: some View {
        Text("Revoir un autre jour").font(.headline).multilineTextAlignment(.center)
    }

    private var cancel: some View {
        Button("Annuler") { dismiss() }
    }

    private var show: some View {
        Button("Afficher") {
            choose(day)
            dismiss()
        }
        .fontWeight(.semibold)
    }
}
