import Foundation

// From kaset: Services/API/Parsers/YouTube/YouTubeSearchParser.swift. Spool keeps the results in
// YouTube's order instead of one bucket per kind.

/// Parses YouTube `search` responses.
///
/// Results sit in `contents.twoColumnSearchResultsRenderer.primaryContents.sectionListRenderer`
/// as `itemSectionRenderer`s, followed by a `continuationItemRenderer`. Videos are
/// `videoRenderer`, channels `channelRenderer`, playlists a playlist `lockupViewModel`
/// (checked November 2026). Shorts shelves (`gridShelfViewModel`) are left out: Shorts get their
/// own player.
enum YouTubeSearchParser {
    static func parse(_ data: [String: Any]) -> YouTubeSearchResults {
        let sectionList = (((data["contents"] as? [String: Any])?["twoColumnSearchResultsRenderer"]
            as? [String: Any])?["primaryContents"] as? [String: Any])?["sectionListRenderer"] as? [String: Any]
        return self.results(from: sectionList?["contents"] as? [[String: Any]] ?? [])
    }

    /// A next page (`appendContinuationItemsAction`).
    static func parseContinuation(_ data: [String: Any]) -> YouTubeSearchResults {
        let actions = data["onResponseReceivedCommands"] as? [[String: Any]]
            ?? data["onResponseReceivedActions"] as? [[String: Any]]
            ?? []
        let sections = actions.flatMap { action in
            (action["appendContinuationItemsAction"] as? [String: Any])?["continuationItems"] as? [[String: Any]] ?? []
        }
        return self.results(from: sections)
    }

    private static func results(from sections: [[String: Any]]) -> YouTubeSearchResults {
        var results = YouTubeSearchResults.empty
        var seen = Set<String>()
        for section in sections {
            if let items = (section["itemSectionRenderer"] as? [String: Any])?["contents"] as? [[String: Any]] {
                for entry in items {
                    guard let item = self.item(from: entry), seen.insert(item.id).inserted else { continue }
                    results.items.append(item)
                }
            } else if results.continuation == nil, let item = section["continuationItemRenderer"] as? [String: Any] {
                results.continuation = YouTubeFeedParser.token(fromContinuationItem: item)
            }
        }
        return results
    }

    /// One result. Shorts lockups are skipped here (unlike feeds).
    private static func item(from entry: [String: Any]) -> YouTubeItem? {
        if entry["shortsLockupViewModel"] != nil || entry["gridShelfViewModel"] != nil { return nil }
        guard let item = YouTubeItemParser.item(from: entry) else { return nil }
        if case let .video(video) = item, video.isShort { return nil }
        return item
    }
}

/// Parses YouTube's search suggestions (`suggestqueries-clients6.youtube.com`, `client=youtube`).
///
/// The answer is JSONP: `window.google.ac.h(["query", [["suggestion", 0, [...]], ...], {...}])`.
enum YouTubeSearchSuggestionsParser {
    static func parse(_ text: String) -> [String] {
        guard let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), open < close,
              let data = String(text[text.index(after: open) ..< close]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              root.count > 1, let entries = root[1] as? [Any]
        else { return [] }
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let suggestion = (entry as? [Any])?.first as? String,
                  !suggestion.isEmpty, seen.insert(suggestion).inserted
            else { return nil }
            return suggestion
        }
    }
}
