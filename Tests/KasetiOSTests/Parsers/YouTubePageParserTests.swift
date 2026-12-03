import Foundation
import Testing
@testable import KasetiOS

/// Fixtures follow live channel and playlist pages (checked 2026-11) with placeholder values.
@Suite(.tags(.parser))
struct YouTubePageParserTests {
    @Test("Channel header reads name, handle, counts, description, avatar and banner")
    func channelHeader() throws {
        let page = try #require(YouTubeChannelParser.parse(Self.fixture("youtube_channel"), channelId: "fallback"))
        #expect(page.channel.channelId == "UCsampleChannel000000009")
        #expect(page.channel.name == "Sample Channel")
        #expect(page.channel.handle == "@samplechannel")
        #expect(page.channel.subscriberCountText == "1.2M subscribers")
        #expect(page.videoCountText == "321 videos")
        #expect(page.channel.descriptionSnippet == "A sample channel.")
        #expect(page.channel.thumbnailURL?.absoluteString == "https://yt3.googleusercontent.com/avatar=s900")
        #expect(page.bannerURL?.absoluteString == "https://yt3.googleusercontent.com/banner=w2120")
    }

    @Test("The channel header reads the account's subscription")
    func channelSubscription() throws {
        let page = try #require(YouTubeChannelParser.parse(Self.fixture("youtube_channel"), channelId: "fallback"))
        #expect(page.isSubscribed == true)
    }

    @Test("Tabs are recognized by what their params encode, not by their localized title")
    func channelTabs() throws {
        let page = try #require(YouTubeChannelParser.parse(Self.fixture("youtube_channel"), channelId: "fallback"))
        #expect(page.tabParams[.videos] == "EgZ2aWRlb3PyBgQKAjoA")
        #expect(page.tabParams[.playlists] == "EglwbGF5bGlzdHPyBgoKCEIGCgIQaCIA")
    }

    @Test("The Videos tab is a grid with a next page")
    func channelVideos() throws {
        let feed = try YouTubeFeedParser.parse(Self.fixture("youtube_channel"))
        #expect(feed.videos.map(\.videoId) == ["vidChan0001", "vidChan0002"])
        #expect(feed.continuation == "fixture-channel-next")
    }

    @Test("The Playlists tab lists each playlist once")
    func channelPlaylists() throws {
        let result = YouTubeChannelParser.playlists(try Self.fixture("youtube_channel_playlists"))
        #expect(result.playlists.map(\.playlistId) == ["PLsampleList01", "PLsampleList02"])
        #expect(result.playlists.first?.title == "First list")
    }

    @Test("Playlist page reads title, owner, counts, description and videos")
    func playlist() throws {
        let page = YouTubePlaylistParser.parse(try Self.fixture("youtube_playlist"), playlistId: "PLsampleList01")
        #expect(page.playlist.title == "Sample list")
        #expect(page.playlist.channelName == "Sample Channel")
        #expect(page.ownerId == "UCsampleChannel000000009")
        #expect(page.playlist.videoCountText == "2 videos")
        #expect(page.viewCountText == "1,234 views")
        #expect(page.description == "A sample playlist.")
        #expect(page.playlist.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/vidList0001/hqdefault.jpg")
        #expect(page.videos.map(\.videoId) == ["vidList0001", "vidList0002"])
        #expect(page.playlist.firstVideoId == "vidList0001")
    }

    @Test("The playlist's next page comes from the newer continuation view model")
    func playlistContinuation() throws {
        let page = YouTubePlaylistParser.parse(try Self.fixture("youtube_playlist"), playlistId: "PLsampleList01")
        #expect(page.continuation == "fixture-list-next")
    }

    @Test("A mix is played, not opened")
    func mixes() {
        #expect(YouTubePlaylist(playlistId: "RDsample", title: "Mix").isMix)
        #expect(!YouTubePlaylist(playlistId: "PLsample", title: "List").isMix)
    }

    private static func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
