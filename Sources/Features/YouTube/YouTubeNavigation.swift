import SwiftUI

extension View {
    /// Channel and playlist pages for the YouTube navigation stacks.
    func youtubeNavigation() -> some View {
        self.navigationDestination(for: YouTubeRoute.self) { route in
            switch route {
            case let .channel(id, name):
                YouTubeChannelView(channelId: id, fallbackName: name)
            case let .playlist(id, title):
                YouTubePlaylistView(playlistId: id, fallbackTitle: title)
            case .subscribedChannels:
                YouTubeSubscribedChannelsView()
            case .explore:
                YouTubeExploreRoute()
            case .history:
                YouTubeHistoryRoute()
            case let .shorts(shorts, startId, continuation):
                YouTubeShortsRoute(shorts: shorts, startId: startId, continuation: continuation)
            }
        }
    }
}

extension YouTubeVideo {
    /// The video's channel page, when its id is known.
    var channelRoute: YouTubeRoute? {
        self.channelId.map { .channel(id: $0, name: self.channelName) }
    }
}

extension YouTubePlaylist {
    /// The owner's channel page, when its id is known.
    var channelRoute: YouTubeRoute? {
        self.channelId.map { .channel(id: $0, name: self.channelName) }
    }
}

/// The channel under a video or a playlist. When its page is known, a tap on the name opens it;
/// a tap anywhere else still plays or opens the card itself (as `AuthorSubtitle` for music).
struct YouTubeChannelSubtitle: View {
    @Environment(AppEnvironment.self) private var environment

    let name: String
    let route: YouTubeRoute?
    var font: Font = .caption

    @State private var isHovering = false

    var body: some View {
        let text = Text(self.name)
            .font(self.font)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        if let route {
            text
                .underline(Platform.isMac && self.isHovering)
                .contentShape(Rectangle())
                // The card is a button or a link: a plain tap gesture would lose to it.
                .highPriorityGesture(TapGesture().onEnded { self.environment.openYouTube(route) })
                .onHover { self.isHovering = $0 }
                .help(Text("Go to \(self.name)"))
                .accessibilityAction(named: Text("Go to \(self.name)")) { self.environment.openYouTube(route) }
        } else {
            text
        }
    }
}

/// What a long press (or right click) on a video offers.
struct YouTubeVideoContextMenu: View {
    @Environment(AppEnvironment.self) private var environment
    let video: YouTubeVideo
    /// Shown in Watch Later: takes the video out of it.
    var onRemoveFromWatchLater: (() -> Void)?

    var body: some View {
        if let route = self.video.channelRoute {
            Button("Go to Channel", systemImage: "person.crop.square") { self.environment.openYouTube(route) }
        }
        if self.environment.auth.state == .signedIn {
            if let remove = self.onRemoveFromWatchLater {
                Button("Remove from Watch Later", systemImage: "minus.circle", role: .destructive, action: remove)
            } else {
                Button("Save to Watch Later", systemImage: "clock") {
                    Task { await self.environment.saveToWatchLater(self.video) }
                }
            }
            Button("Save to Playlist…", systemImage: "text.badge.plus") {
                self.environment.videoToSave = self.video
            }
        }
        if let url = self.video.watchURL {
            ShareLink(item: url)
        }
    }
}

/// Explore pushed from Home (iOS), with its own title.
private struct YouTubeExploreRoute: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        YouTubeExploreView(model: self.environment.youtubeExplore)
            .navigationTitle(YouTubeSection.explore.title)
            .inlineNavigationTitle()
    }
}

/// The history pushed from Library (iOS), with its own title.
private struct YouTubeHistoryRoute: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        YouTubeHistoryView(model: self.environment.youtubeHistory)
            .navigationTitle(YouTubeSection.history.title)
            .inlineNavigationTitle()
    }
}

/// A channel's Shorts in the pager, pushed on the stack the channel is on.
private struct YouTubeShortsRoute: View {
    @Environment(AppEnvironment.self) private var environment
    let shorts: [YouTubeVideo]
    let startId: String
    let continuation: String?
    @State private var model: YouTubeShortsModel?

    var body: some View {
        Group {
            if let model { YouTubeShortsView(model: model) } else { Color.black }
        }
        .navigationTitle(YouTubeSection.shorts.title)
        .inlineNavigationTitle()
        .onAppear {
            if self.model == nil {
                self.model = YouTubeShortsModel(
                    client: self.environment.youtube, shorts: self.shorts, startId: self.startId, continuation: self.continuation
                )
            }
        }
    }
}
