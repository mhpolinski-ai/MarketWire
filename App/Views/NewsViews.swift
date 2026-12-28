import SwiftUI
import MarketWireCore

struct NewsView: View {
    @State private var category: NewsCategory?
    @State private var query = ""
    @State private var byImpact = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var items: [Article] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = model.snapshot.articles.filter { a in
            (category == nil || a.categories.contains(category!)) &&
            (q.isEmpty || a.title.localizedCaseInsensitiveContains(q) || a.publisher.localizedCaseInsensitiveContains(q) || a.tickers.contains(q.uppercased()))
        }
        return byImpact ? NewsRanker.top(list, count: 200) : list
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("All", nil)
                    ForEach(NewsCategory.allCases) { chip($0.rawValue, $0) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            Divide()
            List {
                if items.isEmpty {
                    EmptyNote(title: "No stories", detail: model.snapshot.articles.isEmpty ? "News appears here after the first refresh. Settings shows the state of each source." : "Nothing matches this filter right now.", icon: "newspaper").denseRow(theme)
                }
                ForEach(items) { ArticleRow(article: $0).denseRow(theme) }
            }
            .denseList(theme)
            .refreshable { await model.refresh() }
        }
        .searchable(text: $query, prompt: "Headline, publisher or ticker")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("Order", selection: $byImpact) { Text("Latest").tag(false); Text("Most important").tag(true) }.pickerStyle(.menu)
            }
            RefreshButton(model: model)
        }
    }

    private func chip(_ name: String, _ c: NewsCategory?) -> some View {
        let on = category == c
        return Button { category = c } label: {
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(on ? theme.onAccent : theme.text).padding(.horizontal, 12).frame(minHeight: 34)
                .background(on ? theme.accent : theme.panel).clipShape(RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

struct SavedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        let list = model.library.savedArticles
        List {
            if list.isEmpty { EmptyNote(title: "No saved articles", detail: "Tap the bookmark next to any headline to keep it here.", icon: "bookmark").denseRow(theme) }
            ForEach(list) { a in
                ArticleRow(article: a).denseRow(theme)
                    .swipeActions { Button("Remove", role: .destructive) { model.toggleSaved(a) } }
            }
        }
        .denseList(theme)
    }
}
