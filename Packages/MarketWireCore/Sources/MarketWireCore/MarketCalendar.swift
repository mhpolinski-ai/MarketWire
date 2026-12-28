import Foundation

public enum MarketSession: String, Codable, Sendable {
    case preMarket, open, afterHours, closed
    public var label: String {
        switch self {
        case .preMarket: return "PRE-MARKET"
        case .open: return "MARKET OPEN"
        case .afterHours: return "AFTER HOURS"
        case .closed: return "MARKET CLOSED"
        }
    }
    public var shortLabel: String {
        switch self {
        case .preMarket: return "PRE"
        case .open: return "OPEN"
        case .afterHours: return "AFTER"
        case .closed: return "CLOSED"
        }
    }
}

/// NYSE/Nasdaq trading hours, computed from the exchange's published holiday rules in Eastern Time.
///
/// One-off closures (for example a national day of mourning) cannot be computed in advance.
public struct MarketCalendar: Sendable {
    public static let timeZone = TimeZone(identifier: "America/New_York")!
    public static let eastern: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()
    private var cal: Calendar { Self.eastern }
    public init() {}

    public func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// yyyy-MM-dd in Eastern Time.
    public func dayKey(_ date: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public func date(fromKey key: String, hour: Int = 0, minute: Int = 0) -> Date? {
        let p = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))
    }

    // MARK: Holidays

    /// Easter Sunday, using the anonymous Gregorian algorithm.
    static func easter(_ y: Int) -> (month: Int, day: Int) {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return (n / 31, n % 31 + 1)
    }

    private func nth(_ n: Int, weekday: Int, month: Int, year: Int) -> Date {
        let first = date(year, month, 1)
        let shift = (weekday - cal.component(.weekday, from: first) + 7) % 7
        return cal.date(byAdding: .day, value: shift + 7 * (n - 1), to: first)!
    }

    private func observed(_ d: Date, saturdayMovesBack: Bool = true) -> Date? {
        switch cal.component(.weekday, from: d) {
        case 1: return cal.date(byAdding: .day, value: 1, to: d)
        case 7: return saturdayMovesBack ? cal.date(byAdding: .day, value: -1, to: d) : nil
        default: return d
        }
    }

    public func holidays(in year: Int) -> [String: String] {
        var out: [String: String] = [:]
        func add(_ d: Date?, _ name: String) { if let d { out[dayKey(d)] = name } }
        // The exchange does not observe New Year's Day on the prior Friday.
        add(observed(date(year, 1, 1), saturdayMovesBack: false), "New Year's Day")
        add(nth(3, weekday: 2, month: 1, year: year), "Martin Luther King Jr. Day")
        add(nth(3, weekday: 2, month: 2, year: year), "Presidents' Day")
        let e = Self.easter(year)
        add(cal.date(byAdding: .day, value: -2, to: date(year, e.month, e.day)), "Good Friday")
        let june1 = nth(1, weekday: 2, month: 6, year: year)
        add(cal.date(byAdding: .day, value: -7, to: june1), "Memorial Day")
        if year >= 2022 { add(observed(date(year, 6, 19)), "Juneteenth") }
        add(observed(date(year, 7, 4)), "Independence Day")
        add(nth(1, weekday: 2, month: 9, year: year), "Labor Day")
        add(nth(4, weekday: 5, month: 11, year: year), "Thanksgiving Day")
        add(observed(date(year, 12, 25)), "Christmas Day")
        return out
    }

    public func holidayName(on d: Date) -> String? {
        holidays(in: cal.component(.year, from: d))[dayKey(d)]
    }

    public func isWeekend(_ d: Date) -> Bool {
        let w = cal.component(.weekday, from: d); return w == 1 || w == 7
    }

    public func isTradingDay(_ d: Date) -> Bool { !isWeekend(d) && holidayName(on: d) == nil }

    /// 1:00 PM closes: July 3 and December 24 when they are trading days, and the day after Thanksgiving.
    public func isEarlyClose(_ d: Date) -> Bool {
        guard isTradingDay(d) else { return false }
        let c = cal.dateComponents([.year, .month, .day], from: d)
        if c.month == 12 && c.day == 24 { return true }
        if c.month == 7 && c.day == 3 { return true }
        let thanksgiving = nth(4, weekday: 5, month: 11, year: c.year!)
        return dayKey(d) == dayKey(cal.date(byAdding: .day, value: 1, to: thanksgiving)!)
    }

    // MARK: Sessions

    private func at(_ d: Date, _ h: Int, _ m: Int) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: d)! }

    public struct Hours: Sendable { public let preOpen, open, close, postClose: Date }

    public func hours(on d: Date) -> Hours? {
        guard isTradingDay(d) else { return nil }
        let early = isEarlyClose(d)
        return Hours(preOpen: at(d, 4, 0), open: at(d, 9, 30), close: at(d, early ? 13 : 16, 0), postClose: at(d, early ? 17 : 20, 0))
    }

    public func session(at d: Date) -> MarketSession {
        guard let h = hours(on: d) else { return .closed }
        if d < h.preOpen || d >= h.postClose { return .closed }
        if d < h.open { return .preMarket }
        if d < h.close { return .open }
        return .afterHours
    }

    public func nextTradingDay(after d: Date) -> Date {
        var x = cal.startOfDay(for: d)
        repeat { x = cal.date(byAdding: .day, value: 1, to: x)! } while !isTradingDay(x)
        return x
    }

    /// Most recent trading day that has already opened.
    public func lastTradingDay(asOf d: Date) -> Date {
        if let h = hours(on: d), d >= h.open { return cal.startOfDay(for: d) }
        var x = cal.startOfDay(for: d)
        repeat { x = cal.date(byAdding: .day, value: -1, to: x)! } while !isTradingDay(x)
        return x
    }

    /// The next moment the session label changes.
    public func nextTransition(after d: Date) -> Date {
        if let h = hours(on: d) {
            for t in [h.preOpen, h.open, h.close, h.postClose] where t > d { return t }
        }
        return hours(on: nextTradingDay(after: d))!.preOpen
    }

    public struct Status: Sendable, Hashable {
        public let session: MarketSession
        public let detail: String
        public let next: Date
    }

    public func status(at d: Date) -> Status {
        let s = session(at: d), next = nextTransition(after: d)
        let early = isEarlyClose(d)
        let detail: String
        switch s {
        case .open: detail = early ? "Early close 1:00 PM ET" : "Closes 4:00 PM ET"
        case .preMarket: detail = early ? "Opens 9:30 AM ET, early close" : "Opens 9:30 AM ET"
        case .afterHours: detail = "Until \(early ? "5:00" : "8:00") PM ET"
        case .closed:
            let nextOpen: Date = {
                if let h = hours(on: d), d < h.open { return h.open }
                return hours(on: nextTradingDay(after: d))!.open
            }()
            let day = Fmt.date(nextOpen, "EEE MMM d")
            if let holiday = holidayName(on: d) { detail = "\(holiday). Opens \(day)" }
            else if isWeekend(d) { detail = "Weekend. Opens \(day)" }
            else { detail = "Opens \(day), 9:30 AM ET" }
        }
        return Status(session: s, detail: detail, next: next)
    }
}
