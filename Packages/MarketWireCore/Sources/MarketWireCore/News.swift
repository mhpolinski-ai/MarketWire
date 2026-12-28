import Foundation

public enum NewsCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case breaking = "Breaking News"
    case usMarkets = "U.S. Markets"
    case globalMarkets = "Global Markets"
    case investmentBanking = "Investment Banking"
    case privateEquity = "Private Equity"
    case wealthManagement = "Wealth Management"
    case mergers = "Mergers and Acquisitions"
    case ipos = "IPOs"
    case earnings = "Corporate Earnings"
    case fed = "Federal Reserve"
    case rates = "Interest Rates"
    case economy = "Inflation and Economic Data"
    case energy = "Oil and Energy"
    case technology = "Technology"
    case crypto = "Cryptocurrency"
    case geopolitics = "Geopolitics"
    case watchlist = "My Watchlist"
    public var id: String { rawValue }
}

public struct Article: Codable, Hashable, Sendable, Identifiable {
    public var title: String
    public var summary: String?
    public var url: URL
    public var publisher: String
    public var published: Date
    public var tickers: [String]
    public var categories: Set<NewsCategory>
    public var impact: Int
    /// Other publishers that carried the same story.
    public var alsoReportedBy: [String]
    /// Aggregator that supplied the item, when it did not come straight from the publisher.
    public var via: String?
    public var id: String { Self.key(url) }

    public init(title: String, summary: String? = nil, url: URL, publisher: String, published: Date, tickers: [String] = [],
                categories: Set<NewsCategory> = [], impact: Int = 0, alsoReportedBy: [String] = [], via: String? = nil) {
        self.title = title
        self.summary = summary.flatMap { $0.isEmpty || $0.caseInsensitiveCompare(title) == .orderedSame ? nil : TextClean.clip($0, 280) }
        self.url = url; self.publisher = publisher; self.published = published; self.tickers = tickers
        self.categories = categories; self.impact = impact; self.alsoReportedBy = alsoReportedBy; self.via = via
    }

    /// URL without tracking parameters, so the same story from two feeds has one identity.
    public static func key(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u.absoluteString }
        c.fragment = nil
        let keep = (c.queryItems ?? []).filter { i in
            let n = i.name.lowercased()
            return !(n.hasPrefix("utm_") || ["mod", "siteid", "cmpid", "ref", "src", "feed", "rss", "yptr", "taid"].contains(n))
        }
        c.queryItems = keep.isEmpty ? nil : keep.sorted { $0.name < $1.name }
        c.scheme = "https"
        c.host = c.host?.lowercased().replacingOccurrences(of: "www.", with: "")
        let s = c.string ?? u.absoluteString
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }
}

public struct Feed: Hashable, Sendable, Identifiable {
    public let publisher: String
    public let url: String
    public let hints: Set<NewsCategory>
    /// Small set loaded by widgets, which have little time and memory.
    public let core: Bool
    public var id: String { url }
    public init(_ publisher: String, _ url: String, _ hints: Set<NewsCategory> = [], core: Bool = false) {
        self.publisher = publisher; self.url = url; self.hints = hints; self.core = core
    }
}

