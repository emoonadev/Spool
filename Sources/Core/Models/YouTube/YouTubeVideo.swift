import Foundation

// From kaset: Models/YouTube/YouTubeVideo.swift.

/// A regular YouTube video as it appears in feeds, search results and related lists.
///
/// Distinct from `Song`: a video belongs to a channel, not an album or artist, and carries
/// display-ready strings (view count, relative date) rather than structured values.
struct YouTubeVideo: Identifiable, Hashable, Sendable {
    let videoId: String
    let title: String
    let channelName: String?
    let channelId: String?
    /// Display duration, e.g. "28:01". `nil` for live streams.
    let lengthText: String?
    /// Display view count, e.g. "29K views" (or "29K" in the newer lockups).
    let viewCountText: String?
    /// Relative publish date, e.g. "1 year ago".
    let publishedText: String?
    let thumbnailURL: URL?
    let isLive: Bool
    /// A YouTube Short (vertical, played in the Shorts pager).
    let isShort: Bool
    /// Share of the video the signed-in user has watched (1–100), `nil` when unwatched.
    let watchedPercent: Int?

    var id: String { self.videoId }

    init(
        videoId: String,
        title: String,
        channelName: String? = nil,
        channelId: String? = nil,
        lengthText: String? = nil,
        viewCountText: String? = nil,
        publishedText: String? = nil,
        thumbnailURL: URL? = nil,
        isLive: Bool = false,
        isShort: Bool = false,
        watchedPercent: Int? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.lengthText = lengthText
        self.viewCountText = viewCountText
        self.publishedText = publishedText
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.isShort = isShort
        self.watchedPercent = watchedPercent
    }
}
