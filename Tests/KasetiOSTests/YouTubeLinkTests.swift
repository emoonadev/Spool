import Foundation
import Testing
@testable import KasetiOS

struct YouTubeLinkTests {
    @Test("Video links, with or without a start time")
    func videos() {
        #expect(YouTubeLink(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ", startAt: nil))
        #expect(YouTubeLink(string: "https://youtu.be/dQw4w9WgXcQ?t=42") == .video(id: "dQw4w9WgXcQ", startAt: 42))
        #expect(YouTubeLink(string: "youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s") == .video(id: "dQw4w9WgXcQ", startAt: 90))
        #expect(YouTubeLink(string: "https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PLx") == .video(id: "dQw4w9WgXcQ", startAt: nil))
        #expect(YouTubeLink(string: "https://music.youtube.com/watch?v=dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ", startAt: nil))
        #expect(YouTubeLink(string: "https://www.youtube.com/live/dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ", startAt: nil))
    }

    @Test("Shorts, channels, handles and playlists")
    func pages() {
        #expect(YouTubeLink(string: "https://www.youtube.com/shorts/abcdefghijk") == .short(id: "abcdefghijk"))
        #expect(YouTubeLink(string: "https://www.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw") == .channel(id: "UCuAXFkgsw1L7xaCfnd5JJOw"))
        #expect(YouTubeLink(string: "https://www.youtube.com/@RickAstleyYT") == .handle("@RickAstleyYT"))
        #expect(YouTubeLink(string: "https://www.youtube.com/playlist?list=PLsample") == .playlist(id: "PLsample"))
    }

    @Test("spool:// links wrap or rewrite a YouTube link")
    func spoolScheme() throws {
        let wrapped = try #require(URL(string: "spool://open?url=https%3A%2F%2Fyoutu.be%2FdQw4w9WgXcQ"))
        #expect(YouTubeLink(url: wrapped) == .video(id: "dQw4w9WgXcQ", startAt: nil))
        let rewritten = try #require(URL(string: "spool://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        #expect(YouTubeLink(url: rewritten) == .video(id: "dQw4w9WgXcQ", startAt: nil))
    }

    @Test("Searches and other sites are not links")
    func notLinks() {
        #expect(YouTubeLink(string: "rick astley") == nil)
        #expect(YouTubeLink(string: "https://example.com/watch?v=dQw4w9WgXcQ") == nil)
        #expect(YouTubeLink(string: "https://www.youtube.com/watch?v=short") == nil)
        #expect(YouTubeLink(string: "https://www.youtube.com/feed/history") == nil)
    }
}
