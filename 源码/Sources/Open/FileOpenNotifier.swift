import AppKit
import Foundation
import UserNotifications

/// 系统通知。方案 A：UNUserNotificationCenter；方案 B：NSUserNotification（旧系统）。
final class FileOpenNotifier: NSObject, UNUserNotificationCenterDelegate {
    static var onAction: ((String?) -> Void)?
    static let legacy = FileOpenNotifier()

    static func post(title: String, body: String, userInfo: [String: Any] = [:]) {
        let center = UNUserNotificationCenter.current()
        center.delegate = legacy
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                legacyPost(title: title, body: body, userInfo: userInfo)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.userInfo = userInfo
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request) { error in
                if let error {
                    AppLog.warn("notification failed: \(error.localizedDescription)")
                    legacyPost(title: title, body: body, userInfo: userInfo)
                }
            }
        }
    }

    static func legacyPost(title: String, body: String, userInfo: [String: Any]) {
        let notification = NSUserNotification()
        notification.title = title
        notification.informativeText = body
        notification.userInfo = userInfo
        notification.soundName = NSUserNotificationDefaultSoundName
        NSUserNotificationCenter.default.deliver(notification)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let path = response.notification.request.content.userInfo["path"] as? String
        FileOpenNotifier.onAction?(path)
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
