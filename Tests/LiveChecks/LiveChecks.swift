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
    /// Old, worldwide, with captions, lyrics and comments.
    static let videoId = "dQw4w9WgXcQ"
    static let channelId = "UCuAXFkgsw1L7xaCfnd5JJOw"

    @Test(.timeLimit(.minutes(25)))
    func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let report = LiveReport(url: URL(fileURLWithPath: try #require(environment["LIVE_REPORT_FILE"])))

        // Guest: what works without an account must keep working without one.
        let guestStore = WKWebsiteDataStore.nonPersistent()
        let guest = AuthStore(vault: InMemoryCookieVault(), dataStore: guestStore)
        try await self.checkMusicAPI(YTMusicClient(auth: guest, cache: APICache()), report)
        try await self.checkYouTubeAPI(YouTubeClient(auth: guest, cache: APICache()), report)

        // The test account, when the workflow provides its session.
        var playerStore = guestStore
        let sessionFile = environment["LIVE_SESSION_FILE"].map { URL(fileURLWithPath: $0) }
        if let sessionFile {
            let vault = InMemoryCookieVault()
            if let data = try? Data(contentsOf: sessionFile) { _ = vault.save(data) }
            let store = WKWebsiteDataStore.nonPersistent()
            let auth = AuthStore(vault: vault, dataStore: store)
            await auth.restore()
            if auth.state == .signedIn {
                try await self.checkAccount(auth, report)
            } else {
                try report.add(LiveResult(id: "account.session", status: .reconnect, detail: "no usable session cookie"))
            }
            if auth.state == .signedIn { playerStore = store }
        }

        try await self.checkTwice(report) { await LivePlayers.music(store: playerStore) }
        try await self.checkTwice(report) { await LivePlayers.youtube(store: playerStore) }

        // Google rotates cookies while the pages run: hand the fresh ones to the next run.
        if let sessionFile, playerStore !== guestStore,
           let data = AuthCookies.archive(await playerStore.httpCookieStore.allCookies())
        {
            try data.write(to: sessionFile, options: .atomic)
        }
        try report.finish()
    }

    // MARK: - Running checks

    /// One request-level check, tried again once before it counts.
    private func check(
        _ id: String,
        _ report: LiveReport,
        signedIn: Bool = false,
        _ body: () async throws -> (Bool, String)
    ) async throws {
        var result = LiveResult(id: id, status: .unknown, detail: "not run")
        for attempt in 1 ... 2 {
            do {
                let (ok, detail) = try await body()
                result = LiveResult(id: id, status: ok ? .ok : .broken, detail: detail)
            } catch {
                result = LiveReport.result(id, for: error, signedIn: signedIn)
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
        try await self.check("youtube.handle", report) {
            let found = try await youtube.channelId(forHandle: "@RickAstleyYT") == Self.channelId
            return (found, "resolved=\(found)")
        }
    }

    // MARK: - Test account (reads)

    /// The account starts empty, so most of these only prove that the signed requests are accepted
    /// and parse without an error.
    private func checkAccount(_ auth: AuthStore, _ report: LiveReport) async throws {
        let music = YTMusicClient(auth: auth, cache: APICache())
        let youtube = YouTubeClient(auth: auth, cache: APICache())

        try await self.check("account.session", report, signedIn: true) {
            let accounts = try await music.fetchAccountsList().accounts
            return (!accounts.isEmpty, "accounts=\(accounts.count)")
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
