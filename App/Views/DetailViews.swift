import SwiftUI
import MarketWireCore

struct PriceHeader: View {
    let quote: Quote
    var assetClass: AssetClass = .stock
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.price(quote, assetClass: assetClass)).font(.figure(.largeTitle, .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 12) {
                Text(Fmt.change(quote, assetClass: assetClass)).font(.figure(.headline))
                if assetClass != .yield { Text(Fmt.percent(quote.changePercent)).font(.figure(.headline)) }
            }
            .foregroundStyle(theme.move(quote.change))
            if let e = quote.extended {
                Text("\(e.session.label): \(Fmt.number(e.price))  \(Fmt.percent(e.changePercent))").font(.figure(.subheadline)).foregroundStyle(theme.move(e.change))
            }
            Text("\(quote.basisLabel)  \(quote.source)  \(Fmt.stamp(quote.marketTime))").font(.caption).foregroundStyle(theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct StatGrid: View {
    let items: [(String, String)]
    @Environment(\.theme) private var theme
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20)], alignment: .leading, spacing: 0) {
            ForEach(items, id: \.0) { k, v in
                HStack {
                    Text(k).font(.footnote).foregroundStyle(theme.secondary)
                    Spacer()
                    Text(v).font(.figure(.footnote)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Divide() }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct MarketDetailView: View {
    let instrument: Instrument
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let q = model.snapshot.overview[instrument.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let q { PriceHeader(quote: q, assetClass: instrument.assetClass) }
                else { Text("No price yet. Check Settings for missing keys.").foregroundStyle(theme.secondary) }
                // VIX and the 10-year yield have no free intraday source, so they open on a daily range.
                PriceChart(target: .market(instrument), assetClass: instrument.assetClass, initial: instrument.proxySymbol == nil && instrument.coinbaseProduct == nil ? .m3 : .d1)
                if let q {
                    let stats = [("Open", q.open), ("High", q.high), ("Low", q.low), (instrument.assetClass == .crypto ? "24 hours ago" : "Previous close", Optional(q.previousClose)), ("Official index close", q.reference?.value)]
                        .compactMap { p in p.1.map { (p.0, Fmt.number($0)) } }
                    StatGrid(items: stats)
                }
                if let p = instrument.proxySymbol {
                    Text("Live index and futures prices are licensed data with no free authorized source. MarketWire shows \(p), a fund that tracks this market, and the official daily close where one is published.")
                        .font(.caption).foregroundStyle(theme.secondary)
                }
            }
            .padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .background(theme.background)
        .navigationTitle(instrument.name)
    }
}

struct StockDetailView: View {
    let item: WatchItem
    @State private var fetched: Quote?
    @State private var profile: CompanyProfile?
    @State private var metrics: KeyMetrics?
    @State private var earnings: [EarningsItem] = []
    @State private var news: [Article] = []
    @State private var loading = true
    @State private var error: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var quote: Quote? { model.snapshot.watch[item.symbol] ?? fetched }
    private var watched: WatchItem? { model.watchlist.first { $0.symbol == item.symbol } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(profile?.name ?? watched?.name ?? item.name).font(.headline)
                    if let q = quote { PriceHeader(quote: q) }
                    else if let error { Text(error).font(.subheadline).foregroundStyle(theme.secondary) }
                    else { ProgressView() }
                }
                PriceChart(target: .symbol(item.symbol))
                let s = stats
                if !s.isEmpty { VStack(alignment: .leading, spacing: 4) { SectionTitle(text: "Key statistics"); StatGrid(items: s) } }
                if let p = profile {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionTitle(text: "Company")
                        StatGrid(items: [("Industry", p.industry), ("Exchange", p.exchange), ("Country", p.country), ("IPO", p.ipoDate)].compactMap { x in x.1.flatMap { $0.isEmpty ? nil : (x.0, $0) } })
                        if let w = p.website, let u = URL(string: w), u.scheme?.hasPrefix("http") == true { Link("Company website", destination: u).font(.footnote).foregroundStyle(theme.link).padding(.top, 8) }
                    }
                }
                if !earnings.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(text: "Earnings")
                        Panel { ForEach(earnings) { e in EarningsRow(item: e, showSymbol: false).padding(12); if e.id != earnings.last?.id { Divide() } } }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    SectionTitle(text: "News and filings")
                    if news.isEmpty { Text(loading ? "Loading" : "No recent stories found.").font(.subheadline).foregroundStyle(theme.secondary).padding(.vertical, 8) }
                    ForEach(news) { a in ArticleRow(article: a); Divide() }
                }
            }
            .padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .background(theme.background)
        .navigationTitle(item.symbol)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.updateWatchlist { l in
                        if let i = l.firstIndex(where: { $0.symbol == item.symbol }) { l.remove(at: i) }
                        else { l.append(WatchItem(item.symbol, profile?.name ?? item.name, group: item.group)) }
                    }
                } label: { Label(watched == nil ? "Add to Watchlist" : "Remove from Watchlist", systemImage: watched == nil ? "plus" : "minus") }
            }
        }
        .task(id: item.symbol) { await load() }
    }

    private var stats: [(String, String)] {
        var o: [(String, String)] = []
        func add(_ k: String, _ v: Double?, _ f: (Double) -> String = { Fmt.number($0) }) { if let v { o.append((k, f(v))) } }
        add("Previous close", quote?.previousClose); add("Open", quote?.open); add("High", quote?.high); add("Low", quote?.low)
        let m = metrics ?? model.snapshot.metrics[item.symbol]
        add("52-week high", m?.high52); add("52-week low", m?.low52)
        add("Market cap", profile?.marketCapMillions) { Fmt.compact($0 * 1_000_000) }
        add("P/E (TTM)", m?.peTTM) { Fmt.number($0, decimals: 1) }
        add("EPS (TTM)", m?.epsTTM)
        add("Dividend yield", m?.dividendYield) { Fmt.number($0) + "%" }
        add("Beta", m?.beta)
        return o
    }

    private func load() async {
        loading = true; error = nil
        let s = model.service, sym = item.symbol
        if quote == nil {
            do { fetched = try await s.quote(sym) } catch let e { error = (e as? DataError)?.errorDescription ?? "The price could not be loaded." }
        }
        async let p = try? s.profile(sym)
        async let m = try? s.metrics(sym)
        async let e = try? s.earnings(sym)
        async let n = s.companyNews(item)
        profile = await p; metrics = await m
        earnings = Array((await e ?? []).sorted { $0.date > $1.date }.prefix(6))
        news = await n
        loading = false
    }
}