/// Public RSS feeds, as offered by each publisher. Only the headline, summary and link in the feed are used.
public enum FeedCatalog {
    public static let feeds: [Feed] = [
        Feed("Bloomberg", "https://feeds.bloomberg.com/markets/news.rss", [.usMarkets], core: true),
        Feed("Bloomberg", "https://feeds.bloomberg.com/economics/news.rss", [.economy]),
        Feed("Bloomberg", "https://feeds.bloomberg.com/technology/news.rss", [.technology]),
        Feed("Bloomberg", "https://feeds.bloomberg.com/wealth/news.rss", [.wealthManagement]),
        Feed("Bloomberg", "https://feeds.bloomberg.com/crypto/news.rss", [.crypto]),
        Feed("CNBC", "https://www.cnbc.com/id/100003114/device/rss/rss.html", [], core: true),
        Feed("CNBC", "https://www.cnbc.com/id/20910258/device/rss/rss.html", [.economy]),
        Feed("CNBC", "https://www.cnbc.com/id/10000664/device/rss/rss.html", [.usMarkets]),
        Feed("CNBC", "https://www.cnbc.com/id/19836768/device/rss/rss.html", [.energy]),
        Feed("CNBC", "https://www.cnbc.com/id/19854910/device/rss/rss.html", [.technology]),
        Feed("CNBC", "https://www.cnbc.com/id/100727362/device/rss/rss.html", [.globalMarkets]),
        Feed("The Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/RSSMarketsMain", [.usMarkets], core: true),
        Feed("The Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/WSJcomUSBusiness", []),
        Feed("The Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/RSSWSJD", [.technology]),
        Feed("Financial Times", "https://www.ft.com/markets?format=rss", [.globalMarkets], core: true),
        Feed("Financial Times", "https://www.ft.com/companies?format=rss", []),
        Feed("Financial Times", "https://www.ft.com/private-equity?format=rss", [.privateEquity]),
        Feed("MarketWatch", "https://feeds.content.dowjones.io/public/rss/mw_topstories", [.usMarkets], core: true),
        Feed("MarketWatch", "https://feeds.content.dowjones.io/public/rss/mw_bulletins", [.usMarkets]),
        Feed("Yahoo Finance", "https://feeds.finance.yahoo.com/rss/2.0/headline?s=%5EGSPC,%5EDJI,%5EIXIC&region=US&lang=en-US", [.usMarkets]),
        Feed("Federal Reserve", "https://www.federalreserve.gov/feeds/press_monetary.xml", [.fed], core: true),
        Feed("Federal Reserve", "https://www.federalreserve.gov/feeds/press_all.xml", [.fed]),
        Feed("SEC", "https://www.sec.gov/news/pressreleases.rss", []),
        Feed("PR Newswire", "https://www.prnewswire.com/rss/financial-services-latest-news/financial-services-latest-news-list.rss", [])
    ]
    public static let publishers: [String] = {
        var seen = Set<String>()
        return feeds.map(\.publisher).filter { seen.insert($0).inserted }
    }()

    /// Ticker headlines for up to 20 symbols per request, no key needed.
    public static func yahooTickerFeed(_ symbols: [String]) -> Feed {
        let s = symbols.map { $0.replacingOccurrences(of: ".", with: "-") }.joined(separator: ",")
        return Feed("Yahoo Finance", "https://feeds.finance.yahoo.com/rss/2.0/headline?s=\(s)&region=US&lang=en-US")
    }
}

