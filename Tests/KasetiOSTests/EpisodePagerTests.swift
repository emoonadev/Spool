import Testing

@testable import KasetiOS

@MainActor
struct EpisodePagerTests {
    private struct Failure: Error {}

    private static func episode(_ id: String, show: String? = "Show") -> PodcastEpisode {
        PodcastEpisode(
            id: id, title: "Episode \(id)", showTitle: show, showBrowseId: nil, description: nil,
            thumbnailURL: nil, publishedDate: nil, duration: nil, durationSeconds: nil,
            playbackProgress: 0, isPlayed: false
        )
    }

    private static func pager(_ ids: [String], token: String? = "t1") -> EpisodePager {
        let pager = EpisodePager()
        pager.reset(ids.map { self.episode($0) }, continuationToken: token)
        return pager
    }

    @Test func appendsAPageOnlyAfterTheLastEpisode() async {
        let pager = Self.pager(["a", "b"])
        let page = PodcastEpisodesContinuation(episodes: [Self.episode("c")], continuationToken: nil)

        await pager.loadMoreIfNeeded(after: Self.episode("a")) { _ in page }
        #expect(pager.episodes.map(\.id) == ["a", "b"])

        await pager.loadMoreIfNeeded(after: Self.episode("b")) { _ in page }
        #expect(pager.episodes.map(\.id) == ["a", "b", "c"])
        #expect(!pager.hasMore)
    }

    @Test func dropsEpisodesAlreadyListed() async {
        let pager = Self.pager(["a", "b"])
        let page = PodcastEpisodesContinuation(episodes: [Self.episode("b"), Self.episode("c")], continuationToken: "t2")
        await pager.loadMoreIfNeeded(after: Self.episode("b")) { _ in page }
        #expect(pager.episodes.map(\.id) == ["a", "b", "c"])
        #expect(pager.hasMore)
    }

    @Test func adaptsNewEpisodesOnly() async {
        let pager = Self.pager(["a"])
        let page = PodcastEpisodesContinuation(episodes: [Self.episode("a", show: nil), Self.episode("b", show: nil)], continuationToken: nil)
        await pager.loadMoreIfNeeded(after: Self.episode("a")) { _ in page } adapt: {
            $0.withShow(title: "Adapted", browseId: "MPSPx")
        }
        #expect(pager.episodes.map(\.showTitle) == ["Show", "Adapted"])
        #expect(pager.episodes.last?.showBrowseId == "MPSPx")
    }

    @Test func aFailingFetchEndsTheListAndKeepsEpisodes() async {
        let pager = Self.pager(["a", "b"])
        await pager.loadMoreIfNeeded(after: Self.episode("b")) { _ in throw Failure() }
        #expect(pager.episodes.map(\.id) == ["a", "b"])
        #expect(!pager.hasMore)
        #expect(!pager.isLoadingMore)
    }

    @Test func fetchesNothingWithoutAToken() async {
        let pager = Self.pager(["a"], token: nil)
        var fetched = false
        await pager.loadMoreIfNeeded(after: Self.episode("a")) { _ in
            fetched = true
            return PodcastEpisodesContinuation(episodes: [], continuationToken: nil)
        }
        #expect(!fetched)
        #expect(pager.episodes.map(\.id) == ["a"])
    }
}
