import XCTest
@testable import MarketWireCore

final class AlertTests: XCTestCase {
    let cal = MarketCalendar()
    var now: Date { cal.date(2026, 12, 28, 12) }
    func quote(_ s: String, _ p: Double, _ pc: Double, at: Date? = nil) -> Quote { Quote(symbol: s, price: p, previousClose: pc, marketTime: at ?? now, fetchedAt: now, source: "t") }
    func input(_ q: [Quote] = [], _ a: [Article] = []) -> AlertInput {
        var x = AlertInput(); x.quotes = Dictionary(uniqueKeysWithValues: q.map { ($0.symbol, $0) }); x.articles = a; x.watchlist = ["JPM", "AAPL"]; return x
    }
    func news(_ t: String, _ pub: String = "Reuters", ago: Double = 0.2) -> Article {
        NewsClassifier(watchlist: WatchItem.defaults).classify(Article(title: t, url: URL(string: "https://x.com/\(abs(t.hashValue))\(pub)".replacingOccurrences(of: " ", with: ""))!, publisher: pub, published: now.addingTimeInterval(-ago * 3600)), now: now)
    }

    func testMoveAlertsOncePerLevel() {
        let p = Preferences()
        var r = AlertEngine.evaluate(input([quote("JPM", 104.5, 100)]), prefs: p, ledger: .init(), now: now)
        XCTAssertEqual(r.events.map(\.title), ["JPM +4.50%"])
        r = AlertEngine.evaluate(input([quote("JPM", 105, 100)]), prefs: p, ledger: r.ledger, now: now); XCTAssertTrue(r.events.isEmpty)
        r = AlertEngine.evaluate(input([quote("JPM", 113, 100)]), prefs: p, ledger: r.ledger, now: now); XCTAssertEqual(r.events.count, 1)
        r = AlertEngine.evaluate(input([quote("JPM", 109, 100)]), prefs: p, ledger: r.ledger, now: now); XCTAssertTrue(r.events.isEmpty, "Falling back through a level must not alert again")
    }
    func testOldPricesNeverAlert() {
        XCTAssertTrue(AlertEngine.evaluate(input([quote("JPM", 150, 100, at: cal.date(2026, 12, 24, 13))]), prefs: Preferences(), ledger: .init(), now: now).events.isEmpty)
    }
    func testQuietHoursHoldThenDeliver() {
        var p = Preferences(); p.quietStart = ClockTime(11, 0); p.quietEnd = ClockTime(13, 0)
        let x = input([quote("JPM", 110, 100)])
        let r = AlertEngine.evaluate(x, prefs: p, ledger: .init(), now: now); XCTAssertTrue(r.events.isEmpty)
        XCTAssertEqual(AlertEngine.evaluate(x, prefs: p, ledger: r.ledger, now: now.addingTimeInterval(3600)).events.count, 1)
        XCTAssertTrue(Preferences().isQuiet(at: cal.date(2026, 12, 28, 23))); XCTAssertTrue(Preferences().isQuiet(at: cal.date(2026, 12, 28, 6, 29))); XCTAssertFalse(Preferences().isQuiet(at: cal.date(2026, 12, 28, 6, 30)))
    }
    func testCustomRules() {
        var p = Preferences(); p.alerts = []
        p.rules = [.init(symbol: "JPM", condition: .above, value: 300), .init(symbol: "JPM", condition: .below, value: 100), .init(symbol: "AAPL", condition: .percentMove, value: 2), .init(symbol: "AAPL", condition: .above, value: 1, enabled: false)]
        let r = AlertEngine.evaluate(input([quote("JPM", 300, 299), quote("AAPL", 97, 100)]), prefs: p, ledger: .init(), now: now)
        XCTAssertEqual(Set(r.events.compactMap(\.symbol)), ["JPM", "AAPL"]); XCTAssertEqual(r.events.count, 2)
    }
    func testSameStoryFromTwoPublishersAlertsOnce() {
        let r = AlertEngine.evaluate(input([], [news("Fed cuts interest rates by quarter point in split vote")]), prefs: Preferences(), ledger: .init(), now: now)
        XCTAssertEqual(r.events.count, 1)
        XCTAssertTrue(AlertEngine.evaluate(input([], [news("Fed cuts interest rates by a quarter point in split vote", "Bloomberg")]), prefs: Preferences(), ledger: r.ledger, now: now).events.isEmpty)
        XCTAssertTrue(AlertEngine.evaluate(input([], [news("Fed cuts interest rates by half point", ago: 2.5)]), prefs: Preferences(), ledger: .init(), now: now).events.isEmpty)
    }
    func testEarningsAndIndicators() {
        var x = input()
        x.earnings = [EarningsItem(symbol: "JPM", date: "2026-12-28", epsEstimate: 4, epsActual: 4.5), EarningsItem(symbol: "XYZ", date: "2026-12-28", epsEstimate: 1, epsActual: 2), EarningsItem(symbol: "AAPL", date: "2026-12-28", epsEstimate: 1)]
        x.indicators = [IndicatorReading(id: "CPIAUCSL", label: "CPI, year over year", value: 2.9, prior: 3, unit: "%", period: "2026-11-01")]
        var r = AlertEngine.evaluate(x, prefs: Preferences(), ledger: .init(), now: now)
        XCTAssertEqual(r.events.map(\.title), ["JPM beats estimates"], "The first indicator reading only sets a baseline")
        x.indicators[0].period = "2026-12-01"
        var quiet = Preferences(); quiet.quietStart = ClockTime(11, 0); quiet.quietEnd = ClockTime(13, 0)
        r = AlertEngine.evaluate(x, prefs: quiet, ledger: r.ledger, now: now); XCTAssertTrue(r.events.isEmpty)
        r = AlertEngine.evaluate(x, prefs: Preferences(), ledger: r.ledger, now: now)
        XCTAssertEqual(r.events.map(\.body), ["CPI, year over year: 2.9%, prior 3.0%"])
    }
    func test52WeekAndCap() {
        var x = input([quote("JPM", 101, 100)]); var m = KeyMetrics(symbol: "JPM"); m.high52 = 100.5; x.metrics = ["JPM": m]
        XCTAssertEqual(AlertEngine.evaluate(x, prefs: Preferences(), ledger: .init(), now: now).events.map(\.title), ["JPM 52-week high"])
        x.watchlist = Set((0..<20).map { "S\($0)" }); x.quotes = Dictionary(uniqueKeysWithValues: x.watchlist.map { ($0, quote($0, 90, 100)) })
        let r = AlertEngine.evaluate(x, prefs: Preferences(), ledger: .init(), now: now); XCTAssertEqual(r.events.count, AlertEngine.maxPerPass)
        XCTAssertTrue(AlertEngine.evaluate(x, prefs: Preferences(), ledger: r.ledger, now: now).events.isEmpty)
    }
    func testBriefingsSkipHolidaysAndStayUnderSystemLimit() {
        var p = Preferences(); for i in p.briefings.indices { p.briefings[i].enabled = true }
        let s = BriefingComposer.upcoming(p, from: cal.date(2026, 12, 31, 12, 30))
        XCTAssertEqual(s.first?.kind, .close); XCTAssertFalse(s.contains { cal.dayKey($0.date) == "2027-01-01" }); XCTAssertLessThan(s.count, 50)
        XCTAssertEqual(Set(s.map(\.id)).count, s.count)
    }
    func testBriefingNeverUsesOldData() {
        var d = DashboardSnapshot(); d.updated = now; d.overview["SPX"] = quote("SPX", 101, 100)
        XCTAssertTrue(BriefingComposer.body(.midday, snapshot: d, deliverAt: now).contains("S&P 500 +1.00%"))
        XCTAssertEqual(BriefingComposer.body(.close, snapshot: d, deliverAt: now.addingTimeInterval(4 * 3600)), BriefingComposer.placeholder)
    }
}

