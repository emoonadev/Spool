import Observation
import SwiftUI

/// A channel page's data: its header, and each tab loaded the first time it is shown.
@MainActor
@Observable
final class YouTubeChannelModel: PageModelLoading {
    enum Phase: Equatable { case loading, loaded, failed(String) }

    /// A tab's list: its first page loads the first time the tab is shown, then more pages as the last item appears.
    struct TabList<Item: Identifiable> {
        /// The items loaded so far.
        var items: [Item] = []
        /// The token of the next page, `nil` at the end.
        var continuation: String?
        /// `nil` until the tab is first asked for; a cancelled load goes back to `nil`.
        var phase: Phase?
        /// A next page is being fetched; paging on another tab is not blocked by it.
        var isLoadingMore = false
    }

    let channelId: String
    private(set) var page: YouTubeChannelPage?
    private(set) var phase: Phase = .loading
    var tab: YouTubeChannelTab = .videos
    private(set) var videos: YouTubeFeed = .empty
    /// The Shorts tab.
    private(set) var shorts = TabList<YouTubeVideo>()
    /// The Playlists tab.
    private(set) var playlists = TabList<YouTubePlaylist>()
    private var isLoadingMoreVideos = false

    /// A next page of the selected tab is being fetched.
    var isLoadingMore: Bool {
        switch self.tab {
        case .videos: self.isLoadingMoreVideos
        case .shorts: self.shorts.isLoadingMore
        case .playlists: self.playlists.isLoadingMore
        }
    }

    private let client: YouTubeClient

    init(channelId: String, client: YouTubeClient) {
        self.channelId = channelId
        self.client = client
    }

