import AVKit
import SwiftUI

/// What a duel is about: the photos of a grid, the whole library from the home screen, or the
/// videos copied twice.
struct DuelRequest: Identifiable {
    enum Scope {
        /// The grid's photos, the pile's hidden ones included; their groups come whole.
        case items([Item])
        case library
        /// `Copies.videoGroups`: no print to compute, the same duel, pile and `kept`.
        case videoCopies
    }

    let id = UUID()
    let title: String
    let scope: Scope
}

/// The threshold while the owner tunes it by eye. A setting would break « no setting for a
/// value that never changes » — but this value has not been chosen yet: it comes from a single
/// folder, and only looking at real groups can settle it. So it is a debug-build tool and not
/// a preference: no Settings screen, one slider in the review sheet, remembered so the duel
/// uses what was just judged. Once a value is chosen it becomes `SimilarGroups.threshold`
/// and this goes away; a release build never sees it.
enum SimilarTuning {
    #if DEBUG
    private static let key = "similarThreshold"

    static var threshold: Float {
        get {
            UserDefaults.standard.object(forKey: key) == nil
                ? SimilarGroups.threshold : Float(UserDefaults.standard.double(forKey: key))
        }
        set {
            if newValue == SimilarGroups.threshold {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set(Double(newValue), forKey: key)
            }
        }
    }
    #else
    static var threshold: Float { SimilarGroups.threshold }
    #endif
}

/// The duel of similar photos, full screen on black: two photos side by side, keep A, keep B
/// or keep both, then the next. It only fills the « À supprimer » pile and `kept`; the one way
/// to the NAS stays the pile's own button, in the recap.
///
/// Presented as a `fullScreenCover`, like the sort: no destination is declared here.
struct DuelView: View {
    let client: FreeboxClient
    let request: DuelRequest

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var undoer: Undoer

    private enum Phase {
        case loading, printing, intro, comparing
    }

    @State private var phase = Phase.loading
    @State private var library: SimilarLibrary?
    @State private var duel: SimilarDuel?
    @State private var threshold = SimilarTuning.threshold
    @State private var progress = SimilarityPass.Progress()
    @State private var reachable = false
    @State private var busy = false
    @State private var showingRecap = false
    @State private var showingReview = false
    @State private var enlarged: SimilarDuel.Side?
    @State private var decisionsMade = 0
    @State private var touchedPile = false
    @State private var pileKeys: Set<DiscardKey> = []
    @State private var pileTotals: (count: Int, bytes: Int64) = (0, 0)
    @State private var failure: String?
    /// Seconds, read from the box at home: a length that differs is the strongest doubt.
    @State private var lengths: [Item.ID: Double] = [:]

    private static let lookahead = 6

    private var videos: Bool {
        if case .videoCopies = request.scope { return true }
        return false
    }