final class SyncTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000), t1 = Date(timeIntervalSince1970: 2_000_000)
    func art(_ n: Int) -> Article { Article(title: "T\(n)", url: URL(string: "https://x.com/\(n)")!, publisher: "P", published: t0) }

    func testNewDeviceDoesNotOverwriteEdits() {
        var a = Library(); a.watchlist = Stamped([WatchItem("JPM", "JPMorgan", group: "Financials")], updated: t0)
        let fresh = Library()
        XCTAssertEqual(fresh.merged(with: a).watchlist.value.count, 1); XCTAssertEqual(a.merged(with: fresh), fresh.merged(with: a))
    }
    func testIndependentEditsBothSurviveAndDeletesPropagate() {
        var a = Library(), b = Library()
        a.toggleSaved(art(1), now: t0); b.toggleSaved(art(2), now: t0); b.preferences.value.theme = .navy; b.preferences.updated = t1
        var m = a.merged(with: b)
        XCTAssertEqual(m.savedArticles.count, 2); XCTAssertEqual(m.preferences.value.theme, .navy)
        m.toggleSaved(art(1), now: t1)
        XCTAssertFalse(a.merged(with: m).isSaved(art(1))); XCTAssertFalse(m.merged(with: a).isSaved(art(1)))
    }
    func testRoundTripAndOldFiles() throws {
        var a = Library(); a.toggleSaved(art(1), now: t0)
        XCTAssertEqual(try Library.decode(a.encoded()), a)
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"theme":"navy","refreshSeconds":"bad","unknown":1}"#.utf8))
        XCTAssertEqual(p.theme, .navy); XCTAssertEqual(p.refreshSeconds, 60)
    }
    func testDefaultWatchlist() { XCTAssertEqual(WatchItem.defaults.count, 26); XCTAssertEqual(Set(WatchItem.defaults.map(\.symbol)).count, 26) }
    func testReorderWithinGroup() {
        let l = [WatchItem("A", "", group: "x"), WatchItem("B", "", group: "y"), WatchItem("C", "", group: "x"), WatchItem("D", "", group: "x")]
        XCTAssertEqual(l.moving(in: ["A", "C", "D"], from: [0], to: 3).map(\.symbol), ["C", "B", "D", "A"])
        XCTAssertEqual(l.moving(in: ["A", "C", "D"], from: [2], to: 0).map(\.symbol), ["D", "B", "A", "C"])
    }
}
