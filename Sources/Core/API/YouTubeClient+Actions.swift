import Foundation

// From kaset: Services/API/YouTubeClient.swift (rateVideo, setSubscribed, Watch Later edits).

/// Account actions. Each one changes the account on YouTube, so cached personal pages are
/// dropped afterwards.
extension YouTubeClient {
    func rate(videoId: String, _ status: YouTubeLikeStatus) async throws {
        _ = try await self.request(status.endpoint, body: ["target": ["videoId": videoId]])
        self.dropPersonalCache()
    }

    func setSubscribed(_ subscribed: Bool, channelId: String) async throws {
        let endpoint = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        _ = try await self.request(endpoint, body: ["channelIds": [channelId]])
        self.dropPersonalCache()
    }

    func addToWatchLater(videoId: String) async throws {
        try await self.add(videoId: videoId, toPlaylist: "WL")
    }

    func removeFromWatchLater(videoId: String) async throws {
        try await self.remove(videoId: videoId, fromPlaylist: "WL")
    }

    func add(videoId: String, toPlaylist playlistId: String) async throws {
        try await self.editPlaylist(playlistId, ["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"])
    }

    func remove(videoId: String, fromPlaylist playlistId: String) async throws {
        try await self.editPlaylist(playlistId, ["removedVideoId": videoId, "action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID"])
    }

    private func editPlaylist(_ playlistId: String, _ action: [String: Any]) async throws {
        _ = try await self.request("browse/edit_playlist", body: ["playlistId": playlistId, "actions": [action]])
        self.dropPersonalCache()
    }

    /// The account's playlists for "Save to…", each marked when it already holds the video.
    func playlistOptions(for videoId: String) async throws -> [YouTubePlaylistOption] {
        let data = try await self.request(
            "playlist/get_add_to_playlist", body: ["videoIds": [videoId], "excludeWatchLater": false]
        )
        return YouTubeAddToPlaylistParser.parse(data)
    }

    /// Creates a playlist holding the video; returns its id when YouTube's answer carries it.
    func createPlaylist(title: String, isPrivate: Bool, videoId: String) async throws -> String? {
        let data = try await self.request("playlist/create", body: [
            "title": title,
            "privacyStatus": isPrivate ? "PRIVATE" : "PUBLIC",
            "videoIds": [videoId],
        ])
        self.dropPersonalCache()
        return data["playlistId"] as? String
    }

    /// Takes a video out of the watch history (its "Remove from watch history" token).
    func removeFromHistory(token: String) async throws {
        _ = try await self.request("feedback", body: ["feedbackTokens": [token]])
        self.dropPersonalCache()
    }

    // MARK: - Comments

    /// Likes, dislikes, or clears either: the comment's own action token for that change.
    func performCommentAction(_ action: String) async throws {
        _ = try await self.request("comment/perform_comment_action", body: ["actions": [action]])
    }

    /// Posts a comment; returns it as YouTube shows it, when the answer carries it.
    func postComment(_ text: String, params: String) async throws -> YouTubeComment? {
        let data = try await self.request("comment/create_comment", body: ["commentText": text, "createCommentParams": params])
        return YouTubeCommentsParser.createdComment(in: data)
    }

    /// Replies to a comment; returns the reply when the answer carries it.
    func postReply(_ text: String, params: String) async throws -> YouTubeComment? {
        let data = try await self.request("comment/create_comment_reply", body: ["commentText": text, "createReplyParams": params])
        return YouTubeCommentsParser.createdComment(in: data)
    }

    /// Changes the text of the account's comment (or reply).
    func editComment(_ text: String, params: String, isReply: Bool) async throws {
        if isReply {
            _ = try await self.request("comment/update_comment_reply", body: ["replyText": text, "updateReplyParams": params])
        } else {
            _ = try await self.request("comment/update_comment", body: ["commentText": text, "updateCommentParams": params])
        }
    }
}
