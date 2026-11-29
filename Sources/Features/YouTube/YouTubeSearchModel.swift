import Observation
import SwiftUI

/// Where the recent YouTube searches are kept: on this device, one log per account (and one
/// for the guest), and, once a sync folder is picked in Settings (iCloud Drive, the same one as
/// the listening recap), in a file per account email there, merged between devices.
struct YouTubeSearchHistory {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func key(_ scope: String) -> String { "youtube.searchLog.\(scope)" }

    nonisolated static func syncFileName(for email: String) -> String {
        "Spool YouTube Searches - \(email).json"
    }

    func log(scope: String) -> YouTubeSearchLog {
        self.defaults.data(forKey: Self.key(scope)).flatMap { try? YouTubeSearchLog.decode($0) } ?? YouTubeSearchLog()
    }

    func save(_ log: YouTubeSearchLog, scope: String) {
        guard let data = try? log.encoded() else { return }
        self.defaults.set(data, forKey: Self.key(scope))
    }

    /// Reads the sync file, merges `local` into it and writes it back when it changed, under file
    /// coordination (iCloud Drive may be writing it from another device). Returns the merge.
    nonisolated static func syncFile(in folder: URL, named name: String, with local: YouTubeSearchLog) throws -> YouTubeSearchLog {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(name)
        var coordinationError: NSError?
        var result: Result<YouTubeSearchLog, Error> = .success(local)
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordinationError) { url in
            do {
                let remote = FileManager.default.fileExists(atPath: url.path)
                    ? try YouTubeSearchLog.decode(Data(contentsOf: url))
                    : YouTubeSearchLog()
                let merged = remote.merged(with: local)
                if merged != remote { try merged.encoded().write(to: url, options: .atomic) }
                result = .success(merged)
            } catch {
                result = .failure(error)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}

/// YouTube search: the field, its suggestions, the recent searches and one result list per
/// filter (each loaded the first time it is shown). Kept across source switches.
@MainActor
@Observable
final class YouTubeSearchModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    struct Bucket {
        var results = YouTubeSearchResults.empty
        var phase: Phase = .idle
        var isLoadingMore = false
    }

    var query = ""
    private(set) var submittedQuery = ""
    private(set) var filter: YouTubeSearchFilter = .all
    private(set) var buckets: [YouTubeSearchFilter: Bucket] = [:]
    private(set) var suggestions: [String] = []
    /// Most recent first.
    var recentSearches: [String] { self.log.queries }
    private var log = YouTubeSearchLog()
    /// Email of the account: names its sync file. `nil` as a guest (no syncing).
    private var email: String?
    private var isSyncing = false
    private var syncTask: Task<Void, Never>?

    private let client: YouTubeClient
    private let history: YouTubeSearchHistory
    /// The account the recent searches belong to (`nil` until the account is known).
    private var historyScope: String?

    init(client: YouTubeClient, history: YouTubeSearchHistory = YouTubeSearchHistory()) {
        self.client = client
        self.history = history
    }

    var hasSubmitted: Bool { !self.submittedQuery.isEmpty }
    var current: Bucket { self.buckets[self.filter] ?? Bucket() }

    /// Another account: its own recent searches, and no results from the previous one.
    func use(historyScope scope: String, email: String?) {
        let email = email?.lowercased()
        guard scope != self.historyScope || email != self.email else { return }
        if scope != self.historyScope {
            self.historyScope = scope
            self.log = self.history.log(scope: scope)
            self.clearResults()
            self.query = ""
        }
        self.email = email
        Task { await self.sync() }
    }

    private var scope: String { self.historyScope ?? "guest" }

    /// Searches `text` (or the field), recording it in the recent searches.
    func submit(_ text: String? = nil) async {
        let query = (text ?? self.query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        self.query = query
        self.submittedQuery = query
        self.suggestions = []
        self.buckets = [:]
        self.log.record(query)
        self.historyChanged()
        await self.load(self.filter)
    }

    func select(_ filter: YouTubeSearchFilter) async {
        self.filter = filter
        guard self.hasSubmitted, self.buckets[filter] == nil else { return }
        await self.load(filter)
    }

    func retry() async {
        self.buckets[self.filter] = nil
        await self.load(self.filter)
    }

    func loadMoreIfNeeded(after item: YouTubeItem) async {
        let filter = self.filter
        guard var bucket = self.buckets[filter], let token = bucket.results.continuation,
              !bucket.isLoadingMore, bucket.results.items.last?.id == item.id
        else { return }
        let query = self.submittedQuery
        bucket.isLoadingMore = true
        self.buckets[filter] = bucket
        let page = try? await self.client.searchContinuation(token)
        guard query == self.submittedQuery, var latest = self.buckets[filter] else { return }
        latest.isLoadingMore = false
        if let page {
            let known = Set(latest.results.items.map(\.id))
            latest.results.items += page.items.filter { !known.contains($0.id) && filter.accepts($0) }
            latest.results.continuation = page.continuation
        }
        self.buckets[filter] = latest
    }

    /// Completions for the field, after a short pause in typing.
    func updateSuggestions() async {
        let text = self.query
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, text != self.submittedQuery else {
            self.suggestions = []
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, text == self.query else { return }
        let suggestions = (try? await self.client.searchSuggestions(for: text)) ?? []
        guard text == self.query else { return }
        self.suggestions = Array(suggestions.prefix(10))
    }

    func clearResults() {
        self.submittedQuery = ""
        self.buckets = [:]
        self.suggestions = []
    }

    func removeRecent(_ query: String) {
        self.log.remove(query)
        self.historyChanged()
    }

    func clearRecents() {
        self.log.clear()
        self.historyChanged()
    }

    // MARK: - History sync

    private func historyChanged() {
        self.history.save(self.log, scope: self.scope)
        // A burst of changes syncs once.
        self.syncTask?.cancel()
        self.syncTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self.sync()
        }
    }

    /// Merges this device's searches with the account's file in the sync folder (when one is
    /// picked and the account is known).
    func sync() async {
        guard !self.isSyncing, let email = self.email, let folder = ListeningHistory.sharedSyncFolder() else { return }
        self.isSyncing = true
        defer { self.isSyncing = false }
        let scope = self.scope
        let local = self.log
        do {
            let remote = try await Task.detached {
                try YouTubeSearchHistory.syncFile(in: folder, named: YouTubeSearchHistory.syncFileName(for: email), with: local)
            }.value
            // The account changed meanwhile: the result belongs to the previous one.
            guard scope == self.scope else { return }
            // Searches made while the file was read are kept by the merge.
            let merged = self.log.merged(with: remote)
            if merged != self.log {
                self.log = merged
                self.history.save(merged, scope: scope)
            }
        } catch {
            SpikeLog.shared.log("search", "history sync failed: \(error.localizedDescription)")
        }
    }

    private func load(_ filter: YouTubeSearchFilter) async {
        let query = self.submittedQuery
        var bucket = Bucket()
        bucket.phase = .loading
        self.buckets[filter] = bucket
        do {
            var results = try await self.client.search(query: query, filter: filter)
            results.items = results.items.filter(filter.accepts)
            guard query == self.submittedQuery else { return }
            self.buckets[filter] = Bucket(results: results, phase: .loaded)
        } catch is CancellationError {
            if query == self.submittedQuery { self.buckets[filter] = nil }
        } catch {
            guard query == self.submittedQuery else { return }
            self.buckets[filter] = Bucket(phase: .failed(error.localizedDescription))
        }
    }
}
