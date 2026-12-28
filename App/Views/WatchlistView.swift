import SwiftUI
import MarketWireCore

struct WatchlistView: View {
    @State private var adding = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var groups: [(name: String, items: [WatchItem])] {
        let w = model.watchlist
        let extra = w.map(\.group).filter { !WatchItem.groups.contains($0) }
        var seen = Set<String>()
        return (WatchItem.groups + extra).filter { seen.insert($0).inserted }.map { g in (g, w.filter { $0.group == g }) }.filter { !$0.items.isEmpty }
    }

    var body: some View {
        List {
            StatusStrip().padding(.vertical, 8).denseRow(theme)
            let fav = model.watchlist.filter(\.isFavorite)
            if !fav.isEmpty { section("Favorites", fav) }
            ForEach(groups, id: \.name) { section($0.name, $0.items) }
            if model.watchlist.isEmpty { EmptyNote(title: "Your watchlist is empty", detail: "Use the plus button to add a stock or fund.", icon: "list.bullet.rectangle").denseRow(theme) }
        }
        .denseList(theme)
        .refreshable { await model.refresh() }
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) { EditButton() }
            #endif
            ToolbarItem(placement: .primaryAction) { Button { adding = true } label: { Label("Add Security", systemImage: "plus") } }
        }
        .sheet(isPresented: $adding) { Themed { AddSymbolView() } }
    }

    private func section(_ title: String, _ items: [WatchItem]) -> some View {
        Section {
            ForEach(items) { w in
                NavigationLink(value: Route.stock(w)) { StockRow(item: w, quote: model.snapshot.watch[w.symbol], spark: model.snapshot.sparks[w.symbol] ?? []) }
                    .denseRow(theme)
                    .swipeActions(edge: .leading) { Button(w.isFavorite ? "Unfavorite" : "Favorite") { favorite(w) }.tint(theme.accent) }
                    .contextMenu {
                        Button(w.isFavorite ? "Remove from Favorites" : "Add to Favorites") { favorite(w) }
                        Menu("Move to Group") { ForEach(WatchItem.groups, id: \.self) { g in Button(g) { edit(w) { $0.group = g } } } }
                        Button("Remove", role: .destructive) { remove([w.symbol]) }
                    }
            }
            .onMove { from, to in
                let visible = items.map(\.symbol)
                model.updateWatchlist { $0 = $0.moving(in: visible, from: from, to: to) }
            }
            .onDelete { idx in remove(Set(idx.map { items[$0].symbol })) }
        } header: { SectionTitle(text: title) }
    }

    private func edit(_ w: WatchItem, _ f: (inout WatchItem) -> Void) {
        model.updateWatchlist { l in if let i = l.firstIndex(where: { $0.symbol == w.symbol }) { f(&l[i]) } }
    }
    private func favorite(_ w: WatchItem) { edit(w) { $0.isFavorite.toggle() } }
    private func remove(_ s: Set<String>) { model.updateWatchlist { $0.removeAll { s.contains($0.symbol) } } }
}

struct StockRow: View {
    let item: WatchItem
    let quote: Quote?
    let spark: [Double]
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.symbol).font(.figure(.body, .semibold))
                Text(item.name).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Sparkline(values: spark, color: theme.move(spark.trend)).frame(width: 56, height: 24)
            if let q = quote {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.price(q)).font(.figure(.body)).lineLimit(1).minimumScaleFactor(0.8)
                    if let e = q.extended {
                        Text("\(e.session.shortLabel) \(Fmt.percent(e.changePercent))").font(.figure(.caption2)).foregroundStyle(theme.move(e.change))
                    }
                }
                .frame(width: 84, alignment: .trailing)
                MoveText(quote: q, style: .subheadline).frame(width: 78, alignment: .trailing)
            } else { Text("--").font(.figure(.body)).foregroundStyle(theme.secondary).frame(width: 84, alignment: .trailing) }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quote?.spoken(item.name, .stock) ?? "\(item.name), no price")
    }
}

struct AddSymbolView: View {
    @State private var text = ""
    @State private var results: [SymbolMatch] = []
    @State private var message: String?
    @State private var searching = false
    @State private var group = "Other"
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ticker or company name", text: $text).autocorrectionDisabled()
                    Picker("Add to group", selection: $group) { ForEach(WatchItem.groups, id: \.self) { Text($0) } }
                }
                Section {
                    if searching { ProgressView() }
                    if let message { Text(message).foregroundStyle(theme.secondary) }
                    ForEach(results) { r in
                        let has = model.watchlist.contains { $0.symbol == r.symbol }
                        Button {
                            model.updateWatchlist { $0.append(WatchItem(r.symbol, r.name, group: group)) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(r.symbol).font(.figure(.body, .semibold))
                                    Text(r.name).font(.caption).foregroundStyle(theme.secondary)
                                }
                                Spacer()
                                Text(has ? "Added" : "Add").foregroundStyle(has ? theme.secondary : theme.link)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(has)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Security")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 440, height: 460)
        #endif
        .task(id: text) {
            let q = text.trimmingCharacters(in: .whitespaces)
            results = []; message = nil
            guard !q.isEmpty else { searching = false; return }
            // Wait for a pause in typing before spending a request.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            searching = true
            do {
                let r = try await model.service.search(q)
                guard !Task.isCancelled else { return }
                results = r
                if r.isEmpty { message = "No U.S.-listed match for \"\(q)\"." }
            } catch { if !Task.isCancelled { message = (error as? DataError)?.errorDescription ?? "Search is not available right now." } }
            searching = false
        }
    }
}
