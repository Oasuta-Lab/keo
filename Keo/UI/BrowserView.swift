import SwiftUI

struct BrowserView: View {
    let client: FreeboxClient
    let source: BrowserSource
    /// Shown as the first crumb: the root folder has no name of its own.
    var boxName = "Freebox"
    /// Only the view at the bottom of a navigation stack declares where pushes land.
    ///
    /// This view pushes *itself*, so every level used to redeclare `navigationDestination`
    /// for the same two types. SwiftUI promises nothing when a stack holds several
    /// destinations for one type, and what it did here was rebuild the destination — which
    /// destroys its state. Measured: dismissing the viewer dropped the grid back to a cold
    /// load, cache repaint and all, and the reader's position with it.
    var root = false
    /// An order this grid keeps whatever the owner chose elsewhere. « Ce jour-là » is a day
    /// to relive from the morning on; the owner's choice for every other grid stays theirs.
    var fixedOrder: ItemOrder?
    /// A day cut into its moments (« Le matin », « Le soir ») rather than into dates: « Ce
    /// jour-là » is one day, and its sections by date would all be the same one.
    var moments = false
    /// The light this grid is lit by when its host draws the ground. « Ce jour-là » keeps one
    /// field across its years, so a year's light fades in over the last one's instead of
    /// starting from grey with every fresh grid.
    var lit: PhotoLight.Palette?
    /// Drawn above everything else, in the grid's scroll.
    var masthead: AnyView?

    /// Convenience: most of the view still thinks in folder paths.
    private var path: String { source.folderPath ?? source.id }
    private var title: String { source.heading }

    /// Pushing and popping without owning the destination — see `StackPath`.
    @Environment(\.stackPath) private var stackPath
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast

    @EnvironmentObject private var downloader: Downloader
    @EnvironmentObject private var sync: CloudSync
    @EnvironmentObject private var undoer: Undoer

    /// Split by kind once, at load. Filtering in computed properties re-scanned the whole
    /// listing on every body evaluation, which is what made large folders stutter.
    @State private var contents = FolderContents.empty
    @State private var error: String?
    @State private var loaded = false
    @State private var viewing: Item?
    @State private var selecting = false
    @State private var selection: Set<Item> = []
    @AppStorage("itemOrder") private var chosenOrder: ItemOrder = .newest
    private var order: ItemOrder { fixedOrder ?? chosenOrder }
    /// How finely the grid is cut in time, and how small the cells get.
    @AppStorage("granularity") private var granularity: Granularity = .month

    /// Only built when sorting by date — grouping a name-sorted grid by month would be noise.
    @State private var sections: [MediaSection] = []
    /// The sentence under a day's or a moment's header: when it was, from its photos.
    @State private var chapos: [MediaSection.ID: String] = [:]
    /// Which section is under the top edge. Deliberately a reference the rail reads for
    /// itself rather than `@State` this view reads: a `@State` write re-evaluates this
    /// whole body, and the preference publishes on every scroll frame.
    @State private var cursor = SectionCursor()
    /// Position of each photo in the flat media array, so a cell can find its prefetch
    /// window without rebuilding `Array(enumerated())` per section per frame.
    @State private var mediaIndex: [Item.ID: Int] = [:]
    /// The period to land back on after the grid has been rebuilt under the reader.
    @State private var restore: MediaSection.ID?
    /// Capture dates that arrived while the viewer covered the grid. A re-sort behind the
    /// cover is work for an audience of nobody — and it moved the grid out from under the
    /// reader: dismissing then scrolled to the viewed photo's *new* position, surfacing
    /// among other dates. Held here and folded in once the cover is gone.
    @State private var pendingDates: [Item.ID: Date] = [:]
    @Namespace private var zoom
    /// The cell the viewer flies back to. It follows the paging, so closing on the
    /// twentieth photo returns to *that* cell and not to the one originally tapped.
    @State private var anchor: Item.ID?
    /// The cell the grid last scrolled to under the viewer. Scrolling to it again as the
    /// dismissal starts moved the very cell the zoom was flying to, and the zoom gave up in
    /// a cut.
    @State private var followed: Item.ID?
    /// The cell the viewer was opened from, which is by definition on screen.
    @State private var opened: Item.ID?
    @EnvironmentObject private var indexer: Indexer
    @State private var showingIndexing = false
    @State private var showingInvitation = false
    /// Asked once; afterwards the chip and the menu are enough.
    @AppStorage("explainedIndexing") private var explainedIndexing = false
    /// How many files here still have no date, when it is too many to read on the fly.
    @State private var unindexed = 0
    /// Counted during indexing, so a tile can say what is inside without asking the box.
    @State private var folderStats: [String: FolderStats] = [:]
    /// Three photos per subfolder for the fan on its card — one query for the whole listing.
    @State private var folderCovers: [String: [Item]] = [:]
    /// True while the grid shows what the index remembers rather than a fresh listing.
    @State private var fromCache = false
    /// Saved items whose file the index no longer finds on the NAS.
    @State private var missing: [Item] = []

    @State private var collections: [IndexStore.Collection] = []
    @State private var choosingCollection = false
    /// Paths of folders already pinned, so a tile's menu can say the right thing.
    @State private var pinned: Set<String> = []
    /// Paths carrying a note, so a cell can be marked without one query per cell.
    @State private var noted: Set<String> = []
    /// Marked on the tiles, like the notes. One query each per load, not per cell.
    @State private var favouritePaths: Set<String> = []
    @State private var collectedPaths: Set<String> = []
    @State private var annotating: Item?
    /// True when every selected item is already a favourite — the action then unfavourites.
    @State private var selectionIsFavourite = false
    /// What sits in the "À supprimer" pile, read once per load like the other marks.
    @State private var pile: Set<DiscardKey> = []
    /// Items of this listing the pile hides. Kept rather than dropped, so an undo brings
    /// them back without asking the box again, dates and all.
    @State private var hidden: [Item] = []
    @State private var triage: TriageRequest?
    @State private var duel: DuelRequest?
    /// The folder's own cover in the index: the photo its card shows in the folder above.
    @State private var folderCover: Item?
    /// The light of the cover, kept while the next one is read so the grid never flashes grey.
    @State private var light: PhotoLight.Light?

    private var isPile: Bool { source == .discards }

