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

    var body: some View {
        if let route = self.video.channelRoute {
            Button("Go to Channel", systemImage: "person.crop.square") { self.environment.openYouTube(route) }
        }
        if let url = self.video.watchURL {
            ShareLink(item: url)
        }
    }
}
