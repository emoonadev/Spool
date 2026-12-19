import Foundation

// From kaset: ChannelPageParser.swift and YouTubePlaylistPageParser.swift. Spool reads the newer
// `pageHeaderViewModel` header (banner, handle, counts) and the channel's tabs.

/// Parses channel pages (`browse` with a `UC…` id, optionally a tab's `params`).
///
/// The header is `header.pageHeaderRenderer.content.pageHeaderViewModel`: banner image, then
/// metadata rows ("@handle", "21.5M subscribers • 555 videos"). Stable fields (name, id,
/// description, avatar) come from `metadata.channelMetadataRenderer`. The selected tab's videos
/// are a `richGridRenderer`, read by `YouTubeFeedParser`.
enum YouTubeChannelParser {
    static func parse(_ data: [String: Any], channelId fallback: String) -> YouTubeChannelPage? {
        let metadata = (data["metadata"] as? [String: Any])?["channelMetadataRenderer"] as? [String: Any]
        let header = (((data["header"] as? [String: Any])?["pageHeaderRenderer"] as? [String: Any])?["content"]
            as? [String: Any])?["pageHeaderViewModel"] as? [String: Any]
        let headerTitle = ((((header?["title"] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"]
            as? [String: Any])?["content"]) as? String
        guard let name = metadata?["title"] as? String ?? headerTitle else { return nil }

        let parts = self.metadataTexts(of: header)
        let handle = parts.first { $0.hasPrefix("@") }
            ?? (metadata?["vanityChannelUrl"] as? String)?.split(separator: "/").last.map(String.init)
                .flatMap { $0.hasPrefix("@") ? $0 : nil }
        let subscribers = parts.first { $0.localizedCaseInsensitiveContains("subscriber") }
        let videos = parts.first { $0.localizedCaseInsensitiveContains("video") }

        let channel = YouTubeChannel(
            channelId: metadata?["externalId"] as? String ?? fallback,
            name: name,
            handle: handle,
            subscriberCountText: subscribers,
            descriptionSnippet: (metadata?["description"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            thumbnailURL: YouTubeItemParser.thumbnailURL(fromThumbnail: metadata?["avatar"])
        )
        let banner = (((header?["banner"] as? [String: Any])?["imageBannerViewModel"] as? [String: Any])?["image"]
            as? [String: Any])?["sources"] as? [[String: Any]]
        // The header's subscribe button (`subscribeButtonViewModel`) names the entity holding the
        // state. Its own `subscribeState` only goes with the label it shows: "Subscribe" reads
        // `false` even when subscribed. A guest gets a sign-in button instead.
        let subscribe = ResponseTreeSearch.firstDictionary(named: "subscribeButtonViewModel", in: data["header"] ?? [:])
        let state = self.subscriptionState(key: subscribe?["stateEntityStoreKey"] as? String, in: data)
            ?? ((subscribe?["subscribeButtonContent"] as? [String: Any])?["subscribeState"] as? [String: Any])?["subscribed"]
            as? Bool
        return YouTubeChannelPage(
            channel: channel,
            bannerURL: banner.flatMap(YouTubeItemParser.bestSourceURL),
            videoCountText: videos,
            tabParams: self.tabParams(of: data),
            isSubscribed: state
        )
    }

    /// Playlists of the Playlists tab (playlist lockups anywhere in the tab).
    static func playlists(_ data: [String: Any]) -> (playlists: [YouTubePlaylist], continuation: String?) {
        var playlists: [YouTubePlaylist] = []
        var continuation: String?
        self.collectPlaylists(in: data["contents"] ?? data["onResponseReceivedActions"] ?? [:], into: &playlists, continuation: &continuation)
        var seen = Set<String>()
        return (playlists.filter { seen.insert($0.playlistId).inserted }, continuation)
    }

    /// `subscribed` of the `subscriptionStateEntity` with this key, in the framework updates.
    private static func subscriptionState(key: String?, in data: [String: Any]) -> Bool? {
        let batch = (data["frameworkUpdates"] as? [String: Any])?["entityBatchUpdate"] as? [String: Any]
        guard let key, let mutations = batch?["mutations"] as? [[String: Any]] else { return nil }
        return mutations.lazy
            .compactMap { ($0["payload"] as? [String: Any])?["subscriptionStateEntity"] as? [String: Any] }
            .first { $0["key"] as? String == key }?["subscribed"] as? Bool
    }

    /// Texts of the header's metadata rows, in order.
    private static func metadataTexts(of header: [String: Any]?) -> [String] {
        let rows = ((header?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"]
            as? [[String: Any]] ?? []
        return rows.flatMap { row in
            (row["metadataParts"] as? [[String: Any]] ?? []).compactMap { part in
                (part["text"] as? [String: Any])?["content"] as? String
            }
        }
    }

    /// Tab `params`, recognized by what they encode ("videos", "shorts", "playlists"), since the titles
    /// are localized.
    private static func tabParams(of data: [String: Any]) -> [YouTubeChannelTab: String] {
        let tabs = ((data["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"] as? [String: Any])?["tabs"]
            as? [[String: Any]] ?? []
        var result: [YouTubeChannelTab: String] = [:]
        for tab in tabs {
            guard let renderer = tab["tabRenderer"] as? [String: Any],
                  let params = ((renderer["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["params"] as? String
            else { continue }
            let decoded = self.decoded(params)
            if decoded.contains("videos") { result[.videos] = params }
            if decoded.contains("shorts") { result[.shorts] = params }
            if decoded.contains("playlists") { result[.playlists] = params }
        }
        return result
    }

    private static func decoded(_ params: String) -> String {
        var base64 = (params.removingPercentEncoding ?? params)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func collectPlaylists(in value: Any, into playlists: inout [YouTubePlaylist], continuation: inout String?) {
        if let dict = value as? [String: Any] {
            if let lockup = dict["lockupViewModel"] as? [String: Any] {
                if let playlist = YouTubeItemParser.playlist(fromLockup: lockup) { playlists.append(playlist) }
                return
            }
            if let token = YouTubeFeedParser.continuationToken(in: dict) {
                continuation = continuation ?? token
                return
            }
            for nested in dict.values { self.collectPlaylists(in: nested, into: &playlists, continuation: &continuation) }
        } else if let array = value as? [Any] {
            for element in array { self.collectPlaylists(in: element, into: &playlists, continuation: &continuation) }
        }
    }
}

/// Parses playlist pages (`browse` with `VL` + the playlist id).
///
/// Videos are `lockupViewModel`s; the next page is a `continuationItemViewModel` (checked
/// November 2026; older pages used `playlistVideoRenderer` and `continuationItemRenderer`, also
/// read). The header's metadata rows hold the owner ("by Veritasium", linked to the channel) and
/// the counts ("Playlist", "5 videos", "75,135 views").
enum YouTubePlaylistParser {
    static func parse(_ data: [String: Any], playlistId: String) -> YouTubePlaylistPage {
        var videos: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var continuation: String?
        YouTubeFeedParser.collect(in: data["contents"] ?? [:], videos: &videos, shorts: &shorts, continuation: &continuation)
        videos = YouTubeFeedParser.deduplicate(videos + shorts)

        let header = (((data["header"] as? [String: Any])?["pageHeaderRenderer"] as? [String: Any])?["content"]
            as? [String: Any])?["pageHeaderViewModel"] as? [String: Any]
        let microformat = (data["microformat"] as? [String: Any])?["microformatDataRenderer"] as? [String: Any]
        let headerTitle = ((((header?["title"] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"]
            as? [String: Any])?["content"]) as? String

        let rows = ((header?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"]
            as? [[String: Any]] ?? []
        var owner: (name: String, id: String?)?
        var texts: [String] = []
        for row in rows {
            for part in row["metadataParts"] as? [[String: Any]] ?? [] {
                let text = ((part["avatarStack"] as? [String: Any])?["avatarStackViewModel"] as? [String: Any])?["text"]
                    as? [String: Any] ?? part["text"] as? [String: Any]
                guard let content = text?["content"] as? String else { continue }
                let channelId = ResponseTreeSearch.firstDictionary(named: "browseEndpoint", in: text ?? [:])?["browseId"] as? String
                if owner == nil, channelId?.hasPrefix("UC") == true {
                    owner = (Self.ownerName(content), channelId)
                } else {
                    texts.append(content)
                }
            }
        }
        let hero = (((header?["heroImage"] as? [String: Any])?["contentPreviewImageViewModel"] as? [String: Any])?["image"]
            as? [String: Any])?["sources"] as? [[String: Any]]
        let description = ((((header?["description"] as? [String: Any])?["descriptionPreviewViewModel"] as? [String: Any])?["description"]
            as? [String: Any])?["content"] as? String) ?? (microformat?["description"] as? String)

        let playlist = YouTubePlaylist(
            playlistId: playlistId,
            title: microformat?["title"] as? String ?? headerTitle ?? "",
            channelName: owner?.name,
            videoCountText: texts.first { $0.localizedCaseInsensitiveContains("video") },
            thumbnailURL: hero.flatMap(YouTubeItemParser.bestSourceURL) ?? videos.first?.thumbnailURL,
            firstVideoId: videos.first?.videoId
        )
        return YouTubePlaylistPage(
            playlist: playlist,
            ownerId: owner?.id,
            viewCountText: texts.first { $0.localizedCaseInsensitiveContains("view") },
            description: description.flatMap { $0.isEmpty ? nil : $0 },
            videos: videos,
            continuation: continuation
        )
    }

    /// "by Veritasium" → "Veritasium" (English); other languages keep their wording.
    private static func ownerName(_ text: String) -> String {
        text.hasPrefix("by ") ? String(text.dropFirst(3)) : text
    }
}

/// Parses `playlist/get_add_to_playlist`: the account's playlists for "Save to…", Watch Later
/// included, each marked when it already holds the video.
enum YouTubeAddToPlaylistParser {
    static func parse(_ data: [String: Any]) -> [YouTubePlaylistOption] {
        let renderer = ResponseTreeSearch.firstDictionary(named: "addToPlaylistRenderer", in: data)
        let entries = renderer?["playlists"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let option = entry["playlistAddToOptionRenderer"] as? [String: Any],
                  let id = option["playlistId"] as? String,
                  let title = YouTubeItemParser.text(from: option["title"])
            else { return nil }
            return YouTubePlaylistOption(
                playlistId: id,
                title: title,
                isPrivate: option["privacy"] as? String == "PRIVATE",
                containsVideo: option["containsSelectedVideos"] as? String == "ALL"
            )
        }
    }
}
