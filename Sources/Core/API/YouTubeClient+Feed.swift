import Foundation

extension YouTubeClient {
    /// The home feed and its topic chips. A guest (or a new account) gets an empty feed: YouTube
    /// only shows a "Try searching to get started" nudge.
    func home(forceRefresh: Bool = false) async throws -> (feed: YouTubeFeed, chips: [YouTubeHomeChip]) {
        let data = try await self.request(
            "browse", body: ["browseId": "FEwhat_to_watch"], ttl: APICache.TTL.home, bypassCache: forceRefresh
        )
        return (YouTubeFeedParser.parse(data), YouTubeFeedParser.parseChips(data))
    }

    /// A public destination feed (News, Sports, …): titled shelves, works as a guest.
    func destination(_ destination: YouTubeDestination, forceRefresh: Bool = false) async throws -> YouTubeFeed {
        let data = try await self.request(
            "browse", body: ["browseId": destination.browseId], ttl: APICache.TTL.home, bypassCache: forceRefresh
        )
        return YouTubeFeedParser.parse(data)
    }

    /// The next page of a feed, or the feed of a topic chip (its token reloads the grid).
    func feedContinuation(_ token: String) async throws -> YouTubeFeed {
        let data = try await self.request("browse", body: ["continuation": token], ttl: APICache.TTL.home)
        return YouTubeFeedParser.parseContinuation(data)
    }
}