/// Assigns categories, tickers and an impact score using transparent keyword rules.
public struct NewsClassifier: Sendable {
    static let rules: [(NewsCategory, String)] = [
        (.mergers, "\\b(merger|mergers|acquire[sd]?|acquiring|acquisition|takeover|buyout|to buy .+ for \\$|tender offer|all-stock deal|all-cash deal|m&a)\\b"),
        (.privateEquity, "\\b(private equity|buyout firm|leveraged buyout|lbo|private credit|blackstone|kkr|apollo global|carlyle|tpg|bain capital|ares management|thoma bravo|warburg)\\b"),
        (.investmentBanking, "\\b(investment bank(s|ing|er|ers)?|dealmak(er|ers|ing)|underwrit(er|ers|ing)|goldman|morgan stanley|jpmorgan|j\\.p\\. morgan|lazard|evercore|moelis|jefferies|centerview|advisory fees|bulge bracket)\\b"),
        (.wealthManagement, "\\b(wealth manage(r|rs|ment)|private bank(ing|er|ers)?|financial advis(e|o)rs?|family offices?|high[- ]net[- ]worth|ultra[- ]rich|billionaires?|asset manager|retirement|401\\(k\\))\\b"),
        (.ipos, "\\b(ipo|ipos|initial public offering|going public|goes public|files to go public|public debut|direct listing|spac)\\b"),
        (.earnings, "\\b(earnings|quarterly (results|profit|loss|revenue)|eps|profit (rises|falls|jumps|drops|beats|misses)|(beats|misses|tops) (estimates|expectations|forecasts)|guidance|(first|second|third|fourth)[- ]quarter|q[1-4] (results|revenue|profit))\\b"),
        (.fed, "\\b(federal reserve|the fed|fed|fomc|fed chair|powell|warsh|beige book|federal open market committee)\\b"),
        (.rates, "\\b(interest rates?|rate (cut|cuts|hike|hikes|decision)|treasury yields?|10-year|bond (yields?|market)|treasur(y|ies)|mortgage rates?|basis points|yield curve|ecb|bank of england|bank of japan)\\b"),
        (.economy, "\\b(inflation|cpi|ppi|pce|consumer prices?|producer prices?|jobs report|payrolls?|unemployment|jobless claims|gdp|retail sales|recession|consumer (confidence|sentiment)|economic (data|growth)|economy|housing starts|jolts|labor market)\\b"),
        (.energy, "\\b(oil|crude|brent|wti|opec\\+?|natural gas|gasoline|lng|refiner(y|ies)|drill(ing|ers)|exxon|chevron|conocophillips|energy (stocks|prices|sector))\\b"),
        (.technology, "\\b(ai|artificial intelligence|chip(s|maker|makers)?|semiconductors?|software|nvidia|apple|microsoft|google|alphabet|amazon|meta|tesla|openai|anthropic|cloud computing|data cent(er|ers|re)|cybersecurity|tech (stocks|giants?|sector))\\b"),
        (.crypto, "\\b(bitcoin|crypto(currency|currencies)?|ethereum|ether|stablecoins?|blockchain|coinbase|solana|digital assets?)\\b"),
        (.geopolitics, "\\b(tariffs?|sanctions?|war|ceasefire|missiles?|military|invasion|russia|ukraine|iran|israel|china|taiwan|nato|trade (deal|war|talks)|geopolitic\\w*|strait of hormuz|red sea|export controls?)\\b"),
        (.globalMarkets, "\\b(europe(an)?|asia(n)?|nikkei|ftse|dax|stoxx|hang seng|emerging markets?|global (markets|stocks|economy)|yen|euro|yuan|sterling|shanghai|kospi|sensex)\\b"),
        (.usMarkets, "\\b(wall street|s&p 500|dow jones|the dow|dow (futures|rises|falls)|nasdaq|stock (market|futures)|stocks (rise|fall|slip|jump|slide|rally|tumble|climb|drop|gain|close|open)|russell 2000|nyse)\\b")
    ]
    static let impactRules: [(Int, String)] = [
        (40, "^(breaking|urgent|flash)\\b|\\bbreaking news\\b"),
        (40, "\\b(fomc statement|fed (cuts|hikes|raises|holds|keeps|leaves) (interest )?rates|emergency (rate|meeting)|rate decision)\\b"),
        (35, "\\b(market crash|circuit breaker|trading halt(ed)?|bank (failure|collapse)|defaults? on|declares war|invades?)\\b"),
        (30, "\\b(cpi|inflation (rises|falls|cools|slows|accelerates|jumps|eases)|jobs report|payrolls|pce)\\b"),
        (25, "\\$\\d+(\\.\\d+)?[- ]?(billion|bn|b)\\b.*\\b(deal|merger|acquisition|takeover|buyout)\\b|\\b(acquire|acquires|to buy|takeover|merger|acquisition)\\b.*\\$\\d+(\\.\\d+)?[- ]?(billion|bn|b)\\b"),
        (20, "\\b(plunges?|soars?|crash(es)?|surges?|tumbles?|sell-?off|record (high|low)|correction|bear market|bankruptcy|chapter 11|downgrades? u\\.s\\.)\\b"),
        (15, "\\b(tariffs?|sanctions?|opec|recession|antitrust|indict(ed|ment)|resigns?|steps down|ousted|ceasefire)\\b"),
        (10, "\\b(beats|misses|raises guidance|cuts guidance|layoffs|job cuts|recall)\\b"),
        (-25, "\\b(how to|why you|best (stocks|credit|savings)|should you|opinion|podcast|here's (what|how|why)|things to know|my (husband|wife|mother|father|son|daughter|brother|sister)|zacks|motley fool|sponsored|horoscope)\\b")
    ]

