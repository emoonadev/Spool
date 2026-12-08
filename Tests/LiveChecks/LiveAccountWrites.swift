import Foundation
#if os(iOS)
@testable import KasetiOS
#else
@testable import Spool
#endif

/// Account actions on the test account. Each one is done, read back through the app's own parsers,
/// undone, and read back again. What an interrupted run left behind is cleaned up first.
@MainActor
struct LiveAccountWrites {
    let auth: AuthStore
    let checks: LiveChecks
    let report: LiveReport

    /// The test account's own unlisted video: comments are only ever posted there.
    static let ownVideoId = "L4ZWbxJ_ppA"
    /// Everything the checks create is named with this; only that is ever deleted.
    static let marker = "Spool live check"
    private static let otherVideoId = "djV11Xbc914"
    private static let youtubeChannelId = "UC_x5XG1OV2P6uZZ5FSM9Ttw"

    // A new cache each time: a read back must come from YouTube.
    private var music: YTMusicClient { YTMusicClient(auth: self.auth, cache: APICache()) }
    private var youtube: YouTubeClient { YouTubeClient(auth: self.auth, cache: APICache()) }

    func run() async throws {
        try await self.ratings()
        try await self.subscriptions()
        try await self.library()
        try await self.musicPlaylist()
        try await self.youtubePlaylist()
        try await self.comments()
        try await self.searchHistory()
    }

    // MARK: - Round trip

    /// YouTube applies changes with a delay: asks again for a while.
    private func poll(_ wanted: Bool, _ state: () async throws -> [String: Bool]) async throws -> [String] {
        var late: [String] = []
        for attempt in 1 ... 8 {
            late = try await state().filter { $0.value != wanted }.keys.sorted()
            if late.isEmpty { return [] }
            if attempt < 8 { try await Task.sleep(for: .seconds(5)) }
        }
        return late
    }

    /// - Parameter state: where the change shows, by name; all `true` after `act`, all `false`
    ///   after `undo`.
    private func roundTrip(
        _ id: String,
        act: @escaping () async throws -> Void,
        undo: @escaping () async throws -> Void,
        state: @escaping () async throws -> [String: Bool]
    ) async throws {
        try await self.checks.check("write.\(id)", self.report, signedIn: true) {
            if try await state().values.contains(true) {
                try await undo()
                _ = try await self.poll(false, state)
            }
            do {
                try await act()
                let missing = try await self.poll(true, state)
                try await undo()
                let remaining = try await self.poll(false, state)
                return (
                    missing.isEmpty && remaining.isEmpty,
                    missing.isEmpty && remaining.isEmpty ? "done and undone"
                        : "not seen after the action: [\(missing.joined(separator: ", "))], still there after undoing: [\(remaining.joined(separator: ", "))]"
                )
            } catch {
                try? await undo()
                throw error
            }
        }
    }

    // MARK: - Ratings

    private func ratings() async throws {
        let song = LiveChecks.videoId
        try await self.roundTrip("music.like") {
            try await self.music.rateSong(videoId: song, rating: .like)
        } undo: {
            try await self.music.rateSong(videoId: song, rating: .indifferent)
        } state: {
            [
                "liked songs": try await self.music.getLikedSongs().songs.contains { $0.videoId == song },
                "watch page": try await self.youtube.watchDetails(videoId: song).likeStatus == .like,
            ]
        }
        try await self.roundTrip("music.dislike") {
            try await self.music.rateSong(videoId: song, rating: .dislike)
        } undo: {
            try await self.music.rateSong(videoId: song, rating: .indifferent)
        } state: {
            ["watch page": try await self.youtube.watchDetails(videoId: song).likeStatus == .dislike]
        }
        try await self.roundTrip("youtube.like") {
            try await self.youtube.rate(videoId: Self.ownVideoId, .like)
        } undo: {
            try await self.youtube.rate(videoId: Self.ownVideoId, .indifferent)
        } state: {
            [
                "watch page": try await self.youtube.watchDetails(videoId: Self.ownVideoId).likeStatus == .like,
                "liked videos": try await self.youtube.playlist(id: "LL").videos.contains { $0.videoId == Self.ownVideoId },
            ]
        }
        try await self.roundTrip("youtube.dislike") {
            try await self.youtube.rate(videoId: Self.ownVideoId, .dislike)
        } undo: {
            try await self.youtube.rate(videoId: Self.ownVideoId, .indifferent)
        } state: {
            ["watch page": try await self.youtube.watchDetails(videoId: Self.ownVideoId).likeStatus == .dislike]
        }
    }

