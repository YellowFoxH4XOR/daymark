import AppKit
import UserNotifications

final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let warningID = "daymark.warning"
    private let finishID = "daymark.finish"

    override init() {
        super.init()
        center.delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func authorize() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [warningID, finishID])
    }

    @MainActor
    func schedule(_ item: Interval, preferences: Preferences, now: Date,
                  onError: @escaping @MainActor (Error) -> Void) {
        cancel()
        guard preferences.notifications, let deadline = item.deadline else { return }
        let phase = item.isBreak ? "Break" : "Focus"
        func add(_ id: String, _ title: String, at date: Date) {
            let delay = date.timeIntervalSince(now)
            guard delay > 0 else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = id == warningID ? "Wrap up when you’re ready." : "Ready for your next interval?"
            if preferences.sound { content.sound = .default }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                if let error { Task { @MainActor in onError(error) } }
            }
        }
        let minutes = preferences.warningMinutes
        if minutes > 0 {
            add(warningID, "\(phase) · \(minutes) min left", at: deadline.addingTimeInterval(-Double(minutes * 60)))
        }
        add(finishID, "\(phase) complete", at: deadline)
    }

    static func play(warning: Bool = false) {
        NSSound(named: NSSound.Name(warning ? "Pop" : "Glass"))?.play()
    }
}