    private static let compiled = rules.map { ($0.0, regex($0.1)) }
    private static let compiledImpact = impactRules.map { ($0.0, regex($0.1)) }
    static let publisherWeight = ["Federal Reserve": 25, "Bloomberg": 12, "Reuters": 12, "The Wall Street Journal": 10, "Financial Times": 10, "CNBC": 8, "SEC": 4, "MarketWatch": 4]

    static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    static func hit(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    private let names: [(symbol: String, test: NSRegularExpression)]
    private let watched: Set<String>

    public init(watchlist: [WatchItem]) {
        watched = Set(watchlist.map(\.symbol))
        let aliases = ["META": "Meta|Facebook|Instagram", "GOOGL": "Google|Alphabet", "JPM": "JPMorgan|J\\.P\\. Morgan|JPM", "BAC": "Bank of America|BofA",
                       "C": "Citigroup|Citi", "BRK.B": "Berkshire", "AXP": "American Express|Amex", "XOM": "Exxon", "OXY": "Occidental", "SHEL": "Shell plc|Shell (?:says|to|profit|shares)",
                       "GS": "Goldman(?: Sachs)?", "AAPL": "Apple(?! (?:pie|juice|cider))", "NVDA": "Nvidia"]
        // Fund names contain words such as "S&P 500" that would tag almost every market story.
        names = (WatchItem.defaults + watchlist).filter { $0.group != "ETFs" && !$0.name.localizedCaseInsensitiveContains(" ETF") }.reduce(into: [:]) { (d: inout [String: WatchItem], i) in d[i.symbol] = i }.values.sorted { $0.symbol < $1.symbol }.compactMap { i in
            var pat = aliases[i.symbol] ?? NSRegularExpression.escapedPattern(for: Self.trimName(i.name))
            guard pat.count >= 3 else { return nil }
            pat = "(?<![\\w-])(?:\(pat))(?![\\w-])"
            // Company names are proper nouns, so matching is case sensitive.
            guard let r = try? NSRegularExpression(pattern: pat) else { return nil }
            return (i.symbol, r)
        }
    }

    static func trimName(_ n: String) -> String {
        n.replacingOccurrences(of: "(?i)[,.]?\\s+(inc|corp|corporation|co|company|plc|ltd|holdings?|group|platforms|class [a-c]|/[a-z]+/?)\\.?$", with: "", options: .regularExpression)
    }

    private static let cashtag = try! NSRegularExpression(pattern: "\\$([A-Z]{1,5}(?:\\.[A-Z])?)\\b|\\((?:NYSE|NASDAQ|Nasdaq|NYSE American|NasdaqGS)\\s*:\\s*([A-Z]{1,5}(?:\\.[A-Z])?)\\)")

    public func classify(_ a: Article, hints: Set<NewsCategory> = [], now: Date = Date()) -> Article {
        var a = a
        let head = a.title, body = head + " " + (a.summary ?? "")
        var cats = a.categories.union(hints)
        // The title decides most categories. Summary text is used only when the title says nothing.
        let fromTitle = Self.compiled.filter { Self.hit($0.1, head) }.map(\.0)
        cats.formUnion(fromTitle.isEmpty ? Self.compiled.filter { Self.hit($0.1, body) }.map(\.0) : fromTitle)
        if cats.contains(.fed) && Self.hit(Self.regex("\\brates?\\b"), head) { cats.insert(.rates) }

        var t = a.tickers
        let full = NSRange(body.startIndex..., in: body)
        for m in Self.cashtag.matches(in: body, range: full) {
            for g in 1...2 { if let r = Range(m.range(at: g), in: body) { t.append(String(body[r])) } }
        }
        for n in names where n.test.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil { t.append(n.symbol) }
        var seen = Set<String>()
        a.tickers = Array(t.filter { seen.insert($0).inserted }.prefix(5))

        var score = Self.publisherWeight[a.publisher] ?? 0
        for (w, r) in Self.compiledImpact where Self.hit(r, head) { score += w }
        // Routine Fed enforcement notices should not rank with rate decisions.
        if a.publisher == "Federal Reserve" && !Self.hit(Self.regex("\\b(fomc|federal open market|monetary|discount rate|rate)\\b"), head) { score -= 20 }
        score += min(a.alsoReportedBy.count * 6, 18)
        if !watched.isDisjoint(with: a.tickers) { cats.insert(.watchlist); score += 6 }
        else { cats.remove(.watchlist) }
        a.impact = score
        if score >= Self.breakingImpact && now.timeIntervalSince(a.published) < 3 * 3600 { cats.insert(.breaking) } else { cats.remove(.breaking) }
        a.categories = cats
        return a
    }

    public static let breakingImpact = 35
}

public enum NewsRanker {
    static let stop: Set<String> = ["the", "a", "an", "to", "of", "in", "on", "for", "and", "as", "at", "is", "its", "it", "by", "with", "from", "after", "over", "says", "say", "that", "are", "be", "s", "new", "will"]

