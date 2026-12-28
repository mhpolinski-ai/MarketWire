import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case finnhub, twelveData, fred, alphaVantage
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .finnhub: return "Finnhub"
        case .twelveData: return "Twelve Data"
        case .fred: return "FRED"
        case .alphaVantage: return "Alpha Vantage"
        }
    }
    public var purpose: String {
        switch self {
        case .finnhub: return "Live stock and ETF prices, company news, earnings and profiles"
        case .twelveData: return "Stock and ETF price charts"
        case .fred: return "Official index closes, oil, yields and the economic calendar"
        case .alphaVantage: return "Optional. Top U.S. gainers and losers"
        }
    }
    public var signupURL: URL {
        switch self {
        case .finnhub: return URL(string: "https://finnhub.io/register")!
        case .twelveData: return URL(string: "https://twelvedata.com/register")!
        case .fred: return URL(string: "https://fredaccount.stlouisfed.org/apikeys")!
        case .alphaVantage: return URL(string: "https://www.alphavantage.co/support/#api-key")!
        }
    }
    public var isRequired: Bool { self != .alphaVantage }
}

public enum DataError: Error, Equatable, Sendable, LocalizedError {
    case missingKey(APIProvider)
    case invalidKey(String)
    case notInPlan(String)
    case rateLimited(String)
    case offline
    case http(Int, String)
    case badData(String)
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey(let p): return "Add your free \(p.name) key in Settings."
        case .invalidKey(let h): return "\(h) rejected the API key. Check it in Settings."
        case .notInPlan(let h): return "\(h) does not include this data in its free plan."
        case .rateLimited(let h): return "\(h) free limit reached. Retrying later."
        case .offline: return "No internet connection."
        case .http(let c, let h): return "\(h) returned error \(c)."
        case .badData(let h): return "\(h) sent data MarketWire could not read."
        case .unavailable(let s): return s
        }
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    public init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c)
    }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (d, r) = try await session.data(for: request)
        guard let h = r as? HTTPURLResponse else { throw DataError.badData(request.url?.host ?? "Server") }
        return (d, h)
    }
}

/// Sliding-window limiter, one per provider. Keeps each process under its share of the free quota.
public actor RateLimiter {
    private let perMinute: Int
    private let perDay: Int?
    private var recent: [(Date, Int)] = []
    private var blockedUntil: Date?
    private var day = ""
    private var usedToday = 0
    private let persist: (@Sendable (String, Int) -> Void)?

    public init(perMinute: Int, perDay: Int? = nil, day: String = "", usedToday: Int = 0,
                persist: (@Sendable (String, Int) -> Void)? = nil) {
        self.perMinute = perMinute; self.perDay = perDay
        self.day = day; self.usedToday = usedToday; self.persist = persist
    }

    /// Seconds until `cost` fits, or nil if it does not fit today.
    func delay(cost: Int, now: Date) -> TimeInterval? {
        guard cost <= perMinute else { return nil }
        // Provider quotas reset at midnight UTC.
        let today = String(ISO8601DateFormatter().string(from: now).prefix(10))
        if today != day { day = today; usedToday = 0 }
        if let perDay, usedToday + cost > perDay { return nil }
        if let b = blockedUntil, b > now { return b.timeIntervalSince(now) }
        recent.removeAll { now.timeIntervalSince($0.0) >= 60 }
        var used = recent.reduce(0) { $0 + $1.1 }
        if used + cost <= perMinute { return 0 }
        for (t, c) in recent {
            used -= c
            if used + cost <= perMinute { return 60 - now.timeIntervalSince(t) }
        }
        return 60
    }

    func record(cost: Int, now: Date) {
        recent.append((now, cost)); usedToday += cost
        if perDay != nil { persist?(day, usedToday) }
    }

    public func acquire(cost: Int = 1, maxWait: TimeInterval, host: String) async throws {
        let deadline = Date().addingTimeInterval(maxWait)
        while true {
            let now = Date()
            guard let d = delay(cost: cost, now: now) else { throw DataError.rateLimited(host) }
            if d <= 0 { record(cost: cost, now: now); return }
            if now.addingTimeInterval(d) > deadline { throw DataError.rateLimited(host) }
            try await Task.sleep(nanoseconds: UInt64((d + 0.05) * 1_000_000_000))
        }
    }

    public func block(for seconds: TimeInterval) { blockedUntil = Date().addingTimeInterval(min(seconds, 900)) }
}

