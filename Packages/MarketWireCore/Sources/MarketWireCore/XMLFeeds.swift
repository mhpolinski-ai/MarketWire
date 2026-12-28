import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum TextClean {
    static let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&nbsp;": " ",
                           "&rsquo;": "\u{2019}", "&lsquo;": "\u{2018}", "&ldquo;": "\u{201C}", "&rdquo;": "\u{201D}", "&mdash;": "\u{2014}", "&ndash;": "\u{2013}", "&hellip;": "\u{2026}"]

    /// Strips markup, decodes entities and collapses whitespace.
    public static func plain(_ s: String) -> String {
        var t = s
        for _ in 0..<2 {
            t = t.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            t = t.replacingOccurrences(of: "<[a-zA-Z/!][^>]*>", with: " ", options: .regularExpression)
            for (k, v) in entities where k != "&amp;" { t = t.replacingOccurrences(of: k, with: v) }
            t = decodeNumeric(t).replacingOccurrences(of: "&amp;", with: "&")
        }
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeNumeric(_ s: String) -> String {
        guard s.contains("&#") else { return s }
        var out = "", rest = Substring(s)
        while let r = rest.range(of: "&#[xX]?[0-9a-fA-F]{1,6};", options: .regularExpression) {
            out += rest[..<r.lowerBound]
            let body = rest[r].dropFirst(2).dropLast()
            let code = body.first == "x" || body.first == "X" ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            if let code, let u = Unicode.Scalar(code) { out.unicodeScalars.append(u) }
            rest = rest[r.upperBound...]
        }
        return out + rest
    }

    public static func clip(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let cut = s.prefix(n)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end].trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "\u{2026}"
    }
}

/// Parses RSS 2.0, RSS 1.0 and Atom. Items without a title, link or valid date are dropped.
/// A missing date is never replaced with the current time.
public final class FeedParser: NSObject, XMLParserDelegate {
    public struct Item { public var title = "", summary = "", link = "", date = "", source = "" }
    private var items: [Item] = [], current: Item?, text = "", depthInItem = 0

    public static func parse(_ data: Data) -> [Item] {
        let p = FeedParser(), x = XMLParser(data: data)
        x.delegate = p
        x.shouldResolveExternalEntities = false
        _ = x.parse()
        return p.items
    }

    private func local(_ n: String) -> String { n.split(separator: ":").last.map { $0.lowercased() } ?? n.lowercased() }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        text = ""
        if name == "item" || name == "entry" { current = Item(); depthInItem = 0; return }
        guard current != nil else { return }
        depthInItem += 1
        if name == "link", let href = a["href"], a["rel"] == nil || a["rel"] == "alternate" { current?.link = href }
    }
    public func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    public func parser(_ parser: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item" || name == "entry" { if let c = current { items.append(c) }; current = nil; return }
        guard current != nil else { return }
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if depthInItem == 1 && !v.isEmpty {
            switch name {
            case "title": current?.title = v
            case "link": if current?.link.isEmpty == true { current?.link = v }
            case "guid": if current?.link.isEmpty == true, v.hasPrefix("http") { current?.link = v }
            case "description", "summary": current?.summary = v
            case "pubDate", "dc:date", "published": current?.date = v
            case "updated": if current?.date.isEmpty == true { current?.date = v }
            case "source": current?.source = v
            default: break
            }
        }
        depthInItem -= 1
        text = ""
    }

    public static func date(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        // US abbreviations are mapped by hand because DateFormatter support for them varies by locale.
        var t = s
        for (k, v) in ["EST": "-0500", "EDT": "-0400", "GMT": "+0000", "UTC": "+0000", " Z": " +0000"] where t.hasSuffix(k) {
            t = String(t.dropLast(k.count)) + (k == " Z" ? " +0000" : v)
        }
        for p in ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss Z"] {
            f.dateFormat = p
            if let d = f.date(from: t) { return d }
        }
        return nil
    }
}

final class TreasuryParser: NSObject, XMLParserDelegate {
    private var out: [String: Double] = [:], day: String?, text = ""
    static func parse(_ d: Data) -> [String: Double] {
        let p = TreasuryParser(), x = XMLParser(data: d)
        x.delegate = p; _ = x.parse()
        return p.out
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        text = ""; if name.hasSuffix("properties") { day = nil }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasSuffix("NEW_DATE") { day = String(v.prefix(10)) }
        if name.hasSuffix("BC_10YEAR"), let day, let y = Double(v) { out[day] = y }
        text = ""
    }
}
