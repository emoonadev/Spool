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
        try await self.editWatchLater(["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"])
    }

    func removeFromWatchLater(videoId: String) async throws {
        try await self.editWatchLater(["removedVideoId": videoId, "action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID"])
    }

    private func editWatchLater(_ action: [String: Any]) async throws {
        _ = try await self.request("browse/edit_playlist", body: ["playlistId": "WL", "actions": [action]])
        self.dropPersonalCache()
    }
}
