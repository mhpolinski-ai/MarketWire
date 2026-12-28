import Foundation

/// Decodes a number that a provider may send as a number, a string, or a placeholder.
struct Loose: Decodable {
    let value: Double?
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let v = try? c.decode(Double.self) { value = v }
        else if let s = try? c.decode(String.self) { value = Double(s.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: "")) }
        else { value = nil }
    }
}

// MARK: - Finnhub

public struct FinnhubClient: Sendable {
    let http: HTTPClient
    let keys: KeyStore
    let base = "https://finnhub.io/api/v1"
    public init(http: HTTPClient, keys: KeyStore) { self.http = http; self.keys = keys }

    func auth() throws -> [String: String] {
        guard let k = keys.key(for: .finnhub) else { throw DataError.missingKey(.finnhub) }
        return ["X-Finnhub-Token": k]
    }

    public func quote(_ symbol: String, now: Date = Date()) async throws -> Quote {
        struct R: Decodable { let c, h, l, o, pc: Double?; let t: Double? }
        let r = try await http.json(R.self, base + "/quote", query: ["symbol": symbol], headers: auth())
        // Finnhub answers with zeros for symbols it does not cover.
        guard let c = r.c, c > 0, let pc = r.pc, pc > 0, let t = r.t, t > 0 else {
            throw DataError.unavailable("Finnhub has no price for \(symbol).")
        }
        func ok(_ v: Double?) -> Double? { v.flatMap { $0 > 0 ? $0 : nil } }
        return Quote(symbol: symbol, price: c, previousClose: pc, open: ok(r.o), high: ok(r.h), low: ok(r.l),
                     marketTime: Date(timeIntervalSince1970: t), fetchedAt: now, source: "Finnhub")
    }

    struct NewsItem: Decodable { let datetime: Double; let headline: String; let related: String?; let source: String; let summary: String?; let url: String }

