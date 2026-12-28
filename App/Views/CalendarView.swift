import SwiftUI
import MarketWireCore

struct CalendarView: View {
    private enum Mode: String, CaseIterable { case economic = "Economic", earnings = "Earnings" }
    @State private var mode: Mode = .economic
    @State private var watchedOnly = true
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Picker("Calendar", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 420)
            Divide()
            List { if mode == .economic { economic } else { earnings } }.denseList(theme)
        }
        .toolbar { RefreshButton(model: model) }
    }

    @ViewBuilder private var economic: some View {
        let cal = MarketCalendar(), today = cal.dayKey(Date())
        let upcoming = model.snapshot.events.filter { cal.dayKey($0.date) >= today }
        let past = model.snapshot.events.filter { cal.dayKey($0.date) < today }.reversed()
        if KeychainStore().key(for: .fred) == nil {
            Text("Add your free FRED key in Settings to see CPI, jobs, GDP and other releases. Fed meetings appear without it.").font(.subheadline).foregroundStyle(theme.secondary).padding(.vertical, 10).denseRow(theme)
        }
        Section { ForEach(upcoming) { EventRow(event: $0).padding(.vertical, 10).denseRow(theme) } } header: { SectionTitle(text: "Upcoming", note: "Eastern Time") }
        if !past.isEmpty { Section { ForEach(Array(past)) { EventRow(event: $0).padding(.vertical, 10).denseRow(theme) } } header: { SectionTitle(text: "Past week") } }
        Text("Values are the latest published figures and the prior reading. Consensus forecasts are paid data and are not shown.").font(.caption).foregroundStyle(theme.secondary).padding(.vertical, 10).denseRow(theme)
    }

    @ViewBuilder private var earnings: some View {
        let mine = Set(model.watchlist.map(\.symbol))
        let list = model.snapshot.earnings.filter { !watchedOnly || mine.contains($0.symbol) }
        let days = Dictionary(grouping: list, by: \.date).sorted { $0.key < $1.key }
        Toggle("Watchlist companies only", isOn: $watchedOnly).font(.subheadline).padding(.vertical, 6).denseRow(theme)
        if days.isEmpty { EmptyNote(title: "No earnings listed", detail: KeychainStore().key(for: .finnhub) == nil ? "Add your free Finnhub key in Settings." : "Nothing is scheduled in the next few weeks.", icon: "calendar").denseRow(theme) }
        ForEach(days, id: \.key) { day, items in
            Section {
                ForEach(items) { e in
                    NavigationLink(value: Route.stock(model.watchlist.first { $0.symbol == e.symbol } ?? WatchItem(e.symbol, e.symbol, group: "Other"))) { EarningsRow(item: e).padding(.vertical, 8) }.denseRow(theme)
                }
            } header: { SectionTitle(text: MarketCalendar().date(fromKey: day, hour: 12).map { Fmt.date($0, "EEEE, MMMM d") } ?? day) }
        }
    }
}
