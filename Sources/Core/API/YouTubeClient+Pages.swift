import Foundation

extension YouTubeClient {
    /// A channel's header and the first page of one of its tabs (Videos by default).
    func channel(id: String, tab: YouTubeChannelTab = .videos, params: String? = nil) async throws
        -> (page: YouTubeChannelPage?, data: [String: Any])
    {
        let data = try await self.request(
            "browse", body: ["browseId": id, "params": params ?? tab.defaultParams], ttl: APICache.TTL.artist
        )
        return (YouTubeChannelParser.parse(data, channelId: id), data)
    }

    func channelVideos(id: String, params: String? = nil) async throws -> (page: YouTubeChannelPage?, videos: YouTubeFeed) {
        let result = try await self.channel(id: id, tab: .videos, params: params)
        return (result.page, YouTubeFeedParser.parse(result.data))
    }

    func channelPlaylists(id: String, params: String? = nil) async throws -> (playlists: [YouTubePlaylist], continuation: String?) {
        let result = try await self.channel(id: id, tab: .playlists, params: params)
        return YouTubeChannelParser.playlists(result.data)
    }

    func channelPlaylistsContinuation(_ token: String) async throws -> (playlists: [YouTubePlaylist], continuation: String?) {
        let data = try await self.request("browse", body: ["continuation": token], ttl: APICache.TTL.artist)
        return YouTubeChannelParser.playlists(data)
    }

    /// The first page of a channel's Shorts tab, and the token of the next one.
    func channelShorts(id: String, params: String? = nil) async throws -> (shorts: [YouTubeVideo], continuation: String?) {
        let result = try await self.channel(id: id, tab: .shorts, params: params)
        let feed = YouTubeFeedParser.parse(result.data)
        return (feed.shorts, feed.continuation)
    }

    /// More of a channel's Shorts (a browse continuation).
    func channelShortsContinuation(_ token: String) async throws -> (shorts: [YouTubeVideo], continuation: String?) {
        let page = try await self.feedContinuation(token)
        return (page.shorts, page.continuation)
    }

    func playlist(id: String) async throws -> YouTubePlaylistPage {
        let browseId = id.hasPrefix("VL") ? id : "VL\(id)"
        let data = try await self.request("browse", body: ["browseId": browseId], ttl: APICache.TTL.playlist)
        return YouTubePlaylistParser.parse(data, playlistId: id.hasPrefix("VL") ? String(id.dropFirst(2)) : id)
    }

    /// The channel id of an `@handle` link (`navigation/resolve_url`).
    func channelId(forHandle handle: String) async throws -> String? {
        let data = try await self.request(
            "navigation/resolve_url", body: ["url": "https://www.youtube.com/\(handle)"], ttl: APICache.TTL.artist
        )
        let browse = (data["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
        return (browse?["browseId"] as? String).flatMap { $0.hasPrefix("UC") ? $0 : nil }
    }
}
