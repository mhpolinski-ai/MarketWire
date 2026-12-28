import SwiftUI
import MarketWireCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@main
struct MarketWireApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #else
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif
    @State private var model = AppModel()

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            RootView().environment(model)
        }
        .backgroundTask(.appRefresh(AppEnvironment.refreshTaskID)) {
            await model.backgroundRefresh()
        }
        #else
        Window("MarketWire", id: "main") {
            RootView().environment(model).frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh Now") { Task { await model.refresh() } }.keyboardShortcut("r")
            }
        }
        MenuBarExtra {
            MenuBarView().environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

/// Applies the chosen theme and appearance to everything inside it.
struct Themed<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var system
    @ViewBuilder var content: Content

    var body: some View {
        let mode = model.prefs.appearance
        let dark = mode == .dark || (mode == .system && system == .dark)
        let t = Theme.resolve(model.prefs.theme, dark: dark)
        content
            .environment(\.theme, t)
            .tint(t.accent)
            .foregroundStyle(t.text)
            .preferredColorScheme(mode == .system ? nil : (dark ? .dark : .light))
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL

    var body: some View {
        Themed {
            #if os(iOS)
            PhoneShell()
            #else
            MacShell()
            #endif
        }
        .onAppear { model.activate() }
        .onOpenURL { model.open($0) }
        .onChange(of: model.pendingURL, initial: true) { _, u in
            if let u { model.pendingURL = nil; openURL(u) }
        }
        #if os(iOS)
        .onChange(of: phase) { _, p in
            if p == .active { model.activate() } else if p == .background { model.deactivate() }
        }
        #endif
    }
}

struct TabContent: View {
    let tab: AppTab
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack(path: model.pathBinding(tab)) {
            Group {
                switch tab {
                case .markets: MarketsView()
                case .news: NewsView()
                case .watchlist: WatchlistView()
                case .calendar: CalendarView()
                case .alerts: AlertsView()
                case .saved: SavedView()
                case .settings: SettingsView()
                }
            }
            .background(theme.background)
            .navigationTitle(tab.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(theme.background, for: .navigationBar)
            #endif
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .market(let id): if let i = MarketCatalog.instrument(id) { MarketDetailView(instrument: i) }
                case .stock(let w): StockDetailView(item: w)
                }
            }
        }
    }
}

#if os(iOS)
/// Seven tabs fit in one row, so nothing is hidden behind a "More" screen.
struct PhoneShell: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var visited: Set<AppTab> = []
    @State private var typing = false

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            // Visited tabs stay alive so scroll position and navigation are kept.
            ForEach(AppTab.allCases.filter { visited.contains($0) || $0 == model.tab }) { t in
                TabContent(tab: t)
                    .opacity(t == model.tab ? 1 : 0)
                    .allowsHitTesting(t == model.tab)
                    .accessibilityHidden(t != model.tab)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typing { bar } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onChange(of: model.tab, initial: true) { _, t in visited.insert(t) }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { t in
                Button {
                    if model.tab == t { model.paths[t] = [] } else { model.tab = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 17, weight: .medium)).frame(height: 21)
                        Text(t.rawValue).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(model.tab == t ? theme.accent : theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(model.tab == t ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 4)
        .background(theme.panel.ignoresSafeArea())
        .overlay(alignment: .top) { theme.divider.frame(height: 1) }
    }
}
#else
struct MacShell: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppTab?>(get: { model.tab }, set: { if let t = $0 { model.tab = t } })) {
                ForEach(AppTab.allCases) { t in Label(t.title, systemImage: t.icon).tag(t) }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            TabContent(tab: model.tab).id(model.tab)
        }
        .background(theme.background)
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    var body: some View {
        if let q = model.snapshot.overview["SPX"] { Text("S&P \(Fmt.percent(q.changePercent))") }
        else { Image(systemName: "chart.line.uptrend.xyaxis") }
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some View {
        Themed { MenuBarContent(showApp: { tab in
            model.tab = tab
            NSApplication.shared.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }, openURL: { openURL($0) }) }
        .onAppear { model.activate() }
    }
}

private struct MenuBarContent: View {
    let showApp: (AppTab) -> Void
    let openURL: (URL) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StatusStrip().padding(.horizontal, 12).padding(.vertical, 8)
            theme.divider.frame(height: 1)
            ForEach(MarketCatalog.overview) { i in
                Button { model.paths[.markets] = [.market(i.id)]; showApp(.markets) } label: {
                    MarketRow(instrument: i, quote: model.snapshot.overview[i.id], spark: model.snapshot.sparks[i.id] ?? []).padding(.horizontal, 12).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
            theme.divider.frame(height: 1).padding(.top, 4)
            let top = NewsRanker.top(model.snapshot.articles, count: 4)
            ForEach(top) { a in
                Button { openURL(a.url) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.callout.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                        Text("\(a.publisher)  \(Fmt.age(a.published))").font(.caption).foregroundStyle(theme.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            theme.divider.frame(height: 1)
            HStack {
                Button("Open MarketWire") { showApp(model.tab) }
                Spacer()
                Button("Refresh") { Task { await model.refresh() } }.disabled(model.isRefreshing)
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .padding(10)
        }
        .frame(width: 360)
        .background(theme.background)
    }
}
#endif
