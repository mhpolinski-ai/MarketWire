import SwiftUI
import Charts
import MarketWireCore

/// Interactive price chart. Points are spaced evenly, so nights and weekends leave no gaps.
struct PriceChart: View {
    let target: ChartTarget
    var assetClass: AssetClass = .stock
    @State private var range: ChartRange = .d1
    @State private var series: ChartSeries?
    @State private var message: String?
    @State private var selected: Int?
    @State private var attempt = 0
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private struct Request: Hashable { let target: ChartTarget; let range: ChartRange; let attempt: Int }

    init(target: ChartTarget, assetClass: AssetClass = .stock, initial: ChartRange = .d1) {
        self.target = target; self.assetClass = assetClass
        _range = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header.frame(minHeight: 38, alignment: .leading)
            ZStack {
                if let s = series { chart(s) }
                else if let message {
                    VStack(spacing: 10) {
                        Text(message).font(.subheadline).foregroundStyle(theme.secondary).multilineTextAlignment(.center)
                        Button("Try Again") { attempt += 1 }.buttonStyle(.bordered)
                    }
                    .padding()
                } else { ProgressView() }
            }
            .frame(maxWidth: .infinity).frame(height: 240)
            HStack(spacing: 0) {
                ForEach(ChartRange.allCases) { r in
                    Button { range = r } label: {
                        Text(r.rawValue).font(.figure(.caption, .semibold)).foregroundStyle(r == range ? theme.onAccent : theme.secondary)
                            .frame(maxWidth: .infinity, minHeight: 34).background(r == range ? theme.accent : .clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(r == range ? [.isSelected] : [])
                }
            }
            .background(theme.panel).clipShape(RoundedRectangle(cornerRadius: 4))
            if let s = series { Text(caption(s)).font(.caption).foregroundStyle(theme.secondary) }
        }
        .task(id: Request(target: target, range: range, attempt: attempt)) { await load() }
    }

    private func load() async {
        series = nil; message = nil; selected = nil
        do { let s = try await model.service.chart(target, range); if !Task.isCancelled { series = s } }
        catch is CancellationError {}
        catch { if !Task.isCancelled { message = (error as? DataError)?.errorDescription ?? "The chart could not be loaded." } }
    }

    private func value(_ v: Double) -> String { assetClass == .yield ? Fmt.number(v) + "%" : Fmt.number(v) }

    @ViewBuilder private var header: some View {
        if let s = series, let last = s.candles.last {
            let i = selected.map { min(max($0, 0), s.candles.count - 1) }
            let c = i.map { s.candles[$0] } ?? last
            let first = s.candles[0].close
            let pct = first == 0 ? 0 : (c.close - first) / first * 100
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text(value(c.close)).font(.figure(.headline, .semibold))
                    if assetClass == .yield {
                        Text("\(c.close >= first ? "+" : "-")\(Fmt.number(abs(c.close - first) * 100, decimals: 0)) bps").font(.figure(.subheadline)).foregroundStyle(theme.move(c.close - first))
                    } else { Text(Fmt.percent(pct)).font(.figure(.subheadline)).foregroundStyle(theme.move(pct)) }
                }
                Text(i == nil ? "Change over \(range.rawValue)" : Fmt.date(c.time, range.isIntraday ? "EEE MMM d, h:mm a" : "MMM d, yyyy")).font(.caption).foregroundStyle(theme.secondary)
            }
        }
    }

    private func chart(_ s: ChartSeries) -> some View {
        let pts = s.candles
        let closes = pts.map(\.close)
        let lo = closes.min() ?? 0, hi = closes.max() ?? 1
        let pad = max((hi - lo) * 0.08, abs(hi) * 0.0005)
        let color = theme.move(closes.trend)
        let ticks = Self.ticks(pts.count)
        return Chart {
            ForEach(Array(pts.enumerated()), id: \.offset) { p in
                marks(p.offset, p.element.close, floor: lo - pad, color: color)
            }
            if let i = selected, pts.indices.contains(i) {
                RuleMark(x: .value("Time", i)).foregroundStyle(theme.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Time", i), y: .value("Price", pts[i].close)).foregroundStyle(theme.text).symbolSize(36)
            }
        }
        .chartXScale(domain: 0...max(pts.count - 1, 1))
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: ticks) { v in
                AxisGridLine().foregroundStyle(theme.divider)
                AxisValueLabel {
                    if let i = v.as(Int.self), pts.indices.contains(i) { Text(Fmt.date(pts[i].time, axisFormat)).font(.figure(size: 10)).foregroundStyle(theme.secondary) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { v in
                AxisGridLine().foregroundStyle(theme.divider)
                AxisValueLabel { if let d = v.as(Double.self) { Text(value(d)).font(.figure(size: 10)).foregroundStyle(theme.secondary) } }
            }
        }
        .accessibilityLabel("Price chart, \(range.rawValue)")
        .accessibilityValue("From \(value(closes.first ?? 0)) to \(value(closes.last ?? 0)), low \(value(lo)), high \(value(hi))")
    }

    @ChartContentBuilder
    private func marks(_ i: Int, _ close: Double, floor: Double, color: Color) -> some ChartContent {
        AreaMark(x: .value("Time", i), yStart: .value("Low", floor), yEnd: .value("Price", close))
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))
        LineMark(x: .value("Time", i), y: .value("Price", close))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.6))
    }

    private var axisFormat: String {
        switch range {
        case .d1: return "h:mm"
        case .d5, .m1, .m3: return "MMM d"
        case .m6, .ytd, .y1: return "MMM"
        case .y5, .max: return "yyyy"
        }
    }
    /// Four interior ticks, kept off the edges so labels are not cut.
    static func ticks(_ n: Int) -> [Int] { n < 6 ? Array(0..<n) : (0..<4).map { Int(Double(n) * (0.1 + 0.25 * Double($0))) } }

    private func caption(_ s: ChartSeries) -> String {
        switch s.basis {
        case .direct: return "Source: \(s.source)"
        case .proxy(let p): return "Price of the \(p) fund, which tracks this market. Source: \(s.source)"
        case .officialClose: return "Official daily values. Source: \(s.source)"
        }
    }
}
