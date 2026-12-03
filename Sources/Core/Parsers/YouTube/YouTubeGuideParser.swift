import Foundation

// From kaset: Services/API/Parsers/YouTube/GuideParser.swift (scoped to the subscriptions
// section). Spool also reads the new-content dot and the live badge.

/// Parses the `guide` endpoint: the side menu of youtube.com.
enum YouTubeGuideParser {
    /// The subscribed channels, in the guide's order (most recently active first).
    ///
    /// Only `guideSubscriptionsSectionRenderer` is read: the other sections also hold `UC…`
    /// entries for YouTube's own channels (Music, Sports, Live), which are not subscriptions.
    /// The first entries are direct items; the rest sit in a `guideCollapsibleEntryRenderer`'s
    /// `expandableItems` ("Show more").
    static func subscriptions(_ data: [String: Any]) -> [YouTubeSubscription] {
        guard let section = ResponseTreeSearch.firstDictionary(named: "guideSubscriptionsSectionRenderer", in: data),
              let items = section["items"] as? [[String: Any]]
        else { return [] }
        var entries: [[String: Any]] = []
        for item in items {
            if let entry = item["guideEntryRenderer"] as? [String: Any] {
                entries.append(entry)
            } else if let collapsible = item["guideCollapsibleEntryRenderer"] as? [String: Any] {
                let expandable = collapsible["expandableItems"] as? [[String: Any]] ?? []
                entries += expandable.compactMap { $0["guideEntryRenderer"] as? [String: Any] }
            }
        }
        var seen = Set<String>()
        return entries.compactMap(self.subscription(from:)).filter { seen.insert($0.id).inserted }
    }

    private static func subscription(from entry: [String: Any]) -> YouTubeSubscription? {
        let browse = (entry["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
        guard let channelId = browse?["browseId"] as? String, channelId.hasPrefix("UC"),
              let name = YouTubeItemParser.text(from: entry["formattedTitle"]), !name.isEmpty
        else { return nil }
        let handle = (browse?["canonicalBaseUrl"] as? String).flatMap { url in
            url.hasPrefix("/@") ? String(url.dropFirst()) : nil
        }
        let badges = entry["badges"] as? [String: Any]
        return YouTubeSubscription(
            channel: YouTubeChannel(
                channelId: channelId,
                name: name,
                handle: handle,
                thumbnailURL: self.avatarURL(YouTubeItemParser.thumbnailURL(fromThumbnail: entry["thumbnail"]))
            ),
            hasNewContent: entry["presentationStyle"] as? String == "GUIDE_ENTRY_PRESENTATION_STYLE_NEW_CONTENT",
            isLive: badges?["liveBroadcasting"] as? Bool == true
        )
    }

    /// The guide sends 88 px avatars: ask for twice that, for Retina.
    private static func avatarURL(_ url: URL?) -> URL? {
        guard let url else { return nil }
        let string = url.absoluteString.replacingOccurrences(of: "=s88-", with: "=s176-")
        return URL(string: string) ?? url
    }
}