    static func articles(_ items: [NewsItem], symbol: String? = nil) -> [Article] {
        items.compactMap { n in
            guard let u = URL(string: n.url), u.scheme?.hasPrefix("http") == true, !n.headline.isEmpty, n.datetime > 0 else { return nil }
            var tickers = (n.related ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
            if let symbol, !tickers.contains(symbol) { tickers.insert(symbol, at: 0) }
            return Article(title: TextClean.plain(n.headline), summary: n.summary.map(TextClean.plain), url: u, publisher: n.source,
                           published: Date(timeIntervalSince1970: n.datetime), tickers: tickers, via: "Finnhub")
        }
    }

    public func marketNews(category: String = "general") async throws -> [Article] {
        Self.articles(try await http.json([NewsItem].self, base + "/news", query: ["category": category], headers: auth()))
    }

    public func companyNews(_ symbol: String, days: Int = 7, now: Date = Date()) async throws -> [Article] {
        let c = MarketCalendar()
        let q = ["symbol": symbol, "from": c.dayKey(now.addingTimeInterval(-Double(days) * 86_400)), "to": c.dayKey(now)]
        return Self.articles(try await http.json([NewsItem].self, base + "/company-news", query: q, headers: auth()), symbol: symbol)
    }

    public func earnings(from: String, to: String, symbol: String? = nil) async throws -> [EarningsItem] {
        struct R: Decodable { let earningsCalendar: [E]? }
        struct E: Decodable { let date: String; let symbol: String; let hour: String?; let epsActual, epsEstimate, revenueActual, revenueEstimate: Double?; let quarter, year: Int? }
        var q = ["from": from, "to": to]
        q["symbol"] = symbol
        let r = try await http.json(R.self, base + "/calendar/earnings", query: q, headers: auth())
        return (r.earningsCalendar ?? []).map {
            EarningsItem(symbol: $0.symbol, date: $0.date, hour: $0.hour, epsEstimate: $0.epsEstimate, epsActual: $0.epsActual,
                         revenueEstimate: $0.revenueEstimate, revenueActual: $0.revenueActual, quarter: $0.quarter, year: $0.year)
        }.sorted { ($0.date, $0.symbol) < ($1.date, $1.symbol) }
    }

    public func profile(_ symbol: String) async throws -> CompanyProfile {
        struct R: Decodable { let name, exchange, finnhubIndustry, country, ipo, weburl, currency: String?; let marketCapitalization, shareOutstanding: Double? }
        let r = try await http.json(R.self, base + "/stock/profile2", query: ["symbol": symbol], headers: auth())
        guard let n = r.name, !n.isEmpty else { throw DataError.unavailable("No company profile for \(symbol). Funds usually have none.") }
        var p = CompanyProfile(symbol: symbol, name: n)
        p.exchange = r.exchange; p.industry = r.finnhubIndustry; p.country = r.country; p.ipoDate = r.ipo
        p.marketCapMillions = r.marketCapitalization; p.sharesMillions = r.shareOutstanding; p.website = r.weburl; p.currency = r.currency
        return p
    }

    public func metrics(_ symbol: String) async throws -> KeyMetrics {
        struct R: Decodable { let metric: [String: Loose]? }
        let r = try await http.json(R.self, base + "/stock/metric", query: ["symbol": symbol, "metric": "all"], headers: auth())
        guard let m = r.metric, !m.isEmpty else { throw DataError.unavailable("No key statistics for \(symbol).") }
        func v(_ k: String) -> Double? { m[k]?.value }
        var k = KeyMetrics(symbol: symbol)
        k.high52 = v("52WeekHigh"); k.low52 = v("52WeekLow"); k.beta = v("beta")
        k.peTTM = v("peTTM") ?? v("peBasicExclExtraTTM"); k.epsTTM = v("epsTTM") ?? v("epsBasicExclExtraItemsTTM")
        k.dividendYield = v("dividendYieldIndicatedAnnual") ?? v("currentDividendYieldTTM")
        return k
    }

    public func search(_ text: String) async throws -> [SymbolMatch] {
        struct R: Decodable { let result: [M]? }
        struct M: Decodable { let symbol, description: String; let type: String? }
        let r = try await http.json(R.self, base + "/search", query: ["q": text, "exchange": "US"], headers: auth())
        return (r.result ?? []).prefix(20).map { SymbolMatch(symbol: $0.symbol, name: $0.description.capitalized, type: $0.type ?? "") }
    }

    struct Trades: Decodable { struct T: Decodable { let s: String; let p: Double; let t: Double }; let type: String; let data: [T]? }
    /// Latest trade per symbol in one streaming message.
    public static func parseTrades(_ d: Data) -> [String: (price: Double, time: Date)] {
        guard let m = try? JSONDecoder().decode(Trades.self, from: d), m.type == "trade" else { return [:] }
        var out: [String: (price: Double, time: Date)] = [:]
        for t in m.data ?? [] {
            let time = Date(timeIntervalSince1970: t.t / 1000)
            if let o = out[t.s], o.time > time { continue }
            out[t.s] = (t.p, time)
        }
        return out
    }
}

// MARK: - Twelve Data

public struct TwelveDataClient: Sendable {
    let http: HTTPClient
    let keys: KeyStore
    public init(http: HTTPClient, keys: KeyStore) { self.http = http; self.keys = keys }

    struct Series: Decodable {
        struct V: Decodable { let datetime: String; let open, high, low, close: Loose; let volume: Loose? }
        let values: [V]?; let status: String?; let code: Int?; let message: String?
    }

