import Foundation

public struct ProviderIssue: Codable, Hashable, Sendable, Identifiable {
    public var source: String
    public var message: String
    public var id: String { source }
}

/// The last successful data, saved to disk and shared with widgets.
public struct DashboardSnapshot: Codable, Sendable {
    public var overview: [String: Quote] = [:]
    public var watch: [String: Quote] = [:]
    /// Recent daily closes for miniature charts.
    public var sparks: [String: [Double]] = [:]
    public var articles: [Article] = []
    public var events: [EconomicEvent] = []
    public var earnings: [EarningsItem] = []
    public var movers: Movers?
    public var metrics: [String: KeyMetrics] = [:]
    public var updated: Date = .distantPast
    public var newsUpdated: Date = .distantPast
    public var isOffline = false
    public var issues: [ProviderIssue] = []
    public init() {}
    public var isEmpty: Bool { overview.isEmpty && watch.isEmpty && articles.isEmpty }
    public var hasPrices: Bool { !overview.isEmpty || !watch.isEmpty }
}

/// Fetches, caches and combines all data. The app, menu bar and widgets each use one instance.
public actor MarketService {
    public enum Role: Sendable { case app, widget }

    public let store: FileStore
    let role: Role
    let keys: KeyStore
    let finnhub: FinnhubClient
    let twelve: TwelveDataClient
    let fred: FREDClient
    let coinbase: CoinbaseClient
    let treasury: TreasuryClient
    let alpha: AlphaVantageClient
    let plain: HTTPClient
    let secContact: @Sendable () -> String?
    private var snap: DashboardSnapshot
    private var rotation = 0

    struct Aux: Codable { var official: [String: Quote] = [:]; var officialAt: Date?; var sparksAt: [String: Date] = [:]; var eventsAt: Date?; var earningsAt: Date?; var moversAt: Date?; var metricsAt: [String: Date] = [:]; var indicatorsAt: Date?; var indicators: [IndicatorReading] = [] }
    private var aux: Aux

    public init(store: FileStore, keys: KeyStore, transport: HTTPTransport = URLSessionTransport(), role: Role = .app,
                secContact: @escaping @Sendable () -> String? = { nil }, backoff: TimeInterval = 0.8) {
        self.store = store; self.role = role; self.keys = keys; self.secContact = secContact
        // Shares of each free quota are split so the app and widget together stay below it.
        let app = role == .app
        func client(_ name: String, _ minute: Int, day: Int? = nil, wait: TimeInterval = 20) -> HTTPClient {
            struct Use: Codable { var day: String; var used: Int }
            let file = "usage-\(name)-\(app ? "app" : "widget")"
            let u = day == nil ? nil : store.load(Use.self, file)
            let lim = RateLimiter(perMinute: minute, perDay: day, day: u?.day ?? "", usedToday: u?.used ?? 0) { d, n in store.save(Use(day: d, used: n), file) }
            return HTTPClient(transport: transport, limiter: lim, retries: app ? 2 : 1, backoff: backoff, maxWait: app ? wait : 2)
        }
        finnhub = FinnhubClient(http: client("finnhub", app ? 42 : 14), keys: keys)
        twelve = TwelveDataClient(http: client("twelve", app ? 8 : 1, day: app ? 700 : 1, wait: 62), keys: keys)
        fred = FREDClient(http: client("fred", app ? 80 : 20), keys: keys)
        coinbase = CoinbaseClient(http: client("coinbase", app ? 120 : 20))
        alpha = AlphaVantageClient(http: client("alpha", 2, day: 20), keys: keys)
        plain = HTTPClient(transport: transport, retries: app ? 1 : 0, backoff: backoff)
        treasury = TreasuryClient(http: plain)
        snap = store.load(DashboardSnapshot.self, "snapshot") ?? DashboardSnapshot()
        aux = store.load(Aux.self, "aux") ?? Aux()
    }

    public func snapshot() -> DashboardSnapshot { snap }
    /// Picks up newer data written by the other process.
    public func reload() -> DashboardSnapshot {
        if let s = store.load(DashboardSnapshot.self, "snapshot"), max(s.updated, s.newsUpdated) > max(snap.updated, snap.newsUpdated) {
            snap = s
            aux = store.load(Aux.self, "aux") ?? aux
        }
        return snap
    }
    private func persist() { store.save(snap, "snapshot"); store.save(aux, "aux") }

    private func note(_ source: String, _ e: Error?) {
        snap.issues.removeAll { $0.source == source }
        if let e, !(e is CancellationError) { snap.issues.append(ProviderIssue(source: source, message: (e as? DataError)?.errorDescription ?? "Temporary problem. Retrying.")) }
    }

    static func expired(_ d: Date?, _ life: TimeInterval, _ now: Date) -> Bool { d.map { now.timeIntervalSince($0) > life } ?? true }

    /// Runs `work` over `items`, at most `width` at a time.
    static func each<T: Sendable, R: Sendable>(_ items: [T], width: Int = 6, _ work: @escaping @Sendable (T) async throws -> R) async -> [(T, Result<R, Error>)] {
        await withTaskGroup(of: (T, Result<R, Error>).self) { g in
            var it = items.makeIterator(), out: [(T, Result<R, Error>)] = []
            func run(_ t: T) async -> (T, Result<R, Error>) { do { return (t, .success(try await work(t))) } catch { return (t, .failure(error)) } }
            for _ in 0..<width { if let n = it.next() { g.addTask { await run(n) } } }
            while let r = await g.next() { out.append(r); if let n = it.next() { g.addTask { await run(n) } } }
            return out
        }
    }

    // MARK: Prices

    /// Refreshes overview markets and the given symbols. Failed items keep their last real value.
    @discardableResult
    public func refreshPrices(watch symbols: [String], indexMode: IndexMode = .liveProxy, now: Date = Date()) async -> DashboardSnapshot {
        var successes = 0, offline = 0
        var proxyErr: Error?, fredErr: Error?

        // Official daily values change once a day, so they are checked every three hours.
        if Self.expired(aux.officialAt, 3 * 3600, now) {
            if keys.key(for: .fred) != nil {
                let f = fred
                let r = await Self.each(MarketCatalog.overview.filter { $0.fredSeries != nil }) { try await f.dailyQuote($0, now: now) }
                var ok = 0
                for (i, x) in r {
                    switch x {
                    case .success(let (q, s)): aux.official[i.id] = q; snap.sparks[i.id] = s; ok += 1
                    case .failure(let e): fredErr = e; if e as? DataError == .offline { offline += 1 }
                    }
                }
                successes += ok
                if ok == r.count { aux.officialAt = now }
                note("FRED", fredErr)
            } else {
                note("FRED", DataError.missingKey(.fred))
                do { let (q, s) = try await treasury.tenYear(now: now); aux.official["US10Y"] = q; snap.sparks["US10Y"] = s; aux.officialAt = now; successes += 1; note("U.S. Treasury", nil) }
                catch { note("U.S. Treasury", error); if error as? DataError == .offline { offline += 1 } }
            }
        }

        do { let q = try await coinbase.quote(MarketCatalog.bitcoin, now: now); snap.overview["BTC"] = q; successes += 1; note("Coinbase", nil) }
        catch { note("Coinbase", error); if error as? DataError == .offline { offline += 1 } }

        var live: [String: Quote] = [:]
        if keys.key(for: .finnhub) != nil {
            let proxies = MarketCatalog.overview.compactMap(\.proxySymbol)
            var wanted: [String] = [], seen = Set<String>()
            for s in proxies + symbols where seen.insert(s).inserted { wanted.append(s) }
            let f = finnhub
            for (s, x) in await Self.each(wanted, { try await f.quote($0, now: now) }) {
                switch x {
                case .success(let q): live[s] = q; successes += 1
                case .failure(let e):
                    // A symbol with no coverage is not a provider failure.
                    if case DataError.unavailable = e { continue }
                    proxyErr = e; if e as? DataError == .offline { offline += 1 }
                }
            }
            note("Finnhub", proxyErr)
        } else { note("Finnhub", DataError.missingKey(.finnhub)) }

        for i in MarketCatalog.overview where i.coinbaseProduct == nil {
            let official = aux.official[i.id]
            if indexMode == .officialClose, i.assetClass == .index, let official { snap.overview[i.id] = official; continue }
            if let p = i.proxySymbol, var q = live[p] {
                q.symbol = i.id; q.basis = .proxy(p)
                q.reference = official.map { ReferenceLevel(value: $0.price, date: $0.marketTime) }
                q.extended = snap.overview[i.id]?.extended.flatMap { Self.keep($0, now) }
                snap.overview[i.id] = q
            } else if let official, snap.overview[i.id].map({ $0.marketTime <= official.marketTime || $0.basis == .officialClose }) ?? true {
                snap.overview[i.id] = official
            }
        }
        for s in symbols { if var q = live[s] { q.extended = snap.watch[s]?.extended.flatMap { Self.keep($0, now) }; snap.watch[s] = q } }
        if role == .app { let keep = Set(symbols); snap.watch = snap.watch.filter { keep.contains($0.key) } }

        snap.isOffline = successes == 0 && offline > 0
        if successes > 0 { snap.updated = now }
        persist()
        return snap
    }

    /// Extended-hours prices are only meaningful until the session they belong to ends.
    static func keep(_ e: ExtendedQuote, _ now: Date) -> ExtendedQuote? {
        let c = MarketCalendar()
        return c.session(at: now) == e.session && c.dayKey(now) == c.dayKey(e.time) ? e : nil
    }

    /// Applies streamed trades. Saved to disk with the next scheduled refresh.
    public func apply(trades: [String: (price: Double, time: Date)]) -> DashboardSnapshot {
        for (s, t) in trades {
            if let q = snap.watch[s] { snap.watch[s] = q.applying(tradePrice: t.price, at: t.time) }
            for i in MarketCatalog.overview where i.proxySymbol == s {
                if let q = snap.overview[i.id], q.basis == .proxy(s) { snap.overview[i.id] = q.applying(tradePrice: t.price, at: t.time) }
            }
        }
        if let newest = trades.values.map(\.time).max(), newest > snap.updated { snap.updated = min(newest, Date()) }
        return snap
    }

    /// Loads only the listed symbols that have no price yet.
    public func ensure(_ symbols: [String]) async -> DashboardSnapshot {
        let missing = symbols.filter { snap.watch[$0] == nil }
        guard !missing.isEmpty else { return snap }
        let f = finnhub
        for (s, x) in await Self.each(missing, { try await f.quote($0) }) { if case .success(let q) = x { snap.watch[s] = q } }
        persist()
        return snap
    }

    /// Fetches one symbol outside the watchlist.
    public func quote(_ symbol: String) async throws -> Quote { try await finnhub.quote(symbol) }

    /// Loads miniature charts in small batches. The free chart quota allows 8 symbols per minute.
    public func refreshSparks(symbols: [String], now: Date = Date()) async -> DashboardSnapshot {
        guard keys.key(for: .twelveData) != nil else { note("Twelve Data", DataError.missingKey(.twelveData)); return snap }
        var want: [(key: String, fetch: String)] = MarketCatalog.overview.filter { $0.fredSeries == nil && $0.proxySymbol != nil }.map { ($0.id, $0.proxySymbol!) }
        want += symbols.map { ($0, $0) }
        let due = want.filter { Self.expired(aux.sparksAt[$0.key], 20 * 3600, now) }
        // Two symbols of quota per minute are left free for a chart the reader opens.
        guard !due.isEmpty else { return snap }
        let batch = Array(due.prefix(6))
        do {
            let got = try await twelve.dailyCloses(batch.map(\.fetch))
            for b in batch {
                if let c = got[b.fetch] { snap.sparks[b.key] = c }
                aux.sparksAt[b.key] = now
            }
            note("Twelve Data", nil)
        } catch { note("Twelve Data", error) }
        if let btc = try? await coinbase.chart("BTC-USD", .m1, now: now) { snap.sparks["BTC"] = btc.suffix(60).map(\.close) }
        persist()
        return snap
    }

    // MARK: News

    @discardableResult
    public func refreshNews(watchlist: [WatchItem], prefs: Preferences, now: Date = Date()) async -> DashboardSnapshot {
        let client = NewsClient(http: plain, secContact: secContact())
        var feeds = FeedCatalog.feeds.filter { !prefs.mutedPublishers.contains($0.publisher) && (role == .app || $0.core) }
        if role == .app {
            feeds += prefs.customFeeds.map { Feed($0.name, $0.url) }
            if !prefs.mutedPublishers.contains("Yahoo Finance") {
                let s = watchlist.map(\.symbol)
                for i in stride(from: 0, to: s.count, by: 13) { feeds.append(FeedCatalog.yahooTickerFeed(Array(s[i..<min(i + 13, s.count)]))) }
            }
        }
        var raw: [(Article, Set<NewsCategory>)] = [], ok = 0, offline = 0
        var failures: [String: Error] = [:], good = Set<String>()
        for (f, x) in await Self.each(feeds, width: role == .app ? 8 : 3, { try await client.load($0) }) {
            switch x {
            case .success(let a): raw += a.map { ($0, f.hints) }; ok += 1; good.insert(f.publisher)
            case .failure(let e): failures[f.publisher] = e; if e as? DataError == .offline { offline += 1 }
            }
        }
        for p in Set(feeds.map(\.publisher)) { note("News: \(p)", good.contains(p) ? nil : failures[p]) }

        if keys.key(for: .finnhub) != nil {
            // General news carries Reuters and other wires. Company news rotates through the watchlist.
            for cat in role == .app ? ["general", "merger"] : ["general"] {
                if let a = try? await finnhub.marketNews(category: cat) { raw += a.map { ($0, cat == "merger" ? [.mergers] : []) }; ok += 1 }
            }
            if role == .app && !watchlist.isEmpty {
                let fav = watchlist.filter(\.isFavorite) + watchlist.filter { !$0.isFavorite }
                let pick = (0..<min(5, fav.count)).map { fav[(rotation + $0) % fav.count].symbol }
                rotation = (rotation + 5) % fav.count
                let f = finnhub
                for (_, x) in await Self.each(pick, width: 3, { try await f.companyNews($0, days: 3, now: now) }) { if case .success(let a) = x { raw += a.prefix(15).map { ($0, []) } } }
            }
        }
        if ok > 0 {
            let muted = prefs.mutedPublishers
            // Earlier articles stay until they age out, so one failed feed does not empty the list.
            let prior = snap.articles.filter { !muted.contains($0.publisher) }.map { a -> (Article, Set<NewsCategory>) in (a, []) }
            snap.articles = NewsRanker.process(raw.filter { !muted.contains($0.0.publisher) } + prior, watchlist: watchlist, now: now)
            snap.newsUpdated = now
        } else if offline > 0 { snap.isOffline = true }
        persist()
        return snap
    }

    /// News for one company: company feed, SEC filings and matching headlines.
    public func companyNews(_ item: WatchItem, now: Date = Date()) async -> [Article] {
        var raw: [(Article, Set<NewsCategory>)] = snap.articles.filter { $0.tickers.contains(item.symbol) }.map { ($0, []) }
        if let a = try? await finnhub.companyNews(item.symbol, days: 14, now: now) { raw += a.prefix(60).map { ($0, []) } }
        else if let a = try? await NewsClient(http: plain, secContact: nil).load(FeedCatalog.yahooTickerFeed([item.symbol])) {
            raw += a.map { var b = $0; b.tickers = [item.symbol]; return (b, []) }
        }
        if let a = try? await NewsClient(http: plain, secContact: secContact()).filings(item.symbol, name: item.name) { raw += a.map { ($0, []) } }
        return NewsRanker.process(raw, watchlist: [item], now: now, maxAge: 120 * 86_400, limit: 60)
    }

    // MARK: Calendar, earnings, movers

    @discardableResult
    public func refreshCalendar(watchlist: [WatchItem], now: Date = Date()) async -> DashboardSnapshot {
        let c = MarketCalendar(), horizon = now.addingTimeInterval(60 * 86_400), start = MarketCalendar.eastern.startOfDay(for: now).addingTimeInterval(-7 * 86_400)
        if Self.expired(aux.eventsAt, 12 * 3600, now) || snap.events.isEmpty {
            var ev = FOMCSchedule.events(from: start, through: horizon)
            if keys.key(for: .fred) != nil {
                do { ev += ReleaseSpec.events(try await fred.releaseDates(from: c.dayKey(start), through: c.dayKey(horizon))); aux.eventsAt = now }
                catch { note("Economic calendar", error); ev += snap.events.filter { !$0.id.hasPrefix("fomc") } }
            }
            snap.events = ev.sorted { $0.date < $1.date }
        }
        await refreshIndicators(now: now)
        let symbols = Set(watchlist.map(\.symbol))
        if keys.key(for: .finnhub) != nil, Self.expired(aux.earningsAt, 2 * 3600, now) {
            do {
                // The free endpoint limits rows per request, so the range is split into weeks.
                var all: [EarningsItem] = []
                for w in 0..<5 {
                    let a = now.addingTimeInterval(Double(w * 7 - 3) * 86_400), b = a.addingTimeInterval(6 * 86_400)
                    all += try await finnhub.earnings(from: c.dayKey(a), to: c.dayKey(b))
                }
                // Keep watched companies and those large enough to matter to the market.
                var seen = Set<String>()
                snap.earnings = all.filter { symbols.contains($0.symbol) || ($0.revenueEstimate ?? 0) >= 2_000_000_000 }.filter { seen.insert($0.id).inserted }
                aux.earningsAt = now; note("Earnings", nil)
            } catch { note("Earnings", error) }
        }
        await refreshMovers(now: now)
        persist()
        return snap
    }

    private func refreshMovers(now: Date) async {
        if keys.key(for: .alphaVantage) != nil {
            guard Self.expired(aux.moversAt, 3 * 3600, now) || snap.movers?.scope != .usMarket else { return }
            do { snap.movers = try await alpha.movers(); aux.moversAt = now; note("Alpha Vantage", nil); return }
            catch { note("Alpha Vantage", error); if snap.movers?.scope == .usMarket { return } }
        }
        snap.movers = Movers.fromWatchlist(Array(snap.watch.values))
    }

    /// Reads headline indicators. Checked often on release mornings and rarely otherwise.
    private func refreshIndicators(now: Date) async {
        guard keys.key(for: .fred) != nil else { return }
        let justReleased = snap.events.contains { !$0.id.hasPrefix("fomc") && now >= $0.date && now.timeIntervalSince($0.date) < 4 * 3600 }
        guard Self.expired(aux.indicatorsAt, justReleased ? 240 : 6 * 3600, now) else { attach(now: now); return }
        let f = fred
        let specs = ReleaseSpec.all.flatMap(\.indicators)
        var got: [IndicatorReading] = []
        for (s, x) in await Self.each(specs.map { ($0.series, $0.label, $0.units, $0.unit, $0.scale) }, { p in try await f.observations(p.0, limit: 3, units: p.2) }) {
            if case .success(let o) = x, let l = o.last {
                got.append(IndicatorReading(id: s.0, label: s.1, value: l.value * s.4, prior: o.count > 1 ? o[o.count - 2].value * s.4 : nil, unit: s.3, period: l.date))
            }
        }
        if !got.isEmpty {
            let ids = Set(got.map(\.id))
            aux.indicators = aux.indicators.filter { !ids.contains($0.id) } + got
            aux.indicatorsAt = now
        }
        attach(now: now)
    }

    /// Shows the latest published values with the next upcoming event of each kind.
    private func attach(now: Date) {
        for i in snap.events.indices {
            guard let s = ReleaseSpec.all.first(where: { snap.events[i].id.hasPrefix($0.match + "-") }) else { continue }
            snap.events[i].readings = s.indicators.compactMap { k in aux.indicators.first { $0.id == k.series } }
        }
    }
    public func indicators() -> [IndicatorReading] { aux.indicators }

    /// 52-week ranges for alerts, six symbols per pass, refreshed daily.
    public func refreshMetrics(symbols: [String], now: Date = Date()) async -> DashboardSnapshot {
        guard keys.key(for: .finnhub) != nil else { return snap }
        let due = symbols.filter { Self.expired(aux.metricsAt[$0], 24 * 3600, now) }.prefix(6)
        let f = finnhub
        for (s, x) in await Self.each(Array(due), width: 3, { try await f.metrics($0) }) {
            switch x {
            case .success(let m): snap.metrics[s] = m; aux.metricsAt[s] = now
            case .failure(let e): if case DataError.unavailable = e { aux.metricsAt[s] = now }
            }
        }
        persist()
        return snap
    }

    // MARK: Detail screens

    public func chart(_ target: ChartTarget, _ range: ChartRange, now: Date = Date()) async throws -> ChartSeries {
        struct Entry: Codable { var at: Date; var series: ChartSeries }
        let name = "chart-\(target.cacheKey)-\(range.rawValue)".replacingOccurrences(of: ".", with: "_")
        let cached = store.load(Entry.self, name)
        if let c = cached, !Self.expired(c.at, range.cacheLife, now) { return c.series }
        do {
            let s = try await fetchChart(target, range, now: now)
            store.save(Entry(at: now, series: s), name)
            return s
        } catch {
            // An older chart is still real data. Intraday charts are excluded because their dates would mislead.
            if let c = cached, !range.isIntraday, !(error is CancellationError) { return c.series }
            throw error
        }
    }

    private func fetchChart(_ t: ChartTarget, _ r: ChartRange, now: Date) async throws -> ChartSeries {
        switch t {
        case .symbol(let s): return ChartSeries(symbol: s, candles: try await twelve.chart(s, r, now: now), source: "Twelve Data")
        case .market(let i):
            if let p = i.coinbaseProduct { return ChartSeries(symbol: i.id, candles: try await coinbase.chart(p, r, now: now), source: "Coinbase") }
            // Official levels for daily ranges. Intraday uses the tracking ETF.
            if let s = i.fredSeries, !r.isIntraday {
                let start = r.start(from: now).map { MarketCalendar().dayKey($0) }
                let o = try await fred.observations(s, start: start)
                let c = o.compactMap { x in MarketCalendar().date(fromKey: x.date, hour: 16).map { Candle(time: $0, open: x.value, high: x.value, low: x.value, close: x.value) } }
                guard c.count > 1 else { throw DataError.unavailable("No chart data for this period.") }
                return ChartSeries(symbol: i.id, candles: c, source: "FRED", basis: .officialClose)
            }
            guard let p = i.proxySymbol else { throw DataError.unavailable("Intraday data for \(i.shortName) needs a paid feed. Choose 1M or longer.") }
            return ChartSeries(symbol: i.id, candles: try await twelve.chart(p, r, now: now), source: "Twelve Data", basis: .proxy(p))
        }
    }

    public func profile(_ symbol: String) async throws -> CompanyProfile {
        struct Entry: Codable { var at: Date; var p: CompanyProfile }
        let n = "profile-" + symbol.replacingOccurrences(of: ".", with: "_")
        let old = store.load(Entry.self, n)
        if let o = old, !Self.expired(o.at, 7 * 86_400, Date()) { return o.p }
        do { let p = try await finnhub.profile(symbol); store.save(Entry(at: Date(), p: p), n); return p }
        catch { if let o = old { return o.p }; throw error }
    }
    public func metrics(_ symbol: String) async throws -> KeyMetrics {
        if let m = snap.metrics[symbol], !Self.expired(aux.metricsAt[symbol], 24 * 3600, Date()) { return m }
        return try await finnhub.metrics(symbol)
    }
    public func earnings(_ symbol: String, now: Date = Date()) async throws -> [EarningsItem] {
        let c = MarketCalendar()
        return try await finnhub.earnings(from: c.dayKey(now.addingTimeInterval(-370 * 86_400)), to: c.dayKey(now.addingTimeInterval(120 * 86_400)), symbol: symbol)
    }
    public func search(_ text: String) async throws -> [SymbolMatch] { try await finnhub.search(text) }

    /// Checks a key with one inexpensive request.
    public func test(_ p: APIProvider) async -> Result<Void, DataError> {
        do {
            switch p {
            case .finnhub: _ = try await finnhub.quote("AAPL")
            case .twelveData: _ = try await twelve.dailyCloses(["AAPL"])
            case .fred: _ = try await fred.observations("DGS10", limit: 5)
            case .alphaVantage: _ = try await alpha.movers()
            }
            return .success(())
        } catch { return .failure(error as? DataError ?? .unavailable("The check did not finish.")) }
    }

    /// Clears schedules so new keys or settings take effect on the next refresh.
    public func resetSchedules() { let ind = aux.indicators, off = aux.official; aux = Aux(); aux.indicators = ind; aux.official = off; snap.issues = []; persist() }

    // MARK: Alerts

    public func evaluateAlerts(watchlist: [WatchItem], prefs: Preferences, now: Date = Date()) -> [AlertEvent] {
        var x = AlertInput()
        x.quotes = snap.watch.merging(snap.overview) { a, _ in a }
        x.watchlist = Set(watchlist.map(\.symbol))
        x.names = Dictionary(watchlist.map { ($0.symbol, $0.name) }) { a, _ in a }
        x.articles = snap.articles; x.earnings = snap.earnings; x.indicators = aux.indicators; x.metrics = snap.metrics
        let (events, ledger) = AlertEngine.evaluate(x, prefs: prefs, ledger: store.load(AlertLedger.self, "ledger") ?? AlertLedger(), now: now)
        store.save(ledger, "ledger")
        if !events.isEmpty {
            let history = (events + (store.load([AlertEvent].self, "alert-history") ?? [])).prefix(100)
            store.save(Array(history), "alert-history")
        }
        return events
    }
    public nonisolated func alertHistory() -> [AlertEvent] { store.load([AlertEvent].self, "alert-history") ?? [] }
    public nonisolated func clearAlertHistory() { store.remove("alert-history") }
}

public enum ChartTarget: Hashable, Sendable {
    case symbol(String)
    case market(Instrument)
    var cacheKey: String { switch self { case .symbol(let s): return s; case .market(let i): return "mkt" + i.id } }
}
