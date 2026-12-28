import SwiftUI
import WidgetKit
import MarketWireCore
#if os(iOS)
import BackgroundTasks
#endif

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case markets = "Markets", news = "News", watchlist = "Watchlist", calendar = "Calendar", alerts = "Alerts", saved = "Saved", settings = "Settings"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .calendar: return "Economic Calendar"
        case .saved: return "Saved Articles"
        default: return rawValue
        }
    }
    var icon: String {
        switch self {
        case .markets: return "chart.line.uptrend.xyaxis"
        case .news: return "newspaper"
        case .watchlist: return "list.bullet.rectangle"
        case .calendar: return "calendar"
        case .alerts: return "bell"
        case .saved: return "bookmark"
        case .settings: return "gearshape"
        }
    }
}

enum Route: Hashable { case market(String), stock(WatchItem) }

@MainActor
@Observable
final class AppModel {
    let service = AppEnvironment.makeService(.app)
    private(set) var library: Library
    private(set) var snapshot = DashboardSnapshot()
    private(set) var device: DeviceSettings
    private(set) var alertHistory: [AlertEvent] = []
    private(set) var isRefreshing = false
    private(set) var isStreaming = false
    private(set) var syncStatus: SyncManager.Status = .off
    var tab: AppTab = .markets
    var paths: [AppTab: [Route]] = [:]
    /// Web page requested by a widget or notification.
    var pendingURL: URL?

    @ObservationIgnored let sync = SyncManager()
    @ObservationIgnored private let stream = StreamClient()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var extras: Task<Void, Never>?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var lastPrices = Date.distantPast
    @ObservationIgnored private var lastNews = Date.distantPast
    @ObservationIgnored private var lastCalendar = Date.distantPast
    @ObservationIgnored private var lastSync = Date.distantPast
    @ObservationIgnored private var lastWidgets = Date.distantPast
    @ObservationIgnored private var apnsToken: String?
    @ObservationIgnored private var started = false

    var prefs: Preferences { library.preferences.value }
    var watchlist: [WatchItem] { library.watchlist.value }
    var status: MarketCalendar.Status { MarketCalendar().status(at: Date()) }

    init() {
        library = AppEnvironment.store.library
        device = AppEnvironment.device
        snapshot = AppEnvironment.store.load(DashboardSnapshot.self, "snapshot") ?? DashboardSnapshot()
        alertHistory = service.alertHistory()
        #if DEBUG
        // Lets the automated launch check open each screen: -startTab News
        if let t = UserDefaults.standard.string(forKey: "startTab").flatMap(AppTab.init(rawValue:)) { tab = t }
        #endif
    }

    // MARK: Lifecycle

