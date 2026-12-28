import Foundation
import MarketWireCore

/// Live trades from Finnhub while the app is open. The free plan allows 50 symbols.
actor StreamClient {
    private var task: URLSessionWebSocketTask?
    private var runner: Task<Void, Never>?
    private var symbols: [String] = []
    private var pending: [String: (price: Double, time: Date)] = [:]

    /// Starts or restarts the stream. `deliver` runs at most once per second with the newest trade per symbol.
    func start(key: String, symbols: [String], deliver: @escaping @Sendable ([String: (price: Double, time: Date)]) async -> Void) {
        let list = Array(symbols.prefix(50))
        if runner != nil && list == self.symbols { return }
        stop()
        self.symbols = list
        runner = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let began = Date()
                await self?.run(key: key, deliver: deliver)
                failures = Date().timeIntervalSince(began) > 60 ? 0 : failures + 1
                // Reconnect after 2, 4, 8 seconds and so on, up to 5 minutes.
                try? await Task.sleep(for: .seconds(min(300, pow(2, Double(min(failures, 9))))))
            }
        }
    }

    func stop() {
        runner?.cancel(); runner = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        pending = [:]
    }

    private func run(key: String, deliver: @escaping @Sendable ([String: (price: Double, time: Date)]) async -> Void) async {
        var c = URLComponents(string: "wss://ws.finnhub.io")!
        c.queryItems = [URLQueryItem(name: "token", value: key)]
        let t = URLSession.shared.webSocketTask(with: c.url!)
        task = t
        t.resume()
        let flusher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if let batch = await self?.take(), !batch.isEmpty { await deliver(batch) }
            }
        }
        defer { flusher.cancel(); t.cancel(with: .goingAway, reason: nil) }
        do {
            for s in symbols {
                let msg = try JSONSerialization.data(withJSONObject: ["type": "subscribe", "symbol": s])
                try await t.send(.string(String(decoding: msg, as: UTF8.self)))
            }
            while !Task.isCancelled {
                switch try await t.receive() {
                case .string(let s): merge(FinnhubClient.parseTrades(Data(s.utf8)))
                case .data(let d): merge(FinnhubClient.parseTrades(d))
                @unknown default: break
                }
            }
        } catch { return }
    }

    private func merge(_ t: [String: (price: Double, time: Date)]) { pending.merge(t) { a, b in b.time >= a.time ? b : a } }
    private func take() -> [String: (price: Double, time: Date)] { defer { pending = [:] }; return pending }
}
