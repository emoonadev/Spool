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

    var upNext: [YouTubeVideo] { self.details?.related ?? [] }
    var nextVideo: YouTubeVideo? { self.upNext.first }

    /// Loads the details of the video the page now plays.
    func videoChanged(to videoId: String?) async {
        guard videoId != self.loadedVideoId else { return }
        self.loadedVideoId = videoId
        guard let videoId else {
            self.details = nil
            return
        }
        if self.details?.videoId != videoId { self.details = nil }
        self.isLoading = true
        defer { if self.loadedVideoId == videoId { self.isLoading = false } }
        guard let details = try? await self.client.watchDetails(videoId: videoId),
              self.loadedVideoId == videoId
        else { return }
        self.details = details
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
        self.loadedVideoId = nil
        self.history = []
    }
}
