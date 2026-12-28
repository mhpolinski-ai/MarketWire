import Foundation

// MARK: - Instruments

public enum AssetClass: String, Codable, Sendable {
    case index, stock, etf, crypto, commodity, yield, currency
}

/// A market shown on the overview, with every authorized source that can supply it.
public struct Instrument: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let assetClass: AssetClass
    /// ETF that tracks this market. Used for live prices, always labelled as a proxy.
    public let proxySymbol: String?
    /// FRED series holding the official daily value.
    public let fredSeries: String?
    public let coinbaseProduct: String?

    public init(id: String, name: String, shortName: String, assetClass: AssetClass,
                proxySymbol: String? = nil, fredSeries: String? = nil, coinbaseProduct: String? = nil) {
        self.id = id; self.name = name; self.shortName = shortName; self.assetClass = assetClass
        self.proxySymbol = proxySymbol; self.fredSeries = fredSeries; self.coinbaseProduct = coinbaseProduct
    }
}

public enum MarketCatalog {
    public static let sp500 = Instrument(id: "SPX", name: "S&P 500", shortName: "S&P 500", assetClass: .index, proxySymbol: "SPY", fredSeries: "SP500")
    public static let dow = Instrument(id: "DJI", name: "Dow Jones Industrial Average", shortName: "Dow", assetClass: .index, proxySymbol: "DIA", fredSeries: "DJIA")
    public static let nasdaq = Instrument(id: "COMP", name: "Nasdaq Composite", shortName: "Nasdaq", assetClass: .index, proxySymbol: "ONEQ", fredSeries: "NASDAQCOM")
    public static let russell = Instrument(id: "RUT", name: "Russell 2000", shortName: "Russell", assetClass: .index, proxySymbol: "IWM")
    public static let vix = Instrument(id: "VIX", name: "CBOE Volatility Index", shortName: "VIX", assetClass: .index, fredSeries: "VIXCLS")
    public static let bitcoin = Instrument(id: "BTC", name: "Bitcoin", shortName: "Bitcoin", assetClass: .crypto, coinbaseProduct: "BTC-USD")
    public static let gold = Instrument(id: "GOLD", name: "Gold", shortName: "Gold", assetClass: .commodity, proxySymbol: "GLD")
    public static let wti = Instrument(id: "WTI", name: "WTI Crude Oil", shortName: "WTI", assetClass: .commodity, proxySymbol: "USO", fredSeries: "DCOILWTICO")
    public static let brent = Instrument(id: "BRENT", name: "Brent Crude Oil", shortName: "Brent", assetClass: .commodity, proxySymbol: "BNO", fredSeries: "DCOILBRENTEU")
    public static let tenYear = Instrument(id: "US10Y", name: "10-Year Treasury Yield", shortName: "10Y Yield", assetClass: .yield, fredSeries: "DGS10")
    public static let dollar = Instrument(id: "DXY", name: "U.S. Dollar Index", shortName: "Dollar", assetClass: .currency, proxySymbol: "UUP")

    public static let overview: [Instrument] = [sp500, dow, nasdaq, russell, vix, tenYear, wti, brent, gold, bitcoin, dollar]
    public static func instrument(_ id: String) -> Instrument? { overview.first { $0.id == id } }
}

// MARK: - Quotes

public enum QuoteBasis: Codable, Hashable, Sendable {
    /// The price of the security itself.
    case direct
    /// The price of an ETF that tracks the market.
    case proxy(String)
    /// An official daily value published after the close.
    case officialClose
}

public enum Freshness: Codable, Hashable, Sendable {
    case realTime
    case endOfDay

    public var label: String {
        switch self {
        case .realTime: return "REAL TIME"
        case .endOfDay: return "DAILY CLOSE"
        }
    }
}

public struct ExtendedQuote: Codable, Hashable, Sendable {
    public var price: Double
    public var change: Double
    public var changePercent: Double
    public var session: MarketSession
    public var time: Date
}

/// The official index level shown next to an ETF proxy.
public struct ReferenceLevel: Codable, Hashable, Sendable {
    public var value: Double
    public var date: Date
    public init(value: Double, date: Date) { self.value = value; self.date = date }
}

