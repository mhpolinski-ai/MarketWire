import WidgetKit
import SwiftUI
import AppIntents
import MarketWireCore

@main
struct MarketWireWidgets: WidgetBundle {
    var body: some Widget {
        DashboardWidget()
        #if os(iOS)
        LockWidget()
        #endif
    }
}

struct DashboardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MarketWireDashboard", intent: DashboardIntent.self, provider: DashboardProvider()) { DashboardRoot(entry: $0) }
            .configurationDisplayName("MarketWire")
            .description("Markets, watchlist and financial headlines.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
            .contentMarginsDisabled()
    }
}

struct DashboardRoot: View {
    let entry: DashboardEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let p = entry.library.preferences.value
        let id: ThemeID = { switch entry.intent.theme { case .matchApp: return p.theme; case .terminal: return .terminal; case .navy: return .navy; case .minimal: return .minimal } }()
        let dark = p.appearance == .dark || (p.appearance == .system && scheme == .dark)
        let base = Theme.resolve(id, dark: dark)
        let t = mode == .fullColor ? base : Self.tinted(base)
        Group {
            switch family {
            case .systemSmall: SmallView(entry: entry)
            case .systemMedium: MediumView(entry: entry)
            case .systemLarge: LargeView(entry: entry)
            default: ExtraLargeView(entry: entry)
            }
        }
        .padding(family == .systemSmall ? 12 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.theme, t)
        .foregroundStyle(t.text)
        .containerBackground(for: .widget) { base.background }
    }

    /// Tinted and transparent styles discard color, so contrast comes from opacity and the plus or minus signs.
    static func tinted(_ t: Theme) -> Theme {
        var t = t
        t.text = .primary; t.secondary = Color.primary.opacity(0.65); t.divider = Color.primary.opacity(0.25); t.panel = .clear
        t.positive = .primary; t.negative = .primary; t.accent = .primary; t.link = .primary
        return t
    }
}

// MARK: Building blocks

private struct WLine: View { @Environment(\.theme) var theme; var body: some View { theme.divider.frame(height: 1) } }

