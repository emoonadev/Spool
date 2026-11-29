import Foundation

/// What the watch screen shows around a video: its details and the videos YouTube suggests
/// next (`next` endpoint).
struct YouTubeWatchDetails: Hashable, Sendable {
    let videoId: String
    var title: String?
    /// Full view count, e.g. "449,727,503 views".
    var viewCountText: String?
    /// Short view count, e.g. "449M views".
    var shortViewCountText: String?
    /// Relative date, e.g. "21 years ago".
    var publishedText: String?
    var channel: YouTubeChannel?
    var description: String?
    /// Up Next, in YouTube's order.
    var related: [YouTubeVideo]
    /// Token for more related videos.
    var relatedContinuation: String?
}