public struct Quote: Codable, Hashable, Sendable, Identifiable {
    public var symbol: String
    public var price: Double
    public var change: Double
    public var changePercent: Double
    public var previousClose: Double
    public var open: Double?
    public var high: Double?
    public var low: Double?
    /// When the price was struck, according to the source.
    public var marketTime: Date
    /// When this device downloaded it.
    public var fetchedAt: Date
    public var basis: QuoteBasis
    public var freshness: Freshness
    public var source: String
    public var extended: ExtendedQuote?
    public var reference: ReferenceLevel?
    public var id: String { symbol }

    public init(symbol: String, price: Double, previousClose: Double, open: Double? = nil, high: Double? = nil, low: Double? = nil,
                marketTime: Date, fetchedAt: Date, basis: QuoteBasis = .direct, freshness: Freshness = .realTime,
                source: String, extended: ExtendedQuote? = nil, reference: ReferenceLevel? = nil) {
        self.symbol = symbol; self.price = price; self.previousClose = previousClose
        self.change = price - previousClose
        self.changePercent = previousClose == 0 ? 0 : (price - previousClose) / previousClose * 100
        self.open = open; self.high = high; self.low = low
        self.marketTime = marketTime; self.fetchedAt = fetchedAt
        self.basis = basis; self.freshness = freshness; self.source = source
        self.extended = extended; self.reference = reference
    }

    /// Short tag telling the reader what the number actually is.
    public var basisLabel: String {
        switch basis {
        case .direct: return freshness.label
        case .proxy(let s): return "VIA \(s)"
        case .officialClose: return "DAILY CLOSE"
        }
    }

    /// Folds a streamed trade into the quote.
    ///
    /// Pre-market and after-hours trades never overwrite the regular-session price. If the stored quote is
    /// from an earlier trading day, its price becomes the previous close, so the day's change starts from
    /// the correct base.
    public func applying(tradePrice: Double, at time: Date, calendar: MarketCalendar = .init()) -> Quote {
        guard tradePrice > 0, time >= marketTime else { return self }
        let session = calendar.session(at: time)
        switch session {
        case .open:
            let sameDay = calendar.dayKey(time) == calendar.dayKey(marketTime)
            var q = Quote(symbol: symbol, price: tradePrice, previousClose: sameDay ? previousClose : price,
                          open: sameDay ? open : nil,
                          high: sameDay ? high.map { Swift.max($0, tradePrice) } : nil,
                          low: sameDay ? low.map { Swift.min($0, tradePrice) } : nil,
                          marketTime: time, fetchedAt: Date(), basis: basis, freshness: .realTime, source: source)
            q.reference = reference
            return q
        case .preMarket, .afterHours:
            var q = self
            let base = price
            q.extended = ExtendedQuote(price: tradePrice, change: tradePrice - base,
                                       changePercent: base == 0 ? 0 : (tradePrice - base) / base * 100,
                                       session: session, time: time)
            return q
        case .closed:
            return self
        }
    }
}

public struct Candle: Codable, Hashable, Sendable, Identifiable {
    public var time: Date
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Double?
    public var id: Date { time }
    public init(time: Date, open: Double, high: Double, low: Double, close: Double, volume: Double? = nil) {
        self.time = time; self.open = open; self.high = high; self.low = low; self.close = close; self.volume = volume
    }
}

public struct ChartSeries: Codable, Sendable, Hashable {
    public var symbol: String
    public var candles: [Candle]
    public var source: String
    public var basis: QuoteBasis
    public init(symbol: String, candles: [Candle], source: String, basis: QuoteBasis = .direct) {
        self.symbol = symbol; self.candles = candles; self.source = source; self.basis = basis
    }
    public var changePercent: Double? {
        guard let a = candles.first?.close, let b = candles.last?.close, a != 0 else { return nil }
        return (b - a) / a * 100
    }
}

