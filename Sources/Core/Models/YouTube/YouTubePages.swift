import Foundation
import SwiftUI

/// Where a YouTube list item leads: pushed on the current navigation stack.
enum YouTubeRoute: Hashable, Sendable {
    case channel(id: String, name: String?)
    case playlist(id: String, title: String?)
    /// Every subscribed channel (from the Subscriptions page).
    case subscribedChannels
    /// The Explore page (iOS opens it from Home; the Mac has it in the sidebar).
    case explore
    /// The watch history (iOS opens it from Library; the Mac has it in the sidebar).
    case history
    /// A channel's Shorts in the vertical pager, opening on `startId`; `continuation` is the browse token of the next page.
    case shorts([YouTubeVideo], startId: String, continuation: String?)
}

/// A channel page: its header and which tabs it has.
struct YouTubeChannelPage: Hashable, Sendable {
    var channel: YouTubeChannel
    var bannerURL: URL?
    /// e.g. "555 videos".
    var videoCountText: String?
    /// Browse `params` of the tabs the page offers.
    var tabParams: [YouTubeChannelTab: String]
    /// Whether the account subscribes to the channel; `nil` for a guest.
    var isSubscribed: Bool? = nil
}

/// A playlist the video can be saved to ("Save to…"), and whether it is already in it.
struct YouTubePlaylistOption: Identifiable, Hashable, Sendable {
    let playlistId: String
    let title: String
    let isPrivate: Bool
    var containsVideo: Bool

    var id: String { self.playlistId }
}

/// The channel tabs Spool shows.
enum YouTubeChannelTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case videos, shorts, playlists

    var id: String { self.rawValue }

    /// The `params` YouTube uses for the tab (checked November 2026; Shorts December 2026), when the page does not say.
    var defaultParams: String {
        switch self {
        case .videos: "EgZ2aWRlb3PyBgQKAjoA"
        case .shorts: "EgZzaG9ydHPyBgUKA5oBAA%3D%3D"
        case .playlists: "EglwbGF5bGlzdHPyBgoKCEIGCgIQaCIA"
        }
    }

    /// The tab's chip title.
    var title: LocalizedStringKey {
        switch self {
        case .videos: "Videos"
        case .shorts: "Shorts"
        case .playlists: "Playlists"
        }
    }

    /// The chips a channel shows: Videos and Playlists always, Shorts only when the page has a Shorts tab.
    static func shown(for tabParams: [YouTubeChannelTab: String]) -> [YouTubeChannelTab] {
        self.allCases.filter { $0 != .shorts || tabParams[.shorts] != nil }
    }

    /// The chip a channel opens on: the first of Videos, Shorts and Playlists the page offers (Videos when it lists none).
    static func initial(for tabParams: [YouTubeChannelTab: String]) -> YouTubeChannelTab {
        self.allCases.first { tabParams[$0] != nil } ?? .videos
    }
}

/// A playlist page: its details and the first videos.
struct YouTubePlaylistPage: Hashable, Sendable {
    var playlist: YouTubePlaylist
    var ownerId: String?
    var viewCountText: String?
    var description: String?
    var videos: [YouTubeVideo]
    var continuation: String?
}

extension YouTubePlaylist {
    /// A mix (`RD…`) is an endless radio, not a page: it plays from its first video.
    var isMix: Bool { self.playlistId.hasPrefix("RD") }
}
