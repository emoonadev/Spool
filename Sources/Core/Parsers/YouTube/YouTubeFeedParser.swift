import Foundation

// From kaset: Services/API/Parsers/YouTube/YouTubeFeedParser.swift (grid path, chips,
// continuations, recursive collection). Spool keeps the response order as sections instead of
// a flat list plus shelves.

/// Parses YouTube browse feeds: Home (`FEwhat_to_watch`), destinations and continuations.
///
/// A feed is a `twoColumnBrowseResultsRenderer` → `richGridRenderer` whose contents mix loose
/// `richItemRenderer`s, `richSectionRenderer` shelves and a trailing `continuationItemRenderer`.
/// Items are read with `YouTubeItemParser`, so both renderer generations work.
enum YouTubeFeedParser {
    /// A full browse response.
    static func parse(_ data: [String: Any]) -> YouTubeFeed {
        guard let contents = self.richGrid(data)?["contents"] as? [[String: Any]] else {
            // Unknown container: collect whatever videos the response holds.
            return self.collectedFeed(in: data, idPrefix: "feed")
        }
        return self.feed(from: contents, idPrefix: "feed")
    }

    /// A continuation response: appended items (next page) or reloaded items (a chip).
    static func parseContinuation(_ data: [String: Any]) -> YouTubeFeed {
        let actions = data["onResponseReceivedActions"] as? [[String: Any]]
            ?? data["onResponseReceivedCommands"] as? [[String: Any]]
            ?? []
        var items: [[String: Any]] = []
        for action in actions {
            let container = action["appendContinuationItemsAction"] as? [String: Any]
                ?? action["reloadContinuationItemsCommand"] as? [String: Any]
            items += container?["continuationItems"] as? [[String: Any]] ?? []
        }
        guard !items.isEmpty else { return self.collectedFeed(in: data, idPrefix: "more") }
        return self.feed(from: items, idPrefix: "more")
    }

    /// Topic chips of the signed-in home. The preselected "All" chip has no token and is
    /// skipped. Path: `richGridRenderer.header.feedFilterChipBarRenderer.contents[]`.
    static func parseChips(_ data: [String: Any]) -> [YouTubeHomeChip] {
        let header = self.richGrid(data)?["header"] as? [String: Any]
        let bar = header?["feedFilterChipBarRenderer"] as? [String: Any]
        let entries = bar?["contents"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let chip = entry["chipCloudChipRenderer"] as? [String: Any],
                  chip["isSelected"] as? Bool != true,
                  let title = YouTubeItemParser.text(from: chip["text"]),
                  let token = ((chip["navigationEndpoint"] as? [String: Any])?["continuationCommand"]
                      as? [String: Any])?["token"] as? String,
                  !token.isEmpty,
                  seen.insert(title).inserted
            else { return nil }
            return YouTubeHomeChip(title: title, continuation: token)
        }
    }

    // MARK: - Sections

    private static func feed(from contents: [[String: Any]], idPrefix: String) -> YouTubeFeed {
        var sections: [YouTubeFeedSection] = []
        var loose: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var continuation: String?

        func flushLoose() {
            guard !loose.isEmpty else { return }
            sections.append(YouTubeFeedSection(id: "\(idPrefix)-grid-\(sections.count)", title: nil, videos: loose))
            loose = []
        }

        for entry in contents {
            if let token = self.continuationToken(in: entry) {
                continuation = continuation ?? token
            } else if let shelf = ((entry["richSectionRenderer"] as? [String: Any])?["content"]
                as? [String: Any])?["richShelfRenderer"] as? [String: Any]
            {
                var videos: [YouTubeVideo] = []
                var ignored: String?
                self.collect(in: shelf["contents"] as Any, videos: &videos, shorts: &shorts, continuation: &ignored)
                videos = self.deduplicate(videos)
                guard !videos.isEmpty else { continue }
                flushLoose()
                let title = YouTubeItemParser.text(from: shelf["title"])
                sections.append(YouTubeFeedSection(id: "\(idPrefix)-shelf-\(sections.count)", title: title, videos: videos))
            } else {
                var ignored: String?
                self.collect(in: entry, videos: &loose, shorts: &shorts, continuation: &ignored)
            }
        }
        flushLoose()
        return YouTubeFeed(sections: self.deduplicated(sections), shorts: self.deduplicate(shorts), continuation: continuation)
    }

