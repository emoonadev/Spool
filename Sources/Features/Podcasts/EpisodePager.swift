import Observation

/// Episodes of a paged YouTube Music list (a show's page, a playlist of episodes) and the token of its next page.
@MainActor
@Observable
final class EpisodePager {
    private(set) var episodes: [PodcastEpisode] = []
    private(set) var isLoadingMore = false
    private var continuationToken: String?

    /// Whether another page can be fetched.
    var hasMore: Bool { self.continuationToken != nil }

    /// Replaces the list with a first page.
    func reset(_ episodes: [PodcastEpisode], continuationToken: String?) {
        self.episodes = episodes
        self.continuationToken = continuationToken
    }

    /// Fetches the next page when `episode` is the last one listed. Episodes already listed are dropped,
    /// `adapt` runs on the others, and a page that fails to load ends the list.
    func loadMoreIfNeeded(
        after episode: PodcastEpisode,
        fetch: (String) async throws -> PodcastEpisodesContinuation,
        adapt: (PodcastEpisode) -> PodcastEpisode = { $0 }
    ) async {
        guard self.episodes.last?.id == episode.id, let token = self.continuationToken, !self.isLoadingMore else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let more = try? await fetch(token) else {
            self.continuationToken = nil
            return
        }
        let known = Set(self.episodes.map(\.id))
        self.episodes += more.episodes
            .filter { !known.contains($0.id) }
            .map(adapt)
        self.continuationToken = more.continuationToken
    }
}
