import Foundation
import UserNotifications
import MarketWireCore

/// Local notifications: alerts found by a refresh, and briefings scheduled ahead of time.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    var onOpen: (@MainActor (URL) -> Void)?

    func activate() { UNUserNotificationCenter.current().delegate = self }

    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func isAuthorized() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return s == .authorized || s == .provisional
    }

    func deliver(_ events: [AlertEvent]) async {
        for e in events {
            let c = UNMutableNotificationContent()
            c.title = e.title; c.body = e.body; c.sound = .default
            c.threadIdentifier = e.kind?.rawValue ?? "rules"
            if let u = e.url { c.userInfo = ["link": AppEnvironment.articleURL(u).absoluteString] }
            else if let s = e.symbol { c.userInfo = ["link": AppEnvironment.symbolURL(s).absoluteString] }
            if e.critical && AppEnvironment.isPaidTier { c.interruptionLevel = .timeSensitive }
            // The event ID doubles as the request ID, so the system replaces an exact repeat.
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: e.id, content: c, trigger: nil))
        }
    }

    /// Replaces all pending briefings. iOS delivers these on time even when the app is closed, with whatever
    /// text was current at the last refresh.
    func scheduleBriefings(_ prefs: Preferences, snapshot: DashboardSnapshot, enabled: Bool) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("brief-") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard enabled else { return }
        for slot in BriefingComposer.upcoming(prefs, from: Date()) {
            let c = UNMutableNotificationContent()
            c.title = slot.kind.title
            c.body = BriefingComposer.body(slot.kind, snapshot: snapshot, deliverAt: slot.date)
            c.sound = .default; c.threadIdentifier = "briefings"
            var when = MarketCalendar.eastern.dateComponents([.year, .month, .day, .hour, .minute], from: slot.date)
            when.calendar = MarketCalendar.eastern; when.timeZone = MarketCalendar.timeZone
            let t = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: slot.id, content: c, trigger: t))
        }
    }

    func sendTest() async {
        let c = UNMutableNotificationContent()
        c.title = "MarketWire"; c.body = "Notifications are working on this device."; c.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: c, trigger: nil))
    }

    // Completion-handler forms are used because UIKit expects these callbacks to finish on the main thread.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = (response.notification.request.content.userInfo["link"] as? String).flatMap(URL.init(string:))
        DispatchQueue.main.async {
            if let link { MainActor.assumeIsolated { self.onOpen?(link) } }
            completionHandler()
        }
    }
}