    static func candles(_ s: Series) throws -> [Candle] {
        if s.status == "error" || s.values == nil {
            switch s.code {
            case 401: throw DataError.invalidKey("Twelve Data")
            case 429: throw DataError.rateLimited("Twelve Data")
            case 403: throw DataError.notInPlan("Twelve Data")
            default: throw DataError.unavailable("Twelve Data has no chart for this symbol on the free plan.")
            }
        }
        let cal = MarketCalendar()
        return s.values!.compactMap { v in
            guard let o = v.open.value, let h = v.high.value, let l = v.low.value, let c = v.close.value, c > 0 else { return nil }
            let t = v.datetime.count > 10 ? v.datetime.dropFirst(11).split(separator: ":").compactMap { Int($0) } : [0, 0]
            guard t.count >= 2, let d = cal.date(fromKey: v.datetime, hour: t[0], minute: t[1]) else { return nil }
            return Candle(time: d, open: o, high: h, low: l, close: c, volume: v.volume?.value)
        }.sorted { $0.time < $1.time }
    }

    func auth() throws -> [String: String] {
        guard let k = keys.key(for: .twelveData) else { throw DataError.missingKey(.twelveData) }
        return ["Authorization": "apikey \(k)"]
    }

    static func plan(_ r: ChartRange) -> (interval: String, size: Int) {
        switch r {
        case .d1: return ("5min", 78)
        case .d5: return ("30min", 65)
        case .m1: return ("1day", 25)
        case .m3: return ("1day", 70)
        case .m6: return ("1day", 135)
        case .ytd, .y1: return ("1day", 262)
        case .y5: return ("1week", 265)
        case .max: return ("1month", 1200)
        }
    }

    public func chart(_ symbol: String, _ range: ChartRange, now: Date = Date()) async throws -> [Candle] {
        let p = Self.plan(range)
        let s = try await http.json(Series.self, "https://api.twelvedata.com/time_series",
            query: ["symbol": symbol, "interval": p.interval, "outputsize": String(p.size), "timezone": "America/New_York"], headers: auth())
        var c = try Self.candles(s)
        if range == .d1, let last = c.last {
            let cal = MarketCalendar(), k = cal.dayKey(last.time)
            c = c.filter { cal.dayKey($0.time) == k }
        } else if !range.isIntraday, let start = range.start(from: now) {
            c = c.filter { $0.time >= start }
        }
        guard !c.isEmpty else { throw DataError.unavailable("No chart data for this period.") }
        return c
    }

    /// 30 daily closes for up to 8 symbols (one credit each), used for miniature charts.
    public func dailyCloses(_ symbols: [String]) async throws -> [String: [Double]] {
        guard !symbols.isEmpty else { return [:] }
        let d = try await http.get("https://api.twelvedata.com/time_series",
            query: ["symbol": symbols.joined(separator: ","), "interval": "1day", "outputsize": "30", "timezone": "America/New_York"],
            headers: auth(), cost: symbols.count)
        let dec = JSONDecoder()
        if symbols.count > 1, let m = try? dec.decode([String: Series].self, from: d) {
            return m.compactMapValues { s in (try? Self.candles(s))?.map(\.close) }.filter { !$0.value.isEmpty }
        }
        guard let one = try? dec.decode(Series.self, from: d) else { throw DataError.badData("Twelve Data") }
        return [symbols[0]: try Self.candles(one).map(\.close)]
    }
}

// MARK: - FRED

public struct FREDClient: Sendable {
    let http: HTTPClient
    let keys: KeyStore
    let base = "https://api.stlouisfed.org/fred"
    public init(http: HTTPClient, keys: KeyStore) { self.http = http; self.keys = keys }

    public struct Observation: Decodable, Sendable, Hashable { public let date: String; public let value: Double
        enum K: String, CodingKey { case date, value }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            date = try c.decode(String.self, forKey: .date)
            // FRED uses "." for holidays and unpublished values.
            value = Double(try c.decode(String.self, forKey: .value)) ?? .nan
        }
    }

    func q(_ extra: [String: String]) throws -> [String: String] {
        guard let k = keys.key(for: .fred) else { throw DataError.missingKey(.fred) }
        return extra.merging(["api_key": k, "file_type": "json"]) { a, _ in a }
    }

