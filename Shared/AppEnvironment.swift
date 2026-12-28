import Foundation
import MarketWireCore

/// Values the build settings write into Info.plist, plus factories used by the app and the widgets.
enum AppEnvironment {
    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    static let appGroup = info("MWAppGroup")
    static let bundleBase = info("MWBundleBase")
    /// True when the project is built with the paid Apple Developer entitlements.
    static let isPaidTier = info("MWTier") == "Paid"
    static let refreshTaskID = bundleBase + ".refresh"

    /// Container shared by the app and widgets. Falls back to private storage if the App Group is missing,
    /// which Settings reports as a signing problem.
    static let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    static let store = FileStore(directory: (containerURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        .appendingPathComponent("MarketWire", isDirectory: true))

    static var device: DeviceSettings { store.load(DeviceSettings.self, "device") ?? DeviceSettings() }

    static func makeService(_ role: MarketService.Role) -> MarketService {
        MarketService(store: store, keys: KeychainStore(), role: role, secContact: { AppEnvironment.device.secContact })
    }

    // MARK: Links

    static func symbolURL(_ s: String) -> URL {
        var c = URLComponents(); c.scheme = "marketwire"; c.host = "symbol"; c.queryItems = [URLQueryItem(name: "id", value: s)]
        return c.url!
    }
    static func articleURL(_ u: URL) -> URL {
        var c = URLComponents(); c.scheme = "marketwire"; c.host = "article"; c.queryItems = [URLQueryItem(name: "url", value: u.absoluteString)]
        return c.url!
    }
    enum Destination { case symbol(String), article(URL) }
    static func destination(_ u: URL) -> Destination? {
        guard u.scheme == "marketwire", let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first?.value else { return nil }
        if u.host == "symbol" { return .symbol(q) }
        // Only web pages can be opened from a widget or notification link.
        if u.host == "article", let a = URL(string: q), a.scheme == "https" || a.scheme == "http" { return .article(a) }
        return nil
    }
}
