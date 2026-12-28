import Foundation
import AppIntents
import WidgetKit
import MarketWireCore

enum MarketOption: String, AppEnum {
    case SPX, DJI, COMP, RUT, VIX, US10Y, WTI, BRENT, GOLD, BTC, DXY
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Market"
    static var caseDisplayRepresentations: [MarketOption: DisplayRepresentation] = [
        .SPX: "S&P 500", .DJI: "Dow Jones", .COMP: "Nasdaq Composite", .RUT: "Russell 2000", .VIX: "VIX", .US10Y: "10-Year Treasury Yield",
        .WTI: "WTI Crude Oil", .BRENT: "Brent Crude Oil", .GOLD: "Gold", .BTC: "Bitcoin", .DXY: "U.S. Dollar"
    ]
    var instrument: Instrument { MarketCatalog.instrument(rawValue)! }
}

enum NewsOption: String, AppEnum {
    case top, breaking, usMarkets, globalMarkets, investmentBanking, privateEquity, wealthManagement, mergers, ipos, earnings, fed, rates, economy, energy, technology, crypto, geopolitics, watchlist
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "News Category"
    static var caseDisplayRepresentations: [NewsOption: DisplayRepresentation] = [
        .top: "Top Stories", .breaking: "Breaking News", .usMarkets: "U.S. Markets", .globalMarkets: "Global Markets", .investmentBanking: "Investment Banking",
        .privateEquity: "Private Equity", .wealthManagement: "Wealth Management", .mergers: "Mergers and Acquisitions", .ipos: "IPOs", .earnings: "Corporate Earnings",
        .fed: "Federal Reserve", .rates: "Interest Rates", .economy: "Inflation and Economic Data", .energy: "Oil and Energy", .technology: "Technology",
        .crypto: "Cryptocurrency", .geopolitics: "Geopolitics", .watchlist: "My Watchlist"
    ]
    var category: NewsCategory? {
        switch self {
        case .top: return nil
        case .breaking: return .breaking
        case .usMarkets: return .usMarkets
        case .globalMarkets: return .globalMarkets
        case .investmentBanking: return .investmentBanking
        case .privateEquity: return .privateEquity
        case .wealthManagement: return .wealthManagement
        case .mergers: return .mergers
        case .ipos: return .ipos
        case .earnings: return .earnings
        case .fed: return .fed
        case .rates: return .rates
        case .economy: return .economy
        case .energy: return .energy
        case .technology: return .technology
        case .crypto: return .crypto
        case .geopolitics: return .geopolitics
        case .watchlist: return .watchlist
        }
    }
}

enum ThemeOption: String, AppEnum {
    case matchApp, terminal, navy, minimal
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Theme"
    static var caseDisplayRepresentations: [ThemeOption: DisplayRepresentation] = [
        .matchApp: "Match App", .terminal: "Terminal", .navy: "Private Bank", .minimal: "Minimal"
    ]
}

struct DashboardIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "MarketWire"
    static var description = IntentDescription("Choose the markets and news shown.")

    @Parameter(title: "First Market", default: .SPX) var first: MarketOption
    @Parameter(title: "Second Market", default: .COMP) var second: MarketOption
    @Parameter(title: "Third Market", default: .DJI) var third: MarketOption
    @Parameter(title: "News", default: .top) var news: NewsOption
    @Parameter(title: "Favorites Only", default: false) var favoritesOnly: Bool
    @Parameter(title: "Theme", default: .matchApp) var theme: ThemeOption
}

/// A market or watchlist security for the Lock Screen widget.
struct TrackedEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Security"
    static var defaultQuery = TrackedQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static func all() -> [TrackedEntity] {
        MarketCatalog.overview.map { TrackedEntity(id: $0.id, name: $0.name) }
            + AppEnvironment.store.library.watchlist.value.map { TrackedEntity(id: $0.symbol, name: "\($0.symbol)  \($0.name)") }
    }
}

struct TrackedQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [TrackedEntity] {
        let all = TrackedEntity.all()
        // A security removed from the watchlist keeps working on a widget that already uses it.
        return identifiers.map { id in all.first { $0.id == id } ?? TrackedEntity(id: id, name: id) }
    }
    func suggestedEntities() async throws -> [TrackedEntity] { TrackedEntity.all() }
    func defaultResult() async -> TrackedEntity? { TrackedEntity(id: "SPX", name: "S&P 500") }
}

struct LockIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Security"
    static var description = IntentDescription("Choose the stock, fund or market shown.")
    @Parameter(title: "Security") var security: TrackedEntity?
}

/// Refresh button in the larger widgets.
struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh MarketWire"
    static var isDiscoverable: Bool { false }
    func perform() async throws -> some IntentResult {
        await WidgetLoader.shared.load(extra: [], force: true)
        return .result()
    }
}
