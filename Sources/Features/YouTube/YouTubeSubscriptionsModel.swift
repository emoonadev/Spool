import Observation
import SwiftUI

/// The subscriptions page: the subscribed channels (from the guide) and the feed of their
/// uploads. Loaded once and kept; it reloads when the account changes.
@MainActor
@Observable
final class YouTubeSubscriptionsModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var channels: [YouTubeSubscription] = []
    private(set) var feed: YouTubeFeed = .empty
    private(set) var isLoadingMore = false

    private let client: YouTubeClient
    private var loadedScope: String?
    /// Bumped by each load: an older answer is not applied.
    private var generation = 0
    private var loadTask: Task<Void, Never>?

    init(client: YouTubeClient) {
        self.client = client
    }

    /// Loads the page the first time, again when the account changed, or when forced (refresh).
    func load(scope: String, force: Bool = false) async {
        let accountChanged = self.loadedScope != scope
        guard force || accountChanged || self.phase == .idle || self.isFailed else {
            await self.loadTask?.value
            return
        }
        self.loadedScope = scope
        if accountChanged { self.reset() }
        self.generation += 1
        let generation = self.generation
        if self.feed.isEmpty { self.phase = .loading }
        // Owned by the model: a rebuild of the calling view must not cancel it.
        let task = Task { await self.fetch(generation: generation, force: force) }
        self.loadTask = task
        await task.value
    }

    private func fetch(generation: Int, force: Bool) async {
        // The channels are a bonus: the feed decides whether the page loaded.
        async let channels = try? self.client.subscribedChannels(forceRefresh: force)
        do {
            let feed = try await self.client.subscriptions(forceRefresh: force)
            let channels = await channels
            guard generation == self.generation else { return }
            self.feed = feed
            if let channels { self.channels = channels }
            self.phase = .loaded
        } catch {
            _ = await channels
            guard generation == self.generation else { return }
            if error is CancellationError {
                if self.feed.isEmpty { self.phase = .idle }
                return
            }
            self.phase = self.feed.isEmpty ? .failed(error.localizedDescription) : .loaded
        }
    }

    /// Next page, when the last video of the feed appears.
    func loadMoreIfNeeded(after video: YouTubeVideo) async {
        guard let token = self.feed.continuation, !self.isLoadingMore,
              self.feed.sections.last?.videos.last?.videoId == video.videoId
        else { return }
        let generation = self.generation
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let page = try? await self.client.feedContinuation(token), generation == self.generation else { return }
        self.feed.append(page)
    }

    /// A subscription changed elsewhere: the next visit loads the page again.
    func markStale() {
        self.loadedScope = nil
    }

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }

    private func reset() {
        self.channels = []
        self.feed = .empty
        self.phase = .idle
    }
}

/// Explore: the public destination feeds (News, Sports, …), each loaded the first time it is
/// shown and kept.
@MainActor
@Observable
final class YouTubeExploreModel {
    enum Phase: Equatable {
        case loading, loaded, failed(String)
    }

    private(set) var selected: YouTubeDestination = .live
    private(set) var feeds: [YouTubeDestination: YouTubeFeed] = [:]
    private(set) var failures: [YouTubeDestination: String] = [:]
    private(set) var isLoadingMore = false

    private let client: YouTubeClient
    private var tasks: [YouTubeDestination: Task<Void, Never>] = [:]

    init(client: YouTubeClient) {
        self.client = client
    }

    var feed: YouTubeFeed { self.feeds[self.selected] ?? .empty }

    var phase: Phase {
        if self.feeds[self.selected] != nil { return .loaded }
        if let failure = self.failures[self.selected] { return .failed(failure) }
        return .loading
    }

    func select(_ destination: YouTubeDestination) async {
        self.selected = destination
        await self.load()
    }

    /// Loads the selected destination unless it is already there (or `force`, a refresh).
    func load(force: Bool = false) async {
        let destination = self.selected
        guard force || self.feeds[destination] == nil else { return }
        if let task = self.tasks[destination] {
            await task.value
            return
        }
        self.failures[destination] = nil
        // Owned by the model: a rebuild of the calling view must not cancel it.
        let task = Task {
            do {
                self.feeds[destination] = try await self.client.destination(destination, forceRefresh: force)
            } catch where !(error is CancellationError) {
                if self.feeds[destination] == nil { self.failures[destination] = error.localizedDescription }
            } catch {}
            self.tasks[destination] = nil
        }
        self.tasks[destination] = task
        await task.value
    }

    func loadMoreIfNeeded(after video: YouTubeVideo) async {
        let destination = self.selected
        guard let feed = self.feeds[destination], let token = feed.continuation, !self.isLoadingMore,
              feed.sections.last?.videos.last?.videoId == video.videoId
        else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let page = try? await self.client.feedContinuation(token) else { return }
        self.feeds[destination]?.append(page)
    }
}
