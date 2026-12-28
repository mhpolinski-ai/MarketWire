import Foundation

/// Number and date formatting. Every signed figure carries an explicit sign so that direction
/// survives tinted widgets and color blindness.
public enum Fmt {
    public static func number(_ v: Double, decimals: Int = 2) -> String {
        guard v.isFinite else { return "--" }
        let s = String(format: "%.\(decimals)f", abs(v))
        let parts = s.split(separator: ".", maxSplits: 1)
        var grouped = ""
        for (i, ch) in parts[0].reversed().enumerated() {
            if i > 0 && i % 3 == 0 { grouped.append(",") }
            grouped.append(ch)
        }
        let isZero = !s.contains { $0 != "0" && $0 != "." }
        let body = String(grouped.reversed()) + (parts.count > 1 ? "." + parts[1] : "")
        return (v < 0 && !isZero ? "-" : "") + body
    }

    static func sign(_ v: Double, decimals: Int) -> String {
        let r = (abs(v) * pow(10, Double(decimals))).rounded()
        return r == 0 ? "" : (v > 0 ? "+" : "-")
    }

    public static func price(_ q: Quote, assetClass: AssetClass = .stock) -> String {
        if assetClass == .yield { return number(q.price, decimals: 2) + "%" }
        return number(q.price, decimals: q.price >= 10_000 && assetClass == .crypto ? 0 : 2)
    }

    public static func percent(_ v: Double) -> String { sign(v, decimals: 2) + number(abs(v), decimals: 2) + "%" }

    /// Points for prices, basis points for yields.
    public static func change(_ q: Quote, assetClass: AssetClass = .stock) -> String {
        if assetClass == .yield {
            let bps = q.change * 100
            return sign(bps, decimals: 0) + number(abs(bps), decimals: 0) + " bps"
        }
        let d = abs(q.change) >= 1000 ? 0 : 2
        return sign(q.change, decimals: d) + number(abs(q.change), decimals: d)
    }

    /// What to show as the headline move: percent, or basis points for a yield.
    public static func move(_ q: Quote, assetClass: AssetClass = .stock) -> String {
        assetClass == .yield ? change(q, assetClass: .yield) : percent(q.changePercent)
    }

    public static func compact(_ v: Double) -> String {
        let a = abs(v)
        let (d, s): (Double, String) = a >= 1e12 ? (1e12, "T") : a >= 1e9 ? (1e9, "B") : a >= 1e6 ? (1e6, "M") : a >= 1e3 ? (1e3, "K") : (1, "")
        return number(v / d, decimals: s.isEmpty ? 0 : 2) + s
    }

    public static func date(_ d: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = MarketCalendar.timeZone
        f.dateFormat = pattern
        return f.string(from: d)
    }

    public static func time(_ d: Date) -> String { date(d, "h:mm a") + " ET" }

    public static func stamp(_ d: Date, now: Date = Date()) -> String {
        let c = MarketCalendar()
        return c.dayKey(d) == c.dayKey(now) ? time(d) : date(d, "MMM d, h:mm a") + " ET"
    }

    public static func age(_ d: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(d))
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86_400))d"
    }
}