    /// What lights the grid: a folder's cover, as its card showed it; otherwise the first
    /// photo at the top of the grid, since favourites, a collection, the pile or results have
    /// no cover of their own.
    private var cover: Item? {
        folderCover ?? contents.media.first { $0.kind == .image }
    }

    private var palette: PhotoLight.Palette {
        lit ?? PhotoLight.palette(for: light, colorScheme, colorContrast)
    }

    private var sectioned: Bool { order != .name && !sections.isEmpty }

    /// A folder of photos opens like a chapter: its name in big and a sentence about it.
    /// Not the root, whose name is the box's, and not a listing by name, which is a filing
    /// cabinet rather than a story.
    private var opensAsChapter: Bool {
        guard let path = source.folderPath, path != FreeboxClient.rootPath else { return false }
        return order != .name && !contents.media.isEmpty && !selecting
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: granularity.cellWidth), spacing: 2)]
    }
    /// Wider than a photo cell: a folder tile has to carry a readable name.
    private let folderColumns = [GridItem(.adaptive(minimum: 150), spacing: 10)]
    fileprivate static let gridSpace = "keo.grid"

    /// The last header that has already passed the top edge: that is the period on screen.
    fileprivate static func topmost(of tops: [String: CGFloat]) -> String? {
        let passed = tops.filter { $0.value <= 1 }
        if let lowest = passed.max(by: { $0.value < $1.value }) { return lowest.key }
        return tops.min(by: { $0.value < $1.value })?.key
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if let masthead {
                        masthead
                    } else if opensAsChapter {
                        ChapterHead(title: title, summary: Chapter.summary(contents.media),
                                    palette: palette)
                    }
                    if isPile, !contents.isEmpty { PileHead(shown: contents.media + contents.documents) }

                    if !contents.folders.isEmpty {
                        LazyVGrid(columns: folderColumns, spacing: 10) {
                            ForEach(contents.folders) { folder in
                                NavigationLink(value: folder) {
                                    FolderCard(folder: folder, stats: folderStats[folder.path],
                                               covers: folderCovers[folder.path] ?? [],
                                               client: client,
                                               noted: noted.contains(folder.path),
                                               filled: false)
                                        .lightCard(palette, radius: Theme.Radius.card)
                                }
                                .buttonStyle(.plain)
                                .disabled(selecting)
                                .contextMenu {
                                    // Files' vocabulary, not a second "this matters" metaphor
                                    // beside the heart. Pinning and favouriting are different
                                    // verbs and had been wearing the same costume.
                                    Button(pinned.contains(folder.path)
                                           ? "Désépingler" : "Épingler",
                                           systemImage: pinned.contains(folder.path)
                                           ? "pin.slash" : "pin") {
                                        togglePin(folder)
                                    }
                                    noteAction(folder)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 14)
                    }

                    if sectioned {
                        ForEach(sections) { section in
                            Section {
                                VStack(alignment: .leading, spacing: 0) {
                                    if let chapo = chapos[section.id] {
                                        Text(chapo)
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.muted)
                                            .padding(.horizontal, 16)
                                            .padding(.bottom, 6)
                                    }
                                    grid(section.items)
                                }
                            } header: {
                                SectionHeader(section: section, palette: palette)
                            }
                            .id(section.id)
                        }
                    } else if !contents.media.isEmpty {
                        grid(contents.media)
                    }

                    ForEach(contents.documents) { document in
                        Button { tap(document) } label: {
                            Row(item: document, icon: "doc.fill",
                                // In a folder listing the parent is the screen you are on.
                                // Everywhere else — results, favourites, a collection — the
                                // items come from all over, and two files can share a name.
                                parent: source.isOnNAS
                                    ? nil : BrowserSource.parent(of: document)?.heading,
                                selected: selecting ? selection.contains(document) : nil)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { itemActions(document) }
                    }
                }
            }
            // Only when the photo on screen is no longer the one the grid was showing —
            // that is, when paging in the viewer walked away from the opened cell.
            //
            // Scrolling unconditionally is what the owner was reporting as "the photos are
            // not the same". The cell a photo was opened from is on screen by definition, so
            // the scroll had nothing to fix; but `scrollTo` on a lazily built list of eight
            // thousand cells, in sections of very uneven size, has to *estimate* the position
            // of rows it never created — and it landed somewhere else entirely. Leaving the
            // folder repaired it because a fresh load starts cleanly at the top.
            .onChange(of: viewing) { previous, now in
                guard previous != nil, now == nil else { return }
                trace("viewer dismissed anchor=\(anchor ?? "nil") opened=\(opened ?? "nil") "
                    + "at=\(anchor.flatMap { mediaIndex[$0] }.map(String.init) ?? "absent") "
                    + "pending=\(pendingDates.count)")
                guard let anchor, anchor != opened, anchor != followed else { return }
                trace("dismiss scroll to \(anchor) at=\(mediaIndex[anchor].map(String.init) ?? "absent") "
                    + "n=\(contents.media.count)")
                bringIntoView(anchor, proxy: proxy)
            }
            // The grid follows the viewer's pages under the cover, where nobody sees it move.
            // Waiting for the dismissal was too late: the zoom looks for its cell the moment
            // it starts, and a cell paged to from off screen did not exist yet, so the photo
            // shrank towards the middle of the screen instead of flying home.
            .onChange(of: anchor) { _, now in
                guard viewing != nil, let now, now != opened else { return }
                bringIntoView(now, proxy: proxy)
                followed = now
            }
            .coordinateSpace(name: Self.gridSpace)
            .onPreferenceChange(SectionTopKey.self) { tops in
                cursor.id = Self.topmost(of: tops)
            }
            .onChange(of: restore) { _, target in
                guard let target else { return }
                trace("restore scroll to \(target)")
                // No animation: this is not a journey the reader asked for, it is staying
                // where they were while the ground moved underneath.
                proxy.scrollTo(target, anchor: .top)
                restore = nil
            }
            .overlay(alignment: .trailing) {
                if sectioned, !selecting {
                    TimelineRail(sections: sections, cursor: cursor) { id in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(id, anchor: .top)
                        }
                    }
                }
            }
        }
        .background {
            if lit == nil {
                LightField(palette: palette, base: PhotoLight.base(Contrast.Appearance(colorScheme)),
                           layout: .home)
                    .ignoresSafeArea()
            }
        }
        .task(id: cover?.path) {
            guard lit == nil, let cover, let read = await PhotoLight.read(cover, client: client),
                  !Task.isCancelled else { return }
            light = read
        }
        // Applied right on the scroll view and deliberately *before* `.fullScreenCover`:
        // this modifier publishes a RefreshAction into the environment of everything it wraps,
        // and a cover attached after it inherits that action — the viewer's pager then starts
        // pulling a refresh spinner when you swipe down to dismiss.
        .refreshable { await load() }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                breadcrumb
                missingBanner
            }
        }
        .overlay { status }
        .overlay(alignment: .bottom) {
            // Root only, and out of the way whenever an action bar is up.
            if indexer.state.isRunning, !indexer.isStalled,
               let progress = indexer.state.progress {
                IndexingChip(fraction: progress.folderFraction,
                             pending: max(progress.folderTotal - progress.folderDone, 0)) {
                    showingIndexing = true
                }
                .padding(.bottom, 8)
            } else if unindexed > 0, !selecting, !downloader.isRunning {
                UnindexedChip(count: unindexed) { showingIndexing = true }
                    .padding(.bottom, 8)
            }
        }
        .navigationTitle(selecting ? selectionTitle : title)
        // Inline everywhere now that the breadcrumb exists. A large title under a trail that
        // already ends on the folder's name said the same thing twice, and left an empty band
        // between the two — which is what the owner saw.
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushTargets(client: client, declare: root))
        .fullScreenCover(item: $viewing) { item in
            ViewerView(client: client,
                       // Ask about the tapped item, not about the folder: a document is
                       // never in `media`, so in a folder that also held photos the
                       // viewer could not find it and opened the first photo instead.
                       items: item.kind == .other ? [item] : contents.media,
                       companions: contents.companions,
                       start: item, anchor: $anchor, pile: isPile)
                .navigationTransition(.zoom(sourceID: anchor ?? item.id, in: zoom))
                // Fires once the dismiss transition has landed: re-sorting mid-flight
                // would move the very cell the photo is flying back to.
                .onDisappear { applyPendingDates() }
        }
        .fullScreenCover(item: $triage) { request in
            TriageView(client: client, request: request)
        }
        .fullScreenCover(item: $duel) { request in
            DuelView(client: client, request: request)
        }
        .background(SharePresenter(payload: gridShare))
        .sheet(item: $annotating) { item in
            NoteEditor(item: item) { body in
                if body.isEmpty { noted.remove(item.path) } else { noted.insert(item.path) }
            }
        }
        .sheet(isPresented: $showingIndexing) {
            IndexingView(client: client)
        }
        .sheet(isPresented: $showingInvitation) {
            IndexingInvitation(client: client) {
                indexer.start(client: client)
            }
            .onDisappear { explainedIndexing = true }
        }
        // Dates discovered for this folder, whether by the open-folder scan or the full pass.
        .onChange(of: indexer.resolution) { _, found in
            guard let found, found.folder == path else { return }
            // Held, not applied, while the viewer covers the grid. Applying re-sorted a
            // grid nobody could see, and dismissing then scrolled to the viewed photo's
            // new position — the reader surfaced among other dates, with no way back.
            // The `restore` anchor never covered that path: it fired under the cover,
            // and the dismissal's anchor scroll overrode it.
            pendingDates.merge(found.dates) { _, new in new }
            if viewing == nil {
                applyPendingDates()
            } else {
                trace("dates held folder=\(found.folder) +\(found.dates.count) "
                    + "pending=\(pendingDates.count)")
            }
        }
        .alert("Téléchargement interrompu", isPresented: showingError) {
            Button("OK") { downloader.error = nil }
        } message: {
            Text(downloader.error ?? "")
        }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                DownloadBar(downloader: downloader)
                if selecting { selectionBar }
                if isPile, !selecting, !contents.isEmpty { TrashBar(client: client) }
                // `SyncFootnote` describes itself as sitting "at the foot of the
                // personalisation tabs". Collections and the home screen had it, Favoris did
                // not — even though it is the same content, from the same iCloud, and this
                // screen already handles the recovery state. Not on a NAS folder, which does
                // not sync.
                //
                // Silent while all is well: here it only serves to explain a list that moves
                // on its own or is not complete yet. `SyncRecoveryView` only covers the empty
                // list; a non-empty list mid-recovery had only this line to say so.
                if case .favourites = source, !selecting { SyncFootnote() }
            }
        }
        .sensoryFeedback(.selection, trigger: selection.count)
        .task(id: source.id) { await load() }
        .task(id: source.id) { await refreshLibrary() }
        // Favourites and collection members arrived from another device land without a tap
        // here: repaint the local sources on each sync transition.
        .onChange(of: sync.status) {
            guard !source.isOnNAS else { return }
            Task { await loadLocal() }
        }
        .onChange(of: selection) { _, _ in Task { await refreshSelectionState() } }
        // Anything that touched a favourite, a collection, a shortcut or a note — from here,
        // from the viewer on top, or from an undo. The marks on the tiles are read once per
        // load, so without this they keep showing the state from before the tap.
        .onChange(of: undoer.revision) { _, _ in
            Task {
                await refreshLibrary()
                await refilter()
                await refreshSelectionState()
                if !source.isOnNAS { await loadLocal() }
            }
        }
        .collectionPicker(choosing: $choosingCollection, collections: collections) { collection in
            addSelection(to: collection)
        } create: { name in
            createCollection(named: name)
        }
        .task {
            // A relaunch after iOS killed the app mid-index still has somewhere to pick up.
            if source.isRoot { indexer.resumeIfInterrupted(client: client) }
        }

        // Reordering is a local question: no reason to ask the box again.
        .onChange(of: order) { _, new in
            trace("contents: reordered order=\(new) n=\(contents.media.count)")
            contents = contents.reordered(by: new)
            rebuildSections()
        }
        .onChange(of: granularity) { _, _ in rebuildSections() }
    }

    private func grid(_ items: [Item]) -> some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(items) { item in
                Button { tap(item) } label: {
                    Thumb(item: item, client: client,
                          selected: selecting ? selection.contains(item) : nil,
                          lookahead: lookahead(after: item))
                        .overlay(alignment: .topLeading) {
                            Badges(noted: noted.contains(item.path),
                                   favourite: favouritePaths.contains(item.path),
                                   collected: collectedPaths.contains(item.path),
                                   live: contents.companions[item.id] != nil)
                        }
                }
                .buttonStyle(.plain)
                .id(item.id)
                .matchedTransitionSource(id: item.id, in: zoom)
                .contextMenu { itemActions(item) }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func itemActions(_ item: Item) -> some View {
        noteAction(item)
        locate(item)
        // Last, as the heaviest line of the menu. Only ever a file: folder tiles have a
        // menu of their own, which never offers it.
        if KeoTrash.contains(item.path) {
            Button("Remettre en place", systemImage: "arrow.uturn.backward") { restore(item) }
        } else if isPile {
            Button("Remettre", systemImage: "arrow.uturn.backward") { putBack([item]) }
        } else {
            Button("Mettre de côté", systemImage: "trash", role: .destructive) { setAside([item]) }
        }
    }

    private func setAside(_ items: [Item]) {
        Task {
            guard await PileActions.setAside(items, undoer: undoer) else { return }
            selecting = false
            selection = []
        }
    }

    /// Out of Keo's trash, back to the folder its path in the trash names — a still with the
    /// videos of its name, hidden behind it in this grid. No confirmation: nothing leaves the
    /// NAS, and what cannot go back stays in the trash, said in the banner.
    private func restore(_ item: Item) {
        let siblings = contents.media + contents.documents + Array(contents.companions.values)
        let files = TrashPlan.restoring(item, among: siblings)
        guard let first = files.first else { return }
        let move = TrashPlan.Move(source: (first.path as NSString).deletingLastPathComponent,
                                  destination: (item.path as NSString).deletingLastPathComponent,
                                  files: files)
        Task {
            await TrashBar.putBack([move], client: client, undoer: undoer)
            await load()
        }
    }

    /// A still comes back with the video that left with it.
    private func putBack(_ items: [Item]) {
        let halves = items + items.compactMap { contents.companions[$0.id] }
        Task {
            await PileActions.putBack(halves, counted: items.count, undoer: undoer)
            selecting = false
            selection = []
        }
    }

    private func putEverythingBack() {
        Task {
            let everything = (try? await IndexStore.shared.discards()) ?? []
            let shown = FolderContents(everything).selectableCount
            await PileActions.putBack(everything, counted: shown, undoer: undoer)
        }
    }

    /// Shows a listing minus the pile — everywhere but the pile's own grid.
    private func show(_ items: [Item]) {
        let parts = isPile ? (shown: items, hidden: [Item]()) : DiscardPile.split(items, pile: pile)
        hidden = parts.hidden
        contents = FolderContents(parts.shown, order: order)
    }

    /// The pile changed under this grid — from here, from the viewer, from an undo.
    /// Re-paired, not merely filtered: a still leaving without its video makes the video a
    /// tile of its own again.
    private func refilter() async {
        let now = (try? await IndexStore.shared.discardKeys()) ?? []
        guard now != pile else { return }
        pile = now
        guard !isPile else { return }
        show(contents.folders + contents.filed + hidden)
        selection = selection.filter { !pile.contains(DiscardKey($0)) }
        rebuildSections()
    }

    @ViewBuilder
    private func noteAction(_ item: Item) -> some View {
        Button(noted.contains(item.path) ? "Modifier la note" : "Ajouter une note",
               systemImage: noted.contains(item.path) ? "text.quote" : "square.and.pencil") {
            annotating = item
        }
    }

    /// Where an item actually lives. A result, a favourite or a collection member is shown
    /// stripped of its folder, which is exactly the context you want back once you found it.
    /// Pointless inside a real folder: you are already there.
    @ViewBuilder
    private func locate(_ item: Item) -> some View {
        if !source.isOnNAS, let parent = BrowserSource.parent(of: item) {
            Button("Aller dans « \(parent.heading) »", systemImage: "folder") {
                stackPath?.wrappedValue.append(parent)
            }
        }
    }


    private func refreshLibrary() async {
        collections = (try? await IndexStore.shared.collections()) ?? []
        pinned = Set((try? await IndexStore.shared.shortcuts())?.map(\.path) ?? [])
        noted = (try? await IndexStore.shared.notedPaths()) ?? []
        favouritePaths = Set((try? await IndexStore.shared.favourites())?.map(\.path) ?? [])
        collectedPaths = (try? await IndexStore.shared.collectedPaths()) ?? []
    }

    private func togglePin(_ folder: Item) {
        Task {
            let on = !pinned.contains(folder.path)
            try? await IndexStore.shared.setShortcut(folder, on)
            await refreshLibrary()
            undoer.record(on ? "« \(folder.name) » épinglé" : "« \(folder.name) » désépinglé") {
                try? await IndexStore.shared.setShortcut(folder, !on)
            }
        }
    }

    /// The action mirrors the selection: all favourites already, so remove; otherwise add.
    private func toggleFavourite() {
        let items = contents.selectable.filter { selection.contains($0) }
        guard !items.isEmpty else { return }
        let adding = !selectionIsFavourite
        Task {
            try? await IndexStore.shared.setFavourite(items, adding)
            await refreshSelectionState()
            await refreshLibrary()
            if source == .favourites { await loadLocal() }
            undoer.record(Undoer.count(items.count, adding ? "favori ajouté" : "favori retiré",
                                       adding ? "favoris ajoutés" : "favoris retirés")) {
                try? await IndexStore.shared.setFavourite(items, !adding)
            }
        }
    }

    private func refreshSelectionState() async {
        let items = contents.selectable.filter { selection.contains($0) }
        guard !items.isEmpty else {
            selectionIsFavourite = false
            return
        }
        var allStarred = true
        for item in items where allStarred {
            allStarred = (try? await IndexStore.shared.isFavourite(item)) ?? false
        }
        selectionIsFavourite = allStarred
    }

    /// Creates it and files the selection in one go, from wherever the user already was.
    private func createCollection(named name: String) {
        let items = contents.selectable.filter { selection.contains($0) }
        guard !items.isEmpty else { return }
        Task {
            guard let id = try? await IndexStore.shared.createCollection(named: name) else { return }
            try? await IndexStore.shared.setMembership(items, in: id, true)
            await refreshLibrary()
            selecting = false
            selection = []
            undoer.record(Undoer.count(items.count, "élément ajouté", "éléments ajoutés")
                        + " à « \(name) »") {
                try? await IndexStore.shared.setMembership(items, in: id, false)
            }
        }
    }

    private func addSelection(to collection: IndexStore.Collection) {
        let items = contents.selectable.filter { selection.contains($0) }
        guard !items.isEmpty else { return }
        Task {
            try? await IndexStore.shared.setMembership(items, in: collection.id, true)
            await refreshLibrary()
            selecting = false
            selection = []
            undoer.record(Undoer.count(items.count, "élément ajouté", "éléments ajoutés")
                        + " à « \(collection.name) »") {
                try? await IndexStore.shared.setMembership(items, in: collection.id, false)
            }
        }
    }

    /// A crumb is an ancestor, so reaching it shortens the stack rather than lengthening it.
    ///
    /// Pushing the parent on top of the child left the two in the stack twice over, and the
    /// next folder opened from there had nowhere unambiguous to land. When the stack mirrors
    /// the trail — browsing from the root, the only way to get a deep one — we pop exactly the
    /// levels between. Arriving sideways, from a search result, there is nothing to pop: the
    /// ancestor was never visited, so it is a push after all.
    private func climb(to crumb: Breadcrumb.Crumb, at step: Int, of depth: Int) {
        guard let stack = stackPath else { return }
        // The pop/push arithmetic lives in `Breadcrumb.move` (Keo/UI/Climb.swift), outside
        // SwiftUI, where Tests/breadcrumb.swift can exercise it.
        switch Breadcrumb.move(toStep: step, of: depth, stacked: stack.wrappedValue.count) {
        case .pop(let levels):
            stack.wrappedValue.removeLast(levels)
        case .push:
            stack.wrappedValue.append(BrowserSource.folder(path: crumb.path, title: crumb.name))
        }
    }

    /// Where you are, and a way back to any step of it.
    ///
    /// Scrolls rather than truncates: a NAS path can be eight folders deep, and an ellipsis
    /// in the middle hides exactly the part that tells you where you are. Starts scrolled to
    /// the end, because the folder you are in matters more than the root you came from.
    @ViewBuilder
    private var breadcrumb: some View {
        let trail = Breadcrumb.trail(to: source.folderPath ?? "", rootName: boxName)
        if trail.count > 1, !selecting {
            ScrollViewReader { bar in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(Array(trail.enumerated()), id: \.element.id) { step, crumb in
                            if step > 0 {
                                Image(systemName: "chevron.compact.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            // The last one is where you already are: a label, not a button.
                            if crumb.id == trail.last?.id {
                                Text(crumb.name)
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                                    .id(crumb.id)
                            } else {
                                Button(crumb.name) {
                                    climb(to: crumb, at: step, of: trail.count)
                                }
                                .font(.footnote)
                                .lineLimit(1)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.muted)
                                // Same remedy as `Chip` and `GridChip`: the hit shape reaches
                                // 44 pt, and the negative padding hands the extra height back
                                // to layout so the 34 pt bar does not grow.
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .padding(.vertical, -13)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .frame(minHeight: 34)
                }
                .scrollIndicators(.hidden)
                .lightBar(palette)
                .onAppear { bar.scrollTo(trail.last?.id, anchor: .trailing) }
            }
        }
    }

    /// Never purged behind the user's back: a file that is gone is worth saying out loud, and
    /// removing it stays a deliberate tap.
    @ViewBuilder
    private var missingBanner: some View {
        if !missing.isEmpty, !source.isOnNAS {
            HStack(spacing: 10) {
                Image(systemName: "questionmark.folder")
                    .foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text(missing.count == 1
                         ? "1 élément introuvable sur le NAS"
                         : "\(missing.count) éléments introuvables sur le NAS")
                        .font(.footnote.weight(.medium))
                    Text("Supprimés, ou sur un dossier pas encore indexé")
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Retirer") { dropMissing() }
                    .font(.footnote.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .lightBar(palette)
        }
    }

    private func dropMissing() {
        let doomed = missing
        Task {
            switch source {
            case .favourites:
                try? await IndexStore.shared.setFavourite(doomed, false)
            case .collection(let id, _):
                try? await IndexStore.shared.setMembership(doomed, in: id, false)
            case .discards:
                try? await IndexStore.shared.restore(doomed)
            case .folder, .results, .memories:
                break
            }
            missing = []
            await loadLocal()
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var status: some View {
        if !loaded {
            ProgressView()
        } else if let error {
            // Two very different failures went through the same message. A NAS folder that
            // does not answer is the box; a favourites list or a collection that fails is
            // local SQLite, and blaming the Freebox sends you hunting for the fault at the
            // other end of the house.
            if source.isOnNAS {
                EmptyPage(title: "La Freebox ne répond pas.",
                          lead: "Ce que Keo a déjà lu reste là. Ce dossier-ci, il ne l'a "
                              + "encore jamais vu.",
                          hint: error)
            } else {
                EmptyPage(title: "L'index ne s'ouvre pas.",
                          lead: "L'index rangé sur ton iPhone n'a pas pu être lu. La Freebox "
                              + "n'y est pour rien.",
                          hint: error)
            }
        } else if contents.isEmpty {
            if source == .favourites, sync.status == .recovering {
                // Empty because nothing has arrived yet, not because there is nothing.
                SyncRecoveryView()
            } else {
                // Vocabulary follows the place, not the storage underneath. The most personal
                // tab in the app used to greet an empty library with "Dossier vide" and a
                // folder icon — filesystem words for something that is not a folder.
                switch source {
                case .favourites:
                    EmptyPage(title: "Rien ici,\npour l'instant.",
                              lead: "Tes favoris, ce sont les photos que tu montrerais à "
                                  + "quelqu'un qui passe à la maison.",
                              hint: "Un cœur sous une photo en plein écran, et elle vient se "
                                  + "ranger sur cette page.",
                              awaiting: 6)
                case .collection:
                    EmptyPage(title: "Une collection\nencore vide.",
                              lead: "Elle rassemblera des photos de partout, sans rien "
                                  + "déplacer sur la Freebox.",
                              hint: "Dans une grille ou en plein écran : sélectionne des "
                                  + "photos, puis Collection.",
                              awaiting: 6)
                case .discards:
                    EmptyPage(title: "Rien de côté.",
                              lead: "Ce que tu mets de côté, pendant le tri ou en plein écran, "
                                  + "attend ici ton feu vert.",
                              hint: "Rien ne bouge sur la Freebox avant « Envoyer dans la "
                                  + "corbeille ».")
                case .results:
                    EmptyPage(title: "Rien trouvé.")
                case .memories:
                    EmptyPage(title: "Rien ce jour-là.")
                case .folder:
                    EmptyPage(title: "Ce dossier\nest vide.")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // The navigation title stays set for the back button and VoiceOver; this only draws
        // it in Home's rounded face.
        ToolbarItem(placement: .principal) {
            Text(selecting ? selectionTitle : title)
                .font(.headline)
                .fontDesign(.rounded)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isPile, !selecting, !contents.isEmpty {
                Button("Tout remettre") { putEverythingBack() }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !selecting, contents.selectableCount > 0 {
                Button("Sélectionner", systemImage: "checkmark.circle") { selecting = true }
                    .labelStyle(.iconOnly)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if selecting {
                Button("OK") {
                    selecting = false
                    selection = []
                }
            } else if contents.selectableCount > 0 {
                // Nothing but what belongs to the grid in front of you. Indexing, statistics
                // and signing out used to live here, in the sort menu of every folder — the
                // machinery on every screen is what makes an app feel like an admin console.
                // They have a room of their own now.
                Menu {
                    if fixedOrder == nil {
                        Picker("Trier", selection: $chosenOrder) {
                            ForEach(ItemOrder.allCases, id: \.self) { option in
                                Label(option.label, systemImage: option.systemImage).tag(option)
                            }
                        }
                    }

                    if order != .name {
                        Picker("Regrouper", selection: $granularity) {
                            ForEach(Granularity.allCases, id: \.self) { option in
                                Label(option.label, systemImage: option.systemImage).tag(option)
                            }
                        }
                    }

                    // Not on the pile, which is the result of a sort, nor in Keo's trash.
                    if !isPile, !KeoTrash.contains(path),
                       contents.media.contains(where: { $0.kind == .image }) {
                        Button("Trier ces photos", systemImage: "rectangle.stack") {
                            triage = TriageRequest(title: title,
                                                   scope: .items(contents.media + hidden))
                        }
                        Button("Comparer les photos similaires",
                               systemImage: "rectangle.on.rectangle") {
                            duel = DuelRequest(title: title, scope: .items(contents.media + hidden))
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("Trier et regrouper")
                }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 18) {
            Button(selection.count == contents.selectableCount ? "Aucun" : "Tout") {
                selection = selection.count == contents.selectableCount
                    ? []
                    : Set(contents.selectable)
            }
            .font(.footnote)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())

            Spacer()

            // First of the actions, furthest from the resting thumb: the heaviest gesture.
            if isPile {
                Button { putBack(contents.selectable.filter { selection.contains($0) }) } label: {
                    Label("Remettre", systemImage: "arrow.uturn.backward")
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(selection.isEmpty)
            } else {
                Button(role: .destructive) {
                    setAside(contents.selectable.filter { selection.contains($0) })
                } label: {
                    Label("Mettre de côté", systemImage: "trash")
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(selection.isEmpty)
            }

            Button { toggleFavourite() } label: {
                Label("Favori", systemImage: selectionIsFavourite ? "heart.fill" : "heart")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .disabled(selection.isEmpty)

            Button { choosingCollection = true } label: {
                Label("Collection", systemImage: "square.stack")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .disabled(selection.isEmpty)

            Button { start(.photos) } label: {
                Label("Photos", systemImage: "photo.badge.arrow.down")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .disabled(!selectionFitsPhotos || downloader.isRunning)

            Button { start(.share) } label: {
                Label("Partager", systemImage: "square.and.arrow.up")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .disabled(selection.isEmpty || downloader.isRunning)
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .padding(.horizontal, 20)
        // The buttons now carry the height themselves; the old 12 pt would stack on top of
        // their 44 and make the bar a third taller than it was.
        .padding(.vertical, 2)
        .background(.bar)
    }

    /// The photo library only takes photos and videos — a PDF would fail mid-batch.
    private var selectionFitsPhotos: Bool {
        !selection.isEmpty && selection.allSatisfy(\.isMedia)
    }

    private var selectionTitle: String {
        selection.isEmpty
            ? "Sélectionner"
            : "\(selection.count) sélectionné\(selection.count > 1 ? "s" : "")"
    }

    private var showingError: Binding<Bool> {
        Binding(get: { downloader.error != nil }, set: { if !$0 { downloader.error = nil } })
    }

    /// The window a cell warms up when it appears — roughly two screens ahead.
    private func lookahead(after item: Item) -> ArraySlice<Item> {
        guard let index = mediaIndex[item.id] else { return [] }
        let start = index + 1
        guard start < contents.media.count else { return [] }
        return contents.media[start..<min(start + 24, contents.media.count)]
    }

    // MARK: Actions

    private func tap(_ item: Item) {
        if selecting {
            if selection.contains(item) { selection.remove(item) } else { selection.insert(item) }
        } else {
            anchor = item.id
            opened = item.id
            followed = nil
            viewing = item
        }
    }

    /// `scrollTo` a cell only works once its section exists: a lazy stack knows the identity
    /// of its own children, not of the cells inside a section it never built, and the cell
    /// alone landed nowhere — the dismissal's scroll had never moved the grid. The section
    /// first builds it, the cell on the next turn finds it.
    private func bringIntoView(_ id: Item.ID, proxy: ScrollViewProxy) {
        guard let index = mediaIndex[id],
              let section = MediaSection.containing(index, in: sections) else {
            proxy.scrollTo(id, anchor: .center)
            return
        }
        proxy.scrollTo(section.id, anchor: .top)
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// The viewer presents the share sheet itself while it is open; this one, underneath its
    /// cover, could only fight it for the same payload.
    private var gridShare: Binding<Downloader.SharePayload?> {
        Binding(get: { viewing == nil ? downloader.share : nil },
                set: { downloader.share = $0 })
    }

    private func start(_ destination: Downloader.Destination) {
        let ordered = contents.selectable.filter { selection.contains($0) }
        downloader.save(ordered, companions: contents.companions, from: client, to: destination)
        selecting = false
        selection = []
    }

    /// Known dates are folded in before the first paint; whatever is left is handed to the
    /// indexer, which is the only thing that talks to the box about dates.
    private func resolveDates() async {
        do {
            await offerIndexing()
            let folders = contents.folders.map(\.path)
            folderStats = (try? await IndexStore.shared.stats(for: folders)) ?? [:]
            folderCovers = (try? await IndexStore.shared.covers(for: folders, limit: 3)) ?? [:]

            let known = try await IndexStore.shared.known(contents.media, in: path)
            if !known.isEmpty {
                trace("contents: known dates n=\(known.count)")
                contents = contents.applying(known, order: order)
                rebuildSections()
            }

            let pending = try await IndexStore.shared.unread(contents.media, in: path)
            guard order != .name, !pending.isEmpty else {
                unindexed = 0
                return
            }

            // Beyond this, reading on open grinds every time you walk in. Those belong to the
            // deliberate pass from the indexing screen.
            if pending.count > Self.automaticLimit {
                unindexed = pending.count
            } else {
                unindexed = 0
                indexer.prioritise(folder: path, items: pending, client: client)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static let automaticLimit = 2_000

    /// Nothing indexed yet: say why it matters before the user concludes the app is broken.
    private func offerIndexing() async {
        guard source.isRoot, !explainedIndexing, !indexer.state.isRunning,
              let empty = try? await IndexStore.shared.fileCount(), empty == 0 else { return }
        showingInvitation = true
    }

    private func loadLocal() async {
        do {
            let saved: [Item]
            switch source {
            case .favourites: saved = try await IndexStore.shared.favourites()
            case .discards: saved = try await IndexStore.shared.discards()
            case .collection(let id, _): saved = try await IndexStore.shared.items(in: id)
            // Never shown here: `MemoryDayView` hands this grid a year at a time as results.
            case .folder, .memories: saved = []
            // Straight out of the index a moment ago: re-resolving would be pure waste.
            case .results(_, let items):
                trace("contents: results n=\(items.count)")
                pile = (try? await IndexStore.shared.discardKeys()) ?? []
                show(items)
                rebuildSections()
                error = nil
                loaded = true
                return
            }
            // A moved file is quietly repathed; only a genuinely absent one is set aside.
            let resolved = try await IndexStore.shared.resolve(saved)
            missing = resolved.missing
            trace("contents: local n=\(resolved.present.count)")
            pile = (try? await IndexStore.shared.discardKeys()) ?? []
            show(resolved.present)
            rebuildSections()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// Folds held capture dates into the grid. Applying them *re-sorts* it: a photo that
    /// just learned it was taken in 2019 leaves the top and lands in the middle of the
    /// list. The sort still happens — a half-sorted timeline would be worse — but the
    /// scroll lands back on the period being read, when that period still exists.
    private func applyPendingDates() {
        guard !pendingDates.isEmpty else { return }
        let looking = cursor.id
        contents = contents.applying(pendingDates, order: order)
        pendingDates = [:]
        rebuildSections()
        unindexed = 0
        let kept = sectioned && looking.map { id in
            sections.contains { $0.id == id }
        } == true
        if kept { restore = looking }
        trace("dates applied sections=\(sections.count) "
            + "looking=\(looking ?? "nil") kept=\(kept)")
    }

    /// A day or a moment says its hours: « Entre 16 h et 17 h ». A month is long enough that
    /// its dates are already in its title, and a section with an undated photo says nothing.
    private static func chapo(of section: MediaSection) -> String? {
        let isDay = section.id.split(separator: "-").count == 3 && !section.id.hasPrefix("moment")
        guard isDay || section.id.hasPrefix("moment-") else { return nil }
        let dates = section.items.compactMap(\.captureDate)
        guard dates.count == section.items.count else { return nil }
        return Chapter.hours(dates).map(Chapter.capitalised)
    }

    private func rebuildSections() {
        let looking = cursor.id
        sections = order == .name
            ? []
            : moments ? Chapter.momentSections(contents.media)
                      : MediaGrouping.sections(from: contents.media, granularity: granularity)
        chapos = Dictionary(uniqueKeysWithValues: sections.compactMap { section in
            Self.chapo(of: section).map { (section.id, $0) }
        })
        // Keep the period the reader was on if it still exists. Resetting to the first
        // section threw the rail's highlight back to the top every time a batch of dates
        // landed — which, during an indexing pass, is every few seconds.
        cursor.id = sections.contains { $0.id == looking } ? looking : sections.first?.id
        // `uniquingKeysWith` rather than `uniqueKeysWithValues`: nothing guarantees distinct
        // paths in a hand-assembled list, and a duplicate must not kill the grid over a
        // prefetch hint.
        mediaIndex = Dictionary(contents.media.enumerated().map { ($0.element.id, $0.offset) },
                                uniquingKeysWith: { first, _ in first })
    }

    private func load() async {
        // `covered=true` here would name a rival mechanism: the listing reloading — and
        // re-sorting — behind the viewer, with no resolution involved at all.
        trace("load folder=\(path) covered=\(viewing != nil) loaded=\(loaded)")
        // Local collections come straight from the index; there is nothing to ask the box.
        guard source.isOnNAS else {
            await loadLocal()
            return
        }

        pile = (try? await IndexStore.shared.discardKeys()) ?? []
        // A still only: a video cover would cost an AVFoundation session for a colour.
        folderCover = (try? await IndexStore.shared.covers(for: [path]))?[path]?.first { $0.kind == .image }
        // Paint what the last pass saw, straight away: the box needs seconds on a folder of
        // 14 600 files, the index answers in milliseconds.
        if contents.isEmpty, let remembered = try? await IndexStore.shared.listing(path),
           !remembered.isEmpty {
            trace("contents: cache n=\(remembered.count)")
            show(remembered)
            rebuildSections()
            fromCache = true
            loaded = true
        }

        let painted = fromCache
        do {
            // The first page paints in about 200 ms; showing it would shrink a grid already
            // filled from the index, so it is only worth it when there was nothing to show.
            let live = try await client.list(path, order: order) { firstPage in
                Task { @MainActor in
                    guard !painted, contents.isEmpty else { return }
                    show(firstPage.folders + firstPage.filed)
                    rebuildSections()
                    loaded = true
                }
            }
            // A fresh listing carries no identifiers and no dates, and the Live Photo rule
            // runs on both: without the index's knowledge the pairing fell back to names on
            // every refresh, re-hiding videos the identifiers had freed. Re-pairing needs the
            // full rebuild, not `applying`, which only folds dates into existing tiles.
            trace("contents: live n=\(live.media.count) was=\(contents.media.count)")
            if let informed = try? await IndexStore.shared.enrich(live.filed, in: path) {
                show(live.folders + informed)
            } else {
                show(live.folders + live.filed)
            }
            fromCache = false
            rebuildSections()
            error = nil
            await resolveDates()
        } catch {
            // What the index remembers beats an error page; keep showing it.
            if !painted { self.error = error.localizedDescription }
        }
        loaded = true
    }
}

// MARK: - Sections

/// The top of a folder's grid: its name as a title, and what it holds in one sentence
/// (`Chapter.summary`). One header for VoiceOver, read before the photos.
private struct ChapterHead: View {
    let title: String
    let summary: String?
    let palette: PhotoLight.Palette
    @Environment(\.colorScheme) private var colorScheme
    /// Big like a chapter's title, capped so a long folder name at AX3 still leaves the
    /// first row of photos on screen.
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: min(size, 60), weight: .black, design: .rounded))
                .foregroundStyle(Color(light: PhotoLight.title(palette, Contrast.Appearance(colorScheme))))
                .lineLimit(3)
                .minimumScaleFactor(0.6)
            if let summary {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Clear of the timeline rail's year label over the top trailing corner.
        .padding(.leading, 16)
        .padding(.trailing, 56)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionHeader: View {
    let section: MediaSection
    let palette: PhotoLight.Palette
    /// The rail draws its year pill over the trailing end of this bar. At the largest text
    /// sizes « Décembre 2016 » ran under « 2016 »; the pill stops growing at AX1, so the room
    /// kept for it stops there too.
    @ScaledMetric(relativeTo: .caption2) private var railPill: CGFloat = 76

    var body: some View {
        // Count sits next to the title, not on the trailing edge: that side belongs to the
        // timeline rail's year labels, and the two were drawing on top of each other.
        //
        // A pill of glass rather than a bar across: the photographs pass on either side of it,
        // and the glass keeps the period readable over whichever one is under it.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(section.title)
                .font(.headline)
            Text("\(section.items.count)")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .lightPill(palette)
        .padding(.leading, 12)
        .padding(.trailing, min(railPill, 100))
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { geometry in
                Color.clear.preference(
                    key: SectionTopKey.self,
                    value: [section.id: geometry.frame(in: .named(BrowserView.gridSpace)).minY]
                )
            }
        )
    }
}

/// Where each rendered header sits, so the rail can highlight the period on screen.
private struct SectionTopKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - Cells

/// Shared with the home screen, which shows the same cells in its memory card, its pinned
/// shelf and its recent strip — and benefits from the same prefetch and cache.
struct Thumb: View {
    let item: Item
    let client: FreeboxClient
    /// nil when not selecting.
    let selected: Bool?
    let lookahead: ArraySlice<Item>
    /// Square in a grid; the memory carousel hands it a 4:3 frame to fill instead.
    var aspect: CGFloat = 1

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    // The mark, not a `photo` glyph: this is the one empty rectangle a photo
                    // app makes by itself, and it says the true thing — the file is still on
                    // the NAS. Videos keep their play badge below, so nothing is lost.
                    CageMark.Filled(height: 30)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                if item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color("OnAccent"),
                                         selected ? AnyShapeStyle(.tint)
                                                  : AnyShapeStyle(.black.opacity(Theme.Scrim.chip)))
                        .shadow(radius: 2)
                        .padding(5)
                }
            }
            .overlay {
                if selected == true { Color.black.opacity(Theme.Scrim.veil) }
            }
            .accessibilityLabel(item.name)
            .accessibilityValue(selected.map { $0 ? "Sélectionné" : "Non sélectionné" } ?? "")
            .accessibilityAddTraits(.isImage)
            .task(id: item.path) {
                // Warm what is coming before awaiting our own, so the queue fills in scroll order.
                await ThumbnailPipeline.shared.prefetch(Array(lookahead), client: client)
                let loaded = await ThumbnailPipeline.shared.thumbnail(for: item, client: client)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) { image = loaded }
            }
    }
}

/// Declared once per stack, at its root. A pushed `BrowserView` inherits them.
struct PushTargets: ViewModifier {
    let client: FreeboxClient
    let declare: Bool

    func body(content: Content) -> some View {
        if declare {
            content
                .navigationDestination(for: BrowserSource.self) { destination in
                    if case .memories(let page) = destination {
                        MemoryDayView(client: client, opened: page)
                    } else {
                        BrowserView(client: client, source: destination)
                    }
                }
                .navigationDestination(for: Item.self) { folder in
                    BrowserView(client: client, source: .folder(folder))
                }
        } else {
            content
        }
    }
}

private struct Row: View {
    let item: Item
    let icon: String
    /// The folder this item lives in, when the listing is not itself a folder.
    var parent: String?
    let selected: Bool?

    var body: some View {
        HStack(spacing: 12) {
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                // Parent first: it is what tells two identically named files apart, which is
                // the whole reason the line exists.
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    /// "Papiers · 529 ko", trimmed to whatever applies.
    private var detail: String? {
        let parts = [parent, item.isDirectory
                     ? nil : item.size.formatted(.byteCount(style: .file))].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The head of the pile: what reassures, written before the button rather than only in its
/// confirmation. The weight is the index's own total, Live videos included, the figure the
/// confirmation will give; read again whenever the grid changes size.
private struct PileHead: View {
    let shown: [Item]
    @State private var bytes: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let bytes,
               let waiting = DiscardPile.waiting(photos: shown.count { $0.kind == .image },
                                                 videos: shown.count { $0.kind == .video },
                                                 others: shown.count { $0.kind == .other },
                                                 bytes: bytes) {
                Text(waiting)
                    .font(.title3)
                Text(DiscardPile.destination)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        // Clear of the timeline rail, whose year chip floats over the top right of the grid.
        .padding(.trailing, 64)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .accessibilityElement(children: .combine)
        .task(id: shown.count) {
            bytes = (try? await IndexStore.shared.discardTotals())?.bytes
        }
    }
}
