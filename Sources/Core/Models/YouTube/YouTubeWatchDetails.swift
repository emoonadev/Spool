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
    /// The account's rating; `nil` for a guest.
    var likeStatus: YouTubeLikeStatus?
    /// Whether the account subscribes to the channel; `nil` for a guest.
    var isSubscribed: Bool?
    /// Token for the comments; `nil` when they are turned off.
    var commentsContinuation: String?
}

/// The account's rating of a video (`likeStatusEntity.likeStatus`).
enum YouTubeLikeStatus: String, Hashable, Sendable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case indifferent = "INDIFFERENT"

    /// The endpoint that sets this rating.
    var endpoint: String {
        switch self {
        case .like: "like/like"
        case .dislike: "like/dislike"
        case .indifferent: "like/removelike"
        }
    }
}
