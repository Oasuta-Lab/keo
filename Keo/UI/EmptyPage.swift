import SwiftUI

/// What a screen with nothing on it says: a page, not an alert.
///
/// The system's `ContentUnavailableView` put a grey symbol, a bold title and a grey sentence
/// in the middle of a blank screen, the same on every app on the phone. Keo's empty screens
/// already had their own sentences; this gives them the page those sentences deserve: a large
/// title in the rounded face of Home, what the screen is for, then what to do.
///
/// Inside a scroll view so the largest text sizes scroll rather than clip, and one element per
/// line for VoiceOver with the title read first, as a header.
struct EmptyPage<Actions: View>: View {
    let title: String
    /// What the screen is for, in ordinary ink.
    var lead: String?
    /// How it fills up, or the error's own words, in the quiet grey.
    var hint: String?
    /// Dashed cells that stand where the photos will come, for the screens that collect them.
    var awaiting = 0
    /// Off where the page already sits in something that scrolls (a list row) or floats
    /// (the map's card): a scroll view there has no height of its own to offer.
    var scrolls = true
    @ViewBuilder var actions: () -> Actions

    /// 38 pt at the default size, never more than 56: the title is already the largest thing
    /// on the page, and at AX3 an unbounded one left two words per line.
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 38

    var body: some View {
        if scrolls {
            ScrollView { page }
                .scrollBounceBehavior(.basedOnSize)
        } else {
            page
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: min(titleSize, 56), weight: .black, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            if let lead {
                Text(lead)
                    .font(.title3)
                    .padding(.top, 14)
            }
            if let hint {
                Text(hint)
                    .font(.body)
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 10)
            }
            if awaiting > 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                          spacing: 8) {
                    ForEach(0..<awaiting, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.muted.opacity(0.6),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
                .padding(.top, 28)
                .accessibilityHidden(true)
            }
            actions()
                .padding(.top, 22)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, scrolls ? 48 : 24)
        .padding(.bottom, scrolls ? 32 : 24)
    }
}

extension EmptyPage where Actions == EmptyView {
    init(title: String, lead: String? = nil, hint: String? = nil, awaiting: Int = 0,
         scrolls: Bool = true) {
        self.init(title: title, lead: lead, hint: hint, awaiting: awaiting,
                  scrolls: scrolls) { EmptyView() }
    }
}