    func get<T: Decodable>(_ t: T.Type, _ path: String, _ extra: [String: String]) async throws -> T {
        do { return try await http.json(t, base + path, query: q(extra)) }
        // FRED reports an unregistered key as a 400.
        catch DataError.http(400, _) { throw DataError.invalidKey("FRED") }
    }

    /// Observations in ascending date order, with missing values removed.
    public func observations(_ series: String, start: String? = nil, limit: Int = 100_000, units: String = "lin") async throws -> [Observation] {
        struct R: Decodable { let observations: [Observation] }
        var e = ["series_id": series, "units": units, "sort_order": "desc", "limit": String(limit)]
        e["observation_start"] = start
        return try await get(R.self, "/series/observations", e).observations.filter { !$0.value.isNaN }.reversed()
    }

    /// The official daily value with its change from the prior published day.
    public func dailyQuote(_ inst: Instrument, now: Date = Date()) async throws -> (Quote, [Double]) {
        guard let s = inst.fredSeries else { throw DataError.unavailable("No official series.") }
        let o = try await observations(s, limit: 45)
        return try Self.quote(from: o, id: inst.id, now: now)
    }

    static func quote(from o: [Observation], id: String, now: Date) throws -> (Quote, [Double]) {
        guard o.count >= 2, let last = o.last, let t = MarketCalendar().date(fromKey: last.date, hour: 16) else {
            throw DataError.badData("FRED")
        }
        let q = Quote(symbol: id, price: last.value, previousClose: o[o.count - 2].value, marketTime: t, fetchedAt: now,
                      basis: .officialClose, freshness: .endOfDay, source: "FRED")
        return (q, o.suffix(30).map(\.value))
    }

    public struct ReleaseDate: Decodable, Sendable { public let release_name: String?; public let date: String }

    public func releaseDates(from: String, through: String) async throws -> [ReleaseDate] {
        struct R: Decodable { let release_dates: [ReleaseDate] }
        var all: [ReleaseDate] = []
        for page in 0..<5 {
            let r = try await get(R.self, "/releases/dates", [
                "realtime_start": from, "realtime_end": "9999-12-31", "include_release_dates_with_no_data": "true",
                "order_by": "release_date", "sort_order": "asc", "limit": "1000", "offset": String(page * 1000)])
            all += r.release_dates
            if r.release_dates.count < 1000 || (r.release_dates.last?.date ?? "") > through { break }
        }
        return all.filter { $0.date <= through }
    }
}

// MARK: - Coinbase

public struct CoinbaseClient: Sendable {
    let http: HTTPClient
    let base = "https://api.exchange.coinbase.com/products/"
    public init(http: HTTPClient) { self.http = http }

    /// Crypto trades all day, so change is measured over the last 24 hours.
    public func quote(_ inst: Instrument, now: Date = Date()) async throws -> Quote {
        struct R: Decodable { let open, high, low, last: Loose }
        guard let p = inst.coinbaseProduct else { throw DataError.unavailable("No crypto market.") }
        let r = try await http.json(R.self, base + p + "/stats")
        guard let last = r.last.value, let open = r.open.value, last > 0, open > 0 else { throw DataError.badData("Coinbase") }
        return Quote(symbol: inst.id, price: last, previousClose: open, open: open, high: r.high.value, low: r.low.value,
                     marketTime: now, fetchedAt: now, source: "Coinbase")
    }

    static func parse(_ rows: [[Double]]) -> [Candle] {
        // [time, low, high, open, close, volume]
        rows.filter { $0.count >= 5 }.map { Candle(time: Date(timeIntervalSince1970: $0[0]), open: $0[3], high: $0[2], low: $0[1], close: $0[4], volume: $0.count > 5 ? $0[5] : nil) }
            .sorted { $0.time < $1.time }
    }

