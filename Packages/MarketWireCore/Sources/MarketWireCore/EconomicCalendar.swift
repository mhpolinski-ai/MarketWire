import Foundation

/// Meeting dates from the Federal Reserve's schedule, as revised on November 12, 2026.
/// https://www.federalreserve.gov/newsevents/pressreleases/monetary20261112a.htm
public enum FOMCSchedule {
    /// Second day of each meeting, when the decision is announced.
    public static let decisions = ["2027-01-27", "2027-03-17", "2027-04-28", "2027-06-09", "2027-07-28", "2027-09-15", "2027-11-17", "2028-01-26"]
    /// Strategy meeting with no policy decision.
    public static let strategyMeetings = ["2027-10-27"]

    public static func events(from: Date, through: Date) -> [EconomicEvent] {
        let c = MarketCalendar()
        let a = decisions.map { EconomicEvent(id: "fomc-\($0)", title: "FOMC Rate Decision", detail: "Statement at 2:00 PM ET, press conference to follow", date: c.date(fromKey: $0, hour: 14)!, importance: .high, source: "Federal Reserve") }
        let b = strategyMeetings.map { EconomicEvent(id: "fomc-strategy-\($0)", title: "FOMC Strategy Meeting", detail: "No rate decision scheduled", date: c.date(fromKey: $0, hour: 14)!, importance: .medium, source: "Federal Reserve") }
        return (a + b).filter { $0.date >= from && $0.date <= through }.sorted { $0.date < $1.date }
    }
}

public struct ReleaseSpec: Sendable {
    public struct Indicator: Sendable { let series, label, units, unit: String; var scale = 1.0 }
    let match: String
    public let title: String
    let hour: Int, minute: Int
    let importance: EventImportance
    let indicators: [Indicator]

    /// Matched against the release names FRED returns, so a renumbered release cannot be mislabelled.
    public static let all: [ReleaseSpec] = [
        .init(match: "Consumer Price Index", title: "Consumer Price Index (CPI)", hour: 8, minute: 30, importance: .high, indicators: [
            .init(series: "CPIAUCSL", label: "CPI, year over year", units: "pc1", unit: "%"), .init(series: "CPILFESL", label: "Core CPI, year over year", units: "pc1", unit: "%")]),
        .init(match: "Personal Income and Outlays", title: "PCE Inflation and Personal Income", hour: 8, minute: 30, importance: .high, indicators: [
            .init(series: "PCEPI", label: "PCE, year over year", units: "pc1", unit: "%"), .init(series: "PCEPILFE", label: "Core PCE, year over year", units: "pc1", unit: "%")]),
        .init(match: "Employment Situation", title: "Employment Report", hour: 8, minute: 30, importance: .high, indicators: [
            .init(series: "PAYEMS", label: "Payrolls, monthly change", units: "chg", unit: "K"), .init(series: "UNRATE", label: "Unemployment rate", units: "lin", unit: "%")]),
        .init(match: "Gross Domestic Product", title: "Gross Domestic Product (GDP)", hour: 8, minute: 30, importance: .high, indicators: [
            .init(series: "A191RL1Q225SBEA", label: "Real GDP, annualized", units: "lin", unit: "%")]),
        .init(match: "Producer Price Index", title: "Producer Price Index (PPI)", hour: 8, minute: 30, importance: .medium, indicators: [
            .init(series: "PPIFIS", label: "PPI, year over year", units: "pc1", unit: "%")]),
        .init(match: "Advance Monthly Sales for Retail and Food Services", title: "Retail Sales", hour: 8, minute: 30, importance: .medium, indicators: [
            .init(series: "RSAFS", label: "Retail sales, monthly", units: "pch", unit: "%")]),
        .init(match: "Unemployment Insurance Weekly Claims Report", title: "Weekly Jobless Claims", hour: 8, minute: 30, importance: .medium, indicators: [
            .init(series: "ICSA", label: "Initial claims", units: "lin", unit: "K", scale: 0.001)]),
        .init(match: "Job Openings and Labor Turnover Survey", title: "Job Openings (JOLTS)", hour: 10, minute: 0, importance: .medium, indicators: [
            .init(series: "JTSJOL", label: "Job openings", units: "lin", unit: "M", scale: 0.001)]),
        .init(match: "G.17 Industrial Production and Capacity Utilization", title: "Industrial Production", hour: 9, minute: 15, importance: .medium, indicators: [
            .init(series: "INDPRO", label: "Production, monthly", units: "pch", unit: "%")]),
        .init(match: "New Residential Construction", title: "Housing Starts", hour: 8, minute: 30, importance: .medium, indicators: [
            .init(series: "HOUST", label: "Starts, annual rate", units: "lin", unit: "M", scale: 0.001)]),
        .init(match: "Surveys of Consumers", title: "Consumer Sentiment", hour: 10, minute: 0, importance: .medium, indicators: [
            .init(series: "UMCSENT", label: "Sentiment index", units: "lin", unit: "")])
    ]

    static func events(_ dates: [FREDClient.ReleaseDate]) -> [EconomicEvent] {
        let c = MarketCalendar()
        var seen = Set<String>()
        return dates.compactMap { d in
            guard let s = all.first(where: { $0.match == d.release_name }), let t = c.date(fromKey: d.date, hour: s.hour, minute: s.minute) else { return nil }
            let id = "\(s.match)-\(d.date)"
            guard seen.insert(id).inserted else { return nil }
            return EconomicEvent(id: id, title: s.title, detail: "Usual release time \(Fmt.time(t))", date: t, importance: s.importance, source: "FRED release calendar")
        }.sorted { $0.date < $1.date }
    }
}