    /// Starts foreground updates. Safe to call repeatedly.
    func activate() {
        if !started {
            started = true
            NotificationManager.shared.activate()
            NotificationManager.shared.onOpen = { [weak self] u in self?.open(u) }
            sync.onRemoteChange = { [weak self] in self?.requestSync() }
            sync.start()
            _ = NotificationCenter.default.addObserver(forName: .apnsToken, object: nil, queue: .main) { [weak self] n in
                let t = n.object as? String
                MainActor.assumeIsolated { self?.apnsToken = t; self?.pushConfig() }
            }
            if !device.relayURL.isEmpty { PushRelay.registerForAPNs() }
        }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            if let s = await self?.service.reload() { self?.snapshot = s }
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// Stops all work when the iPhone app leaves the screen.
    func deactivate() {
        loop?.cancel(); loop = nil
        isStreaming = false
        Task { await stream.stop() }
        scheduleBackgroundRefresh()
    }

    private func tick() async {
        let now = Date(), session = status.session
        // Prices barely move when the market is closed, and streaming covers it when open.
        let base = Double(max(prefs.refreshSeconds, 60))
        let interval = session == .closed ? max(base, 600) : isStreaming ? max(base, 120) : base
        if now.timeIntervalSince(lastPrices) >= interval { await refreshPrices() }
        if now.timeIntervalSince(lastNews) >= 300 { await refreshNews() }
        if now.timeIntervalSince(lastCalendar) >= 240 {
            lastCalendar = now
            snapshot = await service.refreshCalendar(watchlist: watchlist)
            await checkAlerts()
        }
        if now.timeIntervalSince(lastSync) >= 60 { lastSync = now; await syncNow() }
        await updateStream(session)
    }

    private func refreshPrices() async {
        lastPrices = Date()
        snapshot = await service.refreshPrices(watch: watchlist.map(\.symbol), indexMode: prefs.indexMode)
        await checkAlerts()
        reloadWidgets()
        // Lower priority work follows in the background and respects the free quotas.
        guard extras == nil else { return }
        let symbols = watchlist.map(\.symbol)
        extras = Task { [weak self] in
            _ = await self?.service.refreshSparks(symbols: symbols)
            _ = await self?.service.refreshMetrics(symbols: symbols)
            if let s = await self?.service.snapshot() { self?.snapshot = s }
            self?.extras = nil
        }
    }

    private func refreshNews() async {
        lastNews = Date()
        snapshot = await service.refreshNews(watchlist: watchlist, prefs: prefs)
        await checkAlerts()
    }

    /// Pull to refresh and the toolbar button.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // Repeated taps within 15 seconds would only spend quota.
        if Date().timeIntervalSince(lastPrices) > 15 { await refreshPrices() }
        if Date().timeIntervalSince(lastNews) > 30 { await refreshNews() }
        await syncNow()
        reloadWidgets(force: true)
    }

    private func updateStream(_ session: MarketSession) async {
        guard session != .closed, let key = KeychainStore().key(for: .finnhub) else {
            if isStreaming { isStreaming = false; await stream.stop() }
            return
        }
        var seen = Set<String>()
        let symbols = (MarketCatalog.overview.compactMap(\.proxySymbol) + watchlist.map(\.symbol)).filter { seen.insert($0).inserted }
        isStreaming = true
        await stream.start(key: key, symbols: symbols) { [weak self] trades in
            guard let self else { return }
            let s = await self.service.apply(trades: trades)
            await MainActor.run { self.snapshot = s }
        }
    }

    private func checkAlerts() async {
        guard device.notificationsEnabled else { return }
        let events = await service.evaluateAlerts(watchlist: watchlist, prefs: prefs)
        if !events.isEmpty {
            alertHistory = service.alertHistory()
            // The relay covers prices, major news and briefings. The app still delivers the rest.
            let local: Set<AlertKind> = [.earnings, .inflation, .employment, .watchlistNews, .high52]
            await NotificationManager.shared.deliver(device.relayDelivers ? events.filter { $0.kind.map(local.contains) ?? false } : events)
        }
        // The relay sends its own briefings, so local copies would repeat them.
        await NotificationManager.shared.scheduleBriefings(prefs, snapshot: snapshot, enabled: !device.relayDelivers)
    }

    private func reloadWidgets(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastWidgets) > 300 else { return }
        lastWidgets = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Background (iPhone)

    func scheduleBackgroundRefresh() {
        #if os(iOS)
        let r = BGAppRefreshTaskRequest(identifier: AppEnvironment.refreshTaskID)
        // The earliest time, not a promise. iOS decides when it actually runs.
        r.earliestBeginDate = Date().addingTimeInterval(status.session == .closed ? 3600 : 900)
        try? BGTaskScheduler.shared.submit(r)
        #endif
    }

    func backgroundRefresh() async {
        scheduleBackgroundRefresh()
        _ = await service.reload()
        snapshot = await service.refreshPrices(watch: watchlist.map(\.symbol), indexMode: prefs.indexMode)
        snapshot = await service.refreshNews(watchlist: watchlist, prefs: prefs)
        snapshot = await service.refreshCalendar(watchlist: watchlist)
        await checkAlerts()
        reloadWidgets(force: true)
    }

