import Foundation
import MarketWireCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Talks to the optional Cloudflare Worker in `Backend/`, which watches the market while every device sleeps.
enum PushRelay {
    static let secretAccount = "relay-secret"
    private struct Body: Encodable {
        struct Rule: Encodable { let id, symbol, condition: String; let value: Double }
        struct Brief: Encodable { let kind, title: String; let minutes: Int }
        let watchlist: [String]; let alerts: [String]; let priceMove, marketMove, oilMove: Double
        let rules: [Rule]; let briefings: [Brief]; let quiet: [Int]?; let criticalDuringQuiet: Bool
        let deviceToken: String?; let platform: String; let topic: String
    }

    static func upload(_ lib: Library, device: DeviceSettings, token: String?) async throws {
        guard let base = URL(string: device.relayURL.trimmingCharacters(in: .whitespaces)), base.scheme == "https" else { throw DataError.unavailable("Enter the relay's https address.") }
        guard let secret = KeychainStore().value(secretAccount) else { throw DataError.unavailable("Enter the relay secret.") }
        let p = lib.preferences.value
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "macos"
        #endif
        let body = Body(watchlist: lib.watchlist.value.map(\.symbol), alerts: p.alerts.map(\.rawValue).sorted(), priceMove: p.priceMovePercent, marketMove: p.marketMovePercent, oilMove: p.oilMovePercent,
                        rules: p.rules.filter(\.enabled).map { .init(id: $0.id, symbol: $0.symbol, condition: $0.condition.rawValue, value: $0.value) },
                        briefings: p.briefings.filter(\.enabled).map { .init(kind: $0.kind.rawValue, title: $0.kind.title, minutes: $0.time.minutes) },
                        quiet: p.quietEnabled ? [p.quietStart.minutes, p.quietEnd.minutes] : nil, criticalDuringQuiet: p.criticalDuringQuiet,
                        deviceToken: token, platform: platform, topic: AppEnvironment.bundleBase)
        var r = URLRequest(url: base.appendingPathComponent("config"))
        r.httpMethod = "PUT"
        r.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        let (_, resp) = try await URLSession.shared.data(for: r)
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return
        case 401: throw DataError.unavailable("The relay did not accept the secret.")
        case let c: throw DataError.unavailable("The relay returned error \(c).")
        }
    }

    /// Remote notifications need the paid membership entitlement.
    @MainActor static func registerForAPNs() {
        guard AppEnvironment.isPaidTier else { return }
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #else
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }
}

extension Notification.Name { static let apnsToken = Notification.Name("MarketWire.apnsToken") }

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ a: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken t: Data) {
        NotificationCenter.default.post(name: .apnsToken, object: t.map { String(format: "%02x", $0) }.joined())
    }
}
#else
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ a: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken t: Data) {
        NotificationCenter.default.post(name: .apnsToken, object: t.map { String(format: "%02x", $0) }.joined())
    }
    /// Closing the window leaves the menu bar item and alerts running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
#endif
