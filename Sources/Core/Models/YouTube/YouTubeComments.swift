import Foundation

// From kaset: Models/YouTube/YouTubeFeed.swift (YouTubeComment, YouTubeCommentsPage, the
// comment action tokens). Spool adds the account's rating of each comment and replies.

/// A comment, or a reply in a thread.
struct YouTubeComment: Identifiable, Hashable, Sendable {
    let id: String
    let author: String
    let authorAvatarURL: URL?
    let authorChannelId: String?
    var text: String
    /// Relative date, e.g. "7 years ago".
    let publishedText: String?
    /// Short like count while not liked by the account, e.g. "128K"; `nil` when nobody liked it.
    var likeCountText: String?
    /// The same count once liked by the account (YouTube sends both).
    var likedCountText: String? = nil
    /// The account's rating; `nil` for a guest.
    var rating: YouTubeCommentRating? = nil
    /// `performCommentActionEndpoint.action` tokens of the comment's toolbar.
    var likeAction: String? = nil
    var unlikeAction: String? = nil
    var dislikeAction: String? = nil
    var undislikeAction: String? = nil
    /// Params to reply to this comment (signed in).
    var replyParams: String? = nil
    /// The account wrote it: it can be edited and deleted.
    var isOwn = false
    /// A reply in a thread (edited through the reply endpoint).
    var isReply = false
    /// From the comment's own menu: params to edit it, the action token to delete it.
    var editParams: String? = nil
    var deleteAction: String? = nil
    /// Short reply count, e.g. "705"; `nil` for a reply or a comment without replies.
    let replyCountText: String?
    /// The video's creator wrote it.
    let isCreator: Bool
    /// Token for the thread's replies.
    let repliesContinuation: String?

    /// The text was changed here (shown with "(edited)").
    var isEdited = false

    /// The like count to show for the current rating.
    var displayedLikeCount: String? {
        self.rating == .like ? (self.likedCountText ?? self.likeCountText) : self.likeCountText
    }
}

/// The account's rating of a comment (`engagementToolbarStateEntityPayload.likeState`).
enum YouTubeCommentRating: String, Hashable, Sendable {
    case like = "TOOLBAR_LIKE_STATE_LIKED"
    case dislike = "TOOLBAR_LIKE_STATE_DISLIKED"
    case indifferent = "TOOLBAR_LIKE_STATE_INDIFFERENT"
}

/// A page of comments (or of a thread's replies).
struct YouTubeCommentsPage: Sendable {
    var comments: [YouTubeComment]
    /// Token for the next page, `nil` at the end.
    var continuation: String?
    /// "2,462,960 Comments", from the first page's header.
    var countText: String?
    /// "Top" and "Newest", from the first page's header.
    var sorts: [YouTubeCommentSort]
    /// Params to post a comment (signed in, comments open), from the first page's header.
    var createCommentParams: String?
    /// The account's avatar, shown by the comment box.
    var accountAvatarURL: URL?

    static let empty = YouTubeCommentsPage(comments: [], continuation: nil, countText: nil, sorts: [])
}

/// A sort order of the comments; its token reloads the list.
struct YouTubeCommentSort: Identifiable, Hashable, Sendable {
    let title: String
    let continuation: String
    let isSelected: Bool

    var id: String { self.title }
}