    private var scope: Set<String>? {
        if case .items(let items) = request.scope { return Set(items.map(\.path)) }
        return nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch phase {
            case .loading:
                ProgressView().tint(.white)
            case .printing:
                printing
            case .intro:
                if let duel { intro(duel) }
            case .comparing:
                if let duel {
                    if showingRecap || duel.isFinished {
                        TriageRecap(client: client, finished: duel.isFinished, line: duel.recap(),
                                    preamble: duel.preamble(), discarded: duel.discarded,
                                    canUndo: !duel.decisions.isEmpty, busy: busy,
                                    reachable: reachable, pileKeys: pileKeys,
                                    pileTotals: pileTotals, videos: videos, undo: undo,
                                    resume: { showingRecap = false }, rescue: rescue,
                                    close: { dismiss() })
                    } else {
                        comparing(duel)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .background(ShakeCatcher { undo() })
        .sensoryFeedback(.selection, trigger: decisionsMade)
        .task { await start() }
        .onChange(of: undoer.revision) { _, _ in Task { await readPile() } }
        .onDisappear { if touchedPile { undoer.changed() } }
        .sheet(isPresented: $showingReview, onDismiss: regroup) {
            if let library {
                SimilarReview(client: client, library: library, scope: scope,
                              threshold: $threshold)
            }
        }
        .alert(videos ? "Vidéos en double" : "Photos similaires", isPresented: Binding(get: { failure != nil },
                                                         set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: Before the first round

    private var printing: some View {
        VStack(spacing: 18) {
            closeBar
            Spacer()
            Text("Empreintes des photos").font(.title3.bold())
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .tint(.white)
                .padding(.horizontal, 40)
            Text(progress.done.formatted() + " / " + progress.total.formatted())
                .font(.callout.monospacedDigit())
            Text("Keo regarde chaque photo qui a une voisine prise moins d'une minute avant "
               + "ou après, pour savoir lesquelles se ressemblent. Rien ne quitte le téléphone, "
               + "et ce qui est calculé est gardé.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Button("Comparer sans attendre") {
                Task {
                    await SimilarityPass.shared.cancel()
                    await regroupFromStore()
                }
            }
            .frame(minHeight: 44)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
    }

    private func intro(_ duel: SimilarDuel) -> some View {
        let protected = Set(library?.protected.keys ?? [:].keys)
        let bytes = duel.groups.reduce(Int64(0)) {
            $0 + SimilarGroups.freeable($1, protected: protected)
        }
        return VStack(spacing: 0) {
            closeBar
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(request.title).font(.title2.bold())
                    if duel.groups.isEmpty {
                        Text(videos ? "Aucune vidéo en double" : "Aucune photo à comparer")
                            .font(.headline)
                    } else {
                        Text(SimilarGroups.summary(groups: duel.groups.count, bytes: bytes))
                            .font(.headline)
                        Text(breakdown(duel.groups))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }
                    ForEach(notes(duel), id: \.self) { line in
                        Text(line).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Text(videos
                         ? "Deux copies côte à côte, avec leur dossier, leur date et leur durée : tu "
                           + "gardes l'une, l'autre ou les deux. L'étoile va à la copie rangée plutôt "
                           + "qu'à celle d'un dossier de passage comme « Téléchargements » ; rien "
                           + "n'est choisi pour toi, et ce que tu écartes va dans la pile « À supprimer »."
                         : "Deux photos côte à côte : tu gardes l'une, l'autre ou les deux. L'étoile "
                           + "est une suggestion, rien n'est choisi pour toi, et ce que tu écartes va "
                           + "dans la pile « À supprimer ».")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            VStack(spacing: 10) {
                #if DEBUG
                if !videos {
                    Button {
                        showingReview = true
                    } label: {
                        Label("Voir les groupes · seuil " + threshold.formatted(.number.precision(.fractionLength(2))),
                              systemImage: "slider.horizontal.3")
                    }
                    .frame(minHeight: 44)
                }
                #endif
                if duel.groups.isEmpty {
                    Button("Fermer") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color("OnAccent"))
                } else {
                    Button {
                        phase = .comparing
                        prefetch()
                    } label: {
                        Text("Commencer").frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color("OnAccent"))
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
    }

    private var closeBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Fermer")
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    private func breakdown(_ groups: [SimilarGroups.Group]) -> String {
        if videos {
            let extra = groups.reduce(0) { $0 + $1.members.count - 1 }
            return Plural.count(extra, "copie en trop", "copies en trop")
        }
        let similar = groups.filter { $0.kind == .similar }.count
        let twins = groups.filter { $0.kind == .twins }.count
        let copies = groups.filter { $0.kind == .copies }.count
        var parts: [String] = []
        if similar > 0 { parts.append(Plural.count(similar, "groupe de photos similaires", "groupes de photos similaires")) }
        if twins > 0 { parts.append(Plural.count(twins, "même prise en deux fichiers", "mêmes prises en deux fichiers")) }
        if copies > 0 { parts.append(Plural.count(copies, "copie probable", "copies probables")) }
        return parts.joined(separator: " · ")
    }

    private func notes(_ duel: SimilarDuel) -> [String] {
        var lines: [String] = []
        if let preamble = duel.preamble() { lines.append(preamble) }
        if videos {
            lines.append("Même nom et même taille, ce n'est pas une empreinte : c'est presque "
                       + "toujours la même vidéo copiée deux fois, mais Keo ne compare pas le "
                       + "contenu. Touche une vignette pour la lire avant de choisir.")
            return lines
        }
        if progress.waiting > 0 {
            lines.append("Hors de la maison : "
                + Plural.count(progress.waiting, "photo n'a", "photos n'ont")
                + " pas encore d'empreinte, faute de vignette sur le téléphone. "
                + "Leurs ressemblances viendront au retour.")
        }
        if scope == nil {
            lines.append("Depuis la bibliothèque, seules les photos déjà vues ont une empreinte. "
                       + "Pour un dossier entier, lance la comparaison depuis son menu ….")
        }
        return lines
    }

    // MARK: The duel

    private func comparing(_ duel: SimilarDuel) -> some View {
        VStack(spacing: 0) {
            topBar(duel)
            if duel.decisions.isEmpty, let preamble = duel.preamble() {
                Text(preamble)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
            }
            if let round = duel.current {
                let star = suggestion(round)
                Group {
                    if let side = enlarged {
                        enlargedView(round, side: side)
                    } else {
                        HStack(alignment: .center, spacing: 8) {
                            side(.a, round, star: star)
                            side(.b, round, star: star)
                        }
                        .padding(.horizontal, 8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(round.a.id + "|" + round.b.id)
                .task(id: round.a.id + "|" + round.b.id) { await readLengths(round) }
                if let star {
                    Label((star.side == .a ? "A" : "B") + " : " + star.reason, systemImage: "star.fill")
                        .font(.footnote)
                        .foregroundStyle(.yellow)
                        .padding(.top, 6)
                        .accessibilityLabel("Suggestion : " + noun + " " + (star.side == .a ? "A" : "B")
                                            + ", " + star.reason)
                }
                if videos { doubts(round, star: star) }
                bottomBar(duel)
            }
        }
    }

    private func topBar(_ duel: SimilarDuel) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Fermer")
            Spacer()
            VStack(spacing: 2) {
                Text(duel.current?.group.title ?? request.title).font(.headline).lineLimit(1)
                Text(duel.progressLabel())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .accessibilityLabel("Groupe " + duel.progressLabel())
            }
            Spacer()
            Button("Terminer") { showingRecap = true }
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    private func side(_ side: SimilarDuel.Side, _ round: SimilarDuel.Round,
                      star: SimilarDuel.Suggestion?) -> some View {
        let item = side == .a ? round.a : round.b
        let letter = side == .a ? "A" : "B"
        let why = library?.protected[item.path]
        return VStack(spacing: 6) {
            DuelPhoto(item: item, client: client, full: false, reachable: reachable)
                .overlay(alignment: .topLeading) { badge(letter, starred: star?.side == side) }
                .overlay(alignment: .bottomTrailing) {
                    if why != nil {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.pink)
                            .padding(6)
                            .background(.black.opacity(0.5), in: Circle())
                            .padding(6)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { enlarged = side }
            caption(item, protectedBecause: why)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(noun.capitalized + " \(letter), " + spoken(item)
                            + (why.map { ", " + $0 + ", gardée d'office" } ?? "")
                            + (star?.side == side ? ", suggérée" : ""))
        .accessibilityAddTraits([.isImage, .isButton])
        .accessibilityHint(videos ? "Touche pour la lire" : "Touche pour l'agrandir")
        .accessibilityAction { enlarged = side }
    }

    private func badge(_ letter: String, starred: Bool) -> some View {
        HStack(spacing: 3) {
            Text(letter).font(.caption.weight(.heavy))
            if starred { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.55), in: Capsule())
        .padding(6)
    }

    /// The capture date to the second — two shots of a burst share their day — the weight,
    /// and the folder, which is what tells twins apart. Never the modification date. A video
    /// adds its length, and shows two levels of folder: two copies often differ only above.
    private func caption(_ item: Item, protectedBecause why: String?) -> some View {
        VStack(spacing: 2) {
            Text(item.captureDate.map(Self.moment) ?? "Date inconnue")
            if videos {
                Text(item.size.formatted(.byteCount(style: .file)) + " · "
                     + (lengths[item.id].map(Copies.clock) ?? "durée inconnue"))
                    .monospacedDigit()
            } else {
                Text(item.size.formatted(.byteCount(style: .file)))
            }
            if let why { Text(why).lineLimit(1) }
            if videos || why == nil {
                Text(folderLabel(item))
                    .lineLimit(videos ? 2 : 1)
                    .truncationMode(.head)
                    .multilineTextAlignment(.center)
            }
        }
        .font(.caption2)
            .foregroundStyle(Theme.muted)
    }

    private static func moment(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().second())
    }

    private func spoken(_ item: Item) -> String {
        [item.name, item.captureDate.map(Self.moment), item.size.formatted(.byteCount(style: .file)),
         lengths[item.id].map { "durée " + Copies.clock($0) }, videos ? folderLabel(item) : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var noun: String { videos ? "vidéo" : "photo" }

    private func folderLabel(_ item: Item) -> String {
        let folder = SimilarGroups.folder(of: item) as NSString
        guard videos else { return folder.lastPathComponent }
        let parent = (folder.deletingLastPathComponent as NSString).lastPathComponent
        return parent.isEmpty || parent == "/" ? folder.lastPathComponent
            : parent + "/" + folder.lastPathComponent
    }

    /// What « same name, same size » cannot rule out, said where the choice is made.
    private func doubts(_ round: SimilarDuel.Round, star: SimilarDuel.Suggestion?) -> some View {
        let warnings = Copies.doubts(a: round.a, b: round.b,
                                     lengths: (lengths[round.a.id], lengths[round.b.id]),
                                     besideStill: library?.besideStill ?? [])
        return VStack(spacing: 2) {
            if star == nil {
                Label(Copies.undecided(a: round.a, b: round.b), systemImage: "info.circle")
            }
            ForEach(warnings, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle")
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func enlargedView(_ round: SimilarDuel.Round, side: SimilarDuel.Side) -> some View {
        VStack(spacing: 6) {
            HStack {
                Picker(noun.capitalized, selection: Binding(get: { side }, set: { enlarged = $0 })) {
                    Text("A").tag(SimilarDuel.Side.a)
                    Text("B").tag(SimilarDuel.Side.b)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
                Spacer()
                Button { enlarged = nil } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Réduire")
            }
            .padding(.horizontal, 12)
            .foregroundStyle(.white)
            let item = side == .a ? round.a : round.b
            Group {
                if item.kind == .video {
                    DuelVideo(item: item, client: client, reachable: reachable)
                } else {
                    DuelPhoto(item: item, client: client, full: true, reachable: reachable)
                }
            }
                .id(item.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            caption(item, protectedBecause: library?.protected[item.path])
        }
    }

    /// The choices under the photos they keep, « both » between them, and the undo under the
    /// resting thumb as in the sort.
    private func bottomBar(_ duel: SimilarDuel) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                choice("Garder A", glyph: "a.circle", .keepA, duel)
                choice("Les deux", glyph: "checkmark.circle", .keepBoth, duel)
                    .accessibilityLabel("Garder les deux")
                choice("Garder B", glyph: "b.circle", .keepB, duel)
            }
            Button { undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.title3)
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Annuler la dernière décision")
            .disabled(duel.decisions.isEmpty)
        }
        .foregroundStyle(.white)
        .disabled(busy)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func choice(_ title: String, glyph: String, _ choice: SimilarDuel.Choice,
                        _ duel: SimilarDuel) -> some View {
        Button { decide(choice) } label: {
            Label(title, systemImage: glyph)
                .labelStyle(.verticalGlyph)
                .frame(maxWidth: .infinity)
                .background(.white.opacity(choice == .keepBoth ? 0.08 : 0.14),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .disabled(!duel.allows(choice))
        .accessibilityLabel(title)
    }

    private func suggestion(_ round: SimilarDuel.Round) -> SimilarDuel.Suggestion? {
        guard let library else { return nil }
        return SimilarDuel.suggestion(a: round.a, b: round.b, prints: library.prints,
                                      protected: library.protected)
    }

    // MARK: Work

    private func start() async {
        async let home = client.answers()
        do {
            library = try await SimilarLibrary.load()
        } catch {
            failure = "L'index n'a pas pu être lu."
            dismiss()
            return
        }
        reachable = await home
        await readPile()
        if videos {
            trace("duel start title=\(request.title) videoGroups=\(library?.videoCopies.count ?? 0) "
                + "home=\(reachable)")
            regroup()
            phase = .intro
            return
        }
        let photos = library?.photos ?? []
        let wanted: [Item]
        if let scope {
            wanted = SimilarGroups.needingPrints(photos.filter { scope.contains($0.path) })
        } else {
            wanted = SimilarGroups.needingPrints(photos)
        }
        // The library at large is printed from what the phone already holds: downloading
        // up to 12 Go of thumbnails is a folder-by-folder decision, not a side effect.
        await SimilarityPass.shared.start(wanted, client: client, fetch: reachable && scope != nil)
        progress = await SimilarityPass.shared.progress
        trace("duel start title=\(request.title) photos=\(photos.count) wanted=\(wanted.count) "
            + "toPrint=\(progress.total) waiting=\(progress.waiting) home=\(reachable)")
        if progress.running {
            phase = .printing
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                progress = await SimilarityPass.shared.progress
                if !progress.running || phase != .printing { break }
            }
            guard phase == .printing else { return }
        }
        await regroupFromStore()
    }

    /// The prints just computed are in the store, not in the library read at the start.
    private func regroupFromStore() async {
        if let fresh = try? await SimilarLibrary.load() { library = fresh }
        regroup()
        phase = .intro
    }

    private func regroup() {
        #if DEBUG
        SimilarTuning.threshold = threshold
        #endif
        duel = videos ? library?.videoDuel() : library?.duel(threshold: threshold, scope: scope)
        trace("duel groups=\(duel?.groups.count ?? 0) done=\(duel?.alreadyDone ?? 0) threshold=\(threshold)")
    }

    private func readPile() async {
        pileKeys = (try? await IndexStore.shared.discardKeys()) ?? []
        pileTotals = (try? await IndexStore.shared.discardTotals()) ?? (0, 0)
    }

    /// Read from the `moov` by range, never the whole file; at home only, like playback.
    private func readLengths(_ round: SimilarDuel.Round) async {
        guard videos, reachable else { return }
        for item in [round.a, round.b] where lengths[item.id] == nil {
            guard let source = try? await client.videoSource(item.path) else { continue }
            let authenticated = AuthenticatedAsset(source: source)
            if let time = try? await authenticated.asset.load(.duration), time.isNumeric {
                lengths[item.id] = time.seconds
            }
            withExtendedLifetime(authenticated) {}
        }
    }

    private func prefetch() {
        guard let duel, let round = duel.current else { return }
        let items = [round.a, round.b] + duel.upcoming(Self.lookahead)
        let client = client
        Task { await ThumbnailPipeline.shared.prefetch(items, client: client) }
    }

    private func decide(_ choice: SimilarDuel.Choice) {
        guard !busy, let duel, let round = duel.current, let writes = duel.writes(for: choice)
        else { return }
        busy = true
        Task {
            do {
                let written = try await SimilarDuel.write(writes, store: .shared)
                if self.duel?.current == round {
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) {
                        self.duel?.decide(choice, pileAdded: written.pileAdded,
                                          keptAdded: written.keptAdded)
                        enlarged = nil
                    }
                    decisionsMade += 1
                    if !written.pileAdded.isEmpty { touchedPile = true }
                    prefetch()
                }
            } catch {
                trace("duel write FAILED \(error)")
                failure = "Le choix n'a pas pu être enregistré."
            }
            busy = false
        }
    }

    private func undo() {
        guard !busy, let last = duel?.decisions.last else { return }
        busy = true
        Task {
            do {
                try await SimilarDuel.unwrite(last, store: .shared)
                duel?.undo()
                if !last.pileAdded.isEmpty { touchedPile = true }
                showingRecap = false
                enlarged = nil
                await readPile()
            } catch {
                trace("duel undo FAILED \(error)")
                failure = "Le choix n'a pas pu être annulé."
            }
            busy = false
        }
    }

    private func rescue(_ item: Item) {
        guard !busy, let before = duel?.decisions.first(where: { $0.loser == item && !$0.rescued })
        else { return }
        busy = true
        Task {
            do {
                let marked = try await SimilarDuel.writeRescue(before, store: .shared)
                duel?.rescue(item, keptAdded: marked)
                touchedPile = true
                await readPile()
            } catch {
                trace("duel rescue FAILED \(error)")
                failure = videos ? "La vidéo n'a pas pu être repêchée." : "La photo n'a pas pu être repêchée."
            }
            busy = false
        }
    }
}

/// One photo of the duel: the grid thumbnail at once; enlarged, the original once the box
/// sends it — at home only — with the viewer's zoom, to compare the details.
private struct DuelPhoto: View {
    let item: Item
    let client: FreeboxClient
    let full: Bool
    let reachable: Bool

    @State private var image: UIImage?
    @State private var zoomed = false

    var body: some View {
        ZStack {
            if let image {
                if full {
                    ZoomableImage(image: image, zoomed: $zoomed)
                        .ignoresSafeArea(edges: .horizontal)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            if item.kind == .video {
                                Image(systemName: "play.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white)
                                    .padding(14)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                        }
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: item.path + (full ? "|full" : "")) {
            if let thumb = await ThumbnailPipeline.shared.thumbnail(for: item, client: client),
               image == nil {
                image = thumb
            }
            guard full, reachable, let file = try? await client.download(item.path) else { return }
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            if let original = ImageDecoding.downsample(fileAt: file, maxPixel: 2400),
               !Task.isCancelled {
                image = original
            }
        }
    }
}

/// One copy of a video, enlarged: played from the box, with the system's controls — the duel
/// has no bar of its own to fight with. Away from home there is nothing to stream, and the
/// screen says so over the thumbnail.
private struct DuelVideo: View {
    let item: Item
    let client: FreeboxClient
    let reachable: Bool

    @State private var source: AuthenticatedAsset?   // owns the resource loader
    @State private var player: AVPlayer?
    @State private var failure: String?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else if !reachable {
                VStack(spacing: 12) {
                    DuelPhoto(item: item, client: client, full: false, reachable: false)
                    Text("La lecture se fait à la maison, sur le réseau de la Freebox.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
            } else if let failure {
                ContentUnavailableView("Lecture impossible", systemImage: "play.slash",
                                       description: Text(failure))
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: item.path) {
            guard reachable, player == nil else { return }
            do {
                let authenticated = AuthenticatedAsset(source: try await client.videoSource(item.path))
                let player = AVPlayer(playerItem: AVPlayerItem(asset: authenticated.asset))
                source = authenticated
                self.player = player
                player.play()
            } catch {
                failure = error.localizedDescription
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// The groups as the threshold makes them, to judge by eye while it is being tuned: each
/// similar group with the distance between neighbours, then the pairs that just missed. Debug
/// builds only, with `SimilarTuning`.
struct SimilarReview: View {
    let client: FreeboxClient
    let library: SimilarLibrary
    let scope: Set<String>?
    @Binding var threshold: Float

    @Environment(\.dismiss) private var dismiss

    /// How far above the threshold a pair still counts as « just missed ».
    private static let margin: Float = 0.15
    private static let shown = 80

    var body: some View {
        let groups = visibleGroups
        let misses = nearMisses
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Seuil : " + threshold.formatted(.number.precision(.fractionLength(2))))
                            .font(.headline.monospacedDigit())
                        Slider(value: $threshold, in: 0.2 ... 0.9, step: 0.01)
                        Text(Plural.count(groups.count, "groupe de photos similaires", "groupes de photos similaires")
                             + " · " + Plural.count(misses.count, "paire juste au-dessus", "paires juste au-dessus"))
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                        Text("Sous le seuil, deux voisines prises à moins d'une minute d'écart vont "
                           + "dans le même groupe. 0,50 vient d'un seul dossier : regarde si les "
                           + "groupes ressemblent à « la même scène ». Les jumeaux et les copies "
                           + "ne dépendent pas du seuil.")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        if threshold != SimilarGroups.threshold {
                            Button("Revenir à " + SimilarGroups.threshold.formatted(.number.precision(.fractionLength(2)))) {
                                threshold = SimilarGroups.threshold
                            }
                            .font(.footnote)
                        }
                    }
                }
                Section("Groupes") {
                    ForEach(groups.prefix(Self.shown)) { group in
                        strip(group.members, distances: distances(in: group))
                    }
                    if groups.count > Self.shown {
                        Text("… et \(groups.count - Self.shown) autres").foregroundStyle(Theme.muted)
                    }
                }
                Section("Juste au-dessus du seuil") {
                    ForEach(Array(misses.prefix(Self.shown).enumerated()), id: \.offset) { _, link in
                        strip([link.a, link.b], distances: [link.distance ?? 0])
                    }
                }
            }
            .navigationTitle("Groupes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }

    private var scoped: [Item] {
        guard let scope else { return library.photos }
        return library.photos.filter { scope.contains($0.path) }
    }

    private var visibleGroups: [SimilarGroups.Group] {
        SimilarGroups.make(scoped, prints: library.prints, threshold: threshold)
            .filter { $0.kind == .similar }
    }

    private var nearMisses: [SimilarGroups.Link] {
        SimilarGroups.links(scoped, prints: library.prints).filter { link in
            guard let distance = link.distance else { return false }
            return distance >= threshold && distance < threshold + Self.margin
        }
    }

    private func distances(in group: SimilarGroups.Group) -> [Float] {
        zip(group.members, group.members.dropFirst()).map { a, b in
            guard let pa = library.prints[PrintKey(a)], let pb = library.prints[PrintKey(b)] else {
                return .infinity
            }
            return pa.distance(to: pb)
        }
    }

    private func strip(_ members: [Item], distances: [Float]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, item in
                    Thumb(item: item, client: client, selected: nil, lookahead: [])
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    if index < distances.count {
                        Text(distances[index].isFinite
                             ? distances[index].formatted(.number.precision(.fractionLength(2))) : "—")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(distances[index] < threshold ? .primary : .secondary)
                    }
                }
            }
        }
    }
}
