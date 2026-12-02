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
