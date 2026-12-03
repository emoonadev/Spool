import Foundation

// From kaset: Models/YouTube/YouTubePlaylist.swift.

/// A regular YouTube playlist as it appears in search results and library lists.
struct YouTubePlaylist: Identifiable, Hashable, Sendable {
    let playlistId: String
    let title: String
    let channelName: String?
    /// The owner's channel; `nil` for a mix and for the account's own lists.
    let channelId: String?
    /// Display video count, e.g. "120 videos".
    let videoCountText: String?
    let thumbnailURL: URL?
    /// First video, for quick play.
    let firstVideoId: String?

    var id: String { self.playlistId }

    init(
        playlistId: String,
        title: String,
        channelName: String? = nil,
        channelId: String? = nil,
        videoCountText: String? = nil,
        thumbnailURL: URL? = nil,
        firstVideoId: String? = nil
    ) {
        self.playlistId = playlistId
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.videoCountText = videoCountText
        self.thumbnailURL = thumbnailURL
        self.firstVideoId = firstVideoId
    }
}

/// Anything a YouTube list can hold: feeds and search mix the three.
enum YouTubeItem: Identifiable, Hashable, Sendable {
    case video(YouTubeVideo)
    case channel(YouTubeChannel)
    case playlist(YouTubePlaylist)

    var id: String {
        switch self {
        case let .video(video): "video:\(video.videoId)"
        case let .channel(channel): "channel:\(channel.channelId)"
        case let .playlist(playlist): "playlist:\(playlist.playlistId)"
        }
    }
}
