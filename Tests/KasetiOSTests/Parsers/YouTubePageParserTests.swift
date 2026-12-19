import Foundation
import Testing
@testable import KasetiOS

/// Fixtures follow live channel and playlist pages (checked 2026-11) with placeholder values.
@Suite(.tags(.parser))
struct YouTubePageParserTests {
    @Test("Channel header reads name, handle, counts, description, avatar and banner")
    func channelHeader() throws {
        let page = try #require(YouTubeChannelParser.parse(Fixture.json("youtube_channel"), channelId: "fallback"))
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
        let page = try #require(YouTubeChannelParser.parse(Fixture.json("youtube_channel"), channelId: "fallback"))
        #expect(page.isSubscribed == true)
    }

    @Test("Tabs are recognized by what their params encode, not by their localized title")
    func channelTabs() throws {
        let page = try #require(YouTubeChannelParser.parse(Fixture.json("youtube_channel"), channelId: "fallback"))
        #expect(page.tabParams[.videos] == "EgZ2aWRlb3PyBgQKAjoA")
        #expect(page.tabParams[.playlists] == "EglwbGF5bGlzdHPyBgoKCEIGCgIQaCIA")
        #expect(page.tabParams[.shorts] == nil)
    }

    @Test("The Shorts tab is recognized by its params")
    func channelShortsTab() throws {
        let page = try #require(YouTubeChannelParser.parse(Fixture.json("youtube_channel_shorts"), channelId: "fallback"))
        #expect(page.tabParams[.shorts] == "EgZzaG9ydHPyBgUKA5oBAA%3D%3D")
        #expect(page.tabParams[.videos] == "EgZ2aWRlb3PyBgQKAjoA")
        #expect(page.tabParams[.playlists] != nil)
    }

    @Test("The Shorts tab is a grid of Shorts with a next page")
    func channelShortsGrid() throws {
        let feed = try YouTubeFeedParser.parse(Fixture.json("youtube_channel_shorts"))
        #expect(feed.shorts.map(\.videoId) == ["vidChanShort1", "vidChanShort2", "vidChanShort3"])
        #expect(feed.shorts.allSatisfy { $0.isShort })
        #expect(feed.shorts.first?.title == "Channel short 1")
        #expect(feed.shorts.first?.viewCountText == "1.2K views")
        #expect(feed.videos.isEmpty)
        #expect(feed.continuation == "fixture-channel-shorts-next")
    }

    @Test("A Shorts tab continuation appends Shorts")
    func channelShortsContinuation() throws {
        let page = try YouTubeFeedParser.parseContinuation(Fixture.json("youtube_channel_shorts_continuation"))
        #expect(page.shorts.map(\.videoId) == ["vidChanShort4", "vidChanShort3"])
        #expect(page.continuation == "fixture-channel-shorts-next-2")
    }

    @Test("Chips: Shorts shows only when the page has a Shorts tab, and the first existing tab is the default")
    func channelChips() {
        typealias Tab = YouTubeChannelTab
        #expect(Tab.shown(for: [:]) == [.videos, .playlists])
        #expect(Tab.initial(for: [:]) == .videos)
        let all: [Tab: String] = [.videos: "v", .shorts: "s", .playlists: "p"]
        #expect(Tab.shown(for: all) == [.videos, .shorts, .playlists])
        #expect(Tab.initial(for: all) == .videos)
        #expect(Tab.initial(for: [.shorts: "s", .playlists: "p"]) == .shorts)
        #expect(Tab.initial(for: [.playlists: "p"]) == .playlists)
        #expect(Tab.shown(for: [.videos: "v", .playlists: "p"]) == [.videos, .playlists])
    }

    @Test("The Videos tab is a grid with a next page")
    func channelVideos() throws {
        let feed = try YouTubeFeedParser.parse(Fixture.json("youtube_channel"))
        #expect(feed.videos.map(\.videoId) == ["vidChan0001", "vidChan0002"])
        #expect(feed.continuation == "fixture-channel-next")
    }

    @Test("The Playlists tab lists each playlist once")
    func channelPlaylists() throws {
        let result = YouTubeChannelParser.playlists(try Fixture.json("youtube_channel_playlists"))
        #expect(result.playlists.map(\.playlistId) == ["PLsampleList01", "PLsampleList02"])
        #expect(result.playlists.first?.title == "First list")
    }

    @Test("Playlist page reads title, owner, counts, description and videos")
    func playlist() throws {
        let page = YouTubePlaylistParser.parse(try Fixture.json("youtube_playlist"), playlistId: "PLsampleList01")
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
        let page = YouTubePlaylistParser.parse(try Fixture.json("youtube_playlist"), playlistId: "PLsampleList01")
        #expect(page.continuation == "fixture-list-next")
    }

    @Test("A mix is played, not opened")
    func mixes() {
        #expect(YouTubePlaylist(playlistId: "RDsample", title: "Mix").isMix)
        #expect(!YouTubePlaylist(playlistId: "PLsample", title: "List").isMix)
    }
}
