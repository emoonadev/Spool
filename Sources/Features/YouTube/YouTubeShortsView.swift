import Observation
import SwiftUI

// From kaset: Views/YouTube/YouTubeShortsView.swift (vertical pager, one live surface, the
// others as thumbnails) and the Shorts sources of Services/API/YouTubeClient.swift.

/// The Shorts to swipe through: the Shorts feed (loaded once and kept) or a given list such as a
/// channel's, with more fetched near the end.
@MainActor
@Observable
final class YouTubeShortsModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var shorts: [YouTubeVideo] = []
    private var continuation: String?
    private var isLoadingMore = false

    /// `true` for a list handed to the pager (a channel's Shorts): never replaced by the Shorts feed, paged with browse continuations.
    let isGivenList: Bool
    /// The short a given list opens on; `nil` for the Shorts feed.
    let startId: String?

    private let client: YouTubeClient
    private var loadedScope: String?
    private var loadTask: Task<Void, Never>?

    init(client: YouTubeClient) {
        self.client = client
        self.isGivenList = false
        self.startId = nil
    }

    /// A pager over these Shorts only, opening on `startId`; `continuation` is the browse token of their next page.
    init(client: YouTubeClient, shorts: [YouTubeVideo], startId: String, continuation: String?) {
        self.client = client
        self.shorts = shorts
        self.continuation = continuation
        self.startId = startId
        self.isGivenList = true
        self.phase = .loaded
    }

    func load(scope: String, force: Bool = false) async {
        guard !self.isGivenList else { return }
        let accountChanged = self.loadedScope != scope
        guard force || accountChanged || self.phase == .idle || self.isFailed else {
            await self.loadTask?.value
            return
        }
        self.loadedScope = scope
        if accountChanged { self.shorts = [] }
        if self.shorts.isEmpty { self.phase = .loading }
        // Owned by the model: a rebuild of the calling view must not cancel it.
        let task = Task {
            do {
                let result = try await self.client.shorts(forceRefresh: force)
                guard self.loadedScope == scope else { return }
                self.shorts = result.shorts
                self.continuation = result.continuation
                self.phase = .loaded
            } catch {
                guard self.loadedScope == scope else { return }
                if error is CancellationError {
                    if self.shorts.isEmpty { self.phase = .idle }
                } else {
                    self.phase = self.shorts.isEmpty ? .failed(error.localizedDescription) : .loaded
                }
            }
        }
        self.loadTask = task
        await task.value
    }

    /// Puts a short tapped elsewhere first, so the pager can start on it.
    func bringForward(_ short: YouTubeVideo) {
        self.shorts.removeAll { $0.videoId == short.videoId }
        self.shorts.insert(short, at: 0)
        if self.phase != .loaded { self.phase = .loaded }
    }

    /// More Shorts once the pager is three away from the end.
    func loadMoreIfNeeded(after short: YouTubeVideo) async {
        guard let index = self.shorts.firstIndex(where: { $0.videoId == short.videoId }),
              index >= self.shorts.count - 3,
              let token = self.continuation, !self.isLoadingMore
        else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        let page = self.isGivenList
            ? try? await self.client.channelShortsContinuation(token)
            : try? await self.client.shortsContinuation(token)
        guard let page else { return }
        self.shorts += self.shorts.unseen(in: page.shorts)
        self.continuation = page.continuation
    }

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }
}

/// A vertical pager that plays one short at a time: swipe (or scroll) to the next, tap to
/// pause. A short loops when it ends. Leaving the page stops the short.
struct YouTubeShortsView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeShortsModel

    /// The short snapped into view; it is the one that plays.
    @State private var currentId: String?

    init(model: YouTubeShortsModel) {
        self.model = model
        self._currentId = State(initialValue: model.startId)
    }

    var body: some View {
        Group {
            switch self.model.phase {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                LoadFailureView(message: message) {
                    Task { await self.model.load(scope: self.environment.contentScope, force: true) }
                }
            case .loaded:
                if self.model.shorts.isEmpty {
                    ContentUnavailableView("No Shorts right now.", systemImage: YouTubeSection.shorts.systemImage)
                } else {
                    self.pager
                }
            }
        }
        .inlineNavigationTitle()
        .task(id: self.environment.contentScope) {
            await self.model.load(scope: self.environment.contentScope)
            self.takePendingShort()
            if self.currentId == nil || !self.model.shorts.contains(where: { $0.videoId == self.currentId }) {
                self.currentId = self.model.shorts.first?.videoId
            }
            self.playCurrent()
        }
        .onChange(of: self.environment.pendingShort) { self.takePendingShort() }
        .onAppear {
            self.environment.activateShortsPager(ObjectIdentifier(self.model))
            self.playCurrent()
        }
        .onDisappear {
            // Another pager that appeared first owns playback now: leave its short alone.
            if self.environment.deactivateShortsPager(ObjectIdentifier(self.model)) { self.stopIfPlayingShort() }
        }
        .onChange(of: self.currentId) { self.playCurrent() }
    }

    private var pager: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(self.model.shorts) { short in
                    ShortPage(short: short, isCurrent: short.videoId == self.currentId)
                        .containerRelativeFrame(.vertical)
                        .id(short.videoId)
                        .task { await self.model.loadMoreIfNeeded(after: short) }
                }
            }
            .scrollTargetLayout()
        }
        // Aligned to each page rather than `.paging`: the bars' safe-area insets made viewport
        // paging drift a little on every page (kaset).
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        // Each page is exactly the visible height: the Mac's player bar margin would shift every
        // page by its height (each page keeps room for the bar instead).
        .contentMargins(.vertical, 0, for: .scrollContent)
        .scrollPosition(id: self.$currentId)
        .scrollIndicators(.hidden)
        .background(.black)
    }

    /// Starts on the short tapped in Home's shelf, once the list is there.
    private func takePendingShort() {
        guard !self.model.isGivenList, let short = self.environment.pendingShort, self.model.phase == .loaded else { return }
        self.environment.pendingShort = nil
        self.model.bringForward(short)
        self.currentId = short.videoId
        self.playCurrent()
    }

    private func playCurrent() {
        guard self.environment.activeShortsPager == ObjectIdentifier(self.model), let id = self.currentId,
              let short = self.model.shorts.first(where: { $0.videoId == id }),
              self.environment.youtubePlayer.state.videoId != id
        else { return }
        self.environment.playVideo(short, opensWatchScreen: false)
    }

    /// A short left on screen would keep playing in the mini player: the pager owns it.
    private func stopIfPlayingShort() {
        guard let playing = self.environment.youtubePlayer.state.videoId,
              self.model.shorts.contains(where: { $0.videoId == playing }),
              !self.environment.isVideoPresented
        else { return }
        self.environment.stopVideo()
    }
}

