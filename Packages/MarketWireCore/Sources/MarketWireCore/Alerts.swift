import Foundation

public struct AlertEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: AlertKind?
    public var title: String
    public var body: String
    public var symbol: String?
    public var url: URL?
    public var critical: Bool
    public var date: Date
}

/// What has already been announced. Persisted so restarts never repeat an alert.
public struct AlertLedger: Codable, Sendable, Equatable {
    public var fired: [String: Date] = [:]
    public var titles: [String: Date] = [:]
    public var indicatorPeriods: [String: String] = [:]
    public init() {}
    mutating func prune(_ now: Date) {
        fired = fired.filter { now.timeIntervalSince($0.value) < 14 * 86_400 }
        titles = titles.filter { now.timeIntervalSince($0.value) < 36 * 3600 }
    }
}

public struct AlertInput: Sendable {
    public var quotes: [String: Quote] = [:]      // Watchlist and overview, by symbol
    public var names: [String: String] = [:]
    public var watchlist: Set<String> = []
    public var articles: [Article] = []
    public var earnings: [EarningsItem] = []
    public var indicators: [IndicatorReading] = []
    public var metrics: [String: KeyMetrics] = [:]
    public init() {}
}

public enum AlertEngine {
    public static let maxPerPass = 5
    static let inflation: Set<String> = ["CPIAUCSL", "PCEPI"]
    static let employment: Set<String> = ["PAYEMS"]

