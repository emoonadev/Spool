import Foundation
import Testing
@testable import KasetiOS

/// The fixtures follow live search responses (checked 2026-11), assembled from the sanitized
/// items of `youtube_items.json`.
@Suite(.tags(.parser))
struct YouTubeSearchParserTests {
    @Test("Results keep YouTube's order, skip Shorts and duplicates, keep the next-page token")
    func results() throws {
        let results = try YouTubeSearchParser.parse(Self.fixture("youtube_search"))
        #expect(results.items.map(\.id) == [
            "playlist:PLsamplePlaylist02",
            "video:vidSearch01",
            "channel:UCsampleChannel000000002",
            "video:vidSearch02",
        ])
        #expect(results.continuation == "fixture-search-next")
    }

    @Test("A next page is read from the continuation command")
    func continuation() throws {
        let page = try YouTubeSearchParser.parseContinuation(Self.fixture("youtube_search_continuation"))
        #expect(page.items.map(\.id) == ["video:vidSearch03"])
        #expect(page.continuation == "fixture-search-next-2")
    }

    @Test("Filters accept only their kind")
    func filters() {
        let video = YouTubeItem.video(YouTubeVideo(videoId: "v", title: "v"))
        let channel = YouTubeItem.channel(YouTubeChannel(channelId: "c", name: "c"))
        #expect(YouTubeSearchFilter.all.accepts(channel))
        #expect(YouTubeSearchFilter.videos.accepts(video))
        #expect(!YouTubeSearchFilter.videos.accepts(channel))
        #expect(!YouTubeSearchFilter.playlists.accepts(video))
    }

    @Test("Suggestions come out of the JSONP wrapper, without duplicates")
    func suggestions() {
        let text = #"window.google.ac.h(["lofi",[["lofi",0,[512]],["lofi girl",0,[512,433]],["lofi girl",0,[]],["lofi beats",0,[512]]],{"k":1}])"#
        #expect(YouTubeSearchSuggestionsParser.parse(text) == ["lofi", "lofi girl", "lofi beats"])
        #expect(YouTubeSearchSuggestionsParser.parse("<!DOCTYPE html>").isEmpty)
    }

    private static func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}

struct YouTubeSearchHistoryTests {
    private let history: YouTubeSearchHistory

    init() {
        let suite = "YouTubeSearchHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        self.history = YouTubeSearchHistory(defaults: defaults)
    }

    @Test func savesOneLogPerAccount() {
        var log = YouTubeSearchLog()
        log.record("cats")
        self.history.save(log, scope: "a")
        #expect(self.history.log(scope: "a").queries == ["cats"])
        #expect(self.history.log(scope: "b").queries.isEmpty)
    }

    @Test func syncFileMergesBothSides() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = YouTubeSearchHistory.syncFileName(for: "user@example.com")

        var phone = YouTubeSearchLog()
        phone.record("cats", at: Date(timeIntervalSince1970: 1))
        _ = try YouTubeSearchHistory.syncFile(in: folder, named: name, with: phone)

        var mac = YouTubeSearchLog()
        mac.record("dogs", at: Date(timeIntervalSince1970: 2))
        let merged = try YouTubeSearchHistory.syncFile(in: folder, named: name, with: mac)
        #expect(merged.queries == ["dogs", "cats"])
    }
}
