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

    /// The subscriptions feed: newest uploads of the subscribed channels. Signed in only.
    func subscriptions(forceRefresh: Bool = false) async throws -> YouTubeFeed {
        let data = try await self.request(
            "browse", body: ["browseId": "FEsubscriptions"], ttl: APICache.TTL.home, bypassCache: forceRefresh
        )
        return YouTubeFeedParser.parse(data)
    }

    /// The subscribed channels, from the guide (the side menu of youtube.com). Signed in only.
    func subscribedChannels(forceRefresh: Bool = false) async throws -> [YouTubeSubscription] {
        let data = try await self.request(
            "guide", body: [:], ttl: APICache.TTL.library, bypassCache: forceRefresh, authPolicy: .required
        )
        return YouTubeGuideParser.subscriptions(data)
    }

    /// The watch history, one section per day, newest first. Signed in only.
    func history(forceRefresh: Bool = false) async throws -> YouTubeFeed {
        let data = try await self.request(
            "browse", body: ["browseId": "FEhistory"], ttl: APICache.TTL.search, bypassCache: forceRefresh
        )
        return YouTubeHistoryParser.parse(data)
    }

    /// Older days of the history.
    func historyContinuation(_ token: String) async throws -> YouTubeFeed {
        let data = try await self.request("browse", body: ["continuation": token], authPolicy: .required)
        return YouTubeHistoryParser.parseContinuation(data)
    }

    /// The account's playlists, Liked videos and Watch Later included. Signed in only.
    func libraryPlaylists(forceRefresh: Bool = false) async throws -> [YouTubePlaylist] {
        let data = try await self.request(
            "browse", body: ["browseId": "FEplaylist_aggregation"], ttl: APICache.TTL.library, bypassCache: forceRefresh
        )
        return YouTubeChannelParser.playlists(data).playlists
    }

    /// Shorts to swipe through: the ones in the home feed (signed in), the Gaming destination's
    /// (the only destination that has any), then a "#shorts" search, whose next pages keep the
    /// pager going. Each source is optional: whatever answers is used.
    func shorts(forceRefresh: Bool = false) async throws -> (shorts: [YouTubeVideo], continuation: String?) {
        async let home = self.shortsIn(browseId: "FEwhat_to_watch", forceRefresh: forceRefresh)
        async let gaming = self.shortsIn(browseId: "FEgaming_destination", forceRefresh: forceRefresh)
        let search = try await self.request(
            "search", body: ["query": "#shorts"], ttl: APICache.TTL.home, bypassCache: forceRefresh
        )
        let searched = YouTubeFeedParser.parse(search)
        let all = await home + gaming + searched.shorts
        return (YouTubeFeedParser.deduplicate(all), searched.continuation)
    }

    /// The Shorts of a browse page, or none when it fails.
    private func shortsIn(browseId: String, forceRefresh: Bool) async -> [YouTubeVideo] {
        guard let data = try? await self.request(
            "browse", body: ["browseId": browseId], ttl: APICache.TTL.home, bypassCache: forceRefresh
        ) else { return [] }
        return YouTubeFeedParser.parse(data).shorts
    }

    /// More Shorts: the next page of the "#shorts" search.
    func shortsContinuation(_ token: String) async throws -> (shorts: [YouTubeVideo], continuation: String?) {
        let data = try await self.request("search", body: ["continuation": token])
        let page = YouTubeFeedParser.parseContinuation(data)
        return (page.shorts, page.continuation)
    }
}
