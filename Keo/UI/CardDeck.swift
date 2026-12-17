import CoreGraphics

/// The sort as a deck of prints: the photo on top is a card the thumb throws to one side, and
/// the next ones lie under it. What the hand does, and what it means, is decided here, away
/// from SwiftUI, so the thresholds, the way back and the haptics can be checked.
///
/// Left is « Mettre de côté », right is « Garder »: the heavier gesture on the left, as
/// everywhere in Keo. The meaning does not change with the deck; only the way it is said.
enum CardDeck {
    enum Side: Equatable, Sendable {
        case aside
        case keep
    }

    /// Keo's three haptics, and nothing else: one at each step the hand takes. None for an
    /// undo, none while the card merely follows the finger — a series of 247 photos would
    /// otherwise buzz all the way.
    enum Feel: Equatable, Sendable {
        /// The thumb takes the card.
        case grip
        /// The card has gone far enough that letting go decides.
        case edge
        /// The card lands on its side of the table: the decision is written.
        case drop

        /// Light to firm, in the order the hand meets them, and never the full strength of
        /// the motor: the sort is a quiet thing.
        var intensity: Double {
            switch self {
            case .grip: 0.35
            case .edge: 0.6
            case .drop: 0.8
            }
        }
    }

    /// How far the card must go to decide: a third of a narrow phone, so a drag that only
    /// hesitates never does.
    static let threshold: CGFloat = 110
    /// Once armed, the card stays armed a little inside the line, so a thumb resting on it
    /// does not tick twice.
    static let slack: CGFloat = 14
    /// A flick decides before the line: where the card would end up with the finger's
    /// momentum, provided the thumb moved it deliberately first.
    static let flick: CGFloat = 2 * threshold
    static let nudge: CGFloat = 40
    /// How much the card leans for each point it travels, and at most.
    static let leanPerPoint = 1.0 / 25
    static let maximumLean = 12.0
    /// Cards visible at once: the one on top and two under it.
    static let visible = 3
    /// The white of the two capsules and of the undo's circle, over the screen's light.
    static let capsule = 0.14

    static func side(of dx: CGFloat) -> Side? {
        dx < 0 ? .aside : dx > 0 ? .keep : nil
    }

    /// The side a release would decide for, given the side it was armed for a moment ago.
    /// A drag more upright than level never arms: that is not a decision.
    static func armed(_ translation: CGSize, was: Side?) -> Side? {
        let dx = translation.width
        guard let side = side(of: dx), abs(dx) >= abs(translation.height) else { return nil }
        let needed = was == side ? threshold - slack : threshold
        return abs(dx) >= needed ? side : nil
    }

    /// The haptic when the armed side changes: only on arming, never on letting go of it.
    static func feel(from old: Side?, to new: Side?) -> Feel? {
        guard let new, new != old else { return nil }
        return .edge
    }

    /// How strongly the stamp says the word, from nothing at rest to fully at the line.
    static func lean(_ translation: CGSize) -> Double {
        Double(max(-1, min(1, translation.width / threshold)))
    }

    /// The card's tilt while it follows the finger. Flat under Reduce Motion.
    static func tilt(_ translation: CGSize, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        return max(-maximumLean, min(maximumLean, Double(translation.width) * leanPerPoint))
    }

    enum Release: Equatable, Sendable {
        /// Back onto the deck: nothing decided.
        case settle
        case send(Side)
    }

    /// Letting go. Armed, the card goes unless the finger was flinging it back towards the
    /// middle: pulling back is how a decision is taken back before it is made. Not armed, only
    /// a deliberate flick sends it.
    static func release(translation: CGSize, predicted: CGSize, armed: Side?) -> Release {
        let dx = translation.width, ahead = predicted.width
        if let armed {
            return side(of: ahead) == armed && abs(ahead) >= threshold - slack ? .send(armed) : .settle
        }
        guard let side = side(of: dx), abs(dx) >= nudge, abs(dx) >= abs(translation.height),
              side == self.side(of: ahead), abs(ahead) >= flick
        else { return .settle }
        return .send(side)
    }

    enum Motion: Equatable, Sendable {
        /// The card travels to (or from) this offset.
        case fly(CGSize)
        /// Reduce Motion: the deck fades from one card to the next, nothing travels.
        case fade
    }

    /// Where a sent card leaves the screen: well past the edge on its side, carrying on the
    /// way the thumb was going up or down, but never off the top or bottom first.
    static func departure(_ side: Side, from translation: CGSize, width: CGFloat,
                          reduceMotion: Bool) -> Motion {
        guard !reduceMotion else { return .fade }
        let far = max(width, 320) * 1.4
        let rise = max(-far / 3, min(far / 3, translation.height * 1.5))
        return .fly(CGSize(width: side == .keep ? far : -far, height: rise))
    }

    /// An undone card comes back from the side it left by, onto the top of the deck.
    static func arrival(_ side: Side, width: CGFloat, reduceMotion: Bool) -> Motion {
        departure(side, from: .zero, width: width, reduceMotion: reduceMotion)
    }

    /// Where a card lies in the deck: the top one straight, so the photo reads level; those
    /// under it a little lower and smaller, each turned its own way, alternating along the
    /// series so two neighbours never lie the same way. Order is the card's place in the
    /// series, so a card keeps its turn as it rises, and straightens only on reaching the top.
    struct Pose: Equatable, Sendable {
        let y: CGFloat
        let scale: CGFloat
        let degrees: Double
    }

    static func pose(depth: Int, order: Int) -> Pose {
        guard depth > 0 else { return Pose(y: 0, scale: 1, degrees: 0) }
        let turn = order.isMultiple(of: 2) ? 1.0 : -1.0
        return Pose(y: CGFloat(depth) * 14, scale: 1 - CGFloat(depth) * 0.04,
                    degrees: turn * (2 + 1.5 * Double(depth)))
    }
}
