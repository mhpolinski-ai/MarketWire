#if os(iOS)
import WidgetKit
import SwiftUI
import MarketWireCore

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MarketWireLock", intent: LockIntent.self, provider: LockProvider()) { LockRoot(entry: $0) }
            .configurationDisplayName("Security")
            .description("One stock, fund or market, with market status.")
            .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

/// The Lock Screen draws widgets in one color, so direction is shown with signs and arrows.
struct LockRoot: View {
    let entry: LockEntry
    @Environment(\.widgetFamily) private var family

    private var move: String { entry.quote.map { Fmt.move($0, assetClass: entry.assetClass) } ?? "--" }
    private var arrow: String { (entry.quote?.change ?? 0) >= 0 ? "arrow.up.right" : "arrow.down.right" }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label("\(entry.name) \(move)", systemImage: arrow)
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Text(entry.name).font(.system(size: 11, weight: .bold)).minimumScaleFactor(0.6)
                        Image(systemName: arrow).font(.system(size: 11, weight: .bold)).widgetAccentable()
                        Text(entry.quote.map { entry.assetClass == .yield ? Fmt.price($0, assetClass: .yield) : Fmt.number(abs($0.changePercent), decimals: 1) + "%" } ?? "--").font(.figure(size: 12, .semibold)).minimumScaleFactor(0.6)
                    }
                    .lineLimit(1).padding(4)
                }
            default:
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(entry.name).font(.system(size: 13, weight: .bold)).widgetAccentable()
                        Spacer(minLength: 2)
                        Text(entry.quote.map { Fmt.price($0, assetClass: entry.assetClass) } ?? "--").font(.figure(size: 13, .semibold))
                        Text(move).font(.figure(size: 13, .semibold))
                    }
                    .minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        Text(MarketCalendar().status(at: entry.date).session.label)
                        if entry.isOffline { Text("OFFLINE") } else if let q = entry.quote { Text(q.basisLabel) }
                    }
                    .font(.system(size: 11)).opacity(0.75).minimumScaleFactor(0.8)
                    if let h = entry.headline { Text(h.title).font(.system(size: 12)).minimumScaleFactor(0.9) }
                }
                .lineLimit(1)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(AppEnvironment.symbolURL(entry.id))
        .accessibilityElement(children: .combine)
    }
}
#endif