    public static func tokens(_ s: String) -> Set<String> {
        let words = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "'s", with: "")
            .split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "%") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        return Set(words.filter { !$0.isEmpty && !stop.contains($0) })
    }

    public static func similar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let common = a.intersection(b).count
        guard min(a.count, b.count) >= 4 else { return a == b && !a.isEmpty }
        // Different figures mean different stories ("up 2%" versus "up 5%").
        let na = a.filter { $0.first!.isNumber }, nb = b.filter { $0.first!.isNumber }
        if !na.isEmpty && !nb.isEmpty && na.isDisjoint(with: nb) { return false }
        return Double(common) / Double(a.union(b).count) >= 0.55
    }

    /// Merges repeats of one story, keeping the strongest publisher and recording the others.
    public static func dedupe(_ input: [Article]) -> [Article] {
        var byID: [String: Int] = [:], out: [Article] = [], toks: [Set<String>] = [], index: [String: [Int]] = [:]
        let w = NewsClassifier.publisherWeight
        let ordered = input.sorted {
            let a = w[$0.publisher] ?? 0, b = w[$1.publisher] ?? 0
            return a != b ? a > b : $0.published < $1.published
        }
        for a in ordered {
            let t = tokens(a.title)
            var match = byID[a.id]
            if match == nil {
                let candidates = Set(t.flatMap { index[$0] ?? [] })
                match = candidates.sorted().first { abs(out[$0].published.timeIntervalSince(a.published)) < 36 * 3600 && similar(toks[$0], t) }
            }
            if let i = match {
                if a.publisher != out[i].publisher && !out[i].alsoReportedBy.contains(a.publisher) { out[i].alsoReportedBy.append(a.publisher) }
                for x in a.tickers where !out[i].tickers.contains(x) { out[i].tickers.append(x) }
                out[i].categories.formUnion(a.categories)
                if out[i].summary == nil { out[i].summary = a.summary }
                byID[a.id] = i
            } else {
                byID[a.id] = out.count
                for x in t { index[x, default: []].append(out.count) }
                out.append(a); toks.append(t)
            }
        }
        return out
    }

    /// Impact that fades with age: a story loses about 6 points per hour for the first half day.
    public static func rank(_ a: Article, now: Date) -> Double {
        let h = max(0, now.timeIntervalSince(a.published) / 3600)
        return Double(a.impact) - min(h, 12) * 6 - max(0, h - 12) * 2
    }

    public static func process(_ raw: [(Article, Set<NewsCategory>)], watchlist: [WatchItem], now: Date = Date(), maxAge: TimeInterval = 5 * 86_400, limit: Int = 400) -> [Article] {
        // Items dated in the future are feed errors.
        let fresh = raw.filter { $0.0.published <= now.addingTimeInterval(600) && now.timeIntervalSince($0.0.published) < maxAge }
            .map { p -> Article in var a = p.0; a.categories.formUnion(p.1); a.alsoReportedBy = a.alsoReportedBy; return a }
        let c = NewsClassifier(watchlist: watchlist)
        return dedupe(fresh).map { c.classify($0, now: now) }.sorted { $0.published > $1.published }.prefix(limit).map { $0 }
    }

    /// Highest-ranked stories, at most two per publisher near the top so one feed cannot fill a widget.
    public static func top(_ a: [Article], count: Int, category: NewsCategory? = nil, now: Date = Date()) -> [Article] {
        let pool = a.filter { category == nil || $0.categories.contains(category!) }
            .sorted { (rank($0, now: now), $0.published, $0.id) > (rank($1, now: now), $1.published, $1.id) }
        var used: [String: Int] = [:], first: [Article] = [], rest: [Article] = []
        for x in pool {
            if used[x.publisher, default: 0] < 2 { first.append(x); used[x.publisher, default: 0] += 1 } else { rest.append(x) }
        }
        return Array((first + rest).prefix(count))
    }
}