    // MARK: Library

    private func commit() {
        AppEnvironment.store.saveLibrary(library)
        requestSync()
    }
    func updatePrefs(_ change: (inout Preferences) -> Void) {
        var p = prefs
        change(&p)
        guard p != prefs else { return }
        let old = prefs
        library.preferences = Stamped(p, updated: Date())
        commit()
        if old.theme != p.theme || old.appearance != p.appearance || old.indexMode != p.indexMode { reloadWidgets(force: true) }
        if old.indexMode != p.indexMode { lastPrices = .distantPast }
        if old.mutedPublishers != p.mutedPublishers || old.customFeeds != p.customFeeds { lastNews = .distantPast }
        if old.briefings != p.briefings || old.alerts != p.alerts { Task { await checkAlerts() } }
    }
    func updateWatchlist(_ change: (inout [WatchItem]) -> Void) {
        var w = watchlist
        change(&w)
        guard w != watchlist else { return }
        let added = Set(w.map(\.symbol)).subtracting(watchlist.map(\.symbol))
        library.watchlist = Stamped(w, updated: Date())
        commit()
        if !added.isEmpty { lastPrices = .distantPast }
        reloadWidgets(force: true)
    }
    func toggleSaved(_ a: Article) { library.toggleSaved(a); commit() }

    func updateDevice(_ change: (inout DeviceSettings) -> Void) {
        change(&device)
        AppEnvironment.store.save(device, "device")
    }
    func setNotifications(_ on: Bool) async -> Bool {
        let allowed = on ? await NotificationManager.shared.requestPermission() : true
        updateDevice { $0.notificationsEnabled = on && allowed }
        await NotificationManager.shared.scheduleBriefings(prefs, snapshot: snapshot, enabled: device.notificationsEnabled && !device.relayDelivers)
        await checkAlerts()
        return allowed
    }
    func clearAlertHistory() { service.clearAlertHistory(); alertHistory = [] }

    /// Called after an API key or the SEC contact changes.
    func credentialsChanged() async {
        await service.resetSchedules()
        await stream.stop(); isStreaming = false
        lastPrices = .distantPast; lastNews = .distantPast; lastCalendar = .distantPast
        snapshot = await service.snapshot()
    }

    // MARK: Sync

    func requestSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
            self?.pushConfig()
        }
    }
    func syncNow() async {
        var merged = await sync.sync(library)
        syncStatus = sync.status
        // An edit made while the file was being read must survive.
        merged = merged.merged(with: library)
        merged.prune(now: Date())
        guard merged != library else { return }
        let old = library
        library = merged
        AppEnvironment.store.saveLibrary(merged)
        if old.watchlist != merged.watchlist { lastPrices = .distantPast }
        reloadWidgets(force: true)
    }
    private func pushConfig() {
        guard device.relayDelivers, !device.relayURL.isEmpty else { return }
        let l = library, d = device, t = apnsToken
        Task { try? await PushRelay.upload(l, device: d, token: t) }
    }
    func connectRelay() async throws {
        PushRelay.registerForAPNs()
        try await PushRelay.upload(library, device: device, token: apnsToken)
        updateDevice { $0.relayDelivers = true }
        await NotificationManager.shared.scheduleBriefings(prefs, snapshot: snapshot, enabled: false)
    }

    // MARK: Navigation

    func open(_ u: URL) {
        switch AppEnvironment.destination(u) {
        case .symbol(let s):
            if MarketCatalog.instrument(s) != nil { tab = .markets; paths[.markets] = [.market(s)] }
            else { tab = .watchlist; paths[.watchlist] = [.stock(watchlist.first { $0.symbol == s } ?? WatchItem(s, s, group: "Other"))] }
        case .article(let a): pendingURL = a
        case nil: break
        }
    }
    func pathBinding(_ t: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[t] ?? [] }, set: { self.paths[t] = $0 })
    }
}
