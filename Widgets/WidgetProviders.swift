import WidgetKit
import SwiftUI
import MarketWireCore

/// Loads data for all widgets on this device, sharing one download between them.
actor WidgetLoader {
    static let shared = WidgetLoader()
    private let service = AppEnvironment.makeService(.widget)
    private var running: Task<DashboardSnapshot, Never>?

    @discardableResult
    func load(extra: [String], force: Bool = false) async -> DashboardSnapshot {
        if let running {
            _ = await running.value
            return await service.ensure(extra)
        }
        let service = service
        let t = Task { () -> DashboardSnapshot in
            let lib = AppEnvironment.store.library, now = Date()
            var s = await service.reload()
            // The app usually refreshed more recently. Skip the network when its data is fresh.
            let priceLife: TimeInterval = force ? 30 : 480
            if now.timeIntervalSince(s.updated) > priceLife {
                let w = lib.watchlist.value
                let picks = (w.filter(\.isFavorite) + w.filter { !$0.isFavorite }).prefix(5).map(\.symbol)
                var seen = Set<String>()
                s = await service.refreshPrices(watch: (extra + picks).filter { seen.insert($0).inserted }, indexMode: lib.preferences.value.indexMode)
            }
            if now.timeIntervalSince(s.newsUpdated) > (force ? 60 : 840) {
                s = await service.refreshNews(watchlist: lib.watchlist.value, prefs: lib.preferences.value)
            }
            return extra.isEmpty ? s : await service.ensure(extra)
        }
        running = t
        let s = await t.value
        running = nil
        return s
    }

    /// Requested refresh time. WidgetKit treats this as the earliest time and applies its own daily budget.
    static func nextRefresh(_ now: Date) -> Date {
        let s = MarketCalendar().status(at: now)
        let wait: TimeInterval = s.session == .open ? 15 * 60 : s.session == .closed ? 60 * 60 : 30 * 60
        return min(now.addingTimeInterval(wait), s.next.addingTimeInterval(60))
    }
}

struct DashboardEntry: TimelineEntry {
    let date: Date
    let snapshot: DashboardSnapshot
    let library: Library
    let intent: DashboardIntent
}

struct DashboardProvider: AppIntentTimelineProvider {
    private func cached(_ i: DashboardIntent) -> DashboardEntry {
        DashboardEntry(date: Date(), snapshot: AppEnvironment.store.load(DashboardSnapshot.self, "snapshot") ?? DashboardSnapshot(), library: AppEnvironment.store.library, intent: i)
    }
    func placeholder(in context: Context) -> DashboardEntry { cached(DashboardIntent()) }
    func snapshot(for configuration: DashboardIntent, in context: Context) async -> DashboardEntry { cached(configuration) }
    func timeline(for configuration: DashboardIntent, in context: Context) async -> Timeline<DashboardEntry> {
        let s = await WidgetLoader.shared.load(extra: []), now = Date(), next = WidgetLoader.nextRefresh(now)
        let e = DashboardEntry(date: now, snapshot: s, library: AppEnvironment.store.library, intent: configuration)
        return Timeline(entries: [e], policy: .after(next))
    }
}

struct LockEntry: TimelineEntry {
    let date: Date
    let id: String
    let name: String
    let assetClass: AssetClass
    let quote: Quote?
    let spark: [Double]
    let headline: Article?
    let isOffline: Bool
}

struct LockProvider: AppIntentTimelineProvider {
    private func entry(_ i: LockIntent, _ s: DashboardSnapshot) -> LockEntry {
        let id = i.security?.id ?? "SPX", m = MarketCatalog.instrument(id)
        return LockEntry(date: Date(), id: id, name: m?.shortName ?? id, assetClass: m?.assetClass ?? .stock, quote: m == nil ? s.watch[id] : s.overview[id],
                         spark: s.sparks[id] ?? [], headline: NewsRanker.top(s.articles, count: 1).first, isOffline: s.isOffline)
    }
    private func cached() -> DashboardSnapshot { AppEnvironment.store.load(DashboardSnapshot.self, "snapshot") ?? DashboardSnapshot() }
    func placeholder(in context: Context) -> LockEntry { entry(LockIntent(), cached()) }
    func snapshot(for configuration: LockIntent, in context: Context) async -> LockEntry { entry(configuration, cached()) }
    func timeline(for configuration: LockIntent, in context: Context) async -> Timeline<LockEntry> {
        let id = configuration.security?.id
        let extra = id.map { MarketCatalog.instrument($0) == nil ? [$0] : [] } ?? []
        let s = await WidgetLoader.shared.load(extra: extra)
        return Timeline(entries: [entry(configuration, s)], policy: .after(WidgetLoader.nextRefresh(Date())))
    }
}