    // MARK: - Subscriptions

    private func subscriptions() async throws {
        let name = "Rick Astley"
        func artist() async throws -> ArtistDetail {
            guard let found = try await self.music.search(query: name, filter: .artists).artists.first else {
                throw YTMusicError.parseError(message: "no artist in search")
            }
            return try await self.music.getArtist(id: found.id)
        }
        func channel() async throws -> String {
            guard let id = try await artist().channelId else { throw YTMusicError.parseError(message: "artist without channel id") }
            return id
        }
        try await self.roundTrip("music.subscribe") {
            try await self.music.subscribeToArtist(channelId: try await channel())
        } undo: {
            try await self.music.unsubscribeFromArtist(channelId: try await channel())
        } state: {
            [
                "artist page": try await artist().isSubscribed,
                "library": try await self.music.getSubscribedArtists().contains { $0.name == name },
            ]
        }

        let id = Self.youtubeChannelId
        try await self.roundTrip("youtube.subscribe") {
            try await self.youtube.setSubscribed(true, channelId: id)
            // Only while subscribed is there anything in the feed to parse.
            let missing = try await self.poll(true) { ["feed": try await !self.youtube.subscriptions().isEmpty] }
            if !missing.isEmpty { throw YTMusicError.parseError(message: "empty subscriptions feed") }
        } undo: {
            try await self.youtube.setSubscribed(false, channelId: id)
        } state: {
            [
                "channel page": try await self.youtube.channelVideos(id: id).page?.isSubscribed == true,
                "channel list": try await self.youtube.subscribedChannels().contains { $0.channel.channelId == id },
            ]
        }
    }

    // MARK: - Library

    private func library() async throws {
        let title = "Whenever You Need Somebody"
        func album() async throws -> String {
            guard let found = try await self.music.search(query: "\(title) Rick Astley", filter: .albums).albums.first(where: { $0.title == title }) else {
                throw YTMusicError.parseError(message: "album not in search")
            }
            let detail = try await self.music.getPlaylist(id: found.id).detail
            return detail.libraryTargetId ?? detail.id
        }
        try await self.roundTrip("music.saveAlbum") {
            try await self.music.addPlaylistToLibrary(id: try await album())
        } undo: {
            try await self.music.removePlaylistFromLibrary(id: try await album())
        } state: {
            ["library albums": try await self.music.getLibraryContent().albums.contains { $0.title == title }]
        }

        var show: PodcastShow?
        func podcast() async throws -> PodcastShow {
            if let show { return show }
            guard let found = try await self.music.search(query: "TED Talks Daily", filter: .podcasts).podcastShows
                .first(where: { PodcastParser.playlistId(forShow: $0.id) != nil })
            else { throw YTMusicError.parseError(message: "no podcast show in search") }
            show = found
            return found
        }
        try await self.roundTrip("music.savePodcast") {
            try await self.music.setPodcastSaved(true, showId: try await podcast().id)
        } undo: {
            try await self.music.setPodcastSaved(false, showId: try await podcast().id)
        } state: {
            let id = try await podcast().id
            return [
                "saved podcasts": try await self.music.getSavedPodcasts(forceRefresh: true).contains { $0.id == id },
                "show page": try await self.music.getPodcastShow(browseId: id).isSubscribed,
            ]
        }

        try await self.roundTrip("youtube.watchLater") {
            try await self.youtube.addToWatchLater(videoId: LiveChecks.videoId)
        } undo: {
            try await self.youtube.removeFromWatchLater(videoId: LiveChecks.videoId)
        } state: {
            ["Watch Later": try await self.youtube.playlist(id: "WL").videos.contains { $0.videoId == LiveChecks.videoId }]
        }
    }

    // MARK: - Playlists

    private func deleteLeftoverPlaylists() async throws {
        for option in try await self.music.getAddToPlaylistOptions(videoId: LiveChecks.videoId).options
            where option.title.hasPrefix(Self.marker)
        {
            try await self.music.deletePlaylist(id: option.playlistId)
        }
    }

    private func expect(_ step: String, _ state: () async throws -> Bool) async throws {
        let missing = try await self.poll(true) { [step: try await state()] }
        if !missing.isEmpty { throw YTMusicError.parseError(message: "not seen: \(step)") }
    }