    static func granularity(_ r: ChartRange) -> Int {
        switch r {
        case .d1: return 300
        case .d5: return 3600
        case .m1: return 21_600
        default: return 86_400
        }
    }

    public func chart(_ product: String, _ range: ChartRange, now: Date = Date()) async throws -> [Candle] {
        let g = Self.granularity(range)
        let start = range.start(from: now) ?? MarketCalendar().date(2015, 7, 20)
        let iso = ISO8601DateFormatter()
        let window = TimeInterval(g * 290)   // The exchange returns at most 300 candles per request.
        var out: [Candle] = [], end = now
        while end > start {
            let s = max(start, end.addingTimeInterval(-window))
            let rows = try await http.json([[Double]].self, base + product + "/candles",
                query: ["granularity": String(g), "start": iso.string(from: s), "end": iso.string(from: end)])
            out += Self.parse(rows)
            end = s.addingTimeInterval(-1)
        }
        var seen = Set<Date>()
        out = out.filter { seen.insert($0.time).inserted }.sorted { $0.time < $1.time }
        guard !out.isEmpty else { throw DataError.unavailable("No chart data for this period.") }
        return out
    }
}

// MARK: - U.S. Treasury (no key needed)

public struct TreasuryClient: Sendable {
    let http: HTTPClient
    public init(http: HTTPClient) { self.http = http }

    public func tenYear(now: Date = Date()) async throws -> (Quote, [Double]) {
        let cal = MarketCalendar.eastern
        let prior = cal.date(byAdding: .month, value: -1, to: now)!
        var points: [String: Double] = [:]
        for d in [prior, now] {
            let month = Fmt.date(d, "yyyyMM")
            let data = try await http.get("https://home.treasury.gov/resource-center/data-chart-center/interest-rates/pages/xml",
                                          query: ["data": "daily_treasury_yield_curve", "field_tdr_date_value_month": month])
            points.merge(TreasuryParser.parse(data)) { _, b in b }
        }
        let s = points.sorted { $0.key < $1.key }
        guard s.count >= 2, let last = s.last, let t = MarketCalendar().date(fromKey: last.key, hour: 16) else { throw DataError.badData("U.S. Treasury") }
        let q = Quote(symbol: "US10Y", price: last.value, previousClose: s[s.count - 2].value, marketTime: t, fetchedAt: now,
                      basis: .officialClose, freshness: .endOfDay, source: "U.S. Treasury")
        return (q, s.suffix(30).map(\.value))
    }
}

// MARK: - Alpha Vantage

public struct AlphaVantageClient: Sendable {
    let http: HTTPClient
    let keys: KeyStore
    public init(http: HTTPClient, keys: KeyStore) { self.http = http; self.keys = keys }

    struct R: Decodable {
        struct M: Decodable { let ticker: String; let price, change_percentage: Loose }
        let last_updated: String?; let top_gainers, top_losers: [M]?
    }

    static func movers(_ r: R) throws -> Movers {
        guard let g = r.top_gainers, let l = r.top_losers else { throw DataError.rateLimited("Alpha Vantage") }
        // Sub-$5 names and warrants dominate raw lists and are rarely relevant.
        func clean(_ m: [R.M]) -> [Mover] {
            m.compactMap { x in
                guard let p = x.price.value, let c = x.change_percentage.value, p >= 5, x.ticker.allSatisfy(\.isLetter), x.ticker.count <= 4 else { return nil }
                return Mover(symbol: x.ticker, price: p, changePercent: c)
            }
        }
        return Movers(gainers: clean(g), losers: clean(l), scope: .usMarket, asOf: r.last_updated)
    }

    public func movers() async throws -> Movers {
        guard let k = keys.key(for: .alphaVantage) else { throw DataError.missingKey(.alphaVantage) }
        return try Self.movers(try await http.json(R.self, "https://www.alphavantage.co/query", query: ["function": "TOP_GAINERS_LOSERS", "apikey": k]))
    }
}
