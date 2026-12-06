import Observation
import SwiftUI

/// Navigation value for the New episodes screen.
struct NewEpisodesDestination: Hashable {}

/// Loads YouTube Music's "New episodes" playlist and its next pages.
@MainActor
@Observable
final class NewEpisodesModel {
    /// Where the first page is in its load.
    enum Phase: Equatable {
        case loading, loaded, failed(String)
    }

    private(set) var phase: Phase = .loading
    private let pager = EpisodePager()
    private let client: YTMusicClient

    var episodes: [PodcastEpisode] { self.pager.episodes }
    var isLoadingMore: Bool { self.pager.isLoadingMore }

    init(client: YTMusicClient) {
        self.client = client
    }

    func load(force: Bool = false) async {
        if self.episodes.isEmpty { self.phase = .loading }
        do {
            let page = try await self.client.getNewEpisodes(forceRefresh: force)
            self.pager.reset(page.episodes, continuationToken: page.continuationToken)
            self.phase = .loaded
        } catch is CancellationError {
        } catch {
            self.phase = self.episodes.isEmpty ? .failed(error.localizedDescription) : .loaded
        }
    }

    func loadMoreIfNeeded(after episode: PodcastEpisode) async {
        await self.pager.loadMoreIfNeeded(after: episode) {
            try await self.client.getPodcastEpisodesContinuation(token: $0)
        }
    }
}

/// The latest episodes of the shows saved to the library, newest first; tapping one plays it.
struct NewEpisodesView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model: NewEpisodesModel?

    private var isSignedIn: Bool { self.environment.auth.state == .signedIn }

    var body: some View {
        Group {
            if !self.isSignedIn {
                ContentUnavailableView {
                    Label("New episodes", systemImage: "calendar.badge.clock")
                } description: {
                    Text("Sign in to see the latest episodes of your podcasts.")
                } actions: {
                    Button("Sign in") { self.environment.isLoginPresented = true }
                }
            } else if let model {
                self.content(model)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("New episodes")
        .task(id: self.isSignedIn) { await self.start() }
        // A show saved or removed: the list follows.
        .onChange(of: self.environment.libraryRevision) {
            Task { await self.model?.load(force: true) }
        }
    }

    private func start() async {
        guard self.isSignedIn else { return }
        if self.model == nil { self.model = NewEpisodesModel(client: self.environment.client) }
        await self.model?.load()
    }

    @ViewBuilder
    private func content(_ model: NewEpisodesModel) -> some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            LoadFailureView(message: message) { Task { await model.load(force: true) } }
        case .loaded:
            if model.episodes.isEmpty {
                ContentUnavailableView {
                    Label("No new episodes", systemImage: "calendar.badge.clock")
                } description: {
                    Text("Episodes from the podcasts you save appear here.")
                }
            } else {
                List {
                    ForEach(model.episodes) { episode in
                        EpisodeRow(episode: episode, showsShowTitle: true)
                            .task { await model.loadMoreIfNeeded(after: episode) }
                    }
                    if model.isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
                }
                .listStyle(.plain)
                .contentMargins(.bottom, 24, for: .scrollContent)
                .refreshable { await model.load(force: true) }
            }
        }
    }
}
