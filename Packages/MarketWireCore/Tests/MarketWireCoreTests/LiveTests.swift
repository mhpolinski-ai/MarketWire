import XCTest
@testable import MarketWireCore

/// Contacts the real sources. Skipped unless MW_LIVE=1 is set. Optional: FINNHUB_KEY, TWELVE_KEY, FRED_KEY, SEC_CONTACT.
final class LiveTests: XCTestCase {
    let env = ProcessInfo.processInfo.environment
    override func setUpWithError() throws { try XCTSkipUnless(env["MW_LIVE"] == "1", "Set MW_LIVE=1 to contact real sources") }
    var http: HTTPClient { HTTPClient(transport: URLSessionTransport(), retries: 1) }

    func testFeeds() async {
        let c = NewsClient(http: http, secContact: env["SEC_CONTACT"])
        var bad: [String] = []
        let feeds = FeedCatalog.feeds + [FeedCatalog.yahooTickerFeed(["JPM", "BRK.B"])]
        for (f, r) in await MarketService.each(feeds, width: 6, { try await c.load($0) }) {
            switch r {
            case .success(let a):
                let newest = a.map(\.published).max()!
                // Official releases can be weeks apart. A news feed quiet for a week has been abandoned.
                let stale = f.publisher != "Federal Reserve" && newest < Date().addingTimeInterval(-7 * 86_400)
                print("LIVE \(stale ? "STALE" : "ok  ") \(f.publisher) \(a.count) items, newest \(Fmt.stamp(newest)): \(f.url)"); if stale { bad.append(f.url) }
            case .failure(let e): print("LIVE FAIL \(f.publisher) \(e): \(f.url)"); if f.publisher != "SEC" { bad.append(f.url) }
            }
        }
        XCTAssertTrue(bad.isEmpty, "\(bad)")
    }
    func testBitcoin() async throws {
        let c = CoinbaseClient(http: http), q = try await c.quote(MarketCatalog.bitcoin)
        print("LIVE bitcoin", Fmt.number(q.price), Fmt.percent(q.changePercent)); XCTAssertGreaterThan(q.price, 100)
        for r in ChartRange.allCases where r != .max { let k = try await c.chart("BTC-USD", r); print("LIVE btc chart", r.rawValue, k.count); XCTAssertGreaterThan(k.count, r == .ytd ? 0 : 20) }
    }
    func testTreasury() async throws {
        let (q, s) = try await TreasuryClient(http: http).tenYear()
        print("LIVE 10-year", q.price, Fmt.stamp(q.marketTime), s.count); XCTAssert((0.1...20).contains(q.price))
    }
    func testKeyedProviders() async throws {
        var k: [APIProvider: String] = [:]
        k[.finnhub] = env["FINNHUB_KEY"]; k[.twelveData] = env["TWELVE_KEY"]; k[.fred] = env["FRED_KEY"]
        try XCTSkipIf(k.isEmpty, "No keys supplied")
        let s = MarketService(store: FileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), keys: MemoryKeyStore(k))
        for p in k.keys.sorted(by: { $0.rawValue < $1.rawValue }) { let r = await s.test(p); print("LIVE", p.name, r); if case .failure(let e) = r { XCTFail("\(p.name): \(e)") } }
        let snap = await s.refreshCalendar(watchlist: WatchItem.defaults)
        for e in snap.events.prefix(12) { print("LIVE event", Fmt.stamp(e.date), e.title, e.readings.map { $0.formatted($0.value) }) }
        print("LIVE earnings", snap.earnings.count, snap.issues)
    }
}
