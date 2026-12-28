import Foundation
import UserNotifications

/// Safely wraps `UNUserNotificationCenter` so the app never crashes if run outside a `.app` bundle.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationManager()

    static let timerCategoryID = "saunabar.timer"
    static let restartActionID = "saunabar.action.restart"

    var onRestartRequested: (@MainActor @Sendable (String) async -> Void)?

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func configure() {
        guard isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let restartAction = UNNotificationAction(
            identifier: Self.restartActionID,
            title: "Start Another Hour",
            options: []
        )
        let timerCategory = UNNotificationCategory(
            identifier: Self.timerCategoryID,
            actions: [restartAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([timerCategory])
    }

    func requestAuthorizationIfNeeded() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(
        title: String,
        body: String,
        identifier: String,
        categoryIdentifier: String? = nil,
        userInfo: [AnyHashable: Any] = [:]
    ) {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let categoryIdentifier {
            content.categoryIdentifier = categoryIdentifier
        }
        if !userInfo.isEmpty {
            content.userInfo = userInfo
        }

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.restartActionID,
           let deviceId = response.notification.request.content.userInfo["deviceId"] as? String,
           let handler = onRestartRequested
        {
            Task { @MainActor in
                await handler(deviceId)
                completionHandler()
            }
            return
        }
        completionHandler()
    }
}
