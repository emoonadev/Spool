import Foundation

// From kaset: Services/API/Parsers/YouTube/WatchNextParser.swift (primary and secondary info,
// owner, related rail). Chapters and comments come in later steps.

/// Parses `next` responses: `contents.twoColumnWatchNextResults` holds the video's details
/// (`results.results.contents`) and the related videos (`secondaryResults`).
enum YouTubeWatchParser {
    static func parse(_ data: [String: Any], videoId: String) -> YouTubeWatchDetails {
        let results = (data["contents"] as? [String: Any])?["twoColumnWatchNextResults"] as? [String: Any]
        var details = YouTubeWatchDetails(videoId: videoId, related: [])

        let primary = ((results?["results"] as? [String: Any])?["results"] as? [String: Any])?["contents"]
            as? [[String: Any]] ?? []
        for content in primary {
            if let info = content["videoPrimaryInfoRenderer"] as? [String: Any] {
                details.title = YouTubeItemParser.text(from: info["title"])
                details.publishedText = YouTubeItemParser.text(from: info["relativeDateText"])
                    ?? YouTubeItemParser.text(from: info["dateText"])
                let views = (info["viewCount"] as? [String: Any])?["videoViewCountRenderer"] as? [String: Any]
                details.viewCountText = YouTubeItemParser.text(from: views?["viewCount"])
                details.shortViewCountText = YouTubeItemParser.text(from: views?["shortViewCount"])
            }
            if let info = content["videoSecondaryInfoRenderer"] as? [String: Any] {
                if let text = (info["attributedDescription"] as? [String: Any])?["content"] as? String,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    details.description = text
                }
                if let owner = (info["owner"] as? [String: Any])?["videoOwnerRenderer"] as? [String: Any] {
                    details.channel = self.channel(fromOwner: owner)
                }
                // A guest gets a sign-in button instead: no state.
                if let button = ResponseTreeSearch.firstDictionary(named: "subscribeButtonRenderer", in: info) {
                    details.isSubscribed = button["subscribed"] as? Bool
                }
            }
        }

        // The like button's state: `likeStatusEntity` (in the button and in the framework
        // updates). Absent for a guest.
        if let entity = ResponseTreeSearch.firstDictionary(named: "likeStatusEntity", in: primary),
           let raw = entity["likeStatus"] as? String
        {
            details.likeStatus = YouTubeLikeStatus(rawValue: raw)
        }

        details.commentsContinuation = YouTubeCommentsParser.entryToken(in: primary)

        if let secondary = results?["secondaryResults"] {
            var related: [YouTubeVideo] = []
            var shorts: [YouTubeVideo] = []
            var continuation: String?
            YouTubeFeedParser.collect(in: secondary, videos: &related, shorts: &shorts, continuation: &continuation)
            details.related = YouTubeFeedParser.deduplicate(related).filter { $0.videoId != videoId }
            details.relatedContinuation = continuation
        }
        return details
    }

    /// More related videos (an `appendContinuationItemsAction`).
    static func parseRelatedContinuation(_ data: [String: Any]) -> (videos: [YouTubeVideo], continuation: String?) {
        let page = YouTubeFeedParser.parseContinuation(data)
        return (page.videos, page.continuation)
    }

    /// The channel from `videoOwnerRenderer`: name and id from its title link (or its own
    /// endpoint), handle from the canonical URL.
    private static func channel(fromOwner owner: [String: Any]) -> YouTubeChannel? {
        let titleRun = ((owner["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.first
        let endpoint = ((owner["navigationEndpoint"] as? [String: Any])?["browseEndpoint"]
            ?? (titleRun?["navigationEndpoint"] as? [String: Any])?["browseEndpoint"]) as? [String: Any]
        guard let name = YouTubeItemParser.text(from: owner["title"]),
              let channelId = endpoint?["browseId"] as? String
        else { return nil }
        let handle = (endpoint?["canonicalBaseUrl"] as? String)?
            .split(separator: "/").last.map(String.init)
            .flatMap { $0.hasPrefix("@") ? $0 : nil }
        return YouTubeChannel(
            channelId: channelId,
            name: name,
            handle: handle,
            subscriberCountText: YouTubeItemParser.text(from: owner["subscriberCountText"]),
            thumbnailURL: YouTubeItemParser.thumbnailURL(fromThumbnail: owner["thumbnail"])
        )
    }
}