/// GET client with retries for temporary failures. API keys travel in headers where the provider allows it,
/// and never appear in error messages.
public struct HTTPClient: Sendable {
    let transport: HTTPTransport
    let limiter: RateLimiter?
    let retries: Int
    let backoff: TimeInterval
    let maxWait: TimeInterval

    public init(transport: HTTPTransport, limiter: RateLimiter? = nil, retries: Int = 2, backoff: TimeInterval = 0.8, maxWait: TimeInterval = 20) {
        self.transport = transport; self.limiter = limiter; self.retries = retries; self.backoff = backoff; self.maxWait = maxWait
    }

    static let offlineCodes: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff]

    public func get(_ base: String, query: [String: String] = [:], headers: [String: String] = [:], cost: Int = 1) async throws -> Data {
        guard var comps = URLComponents(string: base) else { throw DataError.badData("URL") }
        if !query.isEmpty {
            let extra = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            comps.queryItems = (comps.queryItems ?? []) + extra
        }
        guard let url = comps.url, let host = url.host else { throw DataError.badData("URL") }
        var req = URLRequest(url: url)
        req.setValue("MarketWire/1.0 (personal use)", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        var attempt = 0
        while true {
            try Task.checkCancellation()
            try await limiter?.acquire(cost: cost, maxWait: maxWait, host: host)
            var failure: DataError
            do {
                let (data, r) = try await transport.send(req)
                switch r.statusCode {
                case 200..<300: return data
                case 401: throw DataError.invalidKey(host)
                case 402, 403: throw DataError.notInPlan(host)
                case 429:
                    let wait = r.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 60
                    await limiter?.block(for: wait)
                    throw DataError.rateLimited(host)
                case 500...599: failure = .http(r.statusCode, host)
                default: throw DataError.http(r.statusCode, host)
                }
            } catch let e as DataError {
                throw e
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                failure = Self.offlineCodes.contains(e.code) ? .offline : .http(e.code.rawValue, host)
            }
            attempt += 1
            if attempt > retries { throw failure }
            let jitter = Double.random(in: 0...0.3)
            try await Task.sleep(nanoseconds: UInt64((backoff * pow(2, Double(attempt - 1)) * (1 + jitter)) * 1_000_000_000))
        }
    }

    public func json<T: Decodable>(_ type: T.Type, _ base: String, query: [String: String] = [:], headers: [String: String] = [:], cost: Int = 1) async throws -> T {
        let d = try await get(base, query: query, headers: headers, cost: cost)
        do { return try JSONDecoder().decode(T.self, from: d) }
        catch { throw DataError.badData(URL(string: base)?.host ?? "Provider") }
    }
}

// MARK: - Keys

public protocol KeyStore: Sendable {
    func key(for provider: APIProvider) -> String?
    func set(_ key: String?, for provider: APIProvider) throws
}

public final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    private var keys: [APIProvider: String]
    private let lock = NSLock()
    public init(_ keys: [APIProvider: String] = [:]) { self.keys = keys }
    public func key(for p: APIProvider) -> String? { lock.lock(); defer { lock.unlock() }; return keys[p] }
    public func set(_ key: String?, for p: APIProvider) throws { lock.lock(); defer { lock.unlock() }; keys[p] = key }
}

#if canImport(Security)
import Security

/// Stores API keys in the device Keychain. The app and widget share a keychain access group through
/// their entitlements, so the widget can read the same items.
public struct KeychainStore: KeyStore {
    let service = "MarketWire.APIKeys"
    public init() {}

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    public func value(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    public func setValue(_ value: String?, _ account: String) throws {
        SecItemDelete(query(account) as CFDictionary)
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw DataError.unavailable("The Keychain could not save this value (code \(status)).") }
    }

    public func key(for p: APIProvider) -> String? { value(p.rawValue) }
    public func set(_ key: String?, for p: APIProvider) throws { try setValue(key, p.rawValue) }
}
#endif
