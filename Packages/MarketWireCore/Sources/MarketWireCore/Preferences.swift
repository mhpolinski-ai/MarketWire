import Foundation

public enum ThemeID: String, CaseIterable, Codable, Sendable, Identifiable {
    case terminal, navy, minimal
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .terminal: return "Terminal"
        case .navy: return "Private Bank"
        case .minimal: return "Minimal"
        }
    }
    public var detail: String {
        switch self {
        case .terminal: return "Black and orange"
        case .navy: return "Navy and gold"
        case .minimal: return "Graphite and blue"
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case dark, light, system
    public var id: String { rawValue }
    public var name: String { rawValue.capitalized }
}

public enum IndexMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case liveProxy, officialClose
    public var id: String { rawValue }
    public var name: String { self == .liveProxy ? "Live ETF tracker" : "Official daily close" }
}

public enum BriefingKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case morning, open, midday, close, evening
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .morning: return "Morning Market Brief"
        case .open: return "Opening Bell"
        case .midday: return "Midday Market Update"
        case .close: return "Closing Bell"
        case .evening: return "After-Hours Summary"
        }
    }
    public var defaultTime: ClockTime {
        switch self {
        case .morning: return .init(7, 0)
        case .open: return .init(9, 30)
        case .midday: return .init(12, 0)
        case .close: return .init(16, 0)
        case .evening: return .init(18, 0)
        }
    }
}

/// Wall-clock time in Eastern Time.
public struct ClockTime: Codable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public init(_ h: Int, _ m: Int) { hour = h; minute = m }
    public var minutes: Int { hour * 60 + minute }
}

public struct BriefingSetting: Codable, Hashable, Sendable, Identifiable {
    public var kind: BriefingKind
    public var enabled: Bool
    public var time: ClockTime
    public var id: String { kind.rawValue }
}

public enum AlertKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case breaking, fedDecision, inflation, employment, mergers, earnings, priceMove, marketMove, oilMove, watchlistNews, high52
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .breaking: return "Major breaking news"
        case .fedDecision: return "Fed rate decisions"
        case .inflation: return "CPI and PCE releases"
        case .employment: return "Employment reports"
        case .mergers: return "Major mergers and acquisitions"
        case .earnings: return "Earnings beats and misses"
        case .priceMove: return "Large watchlist price moves"
        case .marketMove: return "Market crashes and rallies"
        case .oilMove: return "Oil price moves"
        case .watchlistNews: return "Watchlist news"
        case .high52: return "52-week highs and lows"
        }
    }
}

public struct PriceRule: Codable, Hashable, Sendable, Identifiable {
    public enum Condition: String, Codable, CaseIterable, Sendable, Identifiable {
        case above, below, percentMove
        public var id: String { rawValue }
        public var name: String {
            switch self {
            case .above: return "Rises to or above"
            case .below: return "Falls to or below"
            case .percentMove: return "Moves by percent"
            }
        }
    }
    public var id: String
    public var symbol: String
    public var condition: Condition
    public var value: Double
    public var enabled: Bool
    public init(id: String = UUID().uuidString, symbol: String, condition: Condition, value: Double, enabled: Bool = true) {
        self.id = id; self.symbol = symbol; self.condition = condition; self.value = value; self.enabled = enabled
    }
    public var summary: String {
        switch condition {
        case .above: return "At or above \(Fmt.number(value))"
        case .below: return "At or below \(Fmt.number(value))"
        case .percentMove: return "Moves \(Fmt.number(value, decimals: 1))% or more in a day"
        }
    }
}

public struct CustomFeed: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var url: String
    public var id: String { url }
    public init(name: String, url: String) { self.name = name; self.url = url }
}

public struct Preferences: Codable, Hashable, Sendable {
    public var theme: ThemeID = .terminal
    public var appearance: AppearanceMode = .dark
    public var indexMode: IndexMode = .liveProxy
    public var refreshSeconds: Int = 60
    public var alerts: Set<AlertKind> = [.breaking, .fedDecision, .inflation, .employment, .mergers, .earnings, .priceMove, .marketMove, .oilMove, .high52]
    public var priceMovePercent = 4.0
    public var marketMovePercent = 1.5
    public var oilMovePercent = 3.0
    public var rules: [PriceRule] = []
    public var briefings: [BriefingSetting] = BriefingKind.allCases.map { .init(kind: $0, enabled: $0 == .morning || $0 == .close, time: $0.defaultTime) }
    public var quietEnabled = true
    public var quietStart = ClockTime(22, 0)
    public var quietEnd = ClockTime(6, 30)
    public var criticalDuringQuiet = false
    public var mutedPublishers: Set<String> = []
    public var customFeeds: [CustomFeed] = []

    public init() {}

    /// Reads each field on its own, so a file from an older or newer version never resets the rest.
    public init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self)
        func r<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decode(T.self, forKey: k) { v = x } }
        r(.theme, &theme); r(.appearance, &appearance); r(.indexMode, &indexMode); r(.refreshSeconds, &refreshSeconds)
        r(.alerts, &alerts); r(.priceMovePercent, &priceMovePercent)
        r(.marketMovePercent, &marketMovePercent); r(.oilMovePercent, &oilMovePercent); r(.rules, &rules); r(.briefings, &briefings)
        r(.quietEnabled, &quietEnabled); r(.quietStart, &quietStart); r(.quietEnd, &quietEnd); r(.criticalDuringQuiet, &criticalDuringQuiet)
        r(.mutedPublishers, &mutedPublishers); r(.customFeeds, &customFeeds)
    }

    public func isQuiet(at d: Date) -> Bool {
        guard quietEnabled, quietStart != quietEnd else { return false }
        let c = MarketCalendar.eastern.dateComponents([.hour, .minute], from: d)
        let m = c.hour! * 60 + c.minute!, a = quietStart.minutes, b = quietEnd.minutes
        return a < b ? (m >= a && m < b) : (m >= a || m < b)
    }
}

/// Settings that belong to one device and are never synchronized.
public struct DeviceSettings: Codable, Hashable, Sendable {
    public var notificationsEnabled = false
    /// Contact address the SEC asks automated clients to send.
    public var secContact = ""
    public var relayURL = ""
    /// When on, the push relay delivers alerts and this device only records them.
    public var relayDelivers = false
    public init() {}
    public init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self)
        notificationsEnabled = (try? c.decode(Bool.self, forKey: .notificationsEnabled)) ?? false
        secContact = (try? c.decode(String.self, forKey: .secContact)) ?? ""
        relayURL = (try? c.decode(String.self, forKey: .relayURL)) ?? ""
        relayDelivers = (try? c.decode(Bool.self, forKey: .relayDelivers)) ?? false
    }
}

public extension Array where Element == WatchItem {
    /// Reorders within one visible section while leaving every other item in place.
    /// `offsets` and `destination` use the same convention as SwiftUI's `onMove`.
    func moving(in visible: [String], from offsets: IndexSet, to destination: Int) -> [WatchItem] {
        var order = visible
        let moved = offsets.map { visible[$0] }
        let insert = destination - offsets.filter { $0 < destination }.count
        order.removeAll { moved.contains($0) }
        order.insert(contentsOf: moved, at: Swift.min(Swift.max(insert, 0), order.count))
        let set = Set(visible), byID = Dictionary(map { ($0.symbol, $0) }) { a, _ in a }
        var next = order.makeIterator()
        return map { set.contains($0.symbol) ? byID[next.next()!]! : $0 }
    }
}
