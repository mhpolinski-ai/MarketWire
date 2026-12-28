import SwiftUI
import MarketWireCore

struct AlertsView: View {
    @State private var denied = false
    @State private var editing: PriceRule?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private func bind<T>(_ k: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { model.prefs[keyPath: k] }, set: { v in model.updatePrefs { $0[keyPath: k] = v } })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Notifications on this device", isOn: Binding(get: { model.device.notificationsEnabled }, set: { on in Task { denied = !(await model.setNotifications(on)) } }))
                if denied { Text("Notifications are turned off for MarketWire. Allow them in System Settings, then try again.").font(.footnote).foregroundStyle(theme.negative) }
                if model.device.notificationsEnabled { Button("Send Test Notification") { Task { await NotificationManager.shared.sendTest() } } }
            } footer: {
                #if os(iOS)
                Text("Briefings arrive on time. Alerts are found when iOS lets the app refresh in the background, which can take 15 minutes or several hours. For faster alerts, keep MarketWire running on your Mac or set up the push relay in Settings.")
                #else
                Text("Alerts work while MarketWire is running, including from the menu bar, and your Mac is awake.")
                #endif
            }
            Section("Recent alerts") {
                if model.alertHistory.isEmpty { Text("No alerts yet.").foregroundStyle(theme.secondary) }
                ForEach(model.alertHistory.prefix(15)) { e in
                    Button {
                        if let u = e.url { model.open(AppEnvironment.articleURL(u)) } else if let s = e.symbol { model.open(AppEnvironment.symbolURL(s)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text(e.title).font(.subheadline.weight(.semibold)); Spacer(); Text(Fmt.stamp(e.date)).font(.caption).foregroundStyle(theme.secondary) }
                            Text(e.body).font(.footnote).foregroundStyle(theme.secondary).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if !model.alertHistory.isEmpty { Button("Clear History", role: .destructive) { model.clearAlertHistory() } }
            }
            Section {
                ForEach(model.prefs.rules) { r in
                    HStack {
                        Button { editing = r } label: {
                            VStack(alignment: .leading) { Text(r.symbol).font(.figure(.body, .semibold)); Text(r.summary).font(.caption).foregroundStyle(theme.secondary) }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Toggle("Enabled", isOn: Binding(get: { r.enabled }, set: { v in model.updatePrefs { p in if let i = p.rules.firstIndex(where: { $0.id == r.id }) { p.rules[i].enabled = v } } })).labelsHidden()
                    }
                }
                .onDelete { idx in model.updatePrefs { $0.rules.remove(atOffsets: idx) } }
                Button("Add Price Alert") { editing = PriceRule(symbol: model.watchlist.first?.symbol ?? "SPY", condition: .above, value: 0) }.disabled(model.watchlist.isEmpty)
            } header: { Text("Price alerts") } footer: { Text("Each rule can alert once per trading day.") }
            Section("Alert types") {
                ForEach(AlertKind.allCases) { k in
                    Toggle(k.name, isOn: Binding(get: { model.prefs.alerts.contains(k) }, set: { on in model.updatePrefs { if on { $0.alerts.insert(k) } else { $0.alerts.remove(k) } } }))
                }
            }
            Section {
                threshold("Watchlist price move", \.priceMovePercent, 1...20)
                threshold("Crash or rally (S&P 500)", \.marketMovePercent, 0.5...10)
                threshold("Oil price move", \.oilMovePercent, 1...15)
            } header: { Text("Thresholds") } footer: { Text("You are alerted again each time the move grows by another full step.") }
            Section {
                ForEach(BriefingKind.allCases) { k in
                    if let i = model.prefs.briefings.firstIndex(where: { $0.kind == k }) {
                        let b = model.prefs.briefings[i]
                        HStack {
                            Toggle(k.title, isOn: Binding(get: { b.enabled }, set: { v in model.updatePrefs { $0.briefings[i].enabled = v } }))
                            ClockPicker(label: k.title, time: Binding(get: { b.time }, set: { v in model.updatePrefs { $0.briefings[i].time = v } }))
                        }
                    }
                }
            } header: { Text("Daily briefings (Eastern Time)") } footer: { Text("Sent on trading days only. Prices appear in a briefing when the app refreshed within the hour before it.") }
            Section {
                Toggle("Quiet hours", isOn: bind(\.quietEnabled))
                if model.prefs.quietEnabled {
                    HStack { Text("From"); Spacer(); ClockPicker(label: "Quiet hours start", time: bind(\.quietStart)) }
                    HStack { Text("Until"); Spacer(); ClockPicker(label: "Quiet hours end", time: bind(\.quietEnd)) }
                    Toggle("Allow critical alerts", isOn: bind(\.criticalDuringQuiet))
                }
            } header: { Text("Quiet hours (Eastern Time)") } footer: { Text("Critical alerts are Fed decisions, inflation and jobs reports, market moves of 5% or more, and your own price alerts. Briefings you schedule are always sent.") }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).background(theme.background)
        .sheet(item: $editing) { r in Themed { RuleEditor(rule: r) } }
    }

    private func threshold(_ name: String, _ k: WritableKeyPath<Preferences, Double>, _ r: ClosedRange<Double>) -> some View {
        Stepper(value: bind(k), in: r, step: 0.5) { HStack { Text(name); Spacer(); Text("\(Fmt.number(model.prefs[keyPath: k], decimals: 1))%").font(.figure(.body)) } }
    }
}

/// Edits a wall-clock time in Eastern Time, whatever the device's own time zone.
struct ClockPicker: View {
    let label: String
    @Binding var time: ClockTime
    var body: some View {
        DatePicker(label, selection: Binding(
            get: { MarketCalendar().date(2026, 1, 5, time.hour, time.minute) },
            set: { let c = MarketCalendar.eastern.dateComponents([.hour, .minute], from: $0); time = ClockTime(c.hour ?? 0, c.minute ?? 0) }), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .environment(\.timeZone, MarketCalendar.timeZone)
    }
}

struct RuleEditor: View {
    @State var rule: PriceRule
    @State private var text = ""
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var parsed: Double? { Double(text.replacingOccurrences(of: ",", with: "")).flatMap { $0 > 0 && $0.isFinite ? $0 : nil } }
    private var symbols: [String] { let w = model.watchlist.map(\.symbol); return w.contains(rule.symbol) ? w : [rule.symbol] + w }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Security", selection: $rule.symbol) { ForEach(symbols, id: \.self) { Text($0) } }
                Picker("Condition", selection: $rule.condition) { ForEach(PriceRule.Condition.allCases) { Text($0.name).tag($0) } }
                TextField(rule.condition == .percentMove ? "Percent" : "Price in dollars", text: $text)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                if let q = model.snapshot.watch[rule.symbol] { Text("Now \(Fmt.price(q))").font(.footnote).foregroundStyle(theme.secondary) }
            }
            .formStyle(.grouped)
            .navigationTitle("Price Alert")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let v = parsed else { return }
                        var r = rule; r.value = v; r.enabled = true
                        model.updatePrefs { p in if let i = p.rules.firstIndex(where: { $0.id == r.id }) { p.rules[i] = r } else { p.rules.append(r) } }
                        dismiss()
                    }
                    .disabled(parsed == nil)
                }
            }
        }
        #if os(macOS)
        .frame(width: 400, height: 300)
        #endif
        .onAppear { if rule.value > 0 { text = String(rule.value) } }
    }
}
