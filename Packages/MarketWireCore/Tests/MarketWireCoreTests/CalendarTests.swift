import XCTest
@testable import MarketWireCore

final class CalendarTests: XCTestCase {
    let c = MarketCalendar()

    func testPublishedHolidays() {
        // NYSE published closures.
        let known: [Int: Set<String>] = [
            2024: ["2024-01-01", "2024-01-15", "2024-02-19", "2024-03-29", "2024-05-27", "2024-06-19", "2024-07-04", "2024-09-02", "2024-11-28", "2024-12-25"],
            2025: ["2025-01-01", "2025-01-20", "2025-02-17", "2025-04-18", "2025-05-26", "2025-06-19", "2025-07-04", "2025-09-01", "2025-11-27", "2025-12-25"],
            2026: ["2026-01-01", "2026-01-19", "2026-02-16", "2026-04-03", "2026-05-25", "2026-06-19", "2026-07-03", "2026-09-07", "2026-11-26", "2026-12-25"],
            2027: ["2027-01-01", "2027-01-18", "2027-02-15", "2027-03-26", "2027-05-31", "2027-06-18", "2027-07-05", "2027-09-06", "2027-11-25", "2027-12-24"]
        ]
        for (y, days) in known { XCTAssertEqual(Set(c.holidays(in: y).keys), days, "\(y)") }
        // January 1, 2022 was a Saturday and the exchange stayed open on Friday, December 31.
        XCTAssertTrue(c.isTradingDay(c.date(2021, 12, 31)))
        XCTAssertEqual(c.holidays(in: 2022).count, 9)
    }

    func testEarlyCloses() {
        for d in [(2024, 7, 3), (2024, 11, 29), (2024, 12, 24), (2025, 7, 3), (2025, 11, 28), (2025, 12, 24), (2026, 11, 27), (2026, 12, 24), (2027, 11, 26)] {
            XCTAssertTrue(c.isEarlyClose(c.date(d.0, d.1, d.2)), "\(d)")
        }
        XCTAssertFalse(c.isEarlyClose(c.date(2026, 7, 3)))
        XCTAssertFalse(c.isEarlyClose(c.date(2026, 7, 2)))
        XCTAssertFalse(c.isEarlyClose(c.date(2027, 12, 24)))
        XCTAssertEqual(c.session(at: c.date(2026, 12, 24, 13, 1)), .afterHours)
    }

    func testSessionBoundaries() {
        func s(_ h: Int, _ m: Int) -> MarketSession { c.session(at: c.date(2026, 12, 28, h, m)) }
        XCTAssertEqual(s(3, 59), .closed); XCTAssertEqual(s(4, 0), .preMarket)
        XCTAssertEqual(s(9, 29), .preMarket); XCTAssertEqual(s(9, 30), .open)
        XCTAssertEqual(s(15, 59), .open); XCTAssertEqual(s(16, 0), .afterHours)
        XCTAssertEqual(s(19, 59), .afterHours); XCTAssertEqual(s(20, 0), .closed)
        XCTAssertEqual(c.session(at: c.date(2026, 12, 25, 12, 0)), .closed)
    }

    func testDaylightSaving() {
        let iso = ISO8601DateFormatter()
        XCTAssertEqual(c.session(at: iso.date(from: "2026-03-06T14:30:00Z")!), .open)
        XCTAssertEqual(c.session(at: iso.date(from: "2026-03-09T13:29:59Z")!), .preMarket)
        XCTAssertEqual(c.session(at: iso.date(from: "2026-03-09T13:30:00Z")!), .open)
    }

    func testStatusText() {
        XCTAssertEqual(c.status(at: c.date(2026, 12, 25, 12)).detail, "Christmas Day. Opens Mon Dec 28")
        XCTAssertEqual(c.status(at: c.date(2026, 12, 27, 12)).detail, "Weekend. Opens Mon Dec 28")
        XCTAssertEqual(c.status(at: c.date(2026, 12, 28, 2)).detail, "Opens Mon Dec 28, 9:30 AM ET")
        XCTAssertEqual(c.status(at: c.date(2026, 12, 31, 21)).detail, "Opens Mon Jan 4, 9:30 AM ET")
        XCTAssertEqual(c.nextTransition(after: c.date(2026, 12, 28, 10)), c.date(2026, 12, 28, 16))
    }

    func testFOMCDatesFollowRevisedSchedule() {
        let e = FOMCSchedule.events(from: c.date(2027, 9, 20), through: c.date(2027, 12, 31))
        XCTAssertEqual(e.map(\.title), ["FOMC Strategy Meeting", "FOMC Rate Decision"])
        XCTAssertEqual(c.dayKey(e[1].date), "2027-11-17")
        for d in FOMCSchedule.decisions { XCTAssertEqual(MarketCalendar.eastern.component(.weekday, from: c.date(fromKey: d)!), 4) }
    }
}

final class FormatTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(Fmt.number(1234567.891), "1,234,567.89")
        XCTAssertEqual(Fmt.number(-0.001), "0.00")
        XCTAssertEqual(Fmt.number(999.995, decimals: 0), "1,000")
        XCTAssertEqual(Fmt.percent(1.234), "+1.23%"); XCTAssertEqual(Fmt.percent(-0.5), "-0.50%"); XCTAssertEqual(Fmt.percent(0.001), "0.00%")
        XCTAssertEqual(Fmt.compact(3_456_000_000_000), "3.46T")
    }
    func testYieldUsesBasisPoints() {
        let q = Quote(symbol: "US10Y", price: 4.25, previousClose: 4.18, marketTime: Date(), fetchedAt: Date(), source: "t")
        XCTAssertEqual(Fmt.move(q, assetClass: .yield), "+7 bps"); XCTAssertEqual(Fmt.price(q, assetClass: .yield), "4.25%")
    }
}

final class QuoteTests: XCTestCase {
    let c = MarketCalendar()
    func testPremarketTradeLeavesRegularPriceAlone() {
        let q = Quote(symbol: "A", price: 100, previousClose: 90, marketTime: c.date(2026, 12, 24, 13), fetchedAt: Date(), source: "t")
        let r = q.applying(tradePrice: 102, at: c.date(2026, 12, 28, 8))
        XCTAssertEqual(r.price, 100); XCTAssertEqual(r.extended?.changePercent ?? 0, 2, accuracy: 1e-9); XCTAssertEqual(r.extended?.session, .preMarket)
    }
    func testFirstTradeOfNewDayUsesYesterdaysPriceAsBase() {
        let q = Quote(symbol: "A", price: 100, previousClose: 90, high: 101, marketTime: c.date(2026, 12, 24, 13), fetchedAt: Date(), source: "t")
        let r = q.applying(tradePrice: 105, at: c.date(2026, 12, 28, 9, 30))
        XCTAssertEqual(r.changePercent, 5, accuracy: 1e-9); XCTAssertNil(r.high); XCTAssertNil(r.extended)
        let r2 = r.applying(tradePrice: 110, at: c.date(2026, 12, 28, 9, 31))
        XCTAssertEqual(r2.changePercent, 10, accuracy: 1e-9)
    }
    func testOldTradeIgnored() {
        let q = Quote(symbol: "A", price: 100, previousClose: 90, marketTime: c.date(2026, 12, 28, 12), fetchedAt: Date(), source: "t")
        XCTAssertEqual(q.applying(tradePrice: 1, at: c.date(2026, 12, 28, 11)).price, 100)
    }
}
