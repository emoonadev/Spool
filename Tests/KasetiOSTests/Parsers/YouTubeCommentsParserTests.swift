import Foundation
import Testing
@testable import KasetiOS

/// Fixtures follow live comment pages (checked 2026-12) with placeholder values.
@Suite(.tags(.parser))
struct YouTubeCommentsParserTests {
    @Test("A comments page reads its header, the threads in order and the next page")
    func firstPage() throws {
        let page = YouTubeCommentsParser.parse(try Self.fixture("youtube_comments"))
        #expect(page.countText == "1,234 Comments")
        #expect(page.sorts.map(\.title) == ["Top", "Newest"])
        #expect(page.sorts.first?.isSelected == true)
        #expect(page.sorts.last?.continuation == "fixture-sort-newest")
        #expect(page.comments.map(\.id) == ["cmt-1", "cmt-2"])
        #expect(page.continuation == "fixture-comments-next")
    }

    @Test("A comment reads its author, text, date, likes and replies")
    func commentDetails() throws {
        let page = YouTubeCommentsParser.parse(try Self.fixture("youtube_comments"))
        let first = try #require(page.comments.first)
        #expect(first.author == "@first")
        #expect(first.text == "First comment")
        #expect(first.publishedText == "2 years ago")
        #expect(first.likeCountText == "12K")
        #expect(first.replyCountText == "34")
        #expect(first.repliesContinuation == "fixture-replies-1")
        #expect(first.authorAvatarURL?.absoluteString == "https://yt3.ggpht.com/avatar-first=s88")
        let second = try #require(page.comments.last)
        #expect(second.likeCountText == nil)
        #expect(second.replyCountText == nil)
        #expect(second.isCreator)
    }

    @Test("Signed in: the comment box, each comment's actions, reply params and rating")
    func accountActions() throws {
        let page = YouTubeCommentsParser.parse(try Self.fixture("youtube_comments"))
        #expect(page.createCommentParams == "fixture-create")
        #expect(page.accountAvatarURL?.absoluteString == "https://yt3.ggpht.com/me=s88")
        let first = try #require(page.comments.first)
        #expect(first.rating == .like)
        #expect(first.likeAction == "act-like")
        #expect(first.unlikeAction == "act-unlike")
        #expect(first.dislikeAction == "act-dislike")
        #expect(first.undislikeAction == "act-undislike")
        #expect(first.replyParams == "fixture-reply")
        #expect(first.displayedLikeCount == "12K")
        #expect(page.comments.last?.rating == nil)
    }

    @Test("The account's own comment reads its edit params and delete action from its menu")
    func ownComment() throws {
        let page = YouTubeCommentsParser.parse(try Self.fixture("youtube_comments"))
        let own = try #require(page.comments.last)
        #expect(own.isOwn)
        #expect(own.editParams == "fixture-edit")
        #expect(own.deleteAction == "fixture-delete")
        #expect(!own.isReply)
        let other = try #require(page.comments.first)
        #expect(!other.isOwn)
        #expect(other.editParams == nil)
        #expect(other.deleteAction == nil)
    }

    @Test("A posted comment is read from the create answer")
    func createdComment() throws {
        let comment = YouTubeCommentsParser.createdComment(in: try Self.fixture("youtube_comment_replies"))
        #expect(comment?.text == "A reply")
    }

    @Test("A replies page reads its replies and the Show more replies token")
    func replies() throws {
        let page = YouTubeCommentsParser.parse(try Self.fixture("youtube_comment_replies"))
        #expect(page.comments.map(\.text) == ["A reply"])
        #expect(page.continuation == "fixture-replies-more")
    }

    @Test("The watch page's comments token comes from the comments section")
    func entryToken() {
        let data: [String: Any] = ["contents": [
            ["itemSectionRenderer": ["sectionIdentifier": "other", "contents": [
                ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "wrong"]]]],
            ]]],
            ["itemSectionRenderer": ["sectionIdentifier": "comment-item-section", "contents": [
                ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "fixture-entry"]]]],
            ]]],
        ]]
        #expect(YouTubeCommentsParser.entryToken(in: data) == "fixture-entry")
    }

    private static func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
