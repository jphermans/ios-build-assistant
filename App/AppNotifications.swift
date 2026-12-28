import Foundation
import UserNotifications

/// Optional macOS notifications for finished builds and automations. Uses
/// UserNotifications (no third-party dependency); silently does nothing in
/// command-line/test processes where there is no app bundle.
enum AppNotifications {
    static let enabledKey = "ui.notifications.enabled.v1"

    static var isEnabled: Bool {
        SettingsDatabase.bool(forKey: enabledKey, default: true)
    }

    static func notify(title: String, body: String, identifier: String = UUID().uuidString) {
        guard isEnabled, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let deliver = {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil), withCompletionHandler: nil)
            }
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                deliver()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { deliver() }
                }
            default:
                break
            }
        }
    }
}
