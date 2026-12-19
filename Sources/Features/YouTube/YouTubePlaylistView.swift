import Observation
import SwiftUI

@MainActor
@Observable
final class YouTubePlaylistModel: PageModelLoading {
    enum Phase: Equatable { case loading, loaded, failed(String) }

    let playlistId: String
    private(set) var page: YouTubePlaylistPage?
    private(set) var phase: Phase = .loading
    private(set) var isLoadingMore = false
    private let client: YouTubeClient

    init(playlistId: String, client: YouTubeClient) {
        self.playlistId = playlistId
        self.client = client
    }

    /// The page could not be loaded: Retry starts over with a new model.
    var hasFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }

    /// Runs in a task of its own, so a rebuild of the view that asked does not cancel it.
    func load() async {
        let task = self.loadTask ?? Task { await self.fetch() }
        self.loadTask = task
        await task.value
    }

    private var loadTask: Task<Void, Never>?

    private func fetch() async {
        do {
            self.page = try await self.client.playlist(id: self.playlistId)
            self.phase = .loaded
        } catch {
            if error is CancellationError {
                // Let the next load try again instead of waiting on this finished task.
                self.loadTask = nil
            } else {
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Takes a video out of Watch Later: gone at once, put back if YouTube refuses.
    func removeFromWatchLater(_ video: YouTubeVideo) async throws {
        guard let index = self.page?.videos.firstIndex(where: { $0.videoId == video.videoId }) else { return }
        self.page?.videos.remove(at: index)
        do {
            try await self.client.removeFromWatchLater(videoId: video.videoId)
        } catch {
            let count = self.page?.videos.count ?? 0
            self.page?.videos.insert(video, at: min(index, count))
            throw error
        }
    }

    func loadMore(after video: YouTubeVideo) async {
        guard let page, let token = page.continuation, !self.isLoadingMore,
              page.videos.last?.videoId == video.videoId
        else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let more = try? await self.client.feedContinuation(token) else { return }
        self.page?.videos += page.videos.unseen(in: more.videos + more.shorts)
        self.page?.continuation = more.continuation
    }
}

/// A playlist: its picture, title, owner and counts, Play / Shuffle, then its videos in order.
struct YouTubePlaylistView: View {
    @Environment(AppEnvironment.self) private var environment
    let playlistId: String
    let fallbackTitle: String?

    @State private var model: YouTubePlaylistModel?
    @State private var loadAttempt = 0

    var body: some View {
        Group {
            if let model, let page = model.page {
                self.content(model, page: page)
            } else if case let .failed(message) = self.model?.phase {
                LoadFailureView(message: message) { self.loadAttempt += 1 }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(self.model?.page?.playlist.title ?? self.fallbackTitle ?? "")
        .inlineNavigationTitle()
        .loadingPageModel(self.$model, attempt: self.loadAttempt) {
            YouTubePlaylistModel(playlistId: self.playlistId, client: self.environment.youtube)
        }
    }

    private func content(_ model: YouTubePlaylistModel, page: YouTubePlaylistPage) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                self.header(page)
                    .padding(.bottom, 16)
                ForEach(Array(page.videos.enumerated()), id: \.element.id) { index, video in
                    Button {
                        self.environment.playPlaylist(page.videos, title: page.playlist.title, startingAt: index)
                    } label: {
                        YouTubeVideoRow(video: video)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        YouTubeVideoContextMenu(video: video, onRemoveFromWatchLater: self.playlistId == "WL" ? {
                            Task {
                                do {
                                    try await model.removeFromWatchLater(video)
                                } catch {
                                    self.environment.player.showNotice(String(localized: "Couldn't remove from Watch Later"))
                                }
                            }
                        } : nil)
                    }
                    .task { await model.loadMore(after: video) }
                }
                if model.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func header(_ page: YouTubePlaylistPage) -> some View {
        let wide = Platform.isMac
        let layout = wide ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout {
            ArtworkView(url: page.playlist.thumbnailURL, size: .full)
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(maxWidth: wide ? 320 : .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text(page.playlist.title)
                    .font(.title2.weight(.bold))
                if let owner = page.playlist.channelName {
                    if let ownerId = page.ownerId {
                        NavigationLink(value: YouTubeRoute.channel(id: ownerId, name: owner)) {
                            Text(owner).font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(owner).font(.subheadline.weight(.semibold))
                    }
                }
                let counts = [page.playlist.videoCountText, page.viewCountText].compactMap(\.self).joined(separator: " · ")
                if !counts.isEmpty {
                    Text(counts).font(.subheadline).foregroundStyle(.secondary)
                }
                if let description = page.description {
                    Text(description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
                HStack(spacing: 12) {
                    Button {
                        self.environment.playPlaylist(page.videos, title: page.playlist.title)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                    Button {
                        self.environment.playPlaylist(page.videos, title: page.playlist.title, shuffled: true)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                }
                .frame(maxWidth: wide ? 360 : .infinity)
                .disabled(page.videos.isEmpty)
            }
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
    }
}
