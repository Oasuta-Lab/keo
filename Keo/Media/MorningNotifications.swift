import Foundation
import UserNotifications

/// Hands `MorningPlan` to the system. Everything that decides lives there; this only asks,
/// clears and adds.
///
/// Local and planned ahead: nothing leaves the phone, and nothing touches the NAS — the
/// counts come from the index.
enum MorningNotifications {
    /// `nil` until the owner has answered the invitation once; then their answer, which
    /// the system authorisation can still overrule from Settings.
    private static let choiceKey = "morningReminders"

    enum Outcome: Sendable { case on, refused, blockedInSettings }

    static var choice: Bool? {
        UserDefaults.standard.object(forKey: choiceKey) as? Bool
    }

    /// What the card shows: `nil` for the invitation, otherwise whether mornings ring. Off
    /// as well when the owner said yes and Settings has since said no.
    static func state() async -> Bool? {
        guard let choice else { return nil }
        return choice ? await isAuthorized() : false
    }

    /// The system prompt, only from a tap: asked on first launch, the question comes before
    /// anyone knows what « Ce jour-là » is.
    static func enable() async -> Outcome {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .denied:
            // Recorded as wanted: once Settings lets it through, the next opening plans
            // without asking again.
            UserDefaults.standard.set(true, forKey: choiceKey)
            return .blockedInSettings
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            UserDefaults.standard.set(granted, forKey: choiceKey)
            guard granted else { return .refused }
        default:
            UserDefaults.standard.set(true, forKey: choiceKey)
        }
        await replan()
        return .on
    }

    static func disable() async {
        UserDefaults.standard.set(false, forKey: choiceKey)
        await clear()
    }

    /// Clears what was planned and plans again from the index as it is now. Called on every
    /// opening and after every indexing pass, so the text follows what the index learned.
    static func replan(now: Date = Date()) async {
        await clear()
        guard choice == true, await isAuthorized() else { return }

        let center = UNUserNotificationCenter.current()
        var planned = 0
        for morning in MorningPlan.mornings(from: now) {
            let years = (try? await IndexStore.shared
                .memoryYears(on: MonthDay(morning), before: morning)) ?? []
            let folders = (try? await IndexStore.shared
                .memoryFolders(on: MonthDay(morning), before: morning)) ?? []
            guard let reminder = MorningPlan.reminder(on: morning, years: years,
                                                      folders: folders) else { continue }
            // Read again before each add: a « Ne plus me rappeler » tapped while this ran
            // must not be undone by the rest of the loop.
            guard choice == true else { return }

            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.threadIdentifier = "ce-jour-la"
            content.userInfo = ["link": reminder.link.absoluteString]
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fire, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id,
                                                           content: content, trigger: trigger))
                planned += 1
            } catch {
                trace("morning add failed \(reminder.id): \(error)")
            }
            // And after: `disable()` may have cleared between the check and the add, and
            // its snapshot of pending requests did not hold this one yet.
            guard choice == true else {
                center.removePendingNotificationRequests(withIdentifiers: [reminder.id])
                return
            }
        }
        trace("morning planned=\(planned)")
    }

    private static func clear() async {
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(MorningPlan.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
    }

    private static func isAuthorized() async -> Bool {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }
}
