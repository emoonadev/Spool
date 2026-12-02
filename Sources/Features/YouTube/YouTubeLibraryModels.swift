import Observation
import SwiftUI

/// The watch history: one section per day, loaded once and kept; it reloads when the account
/// changes, on pull to refresh, and each time the page comes back after a video was watched.
@MainActor
@Observable
final class YouTubeHistoryModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var feed: YouTubeFeed = .empty
    private(set) var isLoadingMore = false

    private let client: YouTubeClient
    private var loadedScope: String?
    private var generation = 0
    private var loadTask: Task<Void, Never>?

    init(client: YouTubeClient) {
        self.client = client
    }

    func load(scope: String, force: Bool = false) async {
        let accountChanged = self.loadedScope != scope
        guard force || accountChanged || self.phase == .idle || self.isFailed else {
            await self.loadTask?.value
            return
        }
        self.loadedScope = scope
        if accountChanged {
            self.feed = .empty
            self.phase = .idle
        }
        self.generation += 1
        let generation = self.generation
        if self.feed.isEmpty { self.phase = .loading }
        // Owned by the model: a rebuild of the calling view must not cancel it.
        let task = Task {
            do {
                let feed = try await self.client.history(forceRefresh: force)
                guard generation == self.generation else { return }
                self.feed = feed
                self.phase = .loaded
            } catch {
                guard generation == self.generation else { return }
                if error is CancellationError {
                    if self.feed.isEmpty { self.phase = .idle }
                } else {
                    self.phase = self.feed.isEmpty ? .failed(error.localizedDescription) : .loaded
                }
            }
        }
        self.loadTask = task
        await task.value
    }

    func loadMoreIfNeeded(after video: YouTubeVideo) async {
        guard let token = self.feed.continuation, !self.isLoadingMore,
              self.feed.sections.last?.videos.last?.videoId == video.videoId
        else { return }
        let generation = self.generation
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let page = try? await self.client.historyContinuation(token), generation == self.generation else { return }
        self.feed.append(page)
    }

    func canRemove(_ video: YouTubeVideo) -> Bool { self.feed.removalTokens[video.videoId] != nil }

    /// Takes a video out of the watch history: gone at once, put back if YouTube refuses.
    func remove(_ video: YouTubeVideo) async throws {
        guard let token = self.feed.removalTokens[video.videoId] else { return }
        let before = self.feed
        for index in self.feed.sections.indices {
            self.feed.sections[index].videos.removeAll { $0.videoId == video.videoId }
        }
        self.feed.sections.removeAll { $0.videos.isEmpty }
        do {
            try await self.client.removeFromHistory(token: token)
        } catch {
            self.feed = before
            throw error
        }
    }

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }
}

/// The account's playlists (Liked videos and Watch Later have rows of their own).
@MainActor
@Observable
final class YouTubeLibraryModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    /// Ids of the built-in lists, shown as rows rather than among the playlists.
    static let builtInIds: Set<String> = ["LL", "WL"]

    private(set) var phase: Phase = .idle
    private(set) var playlists: [YouTubePlaylist] = []

    private let client: YouTubeClient
    private var loadedScope: String?
    private var loadTask: Task<Void, Never>?

    init(client: YouTubeClient) {
        self.client = client
    }

    func load(scope: String, force: Bool = false) async {
        let accountChanged = self.loadedScope != scope
        guard force || accountChanged || self.phase == .idle || self.isFailed else {
            await self.loadTask?.value
            return
        }
        self.loadedScope = scope
        if accountChanged { self.playlists = [] }
        if self.playlists.isEmpty { self.phase = .loading }
        let task = Task {
            do {
                let all = try await self.client.libraryPlaylists(forceRefresh: force)
                guard self.loadedScope == scope else { return }
                self.playlists = all.filter { !Self.builtInIds.contains($0.playlistId) }
                self.phase = .loaded
            } catch {
                guard self.loadedScope == scope else { return }
                if error is CancellationError {
                    if self.playlists.isEmpty { self.phase = .idle }
                } else {
                    self.phase = self.playlists.isEmpty ? .failed(error.localizedDescription) : .loaded
                }
            }
        }
        self.loadTask = task
        await task.value
    }

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }
}