    /// Decides what to announce now. The caller persists the returned ledger.
    public static func evaluate(_ x: AlertInput, prefs: Preferences, ledger: AlertLedger, now: Date = Date()) -> (events: [AlertEvent], ledger: AlertLedger) {
        var L = ledger; L.prune(now)
        let cal = MarketCalendar(), today = cal.dayKey(now)
        var found: [(event: AlertEvent, tokens: String?)] = []
        func on(_ k: AlertKind) -> Bool { prefs.alerts.contains(k) }
        func add(_ key: String, _ k: AlertKind?, _ title: String, _ body: String, symbol: String? = nil, url: URL? = nil, critical: Bool = false, story: String? = nil) {
            guard L.fired[key] == nil, !found.contains(where: { $0.event.id == key }) else { return }
            found.append((AlertEvent(id: key, kind: k, title: title, body: body, symbol: symbol, url: url, critical: critical, date: now), story))
        }

        // Only prices from today's trading day can trigger alerts. An old close is not news.
        let live = x.quotes.filter { cal.dayKey($0.value.marketTime) == today }

        for id in ["SPX"] {
            guard on(.marketMove), let q = live[id], prefs.marketMovePercent > 0 else { continue }
            let n = Int(abs(q.changePercent) / prefs.marketMovePercent)
            guard n >= 1 else { continue }
            let up = q.changePercent > 0
            let via: String = { if case .proxy(let s) = q.basis { return " (via \(s))" } else { return "" } }()
            add("market-\(today)-\(up ? "up" : "down")-\(n)", .marketMove, up ? "Market rally" : "Market selloff",
                "S&P 500\(via) \(Fmt.percent(q.changePercent)) today", symbol: id, critical: abs(q.changePercent) >= 5)
        }
        if on(.oilMove), prefs.oilMovePercent > 0, let q = live["WTI"] ?? live["BRENT"] {
            let n = Int(abs(q.changePercent) / prefs.oilMovePercent)
            if n >= 1 {
                let via: String = { if case .proxy(let s) = q.basis { return " (via \(s))" } else { return "" } }()
                add("oil-\(today)-\(q.change > 0 ? "up" : "down")-\(n)", .oilMove, "Oil \(q.change > 0 ? "higher" : "lower")",
                    "\(q.symbol == "WTI" ? "WTI" : "Brent") crude\(via) \(Fmt.percent(q.changePercent)) today", symbol: q.symbol)
            }
        }

        for s in x.watchlist.sorted() {
            guard let q = live[s] else { continue }
            let name = x.names[s] ?? s
            if on(.priceMove), prefs.priceMovePercent > 0 {
                let n = Int(abs(q.changePercent) / prefs.priceMovePercent)
                if n >= 1 {
                    add("move-\(s)-\(today)-\(q.change > 0 ? "up" : "down")-\(n)", .priceMove, "\(s) \(Fmt.percent(q.changePercent))",
                        "\(name) at \(Fmt.number(q.price)) (\(Fmt.change(q)))", symbol: s)
                }
            }
            if on(.high52), let m = x.metrics[s] {
                if let h = m.high52, h > 0, q.price >= h { add("52h-\(s)-\(today)", .high52, "\(s) 52-week high", "\(name) at \(Fmt.number(q.price)), above \(Fmt.number(h))", symbol: s) }
                if let l = m.low52, l > 0, q.price <= l { add("52l-\(s)-\(today)", .high52, "\(s) 52-week low", "\(name) at \(Fmt.number(q.price)), below \(Fmt.number(l))", symbol: s) }
            }
        }

        for r in prefs.rules where r.enabled {
            guard let q = live[r.symbol] else { continue }
            let hit: Bool
            switch r.condition {
            case .above: hit = q.price >= r.value
            case .below: hit = q.price <= r.value
            case .percentMove: hit = r.value > 0 && abs(q.changePercent) >= r.value
            }
            if hit { add("rule-\(r.id)-\(r.value)-\(today)", nil, "\(r.symbol) price alert", "\(r.symbol) at \(Fmt.number(q.price)) (\(Fmt.percent(q.changePercent))). \(r.summary).", symbol: r.symbol, critical: true) }
        }

        if on(.earnings) {
            let since = cal.dayKey(now.addingTimeInterval(-2 * 86_400))
            for e in x.earnings where x.watchlist.contains(e.symbol) && e.date >= since && e.date <= today {
                guard let a = e.epsActual, let est = e.epsEstimate else { continue }
                let verdict = a > est ? "beats" : a < est ? "misses" : "matches"
                add("earn-\(e.id)", .earnings, "\(e.symbol) \(verdict) estimates", "EPS \(Fmt.number(a)) versus \(Fmt.number(est)) expected", symbol: e.symbol)
            }
        }

        for i in x.indicators {
            let k: AlertKind
            if inflation.contains(i.id) { k = .inflation } else if employment.contains(i.id) { k = .employment } else { continue }
            let old = L.indicatorPeriods[i.id]
            L.indicatorPeriods[i.id] = i.period
            // The first reading ever seen sets the baseline.
            guard let old, i.period > old, on(k) else { continue }
            add("ind-\(i.id)-\(i.period)", k, k == .inflation ? "Inflation report" : "Employment report",
                "\(i.label): \(i.formatted(i.value))" + (i.prior.map { ", prior \(i.formatted($0))" } ?? ""), critical: true)
        }

        for a in x.articles.sorted(by: { $0.impact > $1.impact }) where now.timeIntervalSince(a.published) < 2 * 3600 {
            let k: AlertKind
            if on(.fedDecision), a.publisher == "Federal Reserve", a.title.localizedCaseInsensitiveContains("FOMC statement") { k = .fedDecision }
            else if on(.mergers), a.categories.contains(.mergers), a.impact >= 25 { k = .mergers }
            else if on(.breaking), a.categories.contains(.breaking) { k = .breaking }
            else if on(.watchlistNews), a.categories.contains(.watchlist), a.impact >= 20 { k = .watchlistNews }
            else { continue }
            let t = NewsRanker.tokens(a.title)
            let repeated = L.titles.keys.contains { NewsRanker.similar(NewsRanker.tokens($0), t) }
                || found.contains { $0.tokens.map { NewsRanker.similar(NewsRanker.tokens($0), t) } ?? false }
            if repeated { continue }
            add("news-\(a.id)", k, k == .fedDecision ? "Fed decision" : a.publisher, a.title, symbol: a.tickers.first, url: a.url, critical: k == .fedDecision, story: a.title)
        }

        // During quiet hours nothing is marked as announced, so an alert that is still current arrives afterwards.
        let quiet = prefs.isQuiet(at: now)
        let allowed = found.filter { !quiet || (prefs.criticalDuringQuiet && $0.event.critical) }
        if quiet {
            // Let a report that was held back be detected again.
            for f in found where !allowed.contains(where: { $0.event.id == f.event.id }) && f.event.id.hasPrefix("ind-") {
                let id = f.event.id.split(separator: "-")[1]
                L.indicatorPeriods[String(id)] = ledger.indicatorPeriods[String(id)]
            }
        }
        let send = allowed.sorted { ($0.event.critical ? 0 : 1) < ($1.event.critical ? 0 : 1) }.prefix(maxPerPass)
        // Anything over the cap is dropped, not queued into a burst.
        for f in allowed {
            L.fired[f.event.id] = now
            if let t = f.tokens { L.titles[t] = now }
            // Reaching level 3 also covers levels 1 and 2, so a bounce does not alert again.
            if let r = f.event.id.range(of: "-(up|down)-\\d+$", options: .regularExpression) {
                let tail = f.event.id[r].split(separator: "-")
                if let n = Int(tail[1]), n > 1 { for i in 1..<n { L.fired[f.event.id[..<r.lowerBound] + "-\(tail[0])-\(i)"] = now } }
            }
        }
        return (send.map(\.event), L)
    }
}

