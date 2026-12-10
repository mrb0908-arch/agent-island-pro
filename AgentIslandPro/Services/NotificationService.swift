import AgentIslandKit
import Foundation
import UserNotifications

/// Shows the app's two kinds of local notifications.
final class NotificationService: NSObject, NotificationSink, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let categoryID = "SESSION"
    static let muteActionID = "MUTE_HOUR"
    static let sessionKey = "sessionID"

    /// Called on the main thread when a notification (or its "Show" action) is clicked.
    var onOpenSession: ((String) -> Void)?
    /// Called on the main thread when "Mute for 1 hour" is chosen.
    var onMute: (() -> Void)?

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func activate() {
        center.delegate = self
        let mute = UNNotificationAction(identifier: Self.muteActionID, title: "Mute for 1 hour", options: [])
        let category = UNNotificationCategory(identifier: Self.categoryID, actions: [mute], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    func requestAuthorization(completion: @escaping @MainActor (Bool) -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(granted) } }
        }
    }

    func authorizationStatus(completion: @escaping @MainActor (UNAuthorizationStatus) -> Void) {
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(status) } }
        }
    }

    // MARK: NotificationSink

    func deliver(_ intent: NotificationIntent) {
        let content = UNMutableNotificationContent()
        content.title = intent.title
        content.body = intent.body
        content.sound = .default
        content.threadIdentifier = intent.sessionID
        content.categoryIdentifier = Self.categoryID
        content.userInfo = [Self.sessionKey: intent.sessionID]
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: intent.id, content: content, trigger: nil)
        center.add(request)
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let sessionID = response.notification.request.content.userInfo[Self.sessionKey] as? String
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if action == Self.muteActionID {
                self.onMute?()
            } else if action == UNNotificationDefaultActionIdentifier, let sessionID {
                self.onOpenSession?(sessionID)
            }
        }
        completionHandler()
    }
}