public enum ChartRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case d1 = "1D", d5 = "5D", m1 = "1M", m3 = "3M", m6 = "6M", ytd = "YTD", y1 = "1Y", y5 = "5Y", max = "MAX"
    public var id: String { rawValue }
    public var isIntraday: Bool { self == .d1 || self == .d5 }

    public func start(from now: Date, calendar: Calendar = MarketCalendar.eastern) -> Date? {
        switch self {
        case .d1: return calendar.date(byAdding: .day, value: -1, to: now)
        case .d5: return calendar.date(byAdding: .day, value: -7, to: now)
        case .m1: return calendar.date(byAdding: .month, value: -1, to: now)
        case .m3: return calendar.date(byAdding: .month, value: -3, to: now)
        case .m6: return calendar.date(byAdding: .month, value: -6, to: now)
        case .ytd: return calendar.date(from: DateComponents(year: calendar.component(.year, from: now), month: 1, day: 1))
        case .y1: return calendar.date(byAdding: .year, value: -1, to: now)
        case .y5: return calendar.date(byAdding: .year, value: -5, to: now)
        case .max: return nil
        }
    }
    /// How long a cached chart stays useful.
    public var cacheLife: TimeInterval { self == .d1 ? 300 : self == .d5 ? 1800 : 6 * 3600 }
}

// MARK: - Company data

public struct CompanyProfile: Codable, Sendable, Hashable {
    public var symbol: String
    public var name: String
    public var exchange: String?
    public var industry: String?
    public var country: String?
    public var ipoDate: String?
    /// Millions of `currency`.
    public var marketCapMillions: Double?
    public var sharesMillions: Double?
    public var website: String?
    public var currency: String?
    public init(symbol: String, name: String) { self.symbol = symbol; self.name = name }
}

public struct KeyMetrics: Codable, Sendable, Hashable {
    public var symbol: String
    public var high52: Double?
    public var low52: Double?
    public var peTTM: Double?
    public var epsTTM: Double?
    public var dividendYield: Double?
    public var beta: Double?
    public init(symbol: String) { self.symbol = symbol }
}

public struct EarningsItem: Codable, Sendable, Hashable, Identifiable {
    public var symbol: String
    public var date: String        // yyyy-MM-dd, Eastern
    public var hour: String?       // bmo, amc, dmh
    public var epsEstimate: Double?
    public var epsActual: Double?
    public var revenueEstimate: Double?
    public var revenueActual: Double?
    public var quarter: Int?
    public var year: Int?
    public var id: String { "\(symbol)-\(date)" }
    public init(symbol: String, date: String, hour: String? = nil, epsEstimate: Double? = nil, epsActual: Double? = nil,
                revenueEstimate: Double? = nil, revenueActual: Double? = nil, quarter: Int? = nil, year: Int? = nil) {
        self.symbol = symbol; self.date = date; self.hour = hour; self.epsEstimate = epsEstimate; self.epsActual = epsActual
        self.revenueEstimate = revenueEstimate; self.revenueActual = revenueActual; self.quarter = quarter; self.year = year
    }
    public var hourLabel: String {
        switch hour {
        case "bmo": return "Before open"
        case "amc": return "After close"
        case "dmh": return "During market"
        default: return "Time not given"
        }
    }
    /// Reported versus estimate, in percent of the estimate.
    public var surprisePercent: Double? {
        guard let a = epsActual, let e = epsEstimate, e != 0 else { return nil }
        return (a - e) / abs(e) * 100
    }
}

public struct Mover: Codable, Sendable, Hashable, Identifiable {
    public var symbol: String
    public var price: Double
    public var changePercent: Double
    public var id: String { symbol }
    public init(symbol: String, price: Double, changePercent: Double) {
        self.symbol = symbol; self.price = price; self.changePercent = changePercent
    }
}

public struct Movers: Codable, Sendable, Hashable {
    public enum Scope: String, Codable, Sendable { case usMarket, watchlist }
    public var gainers: [Mover]
    public var losers: [Mover]
    public var scope: Scope
    public var asOf: String?
    public init(gainers: [Mover], losers: [Mover], scope: Scope, asOf: String? = nil) {
        self.gainers = gainers; self.losers = losers; self.scope = scope; self.asOf = asOf
    }
    public static func fromWatchlist(_ quotes: [Quote]) -> Movers {
        let m = quotes.map { Mover(symbol: $0.symbol, price: $0.price, changePercent: $0.changePercent) }
        return Movers(gainers: m.filter { $0.changePercent > 0 }.sorted { $0.changePercent > $1.changePercent },
                      losers: m.filter { $0.changePercent < 0 }.sorted { $0.changePercent < $1.changePercent }, scope: .watchlist)
    }
    public var title: String { scope == .usMarket ? "U.S. market movers" : "Watchlist movers" }
}

