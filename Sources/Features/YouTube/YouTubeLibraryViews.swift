import SwiftUI

/// The library: on iOS, History, Watch Later and Liked videos first (the Mac has them in the
/// sidebar), then the account's playlists.
struct YouTubeLibraryView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeLibraryModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if !Platform.isMac {
                    self.link(.history, route: .history)
                    self.link(.watchLater, route: .playlist(id: "WL", title: nil))
                    self.link(.likedVideos, route: .playlist(id: "LL", title: nil))
                    Text("Playlists")
                        .font(.title3.weight(.bold))
                        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                        .padding(.top, 20)
                        .padding(.bottom, 8)
                }
                self.playlists
            }
            .padding(.vertical, 12)
        }
        .refreshable { await self.model.load(scope: self.environment.contentScope, force: true) }
        .task(id: self.environment.contentScope) {
            await self.model.load(scope: self.environment.contentScope)
        }
    }

    private func link(_ section: YouTubeSection, route: YouTubeRoute) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: section.systemImage)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                Text(section.title)
                    .font(.body.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var playlists: some View {
        switch self.model.phase {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        case let .failed(message):
            LoadFailureView(message: message) {
                Task { await self.model.load(scope: self.environment.contentScope, force: true) }
            }
        case .loaded:
            if self.model.playlists.isEmpty {
                ContentUnavailableView("No playlists.", systemImage: "list.bullet.rectangle")
            } else {
                ForEach(self.model.playlists) { playlist in
                    YouTubePlaylistLink(playlist: playlist)
                }
            }
        }
    }
}

/// The watch history: one titled group per day, videos as rows, older days on scroll.
struct YouTubeHistoryView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeHistoryModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                switch self.model.phase {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                case let .failed(message):
                    LoadFailureView(message: message) {
                        Task { await self.model.load(scope: self.environment.contentScope, force: true) }
                    }
                case .loaded:
                    if self.model.feed.isEmpty {
                        ContentUnavailableView("No history yet.", systemImage: "clock")
                    } else {
                        self.days
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .refreshable { await self.model.load(scope: self.environment.contentScope, force: true) }
        .task(id: self.environment.contentScope) {
            // Each visit shows what was just watched.
            await self.model.load(scope: self.environment.contentScope, force: self.model.phase == .loaded)
        }
    }

    @ViewBuilder
    private var days: some View {
        ForEach(self.model.feed.sections) { day in
            Section {
                ForEach(day.videos) { video in
                    Button { self.environment.openVideo(video) } label: { YouTubeVideoRow(video: video) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            YouTubeVideoContextMenu(video: video)
                            if self.model.canRemove(video) {
                                Divider()
                                Button("Remove from Watch History", systemImage: "trash", role: .destructive) {
                                    Task {
                                        do {
                                            try await self.model.remove(video)
                                        } catch {
                                            self.environment.player.showNotice(String(localized: "Couldn't remove from watch history"))
                                        }
                                    }
                                }
                            }
                        }
                        .task { await self.model.loadMoreIfNeeded(after: video) }
                }
            } header: {
                if let title = day.title {
                    Text(title)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                        .padding(.vertical, 8)
                        .background(.background)
                }
            }
        }
        if self.model.isLoadingMore {
            ProgressView().frame(maxWidth: .infinity).padding()
        }
    }
}
