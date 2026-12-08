import Foundation

/// How a "play shuffled" request starts, and the bookkeeping that keeps a second tap from restarting it.
enum ShuffledStart {
    /// Navigates the loaded page to YouTube Music's own shuffled start of the list.
    case shuffleEndpoint
    /// Plays the list, then turns the page's shuffle on.
    case playThenShuffle

    /// List id prefixes whose shuffle endpoint starts nothing (YouTube Music's generated radios).
    static let prefixesWithoutShuffleEndpoint = ["RDTMAK5uy_"]

    /// Picks how to start a shuffled play: the endpoint only for a whole list on a loaded page.
    static func route(videoId: String?, playlistId: String, hasLoadedPage: Bool) -> ShuffledStart {
        guard videoId == nil, hasLoadedPage else { return .playThenShuffle }
        if self.prefixesWithoutShuffleEndpoint.contains(where: { playlistId.hasPrefix($0) }) {
            return .playThenShuffle
        }
        return .shuffleEndpoint
    }

    /// A shuffled start that is still running for one list and one play request.
    struct InFlight: Equatable {
        /// The list being started.
        let playlistId: String
        /// The `playRequest` the start belongs to.
        let request: Int
        /// When the start began; a tap long after it is a retry, not a double tap.
        let startedAt: Date

        /// Seconds after which a tap on the same list starts over instead of being ignored.
        static let window: TimeInterval = 4

        /// Whether a new tap on `playlistId` is the same start still running, and should be ignored.
        func absorbs(playlistId: String, currentRequest: Int, now: Date) -> Bool {
            self.playlistId == playlistId && self.request == currentRequest
                && now.timeIntervalSince(self.startedAt) < Self.window
        }
    }
}