private struct WStatus: View {
    let entry: DashboardEntry
    var button = false
    @Environment(\.theme) private var theme
    var body: some View {
        let s = MarketCalendar().status(at: entry.date)
        HStack(spacing: 6) {
            Text("MARKETWIRE").font(.system(size: 11, weight: .heavy)).foregroundStyle(theme.accent).widgetAccentable()
            Text(s.session.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(s.session == .open ? theme.positive : theme.secondary)
            Spacer(minLength: 4)
            WUpdated(entry: entry)
            if button {
                Button(intent: RefreshIntent()) { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 16).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(theme.secondary).accessibilityLabel("Refresh")
            }
        }
        .lineLimit(1)
    }
}

private struct WUpdated: View {
    let entry: DashboardEntry
    @Environment(\.theme) private var theme
    var body: some View {
        let s = entry.snapshot
        Text(!s.hasPrices ? "Open app to set up" : (s.isOffline ? "OFFLINE  " : "") + Fmt.stamp(s.updated, now: entry.date))
            .font(.system(size: 11, weight: s.isOffline ? .bold : .regular)).foregroundStyle(s.isOffline ? theme.negative : theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// Name on the left, price and move on the right.
private struct WMarketRow: View {
    let instrument: Instrument
    let snapshot: DashboardSnapshot
    var showPrice = true
    var spark = false
    @Environment(\.theme) private var theme
    var body: some View {
        let q = snapshot.overview[instrument.id]
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(instrument.shortName).font(.system(size: 12, weight: .semibold))
                if let q { Text(q.basisLabel).font(.system(size: 9, weight: .medium)).foregroundStyle(theme.secondary) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if spark { let v = snapshot.sparks[instrument.id] ?? []; Sparkline(values: v, color: theme.move(v.trend), lineWidth: 1.2).frame(width: 38, height: 14) }
            if let q {
                if showPrice { Text(Fmt.price(q, assetClass: instrument.assetClass)).font(.figure(size: 12)).lineLimit(1).minimumScaleFactor(0.8) }
                Text(Fmt.move(q, assetClass: instrument.assetClass)).font(.figure(size: 12, .semibold)).foregroundStyle(theme.move(q.change)).lineLimit(1).minimumScaleFactor(0.8).frame(width: showPrice ? 56 : nil, alignment: .trailing).widgetAccentable()
            } else { Text("--").font(.figure(size: 12)).foregroundStyle(theme.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(q?.spoken(instrument.name, instrument.assetClass) ?? "\(instrument.name), no data")
    }
}

private struct WMarketTile: View {
    let instrument: Instrument
    let snapshot: DashboardSnapshot
    var height: CGFloat = 16
    @Environment(\.theme) private var theme
    var body: some View {
        let q = snapshot.overview[instrument.id]
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(instrument.shortName).font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
                Text(q?.basisLabel ?? "").font(.system(size: 9, weight: .medium)).foregroundStyle(theme.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            if let q {
                Text(Fmt.price(q, assetClass: instrument.assetClass)).font(.figure(size: 14, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(Fmt.move(q, assetClass: instrument.assetClass)).font(.figure(size: 12, .semibold)).foregroundStyle(theme.move(q.change)).lineLimit(1).widgetAccentable()
                let v = snapshot.sparks[instrument.id] ?? []
                Sparkline(values: v, color: theme.move(v.trend), lineWidth: 1.2).frame(height: height)
            } else { Text("--").font(.figure(size: 14)).foregroundStyle(theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(q?.spoken(instrument.name, instrument.assetClass) ?? "\(instrument.name), no data")
    }
}

private struct WHeadline: View {
    let article: Article
    let now: Date
    var lines = 2
    var size: CGFloat = 12
    @Environment(\.theme) private var theme
    var body: some View {
        Link(destination: AppEnvironment.articleURL(article.url)) {
            VStack(alignment: .leading, spacing: 1) {
                Text(article.title).font(.system(size: size, weight: .semibold)).lineLimit(lines).multilineTextAlignment(.leading).foregroundStyle(theme.text)
                HStack(spacing: 5) {
                    Text(article.publisher).foregroundStyle(theme.accent)
                    Text(Fmt.age(article.published, now: now)).foregroundStyle(theme.secondary)
                    if let t = article.tickers.first { Text(t).foregroundStyle(theme.link) }
                }
                .font(.system(size: 10, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WNoNews: View {
    @Environment(\.theme) private var theme
    var body: some View { Text("No headlines in this category yet.").font(.system(size: 12)).foregroundStyle(theme.secondary) }
}

private struct WWatch: View {
    let entry: DashboardEntry
    let count: Int
    var spark = false
    @Environment(\.theme) private var theme
    var body: some View {
        ForEach(entry.watch(count)) { w in
            Link(destination: AppEnvironment.symbolURL(w.symbol)) {
                HStack(spacing: 6) {
                    Text(w.symbol).font(.figure(size: 12, .semibold)).foregroundStyle(theme.text)
                    Spacer(minLength: 2)
                    if spark { let v = entry.snapshot.sparks[w.symbol] ?? []; Sparkline(values: v, color: theme.move(v.trend), lineWidth: 1.2).frame(width: 40, height: 13) }
                    if let q = entry.snapshot.watch[w.symbol] {
                        if spark { Text(Fmt.price(q)).font(.figure(size: 12)).foregroundStyle(theme.text) }
                        Text(Fmt.percent(q.changePercent)).font(.figure(size: 12)).foregroundStyle(theme.move(q.change)).frame(width: 60, alignment: .trailing).widgetAccentable()
                    } else { Text("--").font(.figure(size: 12)).foregroundStyle(theme.secondary) }
                }
                .lineLimit(1)
            }
        }
    }
}

private extension DashboardEntry {
    var chosen: [Instrument] {
        var seen = Set<String>()
        return [intent.first, intent.second, intent.third].map(\.instrument).filter { seen.insert($0.id).inserted }
    }
    func news(_ n: Int) -> [Article] { NewsRanker.top(snapshot.articles, count: n, category: intent.news.category, now: date) }
    /// Favorites first, then symbols that already have a price.
    func watch(_ n: Int) -> [WatchItem] {
        let w = library.watchlist.value, fav = w.filter(\.isFavorite)
        if intent.favoritesOnly { return Array(fav.prefix(n)) }
        let rest = w.filter { !$0.isFavorite }
        return Array((fav + rest.filter { snapshot.watch[$0.symbol] != nil } + rest.filter { snapshot.watch[$0.symbol] == nil }).prefix(n))
    }
}

// MARK: Layouts

private struct SmallView: View {
    let entry: DashboardEntry
    @Environment(\.theme) private var theme
    var body: some View {
        let top = entry.news(1).first
        VStack(alignment: .leading, spacing: 4) {
            ForEach(entry.chosen) { WMarketRow(instrument: $0, snapshot: entry.snapshot, showPrice: false) }
            WLine().padding(.vertical, 1)
            if let a = top {
                Text(a.title).font(.system(size: 12, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text(a.publisher).foregroundStyle(theme.accent)
                    Spacer(minLength: 2)
                    if entry.snapshot.isOffline { Text("OFFLINE").foregroundStyle(theme.negative) } else { Text(Fmt.date(entry.snapshot.updated, "h:mm a")).foregroundStyle(theme.secondary) }
                }
                .font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                WNoNews(); Spacer(minLength: 0); WUpdated(entry: entry)
            }
        }
        // A small widget has one tap target, so it opens the headline.
        .widgetURL(top.map { AppEnvironment.articleURL($0.url) } ?? AppEnvironment.symbolURL(entry.chosen[0].id))
    }
}

private struct MediumView: View {
    let entry: DashboardEntry
    var body: some View {
        let news = entry.news(3)
        VStack(alignment: .leading, spacing: 6) {
            WStatus(entry: entry)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.chosen) { i in Link(destination: AppEnvironment.symbolURL(i.id)) { WMarketRow(instrument: i, snapshot: entry.snapshot, showPrice: false) } }
                }
                .frame(width: 112)
                VStack(alignment: .leading, spacing: 5) {
                    if news.isEmpty { WNoNews() }
                    // One line each keeps three headlines readable at this height.
                    ForEach(news) { WHeadline(article: $0, now: entry.date, lines: 1) }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct LargeView: View {
    let entry: DashboardEntry
    var body: some View {
        let news = entry.news(5)
        let macro = [MarketCatalog.wti, MarketCatalog.gold, MarketCatalog.tenYear]
        VStack(alignment: .leading, spacing: 6) {
            WStatus(entry: entry, button: true)
            HStack(alignment: .top, spacing: 12) { ForEach(entry.chosen) { i in Link(destination: AppEnvironment.symbolURL(i.id)) { WMarketTile(instrument: i, snapshot: entry.snapshot, height: 12) } } }
            WLine()
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 4) { WWatch(entry: entry, count: 4) }
                VStack(spacing: 2) { ForEach(macro) { i in Link(destination: AppEnvironment.symbolURL(i.id)) { WMarketRow(instrument: i, snapshot: entry.snapshot, showPrice: false) } } }
            }
            WLine()
            if news.isEmpty { WNoNews() }
            ForEach(news) { WHeadline(article: $0, now: entry.date, lines: 1) }
            Spacer(minLength: 0)
        }
    }
}

private struct ExtraLargeView: View {
    let entry: DashboardEntry
    @Environment(\.theme) private var theme

    private func title(_ s: String) -> some View { Text(s).font(.system(size: 11, weight: .bold)).foregroundStyle(theme.accent).widgetAccentable() }

    var body: some View {
        let s = entry.snapshot
        let tiles = [MarketCatalog.sp500, MarketCatalog.dow, MarketCatalog.nasdaq, MarketCatalog.russell, MarketCatalog.vix, MarketCatalog.tenYear, MarketCatalog.wti, MarketCatalog.gold, MarketCatalog.bitcoin, MarketCatalog.dollar]
        let events = s.events.filter { $0.date > entry.date }.prefix(3)
        VStack(alignment: .leading, spacing: 8) {
            WStatus(entry: entry, button: true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 5), spacing: 8) {
                ForEach(tiles) { i in Link(destination: AppEnvironment.symbolURL(i.id)) { WMarketTile(instrument: i, snapshot: s, height: 12) } }
            }
            WLine()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) { title("Watchlist"); WWatch(entry: entry, count: 7, spark: true) }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 4) {
                    title(entry.intent.news == .top ? "Headlines" : entry.intent.news.category?.rawValue ?? "Headlines")
                    let news = entry.news(4)
                    if news.isEmpty { WNoNews() }
                    ForEach(news) { WHeadline(article: $0, now: entry.date, lines: 1) }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 4) {
                    title(s.movers?.title ?? "Movers")
                    if let m = s.movers {
                        HStack(alignment: .top, spacing: 12) { movers(m.gainers); movers(m.losers) }
                    } else { Text("No movers yet.").font(.system(size: 12)).foregroundStyle(theme.secondary) }
                    title("Economic calendar").padding(.top, 2)
                    if events.isEmpty { Text("Nothing scheduled.").font(.system(size: 12)).foregroundStyle(theme.secondary) }
                    ForEach(Array(events)) { e in
                        HStack(spacing: 6) {
                            Text(Fmt.date(e.date, "MMM d")).font(.figure(size: 11)).foregroundStyle(theme.secondary)
                            Text(e.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Spacer(minLength: 0)
        }
    }

    private func movers(_ list: [Mover]) -> some View {
        VStack(spacing: 2) {
            ForEach(list.prefix(3)) { m in
                HStack { Text(m.symbol); Spacer(minLength: 2); Text(Fmt.percent(m.changePercent)).foregroundStyle(theme.move(m.changePercent)) }.font(.figure(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
