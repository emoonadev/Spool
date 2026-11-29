import Foundation
import Testing
@testable import KasetiOS

/// Fixture items follow live responses (search, channel search and watch next, checked
/// 2026-11) with placeholder ids, titles and names.
@Suite(.tags(.parser))
struct YouTubeItemParserTests {
    @Test("Legacy videoRenderer reads channel, length, counts and thumbnail")
    func videoRenderer() throws {
        let video = try #require(YouTubeItemParser.video(fromAnyItem: Self.item("video")))
        #expect(video.videoId == "vidSample00")
        #expect(video.title == "Sample video title")
        #expect(video.channelName == "Sample Channel")
        #expect(video.channelId == "UCsampleChannel000000000")
        #expect(video.lengthText == "6:10:58")
        #expect(video.viewCountText == "59M views")
        #expect(video.publishedText == "4 years ago")
        #expect(video.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/vidSample00/hqdefault.jpg")
        #expect(!video.isLive)
        #expect(!video.isShort)
    }

    @Test("A live stream inside a richItemRenderer has no length and the live flag")
    func liveRichItem() throws {
        let video = try #require(YouTubeItemParser.video(fromAnyItem: Self.item("live")))
        #expect(video.videoId == "vidSample01")
        #expect(video.title == "Sample live stream")
        #expect(video.lengthText == nil)
        #expect(video.viewCountText == "7.9K watching")
        #expect(video.isLive)
    }

    @Test("Video lockup reads the view count by its play icon and the date")
    func videoLockup() throws {
        let video = try #require(YouTubeItemParser.video(fromAnyItem: Self.item("videoLockup")))
        #expect(video.videoId == "vidSample02")
        #expect(video.title == "Sample related video")
        #expect(video.channelName == "Sample Channel")
        #expect(video.channelId != nil)
        #expect(video.lengthText == "26:26")
        #expect(video.viewCountText == "31K")
        #expect(video.publishedText == "1h ago")
        #expect(!video.isShort)
    }

    @Test("Playlist lockup reads id, title, count and first video")
    func playlistLockup() throws {
        let lockup = try #require(Self.item("playlistLockup")["lockupViewModel"] as? [String: Any])
        let playlist = try #require(YouTubeItemParser.playlist(fromLockup: lockup))
        #expect(playlist.playlistId == "PLsamplePlaylist02")
        #expect(playlist.title == "Sample playlist")
        #expect(playlist.thumbnailURL != nil)
        // A playlist lockup is not a video.
        #expect(YouTubeItemParser.video(fromLockup: lockup) == nil)
    }

    @Test("Shorts lockup is a Short with its id from the reel endpoint")
    func shortsLockup() throws {
        let lockup = try #require(Self.item("short")["shortsLockupViewModel"] as? [String: Any])
        let short = try #require(YouTubeItemParser.short(fromShortsLockup: lockup))
        #expect(short.videoId == "vidSample05")
        #expect(short.title == "Sample short")
        #expect(short.viewCountText == "137 views")
        #expect(short.isShort)
    }

    @Test("Channel renderer assigns handle and subscriber count by content")
    func channelRenderer() throws {
        let renderer = try #require(Self.item("channel")["channelRenderer"] as? [String: Any])
        let channel = try #require(YouTubeItemParser.channel(fromChannelRenderer: renderer))
        #expect(channel.channelId == "UCsampleChannel000000002")
        #expect(channel.name == "Sample Channel")
        // The handle sits in `subscriberCountText`, the count in `videoCountText`.
        #expect(channel.handle == "@samplechannel")
        #expect(channel.subscriberCountText == "21.5M subscribers")
        #expect(channel.descriptionSnippet == "Sample channel description.")
    }

    @Test("item(from:) sorts every shape into video, playlist or channel")
    func dispatch() throws {
        let kinds = try ["video", "live", "videoLockup", "playlistLockup", "short", "channel"].map { name in
            switch try #require(YouTubeItemParser.item(from: Self.item(name))) {
            case .video: "video"
            case .playlist: "playlist"
            case .channel: "channel"
            }
        }
        #expect(kinds == ["video", "video", "video", "playlist", "video", "channel"])
        #expect(YouTubeItemParser.item(from: ["unknownRenderer": [:]]) == nil)
    }

    @Test("Text helper reads simpleText, runs and content")
    func textEncodings() {
        #expect(YouTubeItemParser.text(from: ["simpleText": "a"]) == "a")
        #expect(YouTubeItemParser.text(from: ["runs": [["text": "a"], ["text": "b"]]]) == "ab")
        #expect(YouTubeItemParser.text(from: ["content": "c"]) == "c")
        #expect(YouTubeItemParser.text(from: ["runs": []]) == nil)
    }

    @Test("Best thumbnail is the widest, protocol-relative URLs get https")
    func bestThumbnail() {
        let url = YouTubeItemParser.bestSourceURL(from: [
            ["url": "//i.ytimg.com/small.jpg", "width": 120],
            ["url": "//i.ytimg.com/large.jpg", "width": 720],
        ])
        #expect(url?.absoluteString == "https://i.ytimg.com/large.jpg")
    }

    // MARK: - Fixture

    private static func item(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "youtube_items", withExtension: "json"))
        let items = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(items[name] as? [String: Any])
    }
}
