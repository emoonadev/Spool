import Foundation
import Testing
@testable import KasetiOS

/// Feed fixtures are assembled in the shapes of live responses (home, guest home, destination,
/// continuations, checked 2026-11) from the sanitized items of `youtube_items.json`.
@Suite(.tags(.parser))
struct YouTubeFeedParserTests {
    @Test("Home keeps response order: grid, shelf, grid; Shorts and duplicates set apart")
    func homeSections() throws {
        let feed = try YouTubeFeedParser.parse(Self.fixture("youtube_home"))

        #expect(feed.sections.map(\.title) == [nil, "Breaking news", nil])
        #expect(feed.sections[0].videos.map(\.videoId) == ["vidHome0001", "vidHome0002"])
        // The shelf repeats the first recommendation: it is shown once.
        #expect(feed.sections[1].videos.map(\.videoId) == ["vidNews0001"])
        #expect(feed.sections[2].videos.map(\.videoId) == ["vidHome0003"])
        #expect(feed.shorts.map(\.videoId) == ["vidShort001", "vidShort002"])
        #expect(feed.continuation == "fixture-home-next")
        #expect(feed.sections[0].videos[1].title == "Second recommendation")
    }

    @Test("Chips skip the selected All chip, duplicates and chips without a token")
    func chips() throws {
        let chips = try YouTubeFeedParser.parseChips(Self.fixture("youtube_home"))
        #expect(chips.map(\.title) == ["Music", "Podcasts"])
        #expect(chips.first?.continuation == "fixture-chip-music")
    }

    @Test("A guest home is only a nudge: an empty feed")
    func guestHome() throws {
        let data = try Self.fixture("youtube_home_guest")
        #expect(YouTubeFeedParser.parse(data).isEmpty)
        #expect(YouTubeFeedParser.parseChips(data).isEmpty)
    }

    @Test("A destination is titled shelves with no next page")
    func destination() throws {
        let feed = try YouTubeFeedParser.parse(Self.fixture("youtube_destination"))
        #expect(feed.sections.map(\.title) == ["Top stories", "Live now"])
        #expect(feed.videos.count == 3)
        #expect(feed.continuation == nil)
    }

    @Test("A next page appends to the last grid, without repeating known videos")
    func continuationAppends() throws {
        var feed = try YouTubeFeedParser.parse(Self.fixture("youtube_home"))
        let page = try YouTubeFeedParser.parseContinuation(Self.fixture("youtube_home_continuation"))
        #expect(page.continuation == "fixture-home-next-2")

        feed.append(page)
        #expect(feed.sections.count == 3)
        #expect(feed.sections[2].videos.map(\.videoId) == ["vidHome0003", "vidHome0004"])
        #expect(feed.continuation == "fixture-home-next-2")
    }

    @Test("A chip's feed comes as a reload command")
    func chipFeed() throws {
        let feed = try YouTubeFeedParser.parseContinuation(Self.fixture("youtube_chip_feed"))
        #expect(feed.videos.map(\.videoId) == ["vidMusic001"])
        #expect(feed.continuation == "fixture-music-next")
    }

    @Test("Appending a page after a shelf starts a new grid")
    func appendAfterShelf() {
        let video = { (id: String) in YouTubeVideo(videoId: id, title: id) }
        var feed = YouTubeFeed(
            sections: [YouTubeFeedSection(id: "s", title: "Shelf", videos: [video("a")])],
            shorts: [], continuation: "next"
        )
        feed.append(YouTubeFeed(
            sections: [YouTubeFeedSection(id: "g", title: nil, videos: [video("a"), video("b")])],
            shorts: [], continuation: nil
        ))
        #expect(feed.sections.map(\.title) == ["Shelf", nil])
        #expect(feed.sections[1].videos.map(\.videoId) == ["b"])
        #expect(feed.continuation == nil)
    }

    private static func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