    private func musicPlaylist() async throws {
        try await self.checks.check("write.music.playlist", self.report, signedIn: true) {
            try await self.deleteLeftoverPlaylists()
            let title = "\(Self.marker) music"
            let first = LiveChecks.videoId, second = Self.otherVideoId
            let id = try await self.music.createPlaylist(title: title, privacyStatus: .private, videoIds: [first])
            do {
                func detail() async throws -> PlaylistDetail { try await self.music.getPlaylist(id: id).detail }
                func tracks() async throws -> [String] { try await detail().tracks.map(\.videoId) }
                try await self.expect("created") { try await tracks() == [first] }
                try await self.expect("in the library") {
                    try await self.music.getLibraryContent().playlists.contains { $0.title == title }
                }
                try await self.music.addSongToPlaylist(videoId: second, playlistId: id)
                try await self.expect("song added") { try await tracks() == [first, second] }
                try await self.music.renamePlaylist(id: id, title: "\(title) 2")
                try await self.expect("renamed") { try await detail().title == "\(title) 2" }
                try await self.music.setPlaylistDescription(id: id, description: "Automatic test")
                try await self.expect("description set") { try await detail().description?.contains("Automatic test") == true }
                guard let entry = try await detail().tracks.first(where: { $0.videoId == first }), let occurrence = entry.playlistSetVideoId else {
                    throw YTMusicError.parseError(message: "track without setVideoId")
                }
                try await self.music.removeSongFromPlaylist(videoId: first, setVideoId: occurrence, playlistId: id)
                try await self.expect("song removed") { try await tracks() == [second] }
                try await self.music.replacePlaylistSongs(id: id, with: [first])
                try await self.expect("songs replaced") { try await tracks() == [first] }
                // A song kept by the new list is added while its old entry is still there.
                try await self.music.replacePlaylistSongs(id: id, with: [second, first])
                try await self.expect("kept song replaced in order") { try await tracks() == [second, first] }
            } catch {
                try? await self.music.deletePlaylist(id: id)
                throw error
            }
            try await self.music.deletePlaylist(id: id)
            try await self.expect("deleted") {
                try await !self.music.getAddToPlaylistOptions(videoId: first).options.contains { $0.playlistId == id }
            }
            return (true, "created, edited and deleted")
        }
    }

    private func youtubePlaylist() async throws {
        try await self.checks.check("write.youtube.playlist", self.report, signedIn: true) {
            try await self.deleteLeftoverPlaylists()
            let first = LiveChecks.videoId, second = Self.ownVideoId
            let title = "\(Self.marker) youtube"
            guard let id = try await self.youtube.createPlaylist(title: title, isPrivate: true, videoId: first) else {
                try await self.deleteLeftoverPlaylists()
                throw YTMusicError.parseError(message: "no playlist id in the answer")
            }
            do {
                func videos() async throws -> Set<String> { Set(try await self.youtube.playlist(id: id).videos.map(\.videoId)) }
                try await self.expect("created") { try await videos() == [first] }
                try await self.expect("in the library") {
                    try await self.youtube.libraryPlaylists().contains { $0.playlistId == id && $0.title == title }
                }
                try await self.expect("in \"Save to\"") {
                    try await self.youtube.playlistOptions(for: first).contains { $0.playlistId == id && $0.containsVideo && $0.isPrivate }
                }
                try await self.youtube.add(videoId: second, toPlaylist: id)
                try await self.expect("video added") { try await videos() == [first, second] }
                try await self.youtube.remove(videoId: first, fromPlaylist: id)
                try await self.expect("video removed") { try await videos() == [second] }
            } catch {
                try? await self.music.deletePlaylist(id: id)
                throw error
            }
            try await self.music.deletePlaylist(id: id)
            return (true, "created, edited and deleted")
        }
    }

    // MARK: - Comments (on the account's own unlisted video)

    private func commentsPage() async throws -> YouTubeCommentsPage {
        guard let token = try await self.youtube.watchDetails(videoId: Self.ownVideoId).commentsContinuation else {
            throw YTMusicError.parseError(message: "no comments token")
        }
        return try await self.youtube.comments(token)
    }

    private func deleteOwnComments() async throws {
        for comment in try await self.commentsPage().comments where comment.isOwn && comment.text.hasPrefix(Self.marker) {
            if let action = comment.deleteAction { try await self.youtube.performCommentAction(action) }
        }
    }

