import SwiftUI
import WidgetKit

/// The photos of today's date in years gone by.
///
/// `StaticConfiguration`: a day is not something to choose, it is today. This is the only
/// content in the whole widget that is different tomorrow, which is what makes it worth a
/// place on the Home Screen at all.
struct OnThisDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeoOnThisDay", provider: MemoryProvider()) { entry in
            OnThisDayView(entry: entry)
        }
        .configurationDisplayName("Ce jour-là")
        .description("Les photos prises à cette date, les années passées.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Timeline

struct MemoryEntry: TimelineEntry, Sendable {
    let date: Date
    /// The day the app rendered these for — not `date`, which walks forward through the
    /// timeline and crosses midnight before the entries are replaced. Taking the link and the
    /// « il y a N ans » from `date` made the last tiles of the night point at tomorrow.
    let day: Date
    let shots: [Shot]
    /// « 25 octobre », already localised by the app.
    let label: String
    /// What the day really holds, which can exceed the twelve that were rendered.
    let total: Int
    let size: CGSize
    let message: String?

    struct Shot: Identifiable, Sendable {
        var id: URL { file }
        let file: URL
        let year: Int
        /// « Noël · 10 photos », or empty when nothing true can be said.
        let note: String
    }
}

struct MemoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> MemoryEntry {
        blank(context.displaySize, nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (MemoryEntry) -> Void) {
        completion(entries(in: context)[0])
    }

    /// The timeline stops at midnight, because at midnight the answer changes. Everything
    /// else here is for today and only today.
    func getTimeline(in context: Context, completion: @escaping (Timeline<MemoryEntry>) -> Void) {
        let midnight = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
        completion(Timeline(entries: entries(in: context), policy: .after(midnight)))
    }

    private func blank(_ size: CGSize, _ message: String?) -> MemoryEntry {
        MemoryEntry(date: Date(), day: Date(), shots: [], label: "", total: 0,
                    size: size, message: message)
    }

    private func entries(in context: Context) -> [MemoryEntry] {
        let size = context.displaySize
        guard let manifest = WidgetStore.manifest(),
              let directory = WidgetManifest.directory else {
            return [blank(size, "Ouvre Keo pour remplir le widget")]
        }
        // The app renders the memories for the day it last ran. Past midnight they are
        // yesterday's, and showing them under yesterday's label would be a small lie told
        // every morning.
        guard Calendar.current.isDateInToday(manifest.stamped) else {
            return [blank(size, "Ouvre Keo pour les photos d'aujourd'hui")]
        }
        guard let memory = manifest.onThisDay else {
            // Most days of a modest library hold nothing, and that is a fact rather than a
            // failure — so it is said plainly rather than dressed as an error. No date in the
            // sentence: the manifest only carries a label when it carries photos, and
            // formatting one here is the app's job, not the extension's.
            return [blank(size, "Rien ce jour-là dans les années passées")]
        }

        let home = directory.appendingPathComponent(WidgetManifest.dayKey, isDirectory: true)
        let shots = zip(memory.images, memory.years).enumerated()
            .filter { !$0.element.0.isEmpty && !$0.element.0.contains("/") && !$0.element.0.contains("..") }
            .map { index, pair in
                MemoryEntry.Shot(file: home.appendingPathComponent(pair.0), year: pair.1,
                                 note: index < memory.notes.count ? memory.notes[index] : "")
            }
        guard !shots.isEmpty else {
            return [blank(size, "Ouvre Keo pour remplir le widget")]
        }

        let start = Date()
        return (0..<WidgetStore.steps).map { step in
            let offset = (step * 4) % shots.count
            return MemoryEntry(date: start.addingTimeInterval(TimeInterval(step) * WidgetStore.stride),
                               day: manifest.stamped,
                               shots: Array(shots[offset...] + shots[..<offset]),
                               label: memory.label, total: memory.total,
                               size: size, message: nil)
        }
    }
}

// MARK: - Rendering

/// One memory, the way Home tells it: the photo, and under it, on paper rather than over the
/// picture, the year in big, how long ago, and what that year was. The year used to sit in a
/// chip on each cell; a chip says which, a page says what.
struct OnThisDayView: View {
    let entry: MemoryEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var ground: Color {
        Color(hex: dark ? WidgetManifest.Panel.ground.dark : WidgetManifest.Panel.ground.light)
    }
    private var muted: Color {
        Color(hex: dark ? WidgetManifest.Panel.muted.dark : WidgetManifest.Panel.muted.light)
    }
    private var ink: Color { dark ? .white : Color(hex: "1C1C1E") }

    var body: some View {
        content
            .containerBackground(entry.shots.isEmpty ? Color.black : ground, for: .widget)
            .widgetURL(entry.shots.isEmpty ? nil : WidgetManifest.link(day: entry.day))
    }

    @ViewBuilder
    private var content: some View {
        if let shot = entry.shots.first {
            page(shot)
                // The panel's type grows with the reader's setting up to where the year and
                // its line still fit beside or under the photo; past it the widget would cut.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(shot))
        } else {
            VStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
                Text(entry.message ?? "Ouvre Keo pour remplir le widget")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    /// Medium puts the panel beside the photo, small and large under it: a medium widget is
    /// too short for both a photo worth seeing and two lines of type.
    @ViewBuilder
    private func page(_ shot: MemoryEntry.Shot) -> some View {
        switch family {
        case .systemMedium:
            let side = entry.size.width * 0.46
            HStack(spacing: 0) {
                Photo(file: shot.file, side: max(side, entry.size.height))
                    .frame(width: side)
                panel(shot, compact: false)
            }
        default:
            let compact = family == .systemSmall
            let height = entry.size.height * (compact ? 0.56 : 0.64)
            VStack(spacing: 0) {
                Photo(file: shot.file, side: max(entry.size.width, height))
                    .frame(height: height)
                panel(shot, compact: compact)
            }
        }
    }

    private func panel(_ shot: MemoryEntry.Shot, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 2) {
            Text(String(shot.year))
                .font(.system(size: compact ? 26 : 34, weight: .black, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            // The short form rather than an ellipsis when the full one does not fit: a small
            // widget at a large text size has room for one line under the year.
            ViewThatFits(in: .vertical) {
                agoLine(shot, toTheDay: true, compact: compact).lineLimit(2)
                agoLine(shot, toTheDay: false, compact: compact).lineLimit(1)
            }
            // Small has room for the year and how long ago; the folder and the count would
            // be cut to an ellipsis, which says less than leaving them out.
            if !compact, !shot.note.isEmpty {
                Text(shot.note)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .lineLimit(family == .systemLarge ? 1 : 2)
                    .padding(.top, 1)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 8 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: family == .systemMedium ? .leading : .topLeading)
        .background(ground)
    }

    private func agoLine(_ shot: MemoryEntry.Shot, toTheDay: Bool, compact: Bool) -> some View {
        Text(WidgetManifest.ago(shot.year, now: entry.day, toTheDay: toTheDay))
            .font(.system(compact ? .caption : .subheadline, design: .rounded).weight(.heavy))
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The year once, then the rest: VoiceOver would otherwise read « deux mille vingt-trois »
    /// and the photo as two stops for one memory.
    private func spoken(_ shot: MemoryEntry.Shot) -> String {
        let ago = WidgetManifest.ago(shot.year, now: entry.day).lowercased()
        return ["Ce jour-là en \(shot.year), \(ago)", shot.note.isEmpty ? nil : shot.note]
            .compactMap { $0 }.joined(separator: ". ")
    }
}

private extension Color {
    /// « FBF9F5 », the form `WidgetManifest.Panel` keeps its values in so the check can read them.
    init(hex: String) {
        let value = UInt32(hex, radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
