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

/// The duel, as a face-off: two prints side by side on the photograph's light, the question
/// « Laquelle on garde ? », a sentence that says what sets them apart, and the answers in
/// words. It only fills the « À supprimer » pile and `kept`; the one way to the NAS stays the
/// pile's own button, in the recap.
///
/// Presented as a `fullScreenCover`, like the sort: no destination is declared here.
struct DuelView: View {
    let client: FreeboxClient
    let request: DuelRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorContrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var undoer: Undoer

    private enum Phase {
        case loading, printing, intro, comparing
    }

    /// What the box tells about one file when asked, at home: its pixel size, and for a video
    /// its length.
    private struct Measured {
        var pixels: Faceoff.Pixels?
        var length: Double?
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
    /// The haptics' triggers: a drop per decision, as in the deck, and a notch at the end.
    @State private var decisionsMade = 0
    @State private var finishes = 0
    @State private var touchedPile = false
    @State private var pileKeys: Set<DiscardKey> = []
    @State private var pileTotals: (count: Int, bytes: Int64) = (0, 0)
    @State private var failure: String?
    @State private var measured: [Item.ID: Measured] = [:]
    /// The left photo's light, kept until the next round has given its own.
    @State private var light: PhotoLight.Light?

    /// The intro's figure: 88 pt as on the front page, never past 112.
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 88
    /// Under the largest sizes the prints keep this much height, and the page scrolls; never
    /// more than 320 pt, or the answers fall two screens down.
    @ScaledMetric(relativeTo: .body) private var tallPrint: CGFloat = 240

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
            LightField(palette: palette, base: PhotoLight.base(.dark), layout: .viewer)
                .ignoresSafeArea()
            switch phase {
            case .loading:
                ProgressView().tint(.white)
            case .printing:
                printing
            case .intro:
                if let duel {
                    if duel.groups.isEmpty { nothingToCompare(duel) } else { intro(duel) }
                }
            case .comparing:
                if let duel {
                    if showingRecap || duel.isFinished {
                        TriageRecap(client: client, finished: duel.isFinished, line: duel.recap(),
                                    preamble: duel.preamble(), discarded: duel.discarded,
                                    canUndo: !duel.decisions.isEmpty, busy: busy,
                                    reachable: reachable, pileKeys: pileKeys,
                                    pileTotals: pileTotals, videos: videos,
                                    words: .init(finished: "Tout est départagé.",
                                                 paused: "Comparaison en pause.",
                                                 resume: "Reprendre"),
                                    undo: undo, resume: { showingRecap = false }, rescue: rescue,
                                    close: { dismiss() })
                    } else if let round = duel.current {
                        comparing(duel, round)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .background(ShakeCatcher { undo() })
        .sensoryFeedback(.impact(flexibility: .solid, intensity: CardDeck.Feel.drop.intensity),
                         trigger: decisionsMade)
        .sensoryFeedback(.success, trigger: finishes)
        .task { await start() }
        .task(id: duel?.current?.a.id) { await readLight() }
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

    /// Always the dark light, like the sort: the face-off is dark in every appearance. Plain
    /// black on the pages around it, and until the left photo has given its own.
    private var palette: PhotoLight.Palette {
        guard phase == .comparing, !showingRecap, duel?.current != nil, let light
        else { return PhotoLight.Palette(top: .zero, middle: .zero, bottom: .zero, card: .zero) }
        return PhotoLight.palette(for: light, .dark, increased: colorContrast == .increased)
    }

    // MARK: Before the first round

    private var printing: some View {
        VStack(spacing: 0) {
            closeBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("EMPREINTES")
                        .font(.footnote.weight(.semibold))
                        .tracking(1)
                        .foregroundStyle(Theme.muted)
                    Text(progress.done.formatted())
                        .font(.system(size: min(figureSize, 112), weight: .black, design: .rounded))
                        .contentTransition(reduceMotion ? .opacity
                                           : .numericText(value: Double(progress.done)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("photos regardées sur " + progress.total.formatted())
                        .font(.system(.title3, design: .rounded, weight: .bold))
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .tint(.white)
                        .padding(.top, 18)
                    Text("Keo regarde chaque photo qui a une voisine prise moins d'une minute avant "
                       + "ou après, pour savoir lesquelles se ressemblent. Rien ne quitte le téléphone, "
                       + "et ce qui est calculé est gardé.")
                        .font(.body)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 18)
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 24)
            }
            capsule("Comparer sans attendre", accent: false) {
                Task {
                    await SimilarityPass.shared.cancel()
                    await regroupFromStore()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
    }

    /// A large figure and what it counts, the sentence of what is to gain, how it goes, then
    /// « Commencer ».
    private func intro(_ duel: SimilarDuel) -> some View {
        let page = Faceoff.overview(groups: duel.groups, bytes: freeable(duel), videos: videos)
        return VStack(spacing: 0) {
            closeBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(request.title.uppercased())
                            .font(.footnote.weight(.semibold))
                            .tracking(1)
                            .foregroundStyle(Theme.muted)
                        Text(page.figure.formatted())
                            .font(.system(size: min(figureSize, 112), weight: .black, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text(page.label)
                            .font(.system(.title2, design: .rounded, weight: .bold))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(request.title + " : " + page.figure.formatted() + " " + page.label)
                    .accessibilityAddTraits(.isHeader)
                    Text(page.lead)
                        .font(.title3)
                        .padding(.top, 16)
                    Text(Faceoff.howItGoes(videos: videos))
                        .font(.body)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 10)
                    ForEach(notes(duel), id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 10)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 16)
            }
            VStack(spacing: 6) {
                capsule("Commencer", accent: true) {
                    phase = .comparing
                    prefetch()
                }
                tuning
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
    }

    /// Nothing to put face to face: a page, as everywhere else in Keo.
    private func nothingToCompare(_ duel: SimilarDuel) -> some View {
        let words = Faceoff.empty(videos: videos, alreadyDone: duel.alreadyDone)
        // The preamble would only say again what the lead already says.
        let hint = notes(duel).filter { $0 != duel.preamble() }.joined(separator: "\n\n")
        return VStack(spacing: 0) {
            closeBar
            EmptyPage(title: words.title, lead: words.lead, hint: hint.isEmpty ? nil : hint) {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Fermer") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color("OnAccent"))
                    tuning
                }
            }
        }
        .foregroundStyle(.white)
    }

    /// The debug-only way to the threshold, out of the way: a release build never shows it.
    @ViewBuilder
    private var tuning: some View {
        #if DEBUG
        if !videos {
            Button("Calibrer le seuil (" + threshold.formatted(.number.precision(.fractionLength(2)))
                   + ", debug)") {
                showingReview = true
            }
            .font(.footnote)
            .foregroundStyle(Theme.muted)
            .frame(minHeight: 44)
        }
        #endif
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
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private func freeable(_ duel: SimilarDuel) -> Int64 {
        let protected = Set(library?.protected.keys ?? [:].keys)
        return duel.groups.reduce(Int64(0)) { $0 + SimilarGroups.freeable($1, protected: protected) }
    }

    private func notes(_ duel: SimilarDuel) -> [String] {
        var lines: [String] = []
        if let preamble = duel.preamble() { lines.append(preamble) }
        if !videos, let waiting = Faceoff.waiting(progress.waiting, home: reachable,
                                                    wholeLibrary: scope == nil) {
            lines.append(waiting)
        }
        return lines
    }

    // MARK: The face-off

    private func comparing(_ duel: SimilarDuel, _ round: SimilarDuel.Round) -> some View {
        let star = suggestion(round)
        let (a, b) = (facts(round.a), facts(round.b))
        let key = round.a.id + "|" + round.b.id
        return VStack(spacing: 0) {
            topBar(duel, round)
            Group {
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 0) {
                            if enlarged == nil { header(duel, round, a, b, star) }
                            pair(duel, round, a, b, star)
                                .frame(height: enlarged == nil ? min(tallPrint, 320) : min(tallPrint * 1.6, 520))
                            captions(a, b)
                            choices(duel, star)
                        }
                    }
                } else {
                    if enlarged == nil { header(duel, round, a, b, star) }
                    pair(duel, round, a, b, star)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    captions(a, b)
                    choices(duel, star)
                }
            }
            .id(key)
            .transition(.opacity)
        }
        .task(id: key) { await measure(round) }
    }

    /// Close, the group and « Terminer » on one line while every word fits whole; otherwise
    /// the two buttons share a line and the group takes the width under them, as in the sort.
    private func topBar(_ duel: SimilarDuel, _ round: SimilarDuel.Round) -> some View {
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
        let heading = VStack(spacing: 2) {
            Text(round.group.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
            Text(duel.progressLabel())
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
                .accessibilityLabel("Groupe " + duel.progressLabel())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        // The bar does not scroll: past AX1 the group's name alone took a third of the screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        return ViewThatFits(in: .horizontal) {
            HStack {
                close
                Spacer()
                heading.fixedSize()
                Spacer()
                finish
            }
            VStack(spacing: 2) {
                HStack {
                    close
                    Spacer()
                    finish
                }
                heading.frame(maxWidth: .infinity).padding(.horizontal, 8)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    /// The day as a memory, the question, the sentence of what differs, the advice, and for
    /// videos what « same name, same size » cannot rule out.
    private func header(_ duel: SimilarDuel, _ round: SimilarDuel.Round, _ a: Faceoff.Facts,
                        _ b: Faceoff.Facts, _ star: SimilarDuel.Suggestion?) -> some View {
        let warnings = videos
            ? Copies.doubts(a: round.a, b: round.b, lengths: (a.length, b.length),
                            besideStill: library?.besideStill ?? [])
            : []
        return VStack(alignment: .leading, spacing: 0) {
            if duel.decisions.isEmpty, let preamble = duel.preamble() {
                Text(preamble)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .padding(.bottom, 6)
            }
            if let day = round.a.captureDate {
                Text(HumanDate.story(day) + (Chapter.hours([day]).map { ", " + $0 } ?? ""))
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(Theme.muted)
            }
            // The question the screen asks, so the buttons read as its answers. Bounded: at
            // the largest sizes it would push the photos off the screen.
            Text("Laquelle on garde ?")
                .font(.system(.largeTitle, design: .rounded, weight: .black))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            Text(Faceoff.sentence(kind: round.group.kind, a: a, b: b))
                .font(.callout)
            if let advice = Faceoff.advice(star, a: a, b: b) {
                Label {
                    Text(advice)
                } icon: {
                    Image(systemName: star == nil ? "info.circle" : "star.fill")
                        .foregroundStyle(star == nil ? AnyShapeStyle(Theme.muted)
                                                     : AnyShapeStyle(Color.white))
                }
                .font(.callout.weight(.semibold))
                .padding(.top, 6)
            }
            ForEach(warnings, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 4)
            }
        }
        .foregroundStyle(.white)
        // At AX3 the sentence alone filled a screen before the first photo: AX2 still reads
        // large, and leaves the photos in reach.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    /// Side by side, or the one touched filling the space with its twin a tap away.
    @ViewBuilder
    private func pair(_ duel: SimilarDuel, _ round: SimilarDuel.Round, _ a: Faceoff.Facts,
                      _ b: Faceoff.Facts, _ star: SimilarDuel.Suggestion?) -> some View {
        if let side = enlarged {
            enlargedView(round, side: side)
        } else {
            HStack(alignment: .center, spacing: 14) {
                print(.a, a, against: b, duel: duel, star: star)
                print(.b, b, against: a, duel: duel, star: star)
            }
            .padding(.horizontal, 16)
        }
    }

    /// One print, heard as one element: what it is, where, when, the star; touching it
    /// enlarges it, and keeping it is an action of its own.
    private func print(_ side: SimilarDuel.Side, _ mine: Faceoff.Facts, against other: Faceoff.Facts,
                       duel: SimilarDuel, star: SimilarDuel.Suggestion?) -> some View {
        let choice: SimilarDuel.Choice = side == .a ? .keepA : .keepB
        let suggested = star?.side == side
        return DuelPhoto(item: mine.item, client: client, full: false, reachable: reachable)
            .overlay(alignment: .topLeading) {
                if suggested {
                    // Fixed, like the circle around it: the advice says it in words at any size.
                    Image(systemName: "star.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color("OnAccent"))
                        .frame(width: 30, height: 30)
                        .background(Color.accentColor, in: Circle())
                        .offset(x: -6, y: -6)
                }
            }
            .rotationEffect(.degrees(reduceMotion ? 0 : side == .a ? -1.5 : 1.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { enlarged = side }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Faceoff.spoken(side, mine, against: other, suggested: suggested))
            .accessibilityAddTraits([.isImage, .isButton])
            .accessibilityHint(videos ? "Touche pour la lire" : "Touche pour l'agrandir")
            .accessibilityAction { enlarged = side }
            .accessibilityActions {
                if duel.allows(choice) {
                    Button("Garder celle-ci") { decide(choice) }
                }
            }
    }

    /// Under each print, what tells it apart; already in the print's own element for VoiceOver.
    private func captions(_ a: Faceoff.Facts, _ b: Faceoff.Facts) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if let side = enlarged {
                caption(side == .a ? a : b, against: side == .a ? b : a)
            } else {
                caption(a, against: b)
                caption(b, against: a)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        // Half a screen wide each: past AX1 a folder's name broke inside its word.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHidden(true)
    }

    private func caption(_ mine: Faceoff.Facts, against other: Faceoff.Facts) -> some View {
        let words = Faceoff.caption(of: mine, against: other)
        return VStack(spacing: 2) {
            Text(words.lead)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.middle)
            Text(words.detail)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func enlargedView(_ round: SimilarDuel.Round, side: SimilarDuel.Side) -> some View {
        VStack(spacing: 6) {
            HStack {
                Picker(videos ? "Vidéo" : "Photo",
                       selection: Binding(get: { side }, set: { enlarged = $0 })) {
                    Text("Gauche").tag(SimilarDuel.Side.a)
                    Text("Droite").tag(SimilarDuel.Side.b)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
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
        }
    }

    /// « Garder celle-ci » under each print — in the accent for the one Keo would keep, or
    /// for both when it has no opinion — then « Garder les deux » and the undo. At the
    /// largest sizes, one answer per line, each saying its side.
    private func choices(_ duel: SimilarDuel, _ star: SimilarDuel.Suggestion?) -> some View {
        let accented: (SimilarDuel.Side) -> Bool = { star == nil || star?.side == $0 }
        let both = Button { decide(.keepBoth) } label: {
            Text("Garder les deux")
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(.white.opacity(CardDeck.capsule), in: Capsule())
        }
        let back = Button { undo() } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .background(.white.opacity(CardDeck.capsule), in: Circle())
        }
        .accessibilityLabel("Annuler la dernière décision")
        .disabled(duel.decisions.isEmpty)
        return VStack(spacing: 10) {
            if typeSize.isAccessibilitySize || enlarged != nil {
                keep(.a, duel, accent: accented(.a), title: "Garder celle de gauche")
                keep(.b, duel, accent: accented(.b), title: "Garder celle de droite")
            } else {
                HStack(spacing: 14) {
                    keep(.a, duel, accent: accented(.a), title: "Garder celle-ci")
                    keep(.b, duel, accent: accented(.b), title: "Garder celle-ci")
                }
            }
            HStack(spacing: 10) {
                both
                back
            }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .disabled(busy)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// A choice that would send a protected photo to the pile is not offered: its place
    /// stays empty, and the advice above says why.
    @ViewBuilder
    private func keep(_ side: SimilarDuel.Side, _ duel: SimilarDuel, accent: Bool,
                      title: String) -> some View {
        let choice: SimilarDuel.Choice = side == .a ? .keepA : .keepB
        if duel.allows(choice) {
            Button { decide(choice) } label: {
                Text(title)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(accent ? Color("OnAccent") : .white)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(accent ? AnyShapeStyle(Color.accentColor)
                                       : AnyShapeStyle(.white.opacity(CardDeck.capsule)),
                                in: Capsule())
            }
            .accessibilityLabel("Garder " + Faceoff.side(side) + ", mettre "
                                + Faceoff.side(side == .a ? .b : .a) + " de côté")
        } else {
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 50)
                .accessibilityHidden(true)
        }
    }

    private func capsule(_ title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(accent ? Color("OnAccent") : .white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(accent ? AnyShapeStyle(Color.accentColor)
                                   : AnyShapeStyle(.white.opacity(CardDeck.capsule)),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func facts(_ item: Item) -> Faceoff.Facts {
        Faceoff.Facts(item, pixels: measured[item.id]?.pixels, length: measured[item.id]?.length,
                      protected: library?.protected[item.path])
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

    private func readLight() async {
        guard let item = duel?.current?.a,
              let read = await PhotoLight.read(item, client: client), !Task.isCancelled else { return }
        light = read
    }

    /// At home only: a photo's pixel size from the head of its file, the way the info panel
    /// reads it; a video's length and size from its `moov`, by range, never the whole file.
    private func measure(_ round: SimilarDuel.Round) async {
        guard reachable else { return }
        for item in [round.a, round.b] where measured[item.id] == nil {
            if item.kind == .video {
                guard let source = try? await client.videoSource(item.path) else { continue }
                let authenticated = AuthenticatedAsset(source: source)
                var found = Measured()
                if let time = try? await authenticated.asset.load(.duration), time.isNumeric {
                    found.length = time.seconds
                }
                if let track = try? await authenticated.asset.loadTracks(withMediaType: .video).first,
                   let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) {
                    let shown = size.applying(turn)
                    found.pixels = Faceoff.Pixels(width: Int(abs(shown.width)),
                                                  height: Int(abs(shown.height)))
                }
                withExtendedLifetime(authenticated) {}
                measured[item.id] = found
            } else {
                guard let head = try? await client.bytes(item.path, prefix: PhotoDetails.prefixBytes),
                      let details = PhotoDetails.read(prefix: head),
                      let width = details.pixelWidth, let height = details.pixelHeight else { continue }
                measured[item.id] = Measured(pixels: Faceoff.Pixels(width: width, height: height))
            }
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
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        self.duel?.decide(choice, pileAdded: written.pileAdded,
                                          keptAdded: written.keptAdded)
                        enlarged = nil
                    }
                    decisionsMade += 1
                    if self.duel?.isFinished == true { finishes += 1 }
                    if !written.pileAdded.isEmpty { touchedPile = true }
                    prefetch()
                }
                // The recap offers back only what is in the pile: it must know what just went in.
                await readPile()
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

/// One photo of the duel: the grid thumbnail at once, as a print with its white margin;
/// enlarged, the original once the box sends it — at home only — with the viewer's zoom, to
/// compare the details.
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
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .overlay {
                            if item.kind == .video {
                                Image(systemName: "play.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white)
                                    .padding(14)
                                    .background(.black.opacity(Theme.Scrim.chip), in: Circle())
                            }
                        }
                        .modifier(Print())
                }
            } else if full {
                ProgressView().tint(.white)
            } else {
                Color(white: 0.16)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .modifier(Print())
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
