import Observation
import SwiftUI

/// The YouTube home: the personal feed with its topic chips, or the public destinations when
/// there is no personal feed (a guest, or an account without history). Loaded once and kept;
/// it reloads when the account changes.
@MainActor
@Observable
final class YouTubeHomeModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    enum Chip: Identifiable, Hashable {
        case all
        case topic(YouTubeHomeChip)
        case destination(YouTubeDestination)

        var id: String {
            switch self {
            case .all: "all"
            case let .topic(chip): "topic:\(chip.title)"
            case let .destination(destination): "destination:\(destination.rawValue)"
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .all: "All"
            case let .topic(chip): LocalizedStringKey(chip.title)
            case let .destination(destination): destination.title
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var chips: [Chip] = []
    private(set) var selectedChip: Chip = .all
    /// The feed of the selected chip.
    private(set) var feed: YouTubeFeed = .empty
    private(set) var isLoadingMore = false

    private let client: YouTubeClient
    /// The personal feed, kept to return to "All" without a request.
    private var homeFeed: YouTubeFeed?
    /// Account the page was loaded for (`AppEnvironment.contentScope`).
    private var loadedScope: String?
    /// Bumped by each new load or chip: an older answer is not applied.
    private var generation = 0
    private var loadTask: Task<Void, Never>?

    init(client: YouTubeClient) {
        self.client = client
    }

    var hasMore: Bool { self.feed.continuation != nil }

    /// Loads Home the first time, again when the account changed, or when forced (refresh).
    func load(scope: String, force: Bool = false) async {
        let accountChanged = self.loadedScope != scope
        guard force || accountChanged || self.phase == .idle || self.isFailed else {
            // Already loading: wait for that load instead of starting another.
            await self.loadTask?.value
            return
        }
        self.loadedScope = scope
        if accountChanged { self.reset() }
        self.generation += 1
        let generation = self.generation
        if self.feed.isEmpty { self.phase = .loading }
        // Owned by the model, not by the calling view's task: SwiftUI can rebuild the view right
        // after it appears (the Mac content column does at launch), which cancelled the load and
        // left Home empty.
        let task = Task { await self.fetch(generation: generation, force: force) }
        self.loadTask = task
        await task.value
    }

    private func fetch(generation: Int, force: Bool) async {
        do {
            let home = try await self.client.home(forceRefresh: force)
            guard generation == self.generation else { return }
            if home.feed.isEmpty {
                // No personal feed: browse the public destinations instead.
                self.homeFeed = nil
                self.chips = YouTubeDestination.allCases.map(Chip.destination)
                let selected = self.chips.contains(self.selectedChip) ? self.selectedChip : self.chips[0]
                await self.show(selected, force: force)
            } else {
                self.homeFeed = home.feed
                self.chips = [.all] + home.chips.map(Chip.topic)
                if case .topic = self.selectedChip, self.chips.contains(self.selectedChip) {
                    await self.show(self.selectedChip, force: force)
                } else {
                    self.selectedChip = .all
                    self.feed = home.feed
                    self.phase = .loaded
                }
            }
        } catch {
            self.failed(error, generation: generation)
        }
    }

    func select(_ chip: Chip) async {
        guard chip != self.selectedChip else { return }
        await self.show(chip, force: false)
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
        if self.selectedChip == .all { self.homeFeed = self.feed }
    }

    // MARK: - Private

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }

    private func show(_ chip: Chip, force: Bool) async {
        self.generation += 1
        let generation = self.generation
        self.selectedChip = chip
        do {
            let feed: YouTubeFeed
            switch chip {
            case .all:
                feed = self.homeFeed ?? .empty
            case let .topic(topic):
                self.phase = .loading
                feed = try await self.client.feedContinuation(topic.continuation)
            case let .destination(destination):
                self.phase = .loading
                feed = try await self.client.destination(destination, forceRefresh: force)
            }
            guard generation == self.generation else { return }
            self.feed = feed
            self.phase = .loaded
        } catch {
            self.failed(error, generation: generation)
        }
    }

    private func failed(_ error: Error, generation: Int) {
        guard generation == self.generation else { return }
        if error is CancellationError {
            if self.feed.isEmpty { self.phase = .idle }
            return
        }
        self.phase = self.feed.isEmpty ? .failed(error.localizedDescription) : .loaded
    }

    private func reset() {
        self.homeFeed = nil
        self.feed = .empty
        self.chips = []
        self.selectedChip = .all
        self.phase = .idle
    }
}