struct EarningsRow: View {
    let item: EarningsItem
    var showSymbol = true
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                if showSymbol { Text(item.symbol).font(.figure(.subheadline, .semibold)) }
                else { Text(dateText).font(.figure(.subheadline, .semibold)) }
                Text(item.hourLabel + (item.quarter.map { ", Q\($0)" } ?? "")).font(.caption).foregroundStyle(theme.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let a = item.epsActual {
                    HStack(spacing: 8) {
                        if let p = item.surprisePercent { Text((p > 0 ? "BEAT " : p < 0 ? "MISS " : "IN LINE ") + Fmt.percent(p)).font(.figure(.caption, .semibold)).foregroundStyle(theme.move(p)) }
                        Text("EPS \(Fmt.number(a))").font(.figure(.subheadline))
                    }
                    if let e = item.epsEstimate { Text("Estimate \(Fmt.number(e))").font(.caption).foregroundStyle(theme.secondary) }
                } else {
                    Text(item.epsEstimate.map { "Est. EPS \(Fmt.number($0))" } ?? "No estimate").font(.figure(.subheadline))
                    if let r = item.revenueEstimate { Text("Revenue \(Fmt.compact(r))").font(.caption).foregroundStyle(theme.secondary) }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
    private var dateText: String { MarketCalendar().date(fromKey: item.date, hour: 12).map { Fmt.date($0, "MMM d, yyyy") } ?? item.date }
}
