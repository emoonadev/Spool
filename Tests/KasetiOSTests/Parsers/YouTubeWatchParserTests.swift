import Foundation
import Testing
@testable import KasetiOS

/// The fixture follows a live `next` response (checked 2026-11) with placeholder values.
@Suite(.tags(.parser))
struct YouTubeWatchParserTests {
    @Test("Details read title, counts, date, description and channel")
    func details() throws {
        let details = try YouTubeWatchParser.parse(Self.fixture(), videoId: "vidWatch000")
        #expect(details.title == "Sample watched video")
        #expect(details.viewCountText == "1,234,567 views")
        #expect(details.shortViewCountText == "1.2M views")
        #expect(details.publishedText == "3 years ago")
        #expect(details.description == "A sample description.\nSecond line.")
        let channel = try #require(details.channel)
        #expect(channel.channelId == "UCsampleChannel000000009")
        #expect(channel.name == "Sample Channel")
        #expect(channel.handle == "@samplechannel")
        #expect(channel.subscriberCountText == "6.7M subscribers")
        #expect(channel.thumbnailURL?.absoluteString == "https://yt3.ggpht.com/sample=s88")
    }

    @Test("Up Next drops the playing video and duplicates, and keeps the next-page token")
    func related() throws {
        let details = try YouTubeWatchParser.parse(Self.fixture(), videoId: "vidWatch000")
        #expect(details.related.map(\.videoId) == ["vidRelated1", "vidRelated2"])
        #expect(details.related.first?.title == "First related video")
        #expect(details.relatedContinuation == "fixture-related-next")
    }

    private static func fixture() throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "youtube_watch_next", withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
