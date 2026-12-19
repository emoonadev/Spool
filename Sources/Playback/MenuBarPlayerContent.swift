import Foundation

/// What the menu bar player's header and seek lane show for the mirrored state of the engine that plays.
struct MenuBarNowPlaying: Equatable {
    /// The line under the title.
    enum Subtitle: Equatable {
        case text(String)
        case advertisement
        case idleHint
    }

    /// Nothing loaded in the player: "Not Playing", transport disabled, Up Next hidden.
    let isIdle: Bool
    /// `nil` when idle (the view shows "Not Playing").
    let title: String?
    let subtitle: Subtitle
    /// `nil` shows `MusicPlaceholder`: idle, changing track, or metadata of the previous track.
    let artworkURL: URL?
    /// The lane is drawn at full opacity only when the duration is known (same rule as the bar).
    let isTimelineActive: Bool

    init(state: PlaybackState) {
        self.isIdle = state.videoId == nil
        self.title = self.isIdle ? nil : (state.title ?? "")
        self.subtitle = self.isIdle ? .idleHint : (state.isAd ? .advertisement : .text(state.artist ?? ""))
        self.artworkURL = (self.isIdle || state.isChangingTrack || !state.isMetadataCurrent) ? nil : state.artworkURL
        self.isTimelineActive = state.duration > 0
    }
}

/// The first entries after the current one, for the menu bar player's Up Next.
struct MenuBarUpNext: Equatable {
    /// One row: a queue entry of the music player, or a video.
    enum Item: Equatable, Identifiable {
        case track(PlaybackState.QueueEntry)
        case video(YouTubeVideo)

        var id: String {
            switch self {
            case let .track(entry): "track-\(entry.index)"
            case let .video(video): "video-\(video.videoId)"
            }
        }

        var title: String {
            switch self {
            case let .track(entry): entry.title.isEmpty ? entry.videoId : entry.title
            case let .video(video): video.title
            }
        }

        var subtitle: String {
            switch self {
            case let .track(entry): entry.artist
            case let .video(video): video.channelName ?? ""
            }
        }
    }

    /// How many rows the panel shows.
    static let limit = 5

    let items: [Item]
    /// Video suggestions still loading and nothing to show yet (small ProgressView).
    let isLoading: Bool

    /// Entries after the current one (all of them when none is current), at most `limit`.
    static func music(queue: [PlaybackState.QueueEntry]) -> MenuBarUpNext {
        let current = queue.firstIndex(where: \.isCurrent) ?? -1
        let items = queue.filter { $0.index > current }.prefix(self.limit).map(Item.track)
        return MenuBarUpNext(items: items, isLoading: false)
    }

    /// The playlist ahead first, then suggestions up to `limit`, never the current video or one already listed.
    static func video(
        currentVideoId: String?, queueAhead: [YouTubeVideo], suggestions: [YouTubeVideo], isLoading: Bool
    ) -> MenuBarUpNext {
        var seen: Set<String> = currentVideoId.map { [$0] } ?? []
        var items: [Item] = []
        for video in queueAhead + suggestions {
            guard items.count < self.limit else { break }
            if seen.insert(video.videoId).inserted { items.append(.video(video)) }
        }
        return MenuBarUpNext(items: items, isLoading: items.isEmpty && isLoading)
    }
}