    private static func collectedFeed(in data: [String: Any], idPrefix: String) -> YouTubeFeed {
        var videos: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var continuation: String?
        self.collect(in: data, videos: &videos, shorts: &shorts, continuation: &continuation)
        let deduped = self.deduplicate(videos)
        return YouTubeFeed(
            sections: deduped.isEmpty ? [] : [YouTubeFeedSection(id: "\(idPrefix)-grid-0", title: nil, videos: deduped)],
            shorts: self.deduplicate(shorts),
            continuation: continuation
        )
    }

    /// `contents.twoColumnBrowseResultsRenderer.tabs[].tabRenderer.content.richGridRenderer`.
    private static func richGrid(_ data: [String: Any]) -> [String: Any]? {
        let tabs = ((data["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"]
            as? [String: Any])?["tabs"] as? [[String: Any]] ?? []
        for tab in tabs {
            let content = (tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any]
            if let grid = content?["richGridRenderer"] as? [String: Any] { return grid }
        }
        return nil
    }

    // MARK: - Collection

    /// Recursively collects videos (Shorts apart) and the first continuation token. Recursion
    /// stops at recognized items, so renderers nested inside an item are not counted twice.
    static func collect(
        in value: Any,
        videos: inout [YouTubeVideo],
        shorts: inout [YouTubeVideo],
        continuation: inout String?
    ) {
        if let dict = value as? [String: Any] {
            if let lockup = dict["shortsLockupViewModel"] as? [String: Any] {
                if let short = YouTubeItemParser.short(fromShortsLockup: lockup) { shorts.append(short) }
                return
            }
            if let video = YouTubeItemParser.video(fromAnyItem: dict) {
                if video.isShort { shorts.append(video) } else { videos.append(video) }
                return
            }
            if let token = self.continuationToken(in: dict) {
                continuation = continuation ?? token
                return
            }
            for (key, nested) in dict where key != "engagementPanels" && key != "playerOverlays" {
                self.collect(in: nested, videos: &videos, shorts: &shorts, continuation: &continuation)
            }
        } else if let array = value as? [Any] {
            for element in array {
                self.collect(in: element, videos: &videos, shorts: &shorts, continuation: &continuation)
            }
        }
    }

    /// The next-page token of a continuation item: `continuationItemRenderer`, or the newer
    /// `continuationItemViewModel` (playlist pages, November 2026). `nil` for anything else.
    static func continuationToken(in dict: [String: Any]) -> String? {
        if let item = dict["continuationItemRenderer"] as? [String: Any] {
            return self.token(fromContinuationItem: item)
        }
        if let item = dict["continuationItemViewModel"] as? [String: Any] {
            let command = (item["continuationCommand"] as? [String: Any])?["innertubeCommand"] as? [String: Any]
            return (command?["continuationCommand"] as? [String: Any])?["token"] as? String
        }
        return nil
    }

    static func token(fromContinuationItem item: [String: Any]) -> String? {
        ((item["continuationEndpoint"] as? [String: Any])?["continuationCommand"] as? [String: Any])?["token"]
            as? String
    }

    static func deduplicate(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.videoId).inserted }
    }

    /// A video shown in an earlier section is dropped from later ones.
    private static func deduplicated(_ sections: [YouTubeFeedSection]) -> [YouTubeFeedSection] {
        var seen = Set<String>()
        return sections.compactMap { section in
            var section = section
            section.videos = section.videos.filter { seen.insert($0.videoId).inserted }
            return section.videos.isEmpty ? nil : section
        }
    }
}
