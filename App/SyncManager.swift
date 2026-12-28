import Foundation
import MarketWireCore

/// Keeps the watchlist, preferences and saved articles the same on every device.
///
/// - Paid Apple Developer membership: iCloud key-value storage, fully automatic.
/// - Free account: a file in an iCloud Drive folder chosen by the user on each device.
///
/// Both use the same merge, so the newest edit of each part wins.
@MainActor
final class SyncManager {
    enum Status: Equatable { case off, ok(Date), failed(String) }

    nonisolated static let fileName = "MarketWire-Library.json"
    private let bookmarkKey = "syncFolderBookmark"
    private let cloudKey = "library"
    private(set) var status: Status = .off
    var onRemoteChange: (() -> Void)?

    var isCloud: Bool { AppEnvironment.isPaidTier }
    var hasFolder: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }
    var folderName: String? { resolveFolder()?.lastPathComponent }

    func start() {
        guard isCloud else { return }
        _ = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onRemoteChange?() }
        }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    func chooseFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        let data = try url.bookmarkData()
        #endif
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    func disconnectFolder() { UserDefaults.standard.removeObject(forKey: bookmarkKey); status = .off }

    private func resolveFolder() -> URL? {
        guard let d = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        #if os(macOS)
        let u = try? URL(resolvingBookmarkData: d, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        let u = try? URL(resolvingBookmarkData: d, bookmarkDataIsStale: &stale)
        #endif
        if stale, let u { try? chooseFolder(u) }
        return u
    }

    /// Merges with the shared copy and returns the result. On failure the local library is returned unchanged.
    func sync(_ local: Library) async -> Library {
        if isCloud {
            let kv = NSUbiquitousKeyValueStore.default
            let remote = kv.data(forKey: cloudKey).flatMap { try? Library.decode($0) }
            let merged = remote.map { local.merged(with: $0) } ?? local
            if merged != remote, let d = try? merged.encoded() {
                // iCloud key-value storage holds 1 MB in total.
                guard d.count < 1_000_000 else { status = .failed("Too many saved articles for iCloud. Remove some."); return merged }
                kv.set(d, forKey: cloudKey)
                kv.synchronize()
            }
            status = .ok(Date())
            return merged
        }
        guard hasFolder else { status = .off; return local }
        guard let folder = resolveFolder() else { status = .failed("The sync folder moved. Choose it again."); return local }
        do {
            let merged = try await Task.detached(priority: .utility) { try Self.syncFile(folder, local) }.value
            status = .ok(Date())
            return merged
        } catch {
            status = .failed("Could not reach the sync folder. Changes are kept here and will be retried.")
            return local
        }
    }

    nonisolated private static func syncFile(_ folder: URL, _ local: Library) throws -> Library {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(fileName)
        var coordError: NSError?, inner: Error?, merged = local, remote: Library?
        let coordinator = NSFileCoordinator()
        // A coordinated read downloads the file from iCloud Drive first if needed.
        coordinator.coordinate(readingItemAt: file, options: [], error: &coordError) { u in
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            do { remote = try Library.decode(Data(contentsOf: u)) } catch { inner = error }
        }
        if let inner { throw inner }
        if coordError != nil && FileManager.default.fileExists(atPath: file.path) { throw coordError! }
        if let remote { merged = local.merged(with: remote) }
        let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? []
        for v in conflicts { if let d = try? Data(contentsOf: v.url), let l = try? Library.decode(d) { merged = merged.merged(with: l) } }
        guard merged != remote || !conflicts.isEmpty else { return merged }
        let data = try merged.encoded()
        coordError = nil
        coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { inner = error }
        }
        if let e = inner ?? coordError { throw e }
        for v in conflicts { v.isResolved = true }
        return merged
    }
}
