import Combine
import Foundation
import UserNotifications

/// Where a tap on a notification arrives. Installed in `KeoApp.init`: a tap that launches
/// the app is delivered as soon as launching ends, and a delegate set any later misses it.
@MainActor
final class NotificationTap: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTap()

    @Published var link: DeepLink?

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["link"] as? String
        Task { @MainActor in
            if let raw, let url = URL(string: raw) { self.link = DeepLink(url) }
        }
        completionHandler()
    }

    /// Shown even with Keo open at 9 h: without a delegate answer, iOS drops it silently.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler:
                                                @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
