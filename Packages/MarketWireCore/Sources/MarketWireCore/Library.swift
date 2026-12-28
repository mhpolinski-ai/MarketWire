import Foundation

public struct Stamped<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var value: T
    public var updated: Date
    public init(_ value: T, updated: Date) { self.value = value; self.updated = updated }
    func newer(_ o: Stamped<T>) -> Stamped<T> { o.updated > updated ? o : self }
}

public struct SavedRecord: Codable, Sendable, Equatable {
    /// Nil once removed. The record stays so the removal reaches other devices.
    public var article: Article?
    public var updated: Date
}

/// Everything that synchronizes between devices. API keys are never part of it.
public struct Library: Codable, Sendable, Equatable {
    public var watchlist: Stamped<[WatchItem]>
    public var preferences: Stamped<Preferences>
    public var saved: [String: SavedRecord]

    /// Defaults carry the oldest date, so they never overwrite a real edit from another device.
    public init() {
        watchlist = Stamped(WatchItem.defaults, updated: Date(timeIntervalSince1970: 0))
        preferences = Stamped(Preferences(), updated: Date(timeIntervalSince1970: 0))
        saved = [:]
    }

    /// The most recent edit of each part wins. Merging is order independent and repeatable.
    public func merged(with o: Library) -> Library {
        var m = self
        m.watchlist = watchlist.newer(o.watchlist)
        m.preferences = preferences.newer(o.preferences)
        for (k, r) in o.saved {
            if let mine = m.saved[k], mine.updated >= r.updated { continue }
            m.saved[k] = r
        }
        return m
    }

    public mutating func prune(now: Date) {
        saved = saved.filter { $0.value.article != nil || now.timeIntervalSince($0.value.updated) < 90 * 86_400 }
    }

    public var savedArticles: [Article] {
        saved.values.filter { $0.article != nil }.sorted { $0.updated > $1.updated }.compactMap(\.article)
    }
    public func isSaved(_ a: Article) -> Bool { saved[a.id]?.article != nil }
    public mutating func toggleSaved(_ a: Article, now: Date = Date()) {
        saved[a.id] = SavedRecord(article: isSaved(a) ? nil : a, updated: now)
    }

    public static func decode(_ d: Data) throws -> Library {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .millisecondsSince1970
        return try dec.decode(Library.self, from: d)
    }
    public func encoded() throws -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }
}

/// Atomic JSON files in the container shared by the app and widgets.
public final class FileStore: Sendable {
    public let directory: URL
    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func url(_ n: String) -> URL { directory.appendingPathComponent(n + ".json") }

    public func load<T: Decodable>(_ t: T.Type, _ name: String) -> T? {
        guard let d = try? Data(contentsOf: url(name)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .millisecondsSince1970
        return try? dec.decode(T.self, from: d)
    }
    public func save<T: Encodable>(_ v: T, _ name: String) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970
        guard let d = try? e.encode(v) else { return }
        #if os(iOS)
        // Widgets refresh while the phone is locked, so files stay readable after the first unlock.
        try? d.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? d.write(to: url(name), options: .atomic)
        #endif
    }
    public func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    public var library: Library {
        get { load(Library.self, "library") ?? Library() }
    }
    public func saveLibrary(_ l: Library) { save(l, "library") }
}
