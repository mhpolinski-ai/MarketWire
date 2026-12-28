import XCTest
@testable import MarketWireCore

final class NewsTests: XCTestCase {
    let now = MarketCalendar().date(2026, 12, 28, 12)
    func art(_ t: String, _ pub: String = "CNBC", ago: Double = 0.5, url: String? = nil, tickers: [String] = []) -> Article {
        Article(title: t, url: URL(string: url ?? "https://x.com/\(abs(t.hashValue))-\(pub.count)")!, publisher: pub, published: now.addingTimeInterval(-ago * 3600), tickers: tickers)
    }
    func classify(_ t: String, _ pub: String = "CNBC") -> Article { NewsClassifier(watchlist: WatchItem.defaults).classify(art(t, pub), now: now) }

    func testRSSParsing() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>Feed</title><link>https://feed.example</link>
        <item><title><![CDATA[Fed&#8217;s rates &amp; stocks]]></title><link>https://a.com/1?mod=rss</link><description>&lt;p&gt;Body &lt;b&gt;bold&lt;/b&gt;&lt;/p&gt;</description><pubDate>Mon, 28 Dec 2026 14:05:00 GMT</pubDate><media:title>Wrong</media:title></item>
        <item><title>Eastern</title><guid>https://a.com/2</guid><pubDate>Mon, 28 Dec 2026 09:05:00 EST</pubDate></item>
        <item><title>No date</title><link>https://a.com/3</link></item>
        <item><title>Bad link</title><link>javascript:alert(1)</link><pubDate>Mon, 28 Dec 2026 14:05:00 GMT</pubDate></item>
        </channel></rss>
        """
        let a = NewsClient.articles(Data(xml.utf8), feed: Feed("CNBC", "https://f"))
        XCTAssertEqual(a.count, 2)
        XCTAssertEqual(a[0].title, "Fed\u{2019}s rates & stocks"); XCTAssertEqual(a[0].summary, "Body bold")
        XCTAssertEqual(a[0].published, a[1].published)
    }

    func testAtomParsing() {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>EDGAR</title><entry><title>8-K</title><link href="https://www.sec.gov/x" rel="alternate"/><summary type="html">&lt;b&gt;Items:&lt;/b&gt; 2.02 and 9.01</summary><updated>2026-12-22T16:31:02-05:00</updated></entry></feed>
        """
        let i = FeedParser.parse(Data(xml.utf8))
        XCTAssertEqual(i.count, 1); XCTAssertEqual(i[0].link, "https://www.sec.gov/x"); XCTAssertNotNil(FeedParser.date(i[0].date))
    }

    func testMalformedFeedDoesNotCrash() {
        XCTAssertTrue(FeedParser.parse(Data("<html><body>blocked".utf8)).isEmpty)
        XCTAssertTrue(FeedParser.parse(Data()).isEmpty)
    }

    func testCategories() {
        let cases: [(String, NewsCategory)] = [
            ("Fed holds interest rates steady as inflation cools", .fed), ("Chevron to acquire rival in $53 billion deal", .mergers),
            ("KKR raises $20 billion private equity fund", .privateEquity), ("Goldman leads dealmaking rebound on Wall Street", .investmentBanking),
            ("Stripe files to go public in long-awaited IPO", .ipos), ("Nike beats estimates as quarterly profit rises", .earnings),
            ("Treasury yields climb to 4.5%", .rates), ("Consumer prices rose 0.3% in November", .economy), ("Oil slides as OPEC+ raises output", .energy),
            ("Bitcoin tops $150,000", .crypto), ("China retaliates with new tariffs", .geopolitics), ("European shares close higher", .globalMarkets),
            ("Family offices shift toward private banking", .wealthManagement), ("S&P 500 closes at record high", .usMarkets), ("Nvidia unveils new AI chip", .technology)]
        for (t, c) in cases { XCTAssertTrue(classify(t).categories.contains(c), "\(t) -> \(classify(t).categories)") }
        XCTAssertFalse(classify("Federated Hermes opens office in Fedora").categories.contains(.fed))
        XCTAssertFalse(classify("Retailer said sales were strong").categories.contains(.technology))
    }

    func testTickers() {
        XCTAssertEqual(classify("Apple and Microsoft rally").tickers, ["AAPL", "MSFT"])
        XCTAssertEqual(classify("Growers see record apple harvest").tickers, [])
        XCTAssertEqual(classify("Acme Corp (NASDAQ: ACME) reports").tickers, ["ACME"])
        XCTAssertEqual(classify("Citi raises target for S&P 500").tickers, ["C"])
        XCTAssertEqual(classify("Cities brace for a shell shortage").tickers, [])
        XCTAssertTrue(classify("Tesla recalls cars").categories.contains(.watchlist))
    }

    func testBreakingNeedsImpactAndRecency() {
        XCTAssertTrue(classify("Fed cuts interest rates by half a point in emergency meeting", "Reuters").categories.contains(.breaking))
        XCTAssertFalse(classify("Best stocks to buy for retirement: how to invest").categories.contains(.breaking))
        let old = NewsClassifier(watchlist: []).classify(art("Fed cuts interest rates in emergency meeting", ago: 10), now: now)
        XCTAssertFalse(old.categories.contains(.breaking))
        let minor = classify("Federal Reserve Board announces termination of enforcement action", "Federal Reserve")
        XCTAssertFalse(minor.categories.contains(.breaking))
        XCTAssertTrue(classify("Federal Reserve issues FOMC statement", "Federal Reserve").categories.contains(.breaking))
    }

    func testDeduplication() {
        let r = NewsRanker.dedupe([
            art("Chevron agrees to buy Hess in $53 billion all-stock deal", "MarketWatch"),
            art("Chevron to buy Hess in $53 billion all-stock deal", "Reuters"),
            art("Stocks rise 2% after inflation report cools", "CNBC"),
            art("Stocks rise 5% after inflation report cools", "CNBC", url: "https://x.com/z"),
            art("Same link", url: "https://www.a.com/s?utm_source=x"), art("Same link, retitled later today", url: "http://a.com/s/")])
        XCTAssertEqual(r.count, 4, "\(r.map(\.title))")
        let deal = r.first { $0.title.contains("Chevron") }!
        XCTAssertEqual(deal.publisher, "Reuters"); XCTAssertEqual(deal.alsoReportedBy, ["MarketWatch"])
    }

    func testRankingAndPublisherSpread() {
        let list = (0..<6).map { art("Bloomberg item number \($0) about markets", "Bloomberg", ago: 0.1) } + [art("CNBC item", ago: 1)]
        let c = NewsClassifier(watchlist: []); let a = list.map { c.classify($0, now: now) }
        XCTAssertTrue(NewsRanker.top(a, count: 3, now: now).contains { $0.publisher == "CNBC" })
        XCTAssertEqual(NewsRanker.top(a, count: 50, now: now).count, 7)
    }

    func testFutureAndStaleItemsDropped() {
        let r = NewsRanker.process([(art("From the future", ago: -5), []), (art("Ancient", ago: 24 * 30), []), (art("Good one"), [])], watchlist: [], now: now)
        XCTAssertEqual(r.map(\.title), ["Good one"])
    }
    func testProcessingIsStable() {
        let first = NewsRanker.process([(art("Fed cuts interest rates in surprise move", "Reuters"), [.fed]), (art("Fed cuts interest rates in a surprise move", "CNBC"), [])], watchlist: WatchItem.defaults, now: now)
        let again = NewsRanker.process(first.map { ($0, []) }, watchlist: WatchItem.defaults, now: now)
        XCTAssertEqual(first, again)
    }
    func testRefusedFeedDoesNotBlameAKeyOrPlan() async {
        for code in [401, 403] {
            let c = NewsClient(http: HTTPClient(transport: FakeNet { _ in (code, "") }, retries: 0), secContact: nil)
            do { _ = try await c.load(Feed("CNBC", "https://a.com/feed")); XCTFail("Expected an error") }
            catch { XCTAssertEqual(error as? DataError, .unavailable("CNBC declined the request for its public feed. Other sources are still shown.")) }
        }
    }
}
