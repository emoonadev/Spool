import Foundation
import Testing
import WebKit
#if os(iOS)
@testable import KasetiOS
#else
@testable import Spool
#endif

/// Runs the app's real clients, parsers and players against YouTube and writes a report.
///
/// Meant for GitHub runners (`live-checks.yml`). It is skipped without `LIVE_REPORT_FILE`. Do not
/// run the Mac target on a computer where Spool is used: the test host is the app itself, with its
/// settings and Keychain.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LIVE_REPORT_FILE"] != nil))
@MainActor
struct LiveChecks {
    /// `LIVE_ONLY`: a regular expression; only the checks whose id matches run.
    private static let only = ProcessInfo.processInfo.environment["LIVE_ONLY"].flatMap { $0.isEmpty ? nil : $0 }

    static func isSelected(_ id: String) -> Bool {
        self.only.map { id.range(of: $0, options: .regularExpression) != nil } ?? true
    }

    /// The only account the signed-in checks may touch: they like, subscribe, edit playlists and
    /// comment. Any other session stops at `account.session`.
    static let testAccountHandle = "@spool-live-check-app"

    /// Old, worldwide, with captions, lyrics and comments.
    static let videoId = "dQw4w9WgXcQ"
    static let channelId = "UCuAXFkgsw1L7xaCfnd5JJOw"

