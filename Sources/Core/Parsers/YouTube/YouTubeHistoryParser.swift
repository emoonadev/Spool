import Foundation

/// Parses the watch history (`FEhistory`) into one section per day, newest first.
///
/// The page is a `sectionListRenderer` of `itemSectionRenderer`s, each with an
/// `itemSectionHeaderRenderer` title ("Today", "Monday", …) and its videos; a trailing
/// `continuationItemRenderer` loads older days. Shorts (a `reelShelfRenderer` inside a day) are
/// kept apart, like in the other feeds.
enum YouTubeHistoryParser {
    /// The first page.
    static func parse(_ data: [String: Any]) -> YouTubeFeed {
        let tabs = ((data["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"] as? [String: Any])?["tabs"]
            as? [[String: Any]] ?? []
        for tab in tabs {
            let content = (tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any]
            if let list = content?["sectionListRenderer"] as? [String: Any] {
                return self.feed(from: list["contents"] as? [[String: Any]] ?? [], idPrefix: "history")
            }
        }
        return .empty
    }

    /// An older page (`appendContinuationItemsAction`).
    static func parseContinuation(_ data: [String: Any]) -> YouTubeFeed {
        let actions = data["onResponseReceivedActions"] as? [[String: Any]] ?? []
        let items = actions.flatMap { action in
            ((action["appendContinuationItemsAction"] as? [String: Any])?["continuationItems"] as? [[String: Any]]) ?? []
        }
        return self.feed(from: items, idPrefix: "history-more-\(items.count)")
    }

    private static func feed(from entries: [[String: Any]], idPrefix: String) -> YouTubeFeed {
        var sections: [YouTubeFeedSection] = []
        var shorts: [YouTubeVideo] = []
        var continuation: String?
        var removalTokens: [String: String] = [:]
        for entry in entries {
            if let token = YouTubeFeedParser.continuationToken(in: entry) {
                continuation = continuation ?? token
                continue
            }
            guard let section = entry["itemSectionRenderer"] as? [String: Any] else { continue }
            let header = (section["header"] as? [String: Any])?["itemSectionHeaderRenderer"] as? [String: Any]
            let title = YouTubeItemParser.text(from: header?["title"])
            var videos: [YouTubeVideo] = []
            var ignored: String?
            YouTubeFeedParser.collect(in: section["contents"] as Any, videos: &videos, shorts: &shorts, continuation: &ignored)
            guard !videos.isEmpty else { continue }
            sections.append(YouTubeFeedSection(id: "\(idPrefix)-\(sections.count)", title: title, videos: videos))
            // Each item's menu holds a "Remove from watch history" `feedbackEndpoint`, whose
            // `contentId` is the video.
            for feedback in ResponseTreeSearch.dictionaries(named: "feedbackEndpoint", in: section["contents"] as Any) {
                guard let videoId = feedback["contentId"] as? String,
                      let token = feedback["feedbackToken"] as? String,
                      removalTokens[videoId] == nil
                else { continue }
                removalTokens[videoId] = token
            }
        }
        var feed = YouTubeFeed(sections: sections, shorts: shorts, continuation: continuation)
        feed.removalTokens = removalTokens
        return feed
    }
}
