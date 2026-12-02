import Foundation
import Testing
@testable import KasetiOS

/// Fixtures follow the live history, playlists and `next` responses (checked 2026-12) with
/// placeholder values.
@Suite(.tags(.parser))
struct YouTubeLibraryParserTests {
    @Test("History is one section per day, Shorts apart, with the next page")
    func historyDays() throws {
        let feed = YouTubeHistoryParser.parse(try Self.fixture("youtube_history"))
        #expect(feed.sections.map(\.title) == ["Today", "Monday"])
        #expect(feed.sections.map { $0.videos.map(\.videoId) } == [["vidHist0001"], ["vidHist0002", "vidHist0003"]])
        #expect(feed.shorts.map(\.videoId) == ["vidShort001"])
        #expect(feed.continuation == "fixture-history-next")
    }

    @Test("An older page continues the day it started in")
    func historyContinuation() throws {
        var feed = YouTubeHistoryParser.parse(try Self.fixture("youtube_history"))
        let more = YouTubeHistoryParser.parseContinuation(try Self.fixture("youtube_history_continuation"))
        #expect(more.continuation == nil)
        feed.append(more)
        #expect(feed.sections.map(\.title) == ["Today", "Monday", "Nov 25"])
        #expect(feed.sections[1].videos.map(\.videoId) == ["vidHist0002", "vidHist0003", "vidHist0004"])
    }

    @Test("Each history video carries its Remove from watch history token")
    func historyRemovalTokens() throws {
        let feed = YouTubeHistoryParser.parse(try Self.fixture("youtube_history"))
        #expect(feed.removalTokens["vidHist0001"] == "fixture-remove-1")
        #expect(feed.removalTokens["vidHist0002"] == nil)
    }

    @Test("Save to lists the playlists and which already hold the video")
    func addToPlaylist() throws {
        let options = YouTubeAddToPlaylistParser.parse(try Self.fixture("youtube_add_to_playlist"))
        #expect(options.map(\.playlistId) == ["WL", "PLsampleOwn01"])
        #expect(options.map(\.containsVideo) == [false, true])
        #expect(options.map(\.isPrivate) == [true, false])
        #expect(options.last?.title == "My list")
    }

    @Test("Library playlists read the count from the collection thumbnail")
    func playlists() throws {
        let playlists = YouTubeChannelParser.playlists(try Self.fixture("youtube_library_playlists")).playlists
        #expect(playlists.map(\.playlistId) == ["PLsampleOwn01", "WL", "PLsampleShared1"])
        #expect(playlists.first?.title == "My list")
        #expect(playlists.first?.videoCountText == "25 videos")
        // The owner is linked from the first row; the account's own lists have none.
        #expect(playlists.map(\.channelId) == [nil, nil, "UCsampleChannel000000009"])
    }

    @Test("The watch page reads the account's rating and subscription")
    func accountState() throws {
        let details = YouTubeWatchParser.parse(try Self.fixture("youtube_watch_next"), videoId: "vidWatch000")
        #expect(details.likeStatus == .like)
        #expect(details.isSubscribed == true)
    }

    @Test("A guest's watch page has no rating or subscription state")
    func guestState() {
        let details = YouTubeWatchParser.parse([:], videoId: "vidWatch000")
        #expect(details.likeStatus == nil)
        #expect(details.isSubscribed == nil)
    }

    @Test("Each rating has its endpoint")
    func ratingEndpoints() {
        #expect(YouTubeLikeStatus.like.endpoint == "like/like")
        #expect(YouTubeLikeStatus.dislike.endpoint == "like/dislike")
        #expect(YouTubeLikeStatus.indifferent.endpoint == "like/removelike")
    }

    private static func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
