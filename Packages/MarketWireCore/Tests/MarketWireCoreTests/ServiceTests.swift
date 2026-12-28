import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MarketWireCore

/// Fixture values below are test inputs only. They are not shipped in the app.
final class FakeNet: HTTPTransport, @unchecked Sendable {
    typealias Reply = (Int, String)
    private let lock = NSLock()
    private var _log: [URLRequest] = []
    var handler: (URLRequest) throws -> Reply
    init(_ h: @escaping (URLRequest) throws -> Reply) { handler = h }
    var log: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _log }
    private func add(_ r: URLRequest) { lock.lock(); _log.append(r); lock.unlock() }
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        add(r)
        let (c, b) = try handler(r)
        return (Data(b.utf8), HTTPURLResponse(url: r.url!, statusCode: c, httpVersion: nil, headerFields: nil)!)
    }
}

final class ServiceTests: XCTestCase {
    let cal = MarketCalendar()
    var now: Date { cal.date(2026, 12, 28, 12) }
    func store() -> FileStore { FileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }
    let allKeys = MemoryKeyStore([.finnhub: "FH", .twelveData: "TD", .fred: "FR"])

    func online(_ r: URLRequest) throws -> FakeNet.Reply {
        let u = r.url!.absoluteString
        if u.contains("finnhub.io/api/v1/quote") {
            if u.contains("symbol=ZZZZ") { return (200, #"{"c":0,"d":null,"dp":null,"h":0,"l":0,"o":0,"pc":0,"t":0}"#) }
            return (200, #"{"c":101,"d":1,"dp":1,"h":102,"l":99,"o":100,"pc":100,"t":\#(Int(now.timeIntervalSince1970))}"#)
        }
        if u.contains("/news") && u.contains("finnhub") { return (200, #"[{"category":"x","datetime":\#(Int(now.timeIntervalSince1970) - 600),"headline":"Fed cuts interest rates","id":1,"image":"","related":"","source":"Reuters","summary":"","url":"https://r.com/1"}]"#) }
        if u.contains("calendar/earnings") { return (200, #"{"earningsCalendar":[{"date":"2027-01-14","epsActual":null,"epsEstimate":4.8,"hour":"bmo","quarter":4,"revenueActual":null,"revenueEstimate":45000000000,"symbol":"JPM","year":2026},{"date":"2027-01-14","epsActual":null,"epsEstimate":0.1,"hour":"","quarter":4,"revenueActual":null,"revenueEstimate":1000,"symbol":"TINY","year":2026}]}"#) }
        if u.contains("releases/dates") { return (200, #"{"release_dates":[{"release_id":10,"release_name":"Consumer Price Index","date":"2027-01-13"},{"release_id":1,"release_name":"Something Else","date":"2027-01-13"}]}"#) }
        if u.contains("series/observations") { return (200, #"{"observations":[{"date":"2026-12-25","value":"."},{"date":"2026-12-24","value":"72.00"},{"date":"2026-12-23","value":"70.00"}]}"#) }
        if u.contains("coinbase") { return (200, #"{"open":"100000","high":"103000","low":"99000","last":"102000","volume":"1"}"#) }
        if u.contains("rss") || u.contains("feeds") { return (200, "<rss><channel><item><title>Oil slides as OPEC meets</title><link>https://n.com/1</link><pubDate>Mon, 28 Dec 2026 16:00:00 GMT</pubDate></item></channel></rss>") }
        return (404, "")
    }

    func testPricesFromAllSources() async {
        let net = FakeNet(online)
        let s = MarketService(store: store(), keys: allKeys, transport: net, backoff: 0)
        let snap = await s.refreshPrices(watch: ["JPM", "ZZZZ"], now: now)
        XCTAssertEqual(snap.overview["SPX"]?.basis, .proxy("SPY")); XCTAssertEqual(snap.overview["SPX"]?.reference?.value, 72)
        XCTAssertEqual(snap.overview["VIX"]?.basis, .officialClose); XCTAssertEqual(snap.overview["VIX"]?.change ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(snap.overview["BTC"]?.changePercent ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(snap.overview.count, 11)
        XCTAssertNotNil(snap.watch["JPM"]); XCTAssertNil(snap.watch["ZZZZ"], "Uncovered symbols must not show a zero price")
        XCTAssertTrue(snap.issues.isEmpty, "\(snap.issues)")
        for r in net.log where r.url!.host == "finnhub.io" { XCTAssertFalse(r.url!.absoluteString.contains("FH")) }
    }

    func testOfficialCloseMode() async {
        let s = MarketService(store: store(), keys: allKeys, transport: FakeNet(online), backoff: 0)
        let snap = await s.refreshPrices(watch: [], indexMode: .officialClose, now: now)
        XCTAssertEqual(snap.overview["SPX"]?.basis, .officialClose); XCTAssertEqual(snap.overview["GOLD"]?.basis, .proxy("GLD"))
    }

    func testOfflineKeepsLastRealData() async {
        let st = store(), net = FakeNet(online)
        let s = MarketService(store: st, keys: allKeys, transport: net, backoff: 0)
        _ = await s.refreshPrices(watch: ["JPM"], now: now)
        net.handler = { _ in throw URLError(.notConnectedToInternet) }
        let later = now.addingTimeInterval(4 * 3600)
        let snap = await s.refreshPrices(watch: ["JPM"], now: later)
        XCTAssertTrue(snap.isOffline); XCTAssertEqual(snap.watch["JPM"]?.price, 101); XCTAssertEqual(snap.updated, now)
        let reopened = await MarketService(store: st, keys: allKeys, transport: net).snapshot()
        XCTAssertEqual(reopened.watch["JPM"]?.price, 101); XCTAssertTrue(reopened.isOffline)
        net.handler = online
        let back = await s.refreshPrices(watch: ["JPM"], now: later); XCTAssertFalse(back.isOffline)
    }

    func testNoKeysShowsNothingInvented() async {
        let s = MarketService(store: store(), keys: MemoryKeyStore(), transport: FakeNet { _ in (503, "") }, backoff: 0)
        let snap = await s.refreshPrices(watch: ["JPM"], now: now)
        XCTAssertTrue(snap.isEmpty); XCTAssertTrue(snap.issues.contains { $0.message.contains("free Finnhub key") })
    }

    func testRetryThenSuccessAndNoRetryOnBadKey() async throws {
        nonisolated(unsafe) var n = 0
        let net = FakeNet { _ in n += 1; return n < 3 ? (503, "") : (200, "ok") }
        let d = try await HTTPClient(transport: net, retries: 2, backoff: 0).get("https://a.com")
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "ok"); XCTAssertEqual(net.log.count, 3)
        let bad = FakeNet { _ in (401, "") }
        do { _ = try await HTTPClient(transport: bad, retries: 2, backoff: 0).get("https://a.com"); XCTFail() }
        catch { XCTAssertEqual(error as? DataError, .invalidKey("a.com")); XCTAssertEqual(bad.log.count, 1) }
    }

    func testRateLimiter() async {
        let l = RateLimiter(perMinute: 3, perDay: 5), t = now
        for _ in 0..<3 { let d = await l.delay(cost: 1, now: t); XCTAssertEqual(d, 0); await l.record(cost: 1, now: t) }
        let w = await l.delay(cost: 1, now: t.addingTimeInterval(20)); XCTAssertEqual(w ?? 0, 40, accuracy: 0.01)
        let z = await l.delay(cost: 2, now: t.addingTimeInterval(61)); XCTAssertEqual(z, 0); await l.record(cost: 2, now: t.addingTimeInterval(61))
        let full = await l.delay(cost: 1, now: t.addingTimeInterval(200)); XCTAssertNil(full)
        let tomorrow = await l.delay(cost: 1, now: t.addingTimeInterval(86_400)); XCTAssertEqual(tomorrow, 0)
    }

    func testNewsMergesAndMutes() async {
        let s = MarketService(store: store(), keys: allKeys, transport: FakeNet(online), backoff: 0)
        var p = Preferences()
        let a = await s.refreshNews(watchlist: WatchItem.defaults, prefs: p, now: now).articles
        XCTAssertEqual(a.count, 2); XCTAssertTrue(a.contains { $0.publisher == "Reuters" && $0.categories.contains(.fed) })
        p.mutedPublishers = ["Reuters"]
        let b = await s.refreshNews(watchlist: [], prefs: p, now: now).articles
        XCTAssertFalse(b.contains { $0.publisher == "Reuters" })
    }

    func testCalendarAndEarnings() async {
        let s = MarketService(store: store(), keys: allKeys, transport: FakeNet(online), backoff: 0)
        let snap = await s.refreshCalendar(watchlist: WatchItem.defaults, now: now)
        XCTAssertEqual(snap.events.map(\.title), ["Consumer Price Index (CPI)", "FOMC Rate Decision"])
        XCTAssertEqual(snap.events[0].readings.count, 2)
        XCTAssertEqual(snap.earnings.map(\.symbol), ["JPM"])
    }

    func testTwelveDataShapes() throws {
        let row = #"{"datetime":"2026-12-28 09:30:00","open":"1.0","high":"2.0","low":"0.5","close":"1.5","volume":"10"}"#
        let ok = try JSONDecoder().decode(TwelveDataClient.Series.self, from: Data(#"{"meta":{},"values":[\#(row)],"status":"ok"}"#.utf8))
        let c = try TwelveDataClient.candles(ok)
        XCTAssertEqual(c[0].time, cal.date(2026, 12, 28, 9, 30)); XCTAssertEqual(c[0].close, 1.5)
        let err = try JSONDecoder().decode(TwelveDataClient.Series.self, from: Data(#"{"code":429,"message":"limit","status":"error"}"#.utf8))
        XCTAssertThrowsError(try TwelveDataClient.candles(err)) { XCTAssertEqual($0 as? DataError, .rateLimited("Twelve Data")) }
    }

    func testCoinbaseChartPagesWithoutDuplicates() async throws {
        let net = FakeNet { r in
            let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let f = ISO8601DateFormatter(), g = 86_400.0
            let a = f.date(from: q.first { $0.name == "start" }!.value!)!.timeIntervalSince1970, b = f.date(from: q.first { $0.name == "end" }!.value!)!.timeIntervalSince1970
            let rows = stride(from: (b / g).rounded(.down) * g, through: a, by: -g).map { "[\(Int($0)),1,3,2,2.5,9]" }
            XCTAssertLessThanOrEqual(rows.count, 300)
            return (200, "[" + rows.joined(separator: ",") + "]")
        }
        let c = try await CoinbaseClient(http: HTTPClient(transport: net)).chart("BTC-USD", .y1, now: now)
        XCTAssertEqual(net.log.count, 2); XCTAssertGreaterThan(c.count, 360); XCTAssertEqual(Set(c.map(\.time)).count, c.count); XCTAssertEqual(c[0].open, 2)
    }

    func testTreasuryXML() async throws {
        let net = FakeNet { r in
            guard r.url!.absoluteString.contains("202612") else { return (200, "<feed/>") }
            func e(_ d: String, _ v: String) -> String { "<entry><content><m:properties><d:NEW_DATE m:type=\"Edm.DateTime\">\(d)T00:00:00</d:NEW_DATE><d:BC_10YEAR>\(v)</d:BC_10YEAR><d:BC_30YEARDISPLAY>9</d:BC_30YEARDISPLAY></m:properties></content></entry>" }
            return (200, "<feed xmlns:m=\"m\" xmlns:d=\"d\">" + e("2026-12-23", "4.10") + e("2026-12-24", "4.15") + "</feed>")
        }
        let (q, _) = try await TreasuryClient(http: HTTPClient(transport: net)).tenYear(now: now)
        XCTAssertEqual(q.price, 4.15); XCTAssertEqual(Fmt.change(q, assetClass: .yield), "+5 bps")
    }

    func testMoversFilterAndErrors() throws {
        let j = #"{"last_updated":"x","top_gainers":[{"ticker":"ABC","price":"12.5","change_amount":"1","change_percentage":"8.7%","volume":"1"},{"ticker":"PENNY","price":"0.4","change_amount":"1","change_percentage":"300%","volume":"1"},{"ticker":"XY+W","price":"9","change_amount":"1","change_percentage":"99%","volume":"1"}],"top_losers":[]}"#
        XCTAssertEqual(try AlphaVantageClient.movers(JSONDecoder().decode(AlphaVantageClient.R.self, from: Data(j.utf8))).gainers.map(\.symbol), ["ABC"])
        XCTAssertThrowsError(try AlphaVantageClient.movers(JSONDecoder().decode(AlphaVantageClient.R.self, from: Data(#"{"Information":"limit"}"#.utf8))))
    }

    func testStreamedTrades() async {
        let t = FinnhubClient.parseTrades(Data(#"{"type":"trade","data":[{"p":10,"s":"SPY","t":1000,"v":1},{"p":11,"s":"SPY","t":2000,"v":1}]}"#.utf8))
        XCTAssertEqual(t["SPY"]?.price, 11)
        XCTAssertTrue(FinnhubClient.parseTrades(Data(#"{"type":"ping"}"#.utf8)).isEmpty)
        let s = MarketService(store: store(), keys: allKeys, transport: FakeNet(online), backoff: 0)
        _ = await s.refreshPrices(watch: ["SPY"], now: now)
        let snap = await s.apply(trades: ["SPY": (103, now.addingTimeInterval(5))])
        XCTAssertEqual(snap.watch["SPY"]?.price, 103); XCTAssertEqual(snap.overview["SPX"]?.price, 103)
    }
}
