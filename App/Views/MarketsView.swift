import SwiftUI
import MarketWireCore

struct MarketsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let s = model.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StatusStrip()
                if s.issues.contains(where: { $0.message.contains("Add your free") }) { SetupCard() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 8)], spacing: 8) {
                    ForEach(MarketCatalog.overview) { i in
                        NavigationLink(value: Route.market(i.id)) { MarketCard(instrument: i, quote: s.overview[i.id], spark: s.sparks[i.id] ?? []) }.buttonStyle(.plain)
                    }
                }
                Text("Cards marked VIA show the live price of an exchange-traded fund that tracks the market. The fund's price is not the index level. Small charts cover about 30 trading days.")
                    .font(.caption).foregroundStyle(theme.secondary)

                let top = NewsRanker.top(s.articles, count: 5)
                if !top.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionTitle(text: "Top stories")
                        ForEach(top) { a in ArticleRow(article: a); if a.id != top.last?.id { Divide() } }
                    }
                }
                if let m = s.movers, !(m.gainers.isEmpty && m.losers.isEmpty) { MoversPanel(movers: m) }
                let next = s.events.filter { $0.date > Date() }.prefix(4)
                if !next.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(text: "Coming up", note: "Eastern Time")
                        Panel { ForEach(Array(next)) { e in EventRow(event: e).padding(12); if e.id != next.last?.id { Divide() } } }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh() }
        .toolbar { RefreshButton(model: model) }
    }
}

/// Shown until the required free keys are entered.
struct SetupCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                Text("Finish setup").font(.headline)
                Text("Add your free Finnhub, Twelve Data and FRED keys to turn on live prices, charts and the calendar. Until then only free public data appears.")
                    .font(.subheadline).foregroundStyle(theme.secondary)
                Button("Open Settings") { model.tab = .settings }.buttonStyle(.borderedProminent).foregroundStyle(theme.onAccent)
            }
            .padding(14)
        }
    }
}

struct MarketCard: View {
    let instrument: Instrument
    let quote: Quote?
    let spark: [Double]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(instrument.shortName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(quote?.basisLabel ?? "NO DATA").font(.caption2.weight(.medium)).foregroundStyle(theme.secondary).lineLimit(1)
            }
            if let q = quote {
                Text(Fmt.price(q, assetClass: instrument.assetClass)).font(.figure(.title3, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 8) {
                    MoveText(quote: q, assetClass: instrument.assetClass, style: .footnote)
                    if instrument.assetClass != .yield { Text(Fmt.change(q)).font(.figure(.footnote)).foregroundStyle(theme.move(q.change)).lineLimit(1) }
                }
                .minimumScaleFactor(0.8)
                Sparkline(values: spark, color: theme.move(spark.trend)).frame(height: 26)
                Text(footer(q)).font(.caption2).foregroundStyle(theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text("--").font(.figure(.title3)).foregroundStyle(theme.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(theme.divider, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quote?.spoken(instrument.name, instrument.assetClass) ?? "\(instrument.name), no data")
        .accessibilityAddTraits(.isButton)
    }

    private func footer(_ q: Quote) -> String {
        if let e = q.extended { return "\(e.session.shortLabel) \(Fmt.number(e.price)) \(Fmt.percent(e.changePercent))" }
        if let r = q.reference { return "Index close \(Fmt.number(r.value)), \(Fmt.date(r.date, "MMM d"))" }
        if instrument.assetClass == .crypto { return "24-hour change" }
        return q.freshness == .endOfDay ? "Close of \(Fmt.date(q.marketTime, "MMM d"))" : Fmt.stamp(q.marketTime)
    }
}

struct MoversPanel: View {
    let movers: Movers
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: movers.title, note: movers.asOf)
            HStack(alignment: .top, spacing: 8) {
                column("Gainers", movers.gainers)
                column("Losers", movers.losers)
            }
        }
    }
    private func column(_ title: String, _ list: [Mover]) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(theme.secondary)
                if list.isEmpty { Text("None today").font(.footnote).foregroundStyle(theme.secondary) }
                ForEach(list.prefix(5)) { m in
                    NavigationLink(value: Route.stock(model.watchlist.first { $0.symbol == m.symbol } ?? WatchItem(m.symbol, m.symbol, group: "Other"))) {
                        HStack {
                            Text(m.symbol).font(.figure(.footnote, .semibold))
                            Spacer()
                            Text(Fmt.percent(m.changePercent)).font(.figure(.footnote)).foregroundStyle(theme.move(m.changePercent))
                        }
                        .frame(minHeight: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
    }
}

struct EventRow: View {
    let event: EconomicEvent
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Fmt.date(event.date, "EEE MMM d")).font(.figure(.caption, .semibold))
                Text(Fmt.date(event.date, "h:mm a")).font(.figure(.caption)).foregroundStyle(theme.secondary)
            }
            .frame(width: 88, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(event.title).font(.subheadline.weight(.semibold))
                    if event.importance == .high { Text("HIGH IMPACT").font(.caption2.weight(.bold)).foregroundStyle(theme.accent) }
                }
                if event.readings.isEmpty { Text(event.detail).font(.caption).foregroundStyle(theme.secondary) }
                ForEach(event.readings, id: \.id) { r in
                    Text("\(r.label): \(r.formatted(r.value))" + (r.prior.map { ", prior \(r.formatted($0))" } ?? "") + " (\(Self.period(r.period)))").font(.caption).foregroundStyle(theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
    static func period(_ p: String) -> String { MarketCalendar().date(fromKey: p, hour: 12).map { Fmt.date($0, "MMM yyyy") } ?? p }
}
