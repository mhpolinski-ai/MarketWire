import SwiftUI
import MarketWireCore

struct SectionTitle: View {
    let text: String
    var note: String? = nil
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note).font(.caption).foregroundStyle(theme.secondary) }
        }
    }
}

/// Panel with the squared corners used throughout the app.
struct Panel<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(theme.divider, lineWidth: 1))
    }
}

struct Divide: View {
    @Environment(\.theme) private var theme
    var body: some View { theme.divider.frame(height: 1) }
}

/// Market session, data age and connection state.
struct StatusStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let s = MarketCalendar().status(at: ctx.date)
            HStack(spacing: 8) {
                Image(systemName: s.session == .open ? "circle.fill" : "circle").font(.system(size: 8))
                    .foregroundStyle(s.session == .open ? theme.positive : theme.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.session.label).font(.caption.weight(.bold))
                    Text(s.detail).font(.caption).foregroundStyle(theme.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    if model.snapshot.isOffline {
                        Label("OFFLINE", systemImage: "wifi.slash").font(.caption.weight(.bold)).foregroundStyle(theme.negative)
                    } else if model.isStreaming {
                        Text("STREAMING").font(.caption.weight(.bold)).foregroundStyle(theme.positive)
                    }
                    Text(model.snapshot.hasPrices ? "Updated \(Fmt.stamp(model.snapshot.updated, now: ctx.date))" : "Not updated yet").font(.caption).foregroundStyle(theme.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct MoveText: View {
    let quote: Quote
    var assetClass: AssetClass = .stock
    var style: Font.TextStyle = .callout
    @Environment(\.theme) private var theme
    var body: some View {
        Text(Fmt.move(quote, assetClass: assetClass)).font(.figure(style, .semibold)).foregroundStyle(theme.move(quote.change)).lineLimit(1)
    }
}

struct MarketRow: View {
    let instrument: Instrument
    let quote: Quote?
    let spark: [Double]
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(instrument.shortName).font(.callout.weight(.semibold)).lineLimit(1)
                Text(quote?.basisLabel ?? "NO DATA").font(.caption2).foregroundStyle(theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Sparkline(values: spark, color: theme.move(spark.trend)).frame(width: 52, height: 20)
            if let q = quote {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.price(q, assetClass: instrument.assetClass)).font(.figure(.callout)).lineLimit(1)
                    MoveText(quote: q, assetClass: instrument.assetClass, style: .caption)
                }
                .frame(width: 92, alignment: .trailing)
            } else { Text("--").font(.figure(.callout)).foregroundStyle(theme.secondary).frame(width: 92, alignment: .trailing) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quote?.spoken(instrument.name, instrument.assetClass) ?? "\(instrument.name), no data")
    }
}

struct ArticleRow: View {
    let article: Article
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        let saved = model.library.isSaved(article)
        HStack(alignment: .top, spacing: 8) {
            Button { openURL(article.url) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if article.categories.contains(.breaking) {
                            Text("BREAKING").font(.caption2.weight(.bold)).foregroundStyle(theme.onAccent).padding(.horizontal, 5).padding(.vertical, 2).background(theme.accent)
                        }
                        Text(article.publisher).font(.caption.weight(.semibold)).foregroundStyle(theme.accent)
                        Text(Fmt.stamp(article.published)).font(.caption).foregroundStyle(theme.secondary)
                    }
                    .lineLimit(1)
                    Text(article.title).font(.headline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let s = article.summary { Text(s).font(.subheadline).foregroundStyle(theme.secondary).lineLimit(3).multilineTextAlignment(.leading) }
                    if !article.tickers.isEmpty || !article.alsoReportedBy.isEmpty {
                        HStack(spacing: 8) {
                            if !article.tickers.isEmpty { Text(article.tickers.joined(separator: "  ")).font(.figure(.caption, .semibold)).foregroundStyle(theme.link) }
                            if !article.alsoReportedBy.isEmpty { Text("Also: \(article.alsoReportedBy.joined(separator: ", "))").font(.caption).foregroundStyle(theme.secondary) }
                        }
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the original article")
            Button { model.toggleSaved(article) } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark").foregroundStyle(saved ? theme.accent : theme.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(saved ? "Remove from saved articles" : "Save article")
        }
        .padding(.vertical, 10)
        .contextMenu {
            Button(saved ? "Remove from Saved" : "Save Article") { model.toggleSaved(article) }
            ShareLink("Share", item: article.url)
        }
    }
}

struct EmptyNote: View {
    let title: String
    let detail: String
    var icon = "tray"
    var body: some View { ContentUnavailableView(title, systemImage: icon, description: Text(detail)).padding(.vertical, 24) }
}

struct RefreshButton: ToolbarContent {
    let model: AppModel
    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { Task { await model.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(model.isRefreshing)
        }
    }
}

/// Plain list styled for dense rows on the theme background.
extension View {
    func denseRow(_ t: Theme) -> some View {
        listRowBackground(t.background).listRowSeparatorTint(t.divider).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
    }
    func denseList(_ t: Theme) -> some View { listStyle(.plain).scrollContentBackground(.hidden).background(t.background) }
}