public struct NewsClient: Sendable {
    let http: HTTPClient
    let secContact: String?
    public init(http: HTTPClient, secContact: String?) { self.http = http; self.secContact = secContact }

    static func articles(_ data: Data, feed: Feed) -> [Article] {
        FeedParser.parse(data).compactMap { i in
            let title = TextClean.plain(i.title)
            guard !title.isEmpty, let d = FeedParser.date(i.date), let u = URL(string: i.link.trimmingCharacters(in: .whitespacesAndNewlines)),
                  u.scheme?.hasPrefix("http") == true else { return nil }
            return Article(title: title, summary: TextClean.plain(i.summary), url: u, publisher: feed.publisher, published: d, categories: feed.hints)
        }
    }

    /// SEC asks automated clients to identify themselves with a contact address.
    func secHeaders() throws -> [String: String] {
        guard let c = secContact, c.contains("@") else { throw DataError.unavailable("Add a contact email in Settings to use SEC data. The SEC requires one.") }
        return ["User-Agent": "MarketWire personal app \(c)"]
    }

    public func load(_ feed: Feed) async throws -> [Article] {
        let isSEC = feed.url.contains("sec.gov/")
        let d: Data
        do { d = try await http.get(feed.url, headers: isSEC ? secHeaders() : [:]) }
        catch DataError.invalidKey(_), DataError.notInPlan(_) {
            // Feeds have no key or plan: a 401, 402 or 403 here means the publisher declined the request.
            throw DataError.unavailable("\(feed.publisher) declined the request for its public feed. Other sources are still shown.")
        }
        let a = Self.articles(d, feed: feed)
        guard !a.isEmpty else { throw DataError.badData(feed.publisher) }
        return a
    }

    static let itemNames = ["1.01": "Material agreement", "1.03": "Bankruptcy", "2.01": "Completed acquisition or sale", "2.02": "Results of operations", "2.05": "Restructuring costs",
                            "3.01": "Listing notice", "4.01": "Auditor change", "5.02": "Leadership change", "5.07": "Shareholder vote", "7.01": "Regulation FD disclosure", "8.01": "Other events"]

    /// Current reports (Form 8-K): the official channel for material company announcements.
    public func filings(_ symbol: String, name: String) async throws -> [Article] {
        let d = try await http.get("https://www.sec.gov/cgi-bin/browse-edgar", query: ["action": "getcompany", "CIK": symbol.replacingOccurrences(of: ".", with: "-"), "type": "8-K", "owner": "include", "count": "10", "output": "atom"], headers: secHeaders())
        return FeedParser.parse(d).compactMap { i in
            guard let u = URL(string: i.link), let t = FeedParser.date(i.date) else { return nil }
            let text = TextClean.plain(i.summary)
            let items = Self.itemNames.keys.sorted().filter { text.contains($0) }.compactMap { Self.itemNames[$0] }
            return Article(title: "\(name) files Form 8-K" + (items.isEmpty ? "" : ": " + items.joined(separator: ", ")), url: u, publisher: "SEC", published: t, tickers: [symbol])
        }
    }
}