    /// The page could not be loaded: Retry starts over with a new model.
    var hasFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }

    /// Runs in a task of its own, so a rebuild of the view that asked does not cancel it.
    func load() async {
        guard self.page == nil else { return }
        let task = self.loadTask ?? Task { await self.fetch() }
        self.loadTask = task
        await task.value
    }

    private var loadTask: Task<Void, Never>?

    private func fetch() async {
        do {
            let result = try await self.client.channelVideos(id: self.channelId)
            self.page = result.page
            self.videos = result.videos
            self.phase = result.page == nil ? .failed(String(localized: "This channel is not available.")) : .loaded
            let initial = YouTubeChannelTab.initial(for: result.page?.tabParams ?? [:])
            if result.page != nil, initial != .videos { await self.select(initial) }
        } catch {
            if error is CancellationError {
                // Let the next load try again instead of waiting on this finished task.
                self.loadTask = nil
            } else {
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Subscribes to (or leaves) the channel: shown at once, put back if YouTube refuses.
    func setSubscribed(_ subscribed: Bool) async throws {
        guard let previous = self.page?.isSubscribed else { return }
        self.page?.isSubscribed = subscribed
        do {
            try await self.client.setSubscribed(subscribed, channelId: self.channelId)
        } catch {
            self.page?.isSubscribed = previous
            throw error
        }
    }

    /// Loads the Shorts tab's first page once; a failure offers a retry.
    func loadShorts() async {
        await self.loadFirstPage(\.shorts) {
            let page = try await self.client.channelShorts(id: self.channelId, params: self.page?.tabParams[.shorts])
            return (page.shorts, page.continuation)
        }
    }

    /// The next page of Shorts once the last card appears; a failed page keeps the list and retries next time.
    func loadMoreShorts(after short: YouTubeVideo) async {
        await self.loadNextPage(\.shorts, after: short) { token in
            let page = try await self.client.channelShortsContinuation(token)
            return (page.shorts, page.continuation)
        }
    }

    /// Loads the Playlists tab's first page once; a failure offers a retry.
    func loadPlaylists() async {
        await self.loadFirstPage(\.playlists) {
            let page = try await self.client.channelPlaylists(id: self.channelId, params: self.page?.tabParams[.playlists])
            return (page.playlists, page.continuation)
        }
    }

    /// Shows a tab, loading its first page the first time.
    func select(_ tab: YouTubeChannelTab) async {
        self.tab = tab
        switch tab {
        case .videos: break
        case .shorts: await self.loadShorts()
        case .playlists: await self.loadPlaylists()
        }
    }

    func loadMoreVideos(after video: YouTubeVideo) async {
        guard let token = self.videos.continuation, !self.isLoadingMoreVideos,
              self.videos.videos.last?.videoId == video.videoId
        else { return }
        self.isLoadingMoreVideos = true
        defer { self.isLoadingMoreVideos = false }
        if let page = try? await self.client.feedContinuation(token) { self.videos.append(page) }
    }

    /// The next page of playlists once the last row appears; a failed page keeps the list and retries next time.
    func loadMorePlaylists(after playlist: YouTubePlaylist) async {
        await self.loadNextPage(\.playlists, after: playlist) { token in
            let page = try await self.client.channelPlaylistsContinuation(token)
            return (page.playlists, page.continuation)
        }
    }

    private func loadFirstPage<Item>(
        _ list: ReferenceWritableKeyPath<YouTubeChannelModel, TabList<Item>>,
        fetch: () async throws -> (items: [Item], continuation: String?)
    ) async {
        switch self[keyPath: list].phase {
        case .loading?, .loaded?: return
        case nil, .failed?: break
        }
        self[keyPath: list].phase = .loading
        do {
            let page = try await fetch()
            self[keyPath: list].items = page.items
            self[keyPath: list].continuation = page.continuation
            self[keyPath: list].phase = .loaded
        } catch is CancellationError {
            self[keyPath: list].phase = nil
        } catch {
            self[keyPath: list].phase = .failed(error.localizedDescription)
        }
    }

    private func loadNextPage<Item>(
        _ list: ReferenceWritableKeyPath<YouTubeChannelModel, TabList<Item>>,
        after item: Item,
        fetch: (String) async throws -> (items: [Item], continuation: String?)
    ) async {
        guard let token = self[keyPath: list].continuation, !self[keyPath: list].isLoadingMore,
              self[keyPath: list].items.last?.id == item.id
        else { return }
        self[keyPath: list].isLoadingMore = true
        defer { self[keyPath: list].isLoadingMore = false }
        guard let more = try? await fetch(token) else { return }
        self[keyPath: list].items += self[keyPath: list].items.unseen(in: more.items)
        self[keyPath: list].continuation = more.continuation
    }
}

/// A channel: banner, avatar, name and counts, description, then its videos, Shorts or playlists.
struct YouTubeChannelView: View {
    @Environment(AppEnvironment.self) private var environment
    let channelId: String
    let fallbackName: String?

    @State private var model: YouTubeChannelModel?
    @State private var loadAttempt = 0
    @State private var isDescriptionExpanded = false
    @State private var isConfirmingUnsubscribe = false

    private static let gridMinimum: CGFloat = Platform.isMac ? 240 : 300

    var body: some View {
        Group {
            if let model {
                switch model.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case let .failed(message):
                    LoadFailureView(message: message) { self.loadAttempt += 1 }
                case .loaded:
                    self.content(model)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(self.model?.page?.channel.name ?? self.fallbackName ?? "")
        .inlineNavigationTitle()
        .loadingPageModel(self.$model, attempt: self.loadAttempt) {
            YouTubeChannelModel(channelId: self.channelId, client: self.environment.youtube)
        }
    }

    private func content(_ model: YouTubeChannelModel) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let page = model.page {
                    self.header(page)
                }
                HStack(spacing: 8) {
                    ForEach(YouTubeChannelTab.shown(for: model.page?.tabParams ?? [:])) { tab in
                        FilterChip(title: LocalizedStringKey(String(localized: tab.title)), isSelected: model.tab == tab) {
                            Task { await model.select(tab) }
                        }
                    }
                }
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)

                switch model.tab {
                case .videos: self.videos(model)
                case .shorts: self.shorts(model)
                case .playlists: self.playlists(model)
                }
                if model.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func header(_ page: YouTubeChannelPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let banner = page.bannerURL {
                // The frame decides the size and the image fills it: a fill-scaled image alone
                // proposes its own width and pushed the banner past the screen edge.
                Rectangle()
                    .fill(.quaternary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Platform.isMac ? 140 : 90)
                    .overlay {
                        ArtworkView(url: banner, size: .full) {
                            Color.clear
                        }
                    }
                    // iPhone and iPad: edge to edge. Mac: a rounded card between the margins.
                    .clipShape(RoundedRectangle(cornerRadius: Platform.isMac ? 14 : 0, style: .continuous))
                    .padding(.horizontal, Platform.isMac ? AdaptiveLayout.horizontalPadding : 0)
            }

            HStack(spacing: 16) {
                ArtworkView(url: page.channel.thumbnailURL, size: .card) {
                    Circle().fill(.quaternary)
                }
                .frame(width: 80, height: 80)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(page.channel.name)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                    if let handle = page.channel.handle {
                        Text(handle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    let counts = [page.channel.subscriberCountText, page.videoCountText].compactMap(\.self).joined(separator: " · ")
                    if !counts.isEmpty {
                        Text(counts)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if self.environment.auth.state == .signedIn, let subscribed = page.isSubscribed {
                    self.subscribeButton(isSubscribed: subscribed, name: page.channel.name)
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)

            if let description = page.channel.descriptionSnippet {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { self.isDescriptionExpanded.toggle() }
                } label: {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(self.isDescriptionExpanded ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            }
        }
        .padding(.top, Platform.isMac || page.bannerURL == nil ? 8 : 0)
    }

    private func subscribeButton(isSubscribed: Bool, name: String) -> some View {
        Button {
            if isSubscribed {
                self.isConfirmingUnsubscribe = true
            } else {
                self.setSubscribed(true)
            }
        } label: {
            Text(isSubscribed ? "Subscribed" : "Subscribe")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSubscribed ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(Color.primary), in: Capsule())
                .foregroundStyle(isSubscribed ? AnyShapeStyle(.primary) : AnyShapeStyle(.background))
        }
        .buttonStyle(.plain)
        .confirmationDialog(Text("Unsubscribe from \(name)?"), isPresented: self.$isConfirmingUnsubscribe, titleVisibility: .visible) {
            Button("Unsubscribe", role: .destructive) { self.setSubscribed(false) }
        }
    }

    private func setSubscribed(_ subscribed: Bool) {
        guard let model = self.model else { return }
        Task {
            do {
                try await model.setSubscribed(subscribed)
                self.environment.youtubeSubscriptions.markStale()
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't update the subscription"))
            }
        }
    }

    @ViewBuilder
    private func videos(_ model: YouTubeChannelModel) -> some View {
        if model.videos.isEmpty {
            ContentUnavailableView("No videos yet.", systemImage: "play.rectangle")
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Self.gridMinimum), spacing: 16, alignment: .top)],
                alignment: .leading, spacing: 24
            ) {
                ForEach(model.videos.videos) { video in
                    Button { self.environment.openVideo(video) } label: { VideoCard(video: video) }
                        .buttonStyle(.plain)
                        .task { await model.loadMoreVideos(after: video) }
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        }
    }

    private func shorts(_ model: YouTubeChannelModel) -> some View {
        self.tabContent(model.shorts, empty: "No Shorts yet.", systemImage: YouTubeSection.shorts.systemImage, retry: model.loadShorts) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: AdaptiveLayout.gridMinimum), spacing: AdaptiveLayout.cardSpacing, alignment: .top)],
                alignment: .leading, spacing: 16
            ) {
                ForEach(model.shorts.items) { short in
                    NavigationLink(
                        value: YouTubeRoute.shorts(model.shorts.items, startId: short.videoId, continuation: model.shorts.continuation)
                    ) {
                        ShortCard(short: short)
                    }
                    .buttonStyle(.plain)
                    .task { await model.loadMoreShorts(after: short) }
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        }
    }

    private func playlists(_ model: YouTubeChannelModel) -> some View {
        self.tabContent(model.playlists, empty: "No playlists.", systemImage: "list.bullet.rectangle", retry: model.loadPlaylists) {
            ForEach(model.playlists.items) { playlist in
                YouTubePlaylistLink(playlist: playlist)
                    .task { await model.loadMorePlaylists(after: playlist) }
            }
        }
    }

    /// The loading, failure (with Retry), empty and loaded states shared by the paged tabs.
    @ViewBuilder
    private func tabContent<Item, Content: View>(
        _ list: YouTubeChannelModel.TabList<Item>,
        empty: LocalizedStringKey, systemImage: String,
        retry: @escaping () async -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        switch list.phase {
        case nil, .loading?:
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        case let .failed(message)?:
            LoadFailureView(message: message) { Task { await retry() } }
                .frame(minHeight: 160)
        case .loaded?:
            if list.items.isEmpty { ContentUnavailableView(empty, systemImage: systemImage) } else { content() }
        }
    }
}

/// A playlist row that opens the playlist page (a mix plays instead: it has no page).
struct YouTubePlaylistLink: View {
    @Environment(AppEnvironment.self) private var environment
    let playlist: YouTubePlaylist

    var body: some View {
        if self.playlist.isMix, let first = self.playlist.firstVideoId {
            Button {
                self.environment.openVideo(YouTubeVideo(videoId: first, title: self.playlist.title, thumbnailURL: self.playlist.thumbnailURL))
            } label: {
                YouTubePlaylistRow(playlist: self.playlist)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: YouTubeRoute.playlist(id: self.playlist.playlistId, title: self.playlist.title)) {
                YouTubePlaylistRow(playlist: self.playlist)
            }
            .buttonStyle(.plain)
        }
    }
}
