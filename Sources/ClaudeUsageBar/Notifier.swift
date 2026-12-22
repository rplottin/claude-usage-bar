import UserNotifications

/// Shows alerts as macOS notifications.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Failure: Error { case notAllowed }

    static let shared = Notifier()

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// macOS asks the user the first time only; after that this reports their earlier answer.
    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func send(_ alert: Alert) async throws {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { throw Failure.notAllowed }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
    }

    /// Without this, macOS hides the banner while the panel is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
