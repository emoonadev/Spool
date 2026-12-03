import Foundation
import Testing
@testable import KasetiOS

/// The fixture follows the live `guide` response (checked 2026-12) with placeholder values.
@Suite(.tags(.parser))
struct YouTubeGuideParserTests {
    @Test("Subscriptions come from their own section, in order, with the folded ones and no duplicates")
    func subscriptionsInOrder() throws {
        let subscriptions = YouTubeGuideParser.subscriptions(try Self.fixture())
        #expect(subscriptions.map(\.channel.channelId) == [
            "UCsampleChannel000000001", "UCsampleChannel000000002", "UCsampleChannel000000003",
        ])
        #expect(subscriptions.map(\.channel.name) == ["First Channel", "Second Channel", "Third Channel"])
    }

    @Test("Entries read the new-content dot, the live badge, the handle and a larger avatar")
    func subscriptionDetails() throws {
        let subscriptions = YouTubeGuideParser.subscriptions(try Self.fixture())
        let first = try #require(subscriptions.first)
        #expect(first.hasNewContent)
        #expect(!first.isLive)
        #expect(first.channel.handle == "@firstchannel")
        #expect(first.channel.thumbnailURL?.absoluteString == "https://yt3.ggpht.com/avatar-one=s176-c-k-c0x00ffffff-no-rj")
        let second = try #require(subscriptions.dropFirst().first)
        #expect(!second.hasNewContent)
        #expect(second.isLive)
        #expect(second.channel.handle == nil)
    }

    @Test("A guide without a subscriptions section (a guest) has none")
    func guestGuide() {
        let guide: [String: Any] = ["items": [["guideSectionRenderer": ["items": []]]]]
        #expect(YouTubeGuideParser.subscriptions(guide).isEmpty)
    }

    private static func fixture() throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "youtube_guide", withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