public enum BriefingComposer {
    public struct Slot: Sendable, Hashable { public let kind: BriefingKind; public let date: Date; public var id: String { "brief-\(kind.rawValue)-\(MarketCalendar().dayKey(date))" } }

    /// Upcoming briefings on trading days only.
    public static func upcoming(_ p: Preferences, from now: Date, tradingDays: Int = 7) -> [Slot] {
        let c = MarketCalendar()
        var out: [Slot] = [], day = MarketCalendar.eastern.startOfDay(for: now), n = 0
        while n < tradingDays {
            if c.isTradingDay(day) {
                n += 1
                for b in p.briefings where b.enabled {
                    let t = c.date(fromKey: c.dayKey(day), hour: b.time.hour, minute: b.time.minute)!
                    if t > now { out.append(Slot(kind: b.kind, date: t)) }
                }
            }
            day = MarketCalendar.eastern.date(byAdding: .day, value: 1, to: day)!
        }
        return out.sorted { $0.date < $1.date }
    }

    public static let placeholder = "Your briefing is ready. Open MarketWire for the latest prices and headlines."

    /// Briefing text from real data, stamped with its age. Falls back to a prompt when data is old.
    public static func body(_ kind: BriefingKind, snapshot s: DashboardSnapshot, deliverAt: Date) -> String {
        guard deliverAt.timeIntervalSince(s.updated) < 3600 else { return placeholder }
        var parts: [String] = []
        for id in ["SPX", "DJI", "COMP"] {
            if let i = MarketCatalog.instrument(id), let q = s.overview[id], q.freshness == .realTime { parts.append("\(i.shortName) \(Fmt.percent(q.changePercent))") }
        }
        var lines: [String] = []
        if !parts.isEmpty { lines.append(parts.joined(separator: ", ")) }
        if let q = s.overview["US10Y"] { lines.append("10Y \(Fmt.price(q, assetClass: .yield))") }
        if kind == .morning, let e = s.events.first(where: { MarketCalendar().dayKey($0.date) == MarketCalendar().dayKey(deliverAt) }) { lines.append("Today: \(e.title), \(Fmt.time(e.date))") }
        if let a = NewsRanker.top(s.articles, count: 1, now: deliverAt).first { lines.append(a.title) }
        guard !lines.isEmpty else { return placeholder }
        return lines.joined(separator: ". ") + ". As of \(Fmt.time(s.updated))."
    }
}