    @Test(.timeLimit(.minutes(50)))
    func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let report = LiveReport(url: URL(fileURLWithPath: try #require(environment["LIVE_REPORT_FILE"])))

        // Guest: what works without an account must keep working without one.
        let guestStore = WKWebsiteDataStore.nonPersistent()
        let guest = AuthStore(vault: InMemoryCookieVault(), dataStore: guestStore)
        try await self.checkMusicAPI(YTMusicClient(auth: guest, cache: APICache()), report)
        try await self.checkYouTubeAPI(YouTubeClient(auth: guest, cache: APICache()), report)
        try await self.checkMusicPages(YTMusicClient(auth: guest, cache: APICache()), report)
        try await self.checkYouTubePages(YouTubeClient(auth: guest, cache: APICache()), report)
        try await self.check("lyrics.lrclib", report) {
            let found = await LRCLibClient.search(title: "Never Gonna Give You Up", artist: "Rick Astley", duration: 213)
            return (found.isAvailable, "available=\(found.isAvailable)")
        }

        // The test account, when the workflow provides its session.
        var playerStore = guestStore
        var writes: LiveAccountWrites?
        let sessionFile = environment["LIVE_SESSION_FILE"].map { URL(fileURLWithPath: $0) }
        if let sessionFile {
            let vault = InMemoryCookieVault()
            if let data = try? Data(contentsOf: sessionFile) { _ = vault.save(data) }
            let store = WKWebsiteDataStore.nonPersistent()
            let auth = AuthStore(vault: vault, dataStore: store)
            await auth.restore()
            if auth.state == .signedIn {
                self.account.auth = auth
                try await self.checkAccount(auth, report)
                if report.results.contains(where: { $0.id == "account.session" && $0.status == .ok }) {
                    // Not `auth.state`: the app signs out on any refused request.
                    playerStore = store
                    writes = LiveAccountWrites(auth: auth, checks: self, report: report)
                    try await writes?.run()
                }
            } else {
                try report.add(LiveResult(id: "account.session", status: .reconnect, detail: "no usable session cookie"))
            }
        }

        if Self.isSelected("musicPlayer") {
            try await self.checkTwice(report) { await LivePlayers.music(store: playerStore) }
        }
        if Self.isSelected("youtubePlayer") {
            try await self.checkTwice(report) { await LivePlayers.youtube(store: playerStore) }
        }
        try await writes?.playHistory()

        // Google rotates cookies while the pages run: hand the fresh ones to the next run.
        if let sessionFile, playerStore !== guestStore,
           let data = AuthCookies.archive(await playerStore.httpCookieStore.allCookies())
        {
            try data.write(to: sessionFile, options: .atomic)
        }
        try report.finish()
    }

    // MARK: - Running checks

    /// The signed-in test account's store, for `sessionWorks`.
    private final class Account { var auth: AuthStore? }
    private let account = Account()

    private func sessionWorks() async -> Bool {
        guard let auth = self.account.auth else { return false }
        let accounts = try? await YTMusicClient(auth: auth, cache: APICache()).fetchAccountsList().accounts
        return accounts?.isEmpty == false
    }

    /// One request-level check, tried again once before it counts.
    func check(
        _ id: String,
        _ report: LiveReport,
        signedIn: Bool = false,
        _ body: () async throws -> (Bool, String)
    ) async throws {
        guard id == "account.session" || Self.isSelected(id) else { return }
        var result = LiveResult(id: id, status: .unknown, detail: "not run")
        for attempt in 1 ... 2 {
            do {
                let (ok, detail) = try await body()
                result = LiveResult(id: id, status: ok ? .ok : .broken, detail: detail)
            } catch {
                result = LiveReport.result(id, for: error, signedIn: signedIn)
                // One refused request does not mean the session is over: ask before saying so.
                if result.status == .reconnect, id != "account.session", await self.sessionWorks() {
                    result = LiveResult(id: id, status: .broken, detail: "refused (401/403) although the session works")
                }
            }
            if result.status == .ok || result.status == .reconnect { break }
            if attempt == 1 { try await Task.sleep(for: .seconds(5)) }
        }
        try report.add(result)
    }

    /// A page scenario, played again in a new web view when something broke: only what fails
    /// both times is reported as broken.
    private func checkTwice(_ report: LiveReport, _ scenario: () async -> [LiveResult]) async throws {
        var results = await scenario()
        if results.contains(where: { $0.status == .broken }) {
            let second = Dictionary(await scenario().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            results = results.map { $0.status == .broken ? (second[$0.id] ?? $0) : $0 }
        }
        for result in results { try report.add(result) }
    }

    // MARK: - API and parsers

    private func checkMusicAPI(_ music: YTMusicClient, _ report: LiveReport) async throws {
        for type in [PaginatedContentType.home, .explore, .charts, .moodsAndGenres, .newReleases] {
            try await self.check("music.\(type)", report) {
                let page = try await music.page(type, forceRefresh: true)
                return (!page.sections.isEmpty, "sections=\(page.sections.count)")
            }
        }
        try await self.check("music.suggestions", report) {
            let found = try await music.getSearchSuggestions(query: "daft")
            return (!found.isEmpty, "suggestions=\(found.count)")
        }
        for filter in SearchFilter.allCases {
            try await self.check("music.search.\(filter.rawValue)", report) {
                let found = try await music.search(query: "never gonna give you up", filter: filter)
                return (!found.items.isEmpty && found.items.allSatisfy { !$0.title.isEmpty }, "items=\(found.items.count)")
            }
        }
        try await self.check("music.search.songDetails", report) {
            let songs = try await music.search(query: "never gonna give you up", filter: .songs).songs
            let complete = songs.filter { !$0.title.isEmpty && !$0.artists.isEmpty && !$0.videoId.isEmpty }
            return (complete.count >= 5, "complete=\(complete.count)/\(songs.count)")
        }
        try await self.check("music.artist", report) {
            guard let artist = try await music.search(query: "Rick Astley", filter: .artists).artists.first else {
                return (false, "no artist in search")
            }
            let page = try await music.getArtist(id: artist.id)
            return (!page.songs.isEmpty && !page.albums.isEmpty, "songs=\(page.songs.count) albums=\(page.albums.count)")
        }
        try await self.check("music.album", report) {
            guard let album = try await music.search(query: "Whenever You Need Somebody", filter: .albums).albums.first else {
                return (false, "no album in search")
            }
            let page = try await music.getPlaylist(id: album.id)
            return (!page.detail.tracks.isEmpty, "tracks=\(page.detail.tracks.count)")
        }
        try await self.check("music.song", report) {
            let song = try await music.getSong(videoId: Self.videoId)
            return (!song.title.isEmpty && !song.artists.isEmpty, "artists=\(song.artists.count)")
        }
        try await self.check("music.lyrics", report) {
            let available = try await music.getLyrics(videoId: Self.videoId).isAvailable
            return (available, "available=\(available)")
        }
        try await self.check("music.publishDate", report) {
            let found = try await music.getPublishDate(videoId: Self.videoId) != nil
            return (found, "found=\(found)")
        }
        try await self.check("music.podcasts", report) {
            _ = try await music.getPodcasts()
            return (true, "page found")
        }
    }

    private func checkYouTubeAPI(_ youtube: YouTubeClient, _ report: LiveReport) async throws {
        for filter in YouTubeSearchFilter.allCases {
            try await self.check("youtube.search.\(filter.rawValue)", report) {
                let found = try await youtube.search(query: "music", filter: filter)
                return (found.items.count >= 5, "items=\(found.items.count)")
            }
        }
        try await self.check("youtube.suggestions", report) {
            let found = try await youtube.searchSuggestions(for: "daft")
            return (!found.isEmpty, "suggestions=\(found.count)")
        }
        for destination in YouTubeDestination.allCases {
            try await self.check("youtube.destination.\(destination.rawValue)", report) {
                let feed = try await youtube.destination(destination, forceRefresh: true)
                return (!feed.isEmpty, "videos=\(feed.videos.count)")
            }
        }
        try await self.check("youtube.shorts", report) {
            let found = try await youtube.shorts(forceRefresh: true).shorts
            return (!found.isEmpty, "shorts=\(found.count)")
        }
        try await self.check("youtube.watch", report) {
            let page = try await youtube.watchDetails(videoId: Self.videoId)
            return (page.title != nil && page.channel != nil && !page.related.isEmpty, "related=\(page.related.count)")
        }
        try await self.check("youtube.comments", report) {
            guard let token = try await youtube.watchDetails(videoId: Self.videoId).commentsContinuation else {
                return (false, "no comments token")
            }
            let page = try await youtube.comments(token)
            return (!page.comments.isEmpty && !page.sorts.isEmpty, "comments=\(page.comments.count) sorts=\(page.sorts.count)")
        }
        try await self.check("youtube.channel.videos", report) {
            let (page, videos) = try await youtube.channelVideos(id: Self.channelId)
            return (page != nil && !videos.isEmpty, "videos=\(videos.videos.count)")
        }
        try await self.check("youtube.channel.playlists", report) {
            let found = try await youtube.channelPlaylists(id: Self.channelId).playlists
            return (!found.isEmpty, "playlists=\(found.count)")
        }
        try await self.check("youtube.channel.shorts", report) {
            let page = try await youtube.channelVideos(id: Self.channelId).page
            let found = try await youtube.channelShorts(id: Self.channelId, params: page?.tabParams[.shorts]).shorts
            return (page?.tabParams[.shorts] != nil && !found.isEmpty, "shorts=\(found.count)")
        }
        try await self.check("youtube.handle", report) {
            let found = try await youtube.channelId(forHandle: "@RickAstleyYT") == Self.channelId
            return (found, "resolved=\(found)")
        }
    }

    // MARK: - Second pages and deeper pages

    /// Checks a page's continuation: there must be one, and it must bring something.
    private func checkMore(_ id: String, _ report: LiveReport, _ body: () async throws -> Int?) async throws {
        try await self.check(id, report) {
            guard let count = try await body() else { return (false, "no continuation token") }
            return (count > 0, "more=\(count)")
        }
    }

    private func checkMusicPages(_ music: YTMusicClient, _ report: LiveReport) async throws {
        try await self.checkMore("music.search.more", report) {
            guard let token = try await music.search(query: "love", filter: .songs).continuationToken else { return nil }
            return try await music.getSearchContinuation(token: token).items.count
        }
        try await self.checkMore("music.playlist.more", report) {
            // Not every playlist has a second page: the first long one in the results.
            for playlist in try await music.search(query: "top 500 songs", filter: .playlists).playlists.prefix(6) {
                if let token = try await music.getPlaylist(id: playlist.id).continuationToken {
                    return try await music.getPlaylistContinuation(token: token).tracks.count
                }
            }
            return nil
        }
        try await self.check("music.moodCategory", report) {
            let items = try await music.page(.moodsAndGenres).sections.flatMap(\.items)
            guard let mood = items.lazy.compactMap({ $0.playlist?.resolvedMoodCategoryEndpoint }).first else {
                return (false, "no category on the moods page")
            }
            let page = try await music.getMoodCategory(browseId: mood.browseId, params: mood.params)
            return (!page.sections.isEmpty, "sections=\(page.sections.count)")
        }
        func artist() async throws -> ArtistDetail {
            guard let found = try await music.search(query: "Daft Punk", filter: .artists).artists.first else {
                throw YTMusicError.parseError(message: "no artist in search")
            }
            return try await music.getArtist(id: found.id)
        }
        try await self.check("music.artist.allSongs", report) {
            let page = try await artist()
            guard let browseId = page.songsBrowseId else { return (false, "no link to all songs") }
            let songs = try await music.getArtistSongs(browseId: browseId, params: page.songsParams)
            return (songs.count > page.songs.count, "songs=\(songs.count)")
        }
        try await self.check("music.artist.allAlbums", report) {
            guard let more = try await artist().moreEndpoints[.albums] else { return (false, "no \"See all\" on albums") }
            let items = try await music.browseSections(browseId: more.browseId, params: more.params).sections.flatMap(\.items)
            return (!items.isEmpty, "albums=\(items.count)")
        }
        try await self.check("music.podcast.show", report) {
            // Search also returns small shows with a single page: the first long one.
            let shows = try await music.search(query: "TED Talks Daily", filter: .podcasts).podcastShows.filter(\.hasNavigableId)
            for show in shows.prefix(6) {
                let page = try await music.getPodcastShow(browseId: show.id)
                guard let token = page.continuationToken else { continue }
                let more = try await music.getPodcastEpisodesContinuation(token: token).episodes.count
                return (!page.episodes.isEmpty && more > 0, "episodes=\(page.episodes.count) more=\(more)")
            }
            return (false, "shows=\(shows.count), none with a second page")
        }
    }

    private func checkYouTubePages(_ youtube: YouTubeClient, _ report: LiveReport) async throws {
        try await self.checkMore("youtube.search.more", report) {
            guard let token = try await youtube.search(query: "music").continuation else { return nil }
            return try await youtube.searchContinuation(token).items.count
        }
        try await self.checkMore("youtube.shorts.more", report) {
            guard let token = try await youtube.shorts().continuation else { return nil }
            return try await youtube.shortsContinuation(token).shorts.count
        }
        try await self.checkMore("youtube.watch.more", report) {
            guard let token = try await youtube.watchDetails(videoId: Self.videoId).relatedContinuation else { return nil }
            return try await youtube.relatedContinuation(token).videos.count
        }
        func comments() async throws -> YouTubeCommentsPage {
            guard let token = try await youtube.watchDetails(videoId: Self.videoId).commentsContinuation else {
                throw YTMusicError.parseError(message: "no comments token")
            }
            return try await youtube.comments(token)
        }
        try await self.checkMore("youtube.comments.more", report) {
            guard let token = try await comments().continuation else { return nil }
            return try await youtube.comments(token).comments.count
        }
        try await self.checkMore("youtube.comments.newest", report) {
            guard let token = try await comments().sorts.first(where: { !$0.isSelected })?.continuation else { return nil }
            return try await youtube.comments(token).comments.count
        }
        try await self.checkMore("youtube.comments.replies", report) {
            guard let token = try await comments().comments.lazy.compactMap(\.repliesContinuation).first else { return nil }
            return try await youtube.comments(token).comments.count
        }
        try await self.checkMore("youtube.channel.videos.more", report) {
            guard let token = try await youtube.channelVideos(id: Self.channelId).videos.continuation else { return nil }
            return try await youtube.feedContinuation(token).videos.count
        }
        try await self.checkMore("youtube.channel.shorts.more", report) {
            guard let token = try await youtube.channelShorts(id: Self.channelId).continuation else { return nil }
            return try await youtube.channelShortsContinuation(token).shorts.count
        }
        try await self.check("youtube.playlist", report) {
            guard let playlist = try await youtube.channelPlaylists(id: Self.channelId).playlists.first else {
                return (false, "no playlist on the channel")
            }
            let page = try await youtube.playlist(id: playlist.playlistId)
            return (!page.videos.isEmpty && !page.playlist.title.isEmpty, "videos=\(page.videos.count)")
        }
        try await self.checkMore("youtube.playlist.more", report) {
            // The channel's uploads, as a playlist: always longer than one page.
            guard let token = try await youtube.playlist(id: "UU" + Self.channelId.dropFirst(2)).continuation else { return nil }
            return try await youtube.feedContinuation(token).videos.count
        }
    }

    // MARK: - Test account (reads)

    /// Signed requests are accepted and parse without an error. Most lists are empty here:
    /// `LiveAccountWrites` fills each one, checks that it shows, and empties it again.
    private func checkAccount(_ auth: AuthStore, _ report: LiveReport) async throws {
        let music = YTMusicClient(auth: auth, cache: APICache())
        let youtube = YouTubeClient(auth: auth, cache: APICache())

        try await self.check("account.session", report, signedIn: true) {
            let list = try await music.fetchAccountsList()
            // Google ends a session without refusing the request.
            if list.isSignedOut { throw YTMusicError.authExpired }
            let handle = (list.selectedAccount ?? list.accounts.first)?.handle
            guard handle?.caseInsensitiveCompare(Self.testAccountHandle) == .orderedSame else {
                throw LiveWrongAccount()
            }
            return (!list.accounts.isEmpty, "accounts=\(list.accounts.count)")
        }
        // The session is over: every other read would fail for the same reason.
        guard report.results.last?.status == .ok else { return }

        func read(_ id: String, _ body: () async throws -> Int) async throws {
            try await self.check("account.\(id)", report, signedIn: true) { (true, "entries=\(try await body())") }
        }
        try await read("music.library") { try await music.getLibraryContent().playlists.count }
        try await read("music.likedSongs") { try await music.getLikedSongs().songs.count }
        try await read("music.history") { try await music.getHistory().sections.count }
        try await read("music.subscriptions") { try await music.getSubscribedArtists().count }
        try await read("music.savedPodcasts") { try await music.getSavedPodcasts().count }
        try await read("music.playlistOptions") { try await music.getAddToPlaylistOptions(videoId: Self.videoId).options.count }
        try await read("youtube.subscriptions") { try await youtube.subscriptions().videos.count }
        try await read("youtube.channels") { try await youtube.subscribedChannels().count }
        try await read("youtube.history") { try await youtube.history().videos.count }
        // A guest's second page is empty.
        try await self.check("account.music.home.more", report, signedIn: true) {
            _ = try await music.page(.home, forceRefresh: true)
            let more = try await music.continuation(for: .home)
            return (more?.isEmpty == false, more.map { "sections=\($0.count)" } ?? "no continuation token")
        }
        try await self.check("account.youtube.home", report, signedIn: true) {
            let home = try await youtube.home(forceRefresh: true)
            return (!home.feed.isEmpty && !home.chips.isEmpty, "videos=\(home.feed.videos.count) topics=\(home.chips.count)")
        }
        try await self.check("account.youtube.home.more", report, signedIn: true) {
            guard let token = try await youtube.home().feed.continuation else { return (false, "no continuation token") }
            let more = try await youtube.feedContinuation(token).videos.count
            return (more > 0, "more=\(more)")
        }
        try await read("youtube.playlists") { try await youtube.libraryPlaylists().count }
        try await self.check("account.youtube.actions", report, signedIn: true) {
            let page = try await youtube.watchDetails(videoId: Self.videoId)
            guard let token = page.commentsContinuation else { return (false, "no comments token") }
            let comments = try await youtube.comments(token)
            let canComment = comments.createCommentParams != nil
            let canLike = comments.comments.contains { $0.likeAction != nil }
            let canReply = comments.comments.contains { $0.replyParams != nil }
            return (
                page.likeStatus != nil && page.isSubscribed != nil && canComment && canLike && canReply,
                "rating=\(page.likeStatus != nil) subscription=\(page.isSubscribed != nil) comment=\(canComment) like=\(canLike) reply=\(canReply)"
            )
        }
    }
}
