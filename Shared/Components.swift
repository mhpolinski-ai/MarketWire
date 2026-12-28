import SwiftUI
import MarketWireCore

/// Miniature line chart. The scale fits the data, so it shows shape and not magnitude.
struct Sparkline: View {
    let values: [Double]
    let color: Color
    var lineWidth: CGFloat = 1.4

    var body: some View {
        GeometryReader { g in
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let span = hi - lo
            Path { p in
                guard values.count > 1 else { return }
                for (i, v) in values.enumerated() {
                    let x = g.size.width * CGFloat(i) / CGFloat(values.count - 1)
                    let f = span == 0 ? 0.5 : (v - lo) / span
                    let y = (g.size.height - lineWidth) * CGFloat(1 - f) + lineWidth / 2
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

extension Array where Element == Double {
    /// Direction of the charted period, used to color its sparkline.
    var trend: Double { (last ?? 0) - (first ?? 0) }
}

extension Quote {
    /// Spoken description that includes what the number is and how old it is.
    func spoken(_ name: String, _ c: AssetClass) -> String {
        "\(name), \(Fmt.price(self, assetClass: c)), \(change > 0 ? "up" : change < 0 ? "down" : "unchanged") \(Fmt.move(self, assetClass: c)), \(basisLabel), as of \(Fmt.stamp(marketTime))"
    }
}