/// One page: the live picture when it is the current short (the thumbnail until then), the
/// title and channel at the bottom, and like / share on the side.
private struct ShortPage: View {
    @Environment(AppEnvironment.self) private var environment
    let short: YouTubeVideo
    let isCurrent: Bool
    @State private var isShowingComments = false

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    /// The short's comments, once its details arrived.
    private var comments: YouTubeCommentsModel? {
        let comments = self.environment.youtubeWatch.comments
        return comments?.videoId == self.short.videoId ? comments : nil
    }
    private var isLive: Bool { self.isCurrent && self.player.state.videoId == self.short.videoId }

    /// The watch details, once loaded for this short (channel, rating).
    private var details: YouTubeWatchDetails? {
        let details = self.environment.youtubeWatch.details
        return details?.videoId == self.short.videoId ? details : nil
    }

    var body: some View {
        ZStack {
            // The page decides the size; the thumbnail fills it (a fill-scaled image alone would
            // propose its own width).
            Color.black.overlay { ArtworkView(url: self.short.thumbnailURL, size: .full) }
            if self.isLive {
                YouTubeVideoSurface(player: self.player)
                    .allowsHitTesting(false)
            }
            // Tap: play / pause.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { if self.isLive { self.player.togglePlayPause() } }
            if self.isLive, self.player.state.hasMedia, !self.player.state.isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(radius: 8)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .overlay(alignment: .bottom) { self.info }
        .clipShape(RoundedRectangle(cornerRadius: Platform.isMac ? 14 : 10, style: .continuous))
        .overlay(alignment: .bottomTrailing) { self.actions }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 8)
        // macOS: the player bar floats over the bottom of the page.
        .padding(.bottom, Platform.isMac ? 76 : 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.short.title)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let channel = self.details?.channel {
                Button {
                    self.environment.openYouTube(.channel(id: channel.channelId, name: channel.name))
                } label: {
                    Text(channel.name)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
            }
            Text(self.short.title)
                .font(.subheadline)
                .lineLimit(2)
            if let views = self.short.viewCountText {
                Text(views)
                    .font(.caption)
                    .opacity(0.8)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.trailing, 64)
        .padding(.vertical, 12)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
    }

    private var actions: some View {
        VStack(spacing: 18) {
            if self.environment.auth.state == .signedIn, let status = self.details?.likeStatus {
                self.sideButton(status == .like ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Like") {
                    self.rate(status == .like ? .indifferent : .like)
                }
                self.sideButton(status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Dislike") {
                    self.rate(status == .dislike ? .indifferent : .dislike)
                }
            }
            if let comments = self.comments {
                Button { self.isShowingComments = true } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "text.bubble.fill")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.35), in: Circle())
                        if let count = comments.countText.flatMap(YouTubeCommentsCard.number(in:)) {
                            Text(count).font(.caption2.weight(.semibold))
                        }
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel(Text("Comments"))
                .task(id: comments.videoId) { await comments.load() }
                .sheet(isPresented: self.$isShowingComments) {
                    YouTubeCommentsSheet(model: comments)
                }
            }
            if let url = self.short.watchURL {
                ShareLink(item: url) {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel(Text("Share"))
            }
        }
        .padding(.trailing, 10)
        .padding(.bottom, 80)
        .opacity(self.isCurrent ? 1 : 0)
    }

    private func sideButton(_ systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(Text(label))
    }

    private func rate(_ status: YouTubeLikeStatus) {
        Task {
            do {
                try await self.environment.youtubeWatch.rate(status)
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't update the rating"))
            }
        }
    }
}