    private func comments() async throws {
        try await self.checks.check("write.youtube.comments", self.report, signedIn: true) {
            try await self.deleteOwnComments()
            // Different each time: YouTube hides repeated comments as spam.
            let stamp = Date().formatted(.iso8601)
            let text = "\(Self.marker) \(stamp)", edited = "\(Self.marker) edited \(stamp)", answer = "\(Self.marker) reply \(stamp)"
            guard let params = try await self.commentsPage().createCommentParams else {
                throw YTMusicError.parseError(message: "no comment box")
            }
            guard try await self.youtube.postComment(text, params: params) != nil else {
                throw YTMusicError.parseError(message: "posted comment not in the answer")
            }
            do {
                func find(_ text: String) async throws -> YouTubeComment? {
                    try await self.commentsPage().comments.first { $0.isOwn && $0.text == text }
                }
                func get(_ text: String) async throws -> YouTubeComment {
                    guard let comment = try await find(text) else { throw YTMusicError.parseError(message: "comment lost") }
                    return comment
                }
                func act(_ name: String, _ action: String?) async throws {
                    guard let action else { throw YTMusicError.parseError(message: "comment without \(name) action") }
                    try await self.youtube.performCommentAction(action)
                }
                try await self.expect("comment posted") { try await find(text) != nil }
                try await act("like", try await get(text).likeAction)
                try await self.expect("comment liked") { try await find(text)?.rating == .like }
                try await act("unlike", try await get(text).unlikeAction)
                try await self.expect("comment like removed") { try await find(text)?.rating == .indifferent }
                guard let editParams = try await get(text).editParams else {
                    throw YTMusicError.parseError(message: "comment without edit params")
                }
                try await self.youtube.editComment(edited, params: editParams, isReply: false)
                try await self.expect("comment edited") { try await find(edited) != nil }

                guard let replyParams = try await get(edited).replyParams else {
                    throw YTMusicError.parseError(message: "comment without reply params")
                }
                guard try await self.youtube.postReply(answer, params: replyParams) != nil else {
                    throw YTMusicError.parseError(message: "posted reply not in the answer")
                }
                func findReply() async throws -> YouTubeComment? {
                    guard let token = try await find(edited)?.repliesContinuation else { return nil }
                    return try await self.youtube.comments(token).comments.first { $0.text.contains(answer) }
                }
                try await self.expect("reply posted") { try await findReply() != nil }
                try await act("delete (reply)", try await findReply()?.deleteAction)
                try await self.expect("reply deleted") { try await findReply() == nil }
                try await act("delete", try await get(edited).deleteAction)
                try await self.expect("comment deleted") { try await find(edited) == nil }
            } catch {
                try? await self.deleteOwnComments()
                throw error
            }
            return (true, "posted, liked, edited, answered and deleted")
        }
    }

    // MARK: - Histories

    private func searchHistory() async throws {
        let query = "spool live check"
        try await self.checks.check("write.music.searchHistory", self.report, signedIn: true) {
            func entry() async throws -> SearchSuggestion? {
                try await self.music.getSearchHistory().first { $0.query.lowercased() == query }
            }
            _ = try await self.music.search(query: query)
            try await self.expect("search recorded") { try await entry() != nil }
            guard let token = try await entry()?.feedbackToken else {
                throw YTMusicError.parseError(message: "history entry without removal token")
            }
            try await self.music.removeSearchHistory(feedbackTokens: [token])
            try await self.expect("search removed") { try await entry() == nil }
            return (true, "recorded and removed")
        }
    }

    /// After the players ran with this account: what they played must be in both histories.
    func playHistory() async throws {
        try await self.checks.check("account.music.playHistory", self.report, signedIn: true) {
            let missing = try await self.poll(true) {
                ["song": try await self.music.getHistory().sections.contains { section in
                    section.items.contains { $0.videoId == LiveChecks.videoId }
                }]
            }
            return (missing.isEmpty, missing.isEmpty ? "played song found" : "played song not found")
        }
        try await self.checks.check("write.youtube.history", self.report, signedIn: true) {
            func token() async throws -> String? { try await self.youtube.history().removalTokens[LiveChecks.videoId] }
            try await self.expect("video in the history") { try await token() != nil }
            guard let removal = try await token() else { throw YTMusicError.parseError(message: "no removal token") }
            try await self.youtube.removeFromHistory(token: removal)
            try await self.expect("video removed") { try await token() == nil }
            return (true, "played video found and removed")
        }
    }
}
