import Foundation

/// What the video page is doing, as last reported. The web view owns the truth; this mirrors it.
struct YouTubePlaybackState: Equatable, Sendable {
    /// The video asked for: shown right away, before the page reports its own details.
    var video: YouTubeVideo?
    var videoId: String?
    var title: String?
    var channelName: String?
    var thumbnailURL: URL?
    var isPlaying = false
    var hasMedia = false
    var position: TimeInterval = 0
    var duration: TimeInterval = 0
    var isLive = false
    var isAd = false
    var hasEnded = false
    var updatedAt = Date.distantPast

    /// Position now, extrapolated from the last report while playing.
    func position(at date: Date = Date()) -> TimeInterval {
        guard self.isPlaying else { return self.position }
        let value = self.position + max(0, date.timeIntervalSince(self.updatedAt))
        return self.duration > 0 ? min(value, self.duration) : value
    }

    /// The state for a video about to load: its known details, nothing playing yet.
    static func loading(_ video: YouTubeVideo) -> YouTubePlaybackState {
        var state = YouTubePlaybackState()
        state.video = video
        state.videoId = video.videoId
        state.title = video.title
        state.channelName = video.channelName
        state.thumbnailURL = video.thumbnailURL
        state.isLive = video.isLive
        return state
    }

    /// Applies a `state` message from the page script.
    ///
    /// While an ad plays the page reports no title; the known details stay. When the page moves
    /// to another video on its own (YouTube's autoplay), its details replace the requested ones.
    func applying(_ message: [String: Any], at date: Date = Date()) -> YouTubePlaybackState {
        var next = self
        next.updatedAt = date
        next.isAd = message["ad"] as? Bool ?? false

        if let id = message["videoId"] as? String, !id.isEmpty, id != next.videoId {
            next.videoId = id
            next.video = nil
            next.title = nil
            next.channelName = nil
            next.thumbnailURL = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
            next.position = 0
            next.duration = 0
        }

        if let paused = message["paused"] as? Bool {
            let ended = message["ended"] as? Bool ?? false
            next.hasMedia = true
            next.hasEnded = ended
            next.isPlaying = !paused && !ended
        } else if message.keys.contains("paused") {
            next.hasMedia = false
            next.isPlaying = false
        }

        // Ad media has its own clock: keep the video's position and length meanwhile.
        if !next.isAd {
            if let time = message["currentTime"] as? Double, time.isFinite { next.position = max(0, time) }
            if let duration = message["duration"] as? Double, duration.isFinite, duration > 0 { next.duration = duration }
            if let title = message["title"] as? String, !title.isEmpty { next.title = title }
            if let author = message["author"] as? String, !author.isEmpty { next.channelName = author }
            if let live = message["live"] as? Bool { next.isLive = live || (next.video?.isLive ?? false) }
        }
        return next
    }

    /// The fields the shared Now Playing publisher reads.
    var nowPlaying: PlaybackState {
        var state = PlaybackState()
        state.videoId = self.videoId
        state.title = self.title
        state.artist = self.channelName
        state.artworkURL = self.thumbnailURL
        state.hasMedia = self.hasMedia || self.videoId != nil
        state.isPlaying = self.isPlaying
        state.position = self.position
        state.duration = self.isLive ? 0 : self.duration
        state.isAd = self.isAd
        state.updatedAt = self.updatedAt
        return state
    }
}