// MARK: - Economic calendar

public enum EventImportance: Int, Codable, Sendable { case medium = 1, high = 2 }

public struct IndicatorReading: Codable, Sendable, Hashable {
    public var id: String
    public var label: String
    public var value: Double
    public var prior: Double?
    public var unit: String
    /// First day of the period measured, yyyy-MM-dd.
    public var period: String
    public init(id: String, label: String, value: Double, prior: Double?, unit: String, period: String) {
        self.id = id; self.label = label; self.value = value; self.prior = prior; self.unit = unit; self.period = period
    }
    public func formatted(_ v: Double) -> String {
        switch unit {
        case "%": return String(format: "%.1f%%", v)
        case "K": return Fmt.number(v, decimals: 0) + "K"
        case "M": return String(format: "%.2fM", v)
        default: return Fmt.number(v, decimals: 1)
        }
    }
}

public struct EconomicEvent: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var date: Date
    public var importance: EventImportance
    public var readings: [IndicatorReading]
    public var source: String
    public init(id: String, title: String, detail: String, date: Date, importance: EventImportance, readings: [IndicatorReading] = [], source: String) {
        self.id = id; self.title = title; self.detail = detail; self.date = date
        self.importance = importance; self.readings = readings; self.source = source
    }
}

// MARK: - Watchlist

public struct WatchItem: Codable, Sendable, Hashable, Identifiable {
    public var symbol: String
    public var name: String
    public var group: String
    public var isFavorite: Bool
    public var id: String { symbol }
    public init(_ symbol: String, _ name: String, group: String, isFavorite: Bool = false) {
        self.symbol = symbol; self.name = name; self.group = group; self.isFavorite = isFavorite
    }

    public static let groups = ["Financials", "Technology", "Energy", "ETFs", "Other"]
    public static let defaults: [WatchItem] = [
        .init("JPM", "JPMorgan Chase", group: "Financials", isFavorite: true),
        .init("GS", "Goldman Sachs", group: "Financials"),
        .init("MS", "Morgan Stanley", group: "Financials"),
        .init("BAC", "Bank of America", group: "Financials"),
        .init("C", "Citigroup", group: "Financials"),
        .init("BLK", "BlackRock", group: "Financials"),
        .init("BRK.B", "Berkshire Hathaway", group: "Financials"),
        .init("AXP", "American Express", group: "Financials"),
        .init("AAPL", "Apple", group: "Technology"),
        .init("MSFT", "Microsoft", group: "Technology"),
        .init("NVDA", "NVIDIA", group: "Technology"),
        .init("META", "Meta Platforms", group: "Technology"),
        .init("AMZN", "Amazon", group: "Technology"),
        .init("GOOGL", "Alphabet", group: "Technology"),
        .init("TSLA", "Tesla", group: "Technology"),
        .init("AVGO", "Broadcom", group: "Technology"),
        .init("XOM", "Exxon Mobil", group: "Energy"),
        .init("CVX", "Chevron", group: "Energy"),
        .init("COP", "ConocoPhillips", group: "Energy"),
        .init("SHEL", "Shell", group: "Energy"),
        .init("OXY", "Occidental Petroleum", group: "Energy"),
        .init("VOO", "Vanguard S&P 500 ETF", group: "ETFs"),
        .init("QQQM", "Invesco Nasdaq 100 ETF", group: "ETFs"),
        .init("SCHD", "Schwab U.S. Dividend Equity ETF", group: "ETFs"),
        .init("SPY", "SPDR S&P 500 ETF", group: "ETFs"),
        .init("VTI", "Vanguard Total Stock Market ETF", group: "ETFs")
    ]
}

public struct SymbolMatch: Codable, Sendable, Hashable, Identifiable {
    public var symbol: String
    public var name: String
    public var type: String
    public var id: String { symbol }
}
