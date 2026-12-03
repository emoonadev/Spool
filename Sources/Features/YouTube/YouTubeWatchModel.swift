import Observation
import SwiftUI

/// What surrounds the playing video: its details, Up Next, autoplay and the videos watched
/// before it (for "previous"). Content and navigation only: playback itself is mirrored from
/// `YouTubePlayer`.
@MainActor
@Observable
final class YouTubeWatchModel {
    static let autoplayKey = "settings.youtubeAutoplay"

    private(set) var details: YouTubeWatchDetails?
    /// The playing video's comments, made when its details arrive (`nil` when turned off).
    private(set) var comments: YouTubeCommentsModel?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// Videos played before the current one, most recent last.
    private(set) var history: [YouTubeVideo] = []

    /// Plays the first Up Next video when one ends. On by default, like YouTube.
    var autoplay: Bool = UserDefaults.standard.object(forKey: YouTubeWatchModel.autoplayKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(self.autoplay, forKey: Self.autoplayKey) }
    }

    private let client: YouTubeClient
    private var loadedVideoId: String?

    init(client: YouTubeClient) {
        self.client = client
    }

    /// A playlist being played: its videos come before the suggestions, in order.
    private(set) var queue: [YouTubeVideo] = []
    private(set) var queueTitle: String?
    /// The video the queue position refers to.
    private var currentVideoId: String?

    var upNext: [YouTubeVideo] { self.details?.related ?? [] }

    /// What follows the current video in the queue.
    var queueAhead: [YouTubeVideo] {
        guard let index = self.queue.firstIndex(where: { $0.videoId == self.currentVideoId }) else { return [] }
        return Array(self.queue.dropFirst(index + 1))
    }

    var nextVideo: YouTubeVideo? { self.queueAhead.first ?? self.upNext.first }

    func setQueue(_ videos: [YouTubeVideo], title: String) {
        self.queue = videos
        self.queueTitle = title
    }

    func clearQueue() {
        self.queue = []
        self.queueTitle = nil
    }

    /// Loads the details of the video the page now plays.
    func videoChanged(to videoId: String?) async {
        self.currentVideoId = videoId
        // A video outside the playlist ends it.
        if let videoId, !self.queue.isEmpty, !self.queue.contains(where: { $0.videoId == videoId }) {
            self.clearQueue()
        }
        guard videoId != self.loadedVideoId else { return }
        self.loadedVideoId = videoId
        guard let videoId else {
            self.details = nil
            self.comments = nil
            return
        }
        if self.details?.videoId != videoId { self.details = nil }
        if self.comments?.videoId != videoId { self.comments = nil }
        self.isLoading = true
        defer { if self.loadedVideoId == videoId { self.isLoading = false } }
        guard let details = try? await self.client.watchDetails(videoId: videoId),
              self.loadedVideoId == videoId
        else { return }
        self.details = details
        if self.comments?.videoId != videoId {
            self.comments = details.commentsContinuation.map {
                YouTubeCommentsModel(videoId: videoId, entryToken: $0, client: self.client)
            }
        }
    }

    // MARK: - Account actions

    /// Rates the video: shown at once, put back if YouTube refuses.
    func rate(_ status: YouTubeLikeStatus) async throws {
        guard let details, details.likeStatus != nil else { return }
        let previous = details.likeStatus
        self.details?.likeStatus = status
        do {
            try await self.client.rate(videoId: details.videoId, status)
        } catch {
            if self.details?.videoId == details.videoId { self.details?.likeStatus = previous }
            throw error
        }
    }

    /// Subscribes to (or leaves) the video's channel: shown at once, put back if YouTube refuses.
    func setSubscribed(_ subscribed: Bool) async throws {
        guard let details, let channelId = details.channel?.channelId, details.isSubscribed != nil else { return }
        let previous = details.isSubscribed
        self.details?.isSubscribed = subscribed
        do {
            try await self.client.setSubscribed(subscribed, channelId: channelId)
        } catch {
            if self.details?.videoId == details.videoId { self.details?.isSubscribed = previous }
            throw error
        }
    }

    /// More of Up Next when its last row appears.
    func loadMoreIfNeeded(after video: YouTubeVideo) async {
        guard let details, let token = details.relatedContinuation, !self.isLoadingMore,
              details.related.last?.videoId == video.videoId
        else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let more = try? await self.client.relatedContinuation(token),
              self.details?.videoId == details.videoId
        else { return }
        let known = Set(details.related.map(\.videoId))
        self.details?.related += more.videos.filter { !known.contains($0.videoId) && $0.videoId != details.videoId }
        self.details?.relatedContinuation = more.continuation
    }

    /// Remembers the video being left, for "previous".
    func leaving(_ video: YouTubeVideo?) {
        guard let video, self.history.last?.videoId != video.videoId else { return }
        self.history.append(video)
        if self.history.count > 50 { self.history.removeFirst(self.history.count - 50) }
    }

    func popPrevious() -> YouTubeVideo? {
        self.history.popLast()
    }

    /// Another account, or the video closed: start over.
    func reset() {
        self.details = nil
        self.comments = nil
        self.loadedVideoId = nil
        self.history = []
        self.clearQueue()
    }
}
