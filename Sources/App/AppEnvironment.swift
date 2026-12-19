import Foundation
import Observation
import WebKit

/// Owns the long-lived services.
@MainActor
@Observable
final class AppEnvironment {
    /// The one instance: the app's scene and the intents, which the system can run before any
    /// window exists, have to share the same player.
    static let shared = AppEnvironment()

    let accounts: AccountRegistry
    let auth: AuthStore
    let client: YTMusicClient
    /// Regular YouTube (the YouTube source), signed with the same Google session.
    let youtube: YouTubeClient
    /// YouTube home, loaded once and kept across source switches.
    let youtubeHome: YouTubeHomeModel
    /// Details and Up Next of the playing video.
    let youtubeWatch: YouTubeWatchModel
    /// YouTube search, kept across source switches.
    let youtubeSearch: YouTubeSearchModel
    let youtubeSubscriptions: YouTubeSubscriptionsModel
    let youtubeExplore: YouTubeExploreModel
    let youtubeHistory: YouTubeHistoryModel
    let youtubeLibrary: YouTubeLibraryModel
    let youtubeShorts: YouTubeShortsModel
    let player: WebPlayer
    /// The video engine (YouTube source). Never plays at the same time as `player`.
    let youtubePlayer: YouTubePlayer
    let mixes = ArtistMixLibrary()
    let newReleases = NewReleaseWatcher()
    let listening = ListeningHistory()
    #if os(macOS)
    @ObservationIgnored let trackNotifier = TrackChangeNotifier()
    #endif
    private let accountSwitcher = AccountSwitcher()
    @ObservationIgnored private var restoreTask: Task<Void, Never>?

    /// Photo of the selected account, for the navigation bar button.
    private(set) var accountAvatarURL: URL?
    /// Name of the selected account (macOS sidebar footer).
    private(set) var accountName: String?

    /// The service being browsed. Switching it only changes the screens: playback keeps going.
    var source: AppSource {
        didSet {
            guard self.source != oldValue else { return }
            self.source.save(to: self.defaults)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Which engine played last: it owns Now Playing, the lock screen and the media keys.
    enum ActiveMedia: Equatable {
        case music, video
    }

    private(set) var activeMedia: ActiveMedia = .music {
        didSet {
            guard self.activeMedia != oldValue else { return }
            self.player.yieldsSystemControls = self.activeMedia == .video
            self.youtubePlayer.ownsSystemControls = self.activeMedia == .video
        }
    }

    /// The video watch screen.
    var isVideoPresented = false

    /// A channel or playlist to open on the YouTube navigation stack on screen (from the watch
    /// screen, a menu); the shell pushes it and clears this.
    var pendingYouTubeRoute: YouTubeRoute?

    func openYouTube(_ route: YouTubeRoute) {
        self.isVideoPresented = false
        self.source = .youtube
        self.pendingYouTubeRoute = route
    }

    /// Plays a playlist from `index`: its videos come first in Up Next, in order.
    func playPlaylist(_ videos: [YouTubeVideo], title: String, startingAt index: Int = 0, shuffled: Bool = false) {
        var queue = videos
        if shuffled { queue.shuffle() }
        guard queue.indices.contains(index) else { return }
        self.youtubeWatch.setQueue(queue, title: title)
        self.playVideo(queue[index])
    }

    /// Opens a YouTube link: a video plays, a short opens the Shorts pager, a channel or a
    /// playlist opens its page. Returns false for a link that leads nowhere (an unknown handle).
    @discardableResult
    func open(_ link: YouTubeLink) async -> Bool {
        switch link {
        case let .video(id, startAt):
            self.source = .youtube
            self.playVideo(YouTubeVideo(linkedId: id), startAt: startAt)
        case let .short(id):
            self.openShorts(at: YouTubeVideo(linkedId: id, isShort: true))
        case let .channel(id):
            self.openYouTube(.channel(id: id, name: nil))
        case let .playlist(id):
            self.openYouTube(.playlist(id: id, title: nil))
        case let .handle(handle):
            guard let id = try? await self.youtube.channelId(forHandle: handle) else { return false }
            self.openYouTube(.channel(id: id, name: nil))
        }
        return true
    }

    /// A URL handed to the app (`spool://`): opened when it is a YouTube link.
    func handleOpenURL(_ url: URL) {
        guard let link = YouTubeLink(url: url) else { return }
        Task {
            if await !self.open(link) { self.player.showNotice(String(localized: "This link can't be opened.")) }
        }
    }

    /// The video "Save to Playlist…" was asked for: the shell shows the playlist sheet.
    var videoToSave: YouTubeVideo?

    /// The song, playlist or album "Add to Playlist…" was asked for: the screen in front shows
    /// the sheet (`addToPlaylistSheet`).
    var addToPlaylistSource: AddToPlaylistSource?

    /// Adds a video to Watch Later, with a short confirmation.
    func saveToWatchLater(_ video: YouTubeVideo) async {
        do {
            try await self.youtube.addToWatchLater(videoId: video.videoId)
            self.player.showNotice(String(localized: "Saved to Watch Later"))
        } catch {
            self.player.showNotice(String(localized: "Couldn't save to Watch Later"))
        }
    }

    /// The pager (by its model) that is on screen and plays its short, `nil` when none is: the Shorts section's
    /// and a channel's can both exist, and the one that appears last owns playback.
    var activeShortsPager: ObjectIdentifier?

    /// The Shorts pager is on screen and plays its short: an ended short loops.
    var isShortsPagerActive: Bool { self.activeShortsPager != nil }

    /// Makes `pager` the one that is on screen.
    func activateShortsPager(_ pager: ObjectIdentifier) { self.activeShortsPager = pager }

    /// Clears the active pager if it is still `pager`; `false` when another pager took over and nothing was cleared.
    @discardableResult
    func deactivateShortsPager(_ pager: ObjectIdentifier) -> Bool {
        guard self.activeShortsPager == pager else { return false }
        self.activeShortsPager = nil
        return true
    }

    /// A short tapped outside the pager (Home's Shorts shelf): the shell shows the pager, which
    /// starts on it and clears this.
    var pendingShort: YouTubeVideo?

    func openShorts(at short: YouTubeVideo) {
        self.isVideoPresented = false
        self.source = .youtube
        self.pendingShort = short
    }

    /// macOS: the video plays in a floating window over every app (`MacPictureInPicture`).
    var isPictureInPicture = false

    /// Picture in Picture. iOS: the system's, asked of the page's video (WebKit). macOS: a
    /// floating window that takes the video; the watch screen closes meanwhile.
    func togglePictureInPicture() {
        #if os(iOS)
        self.youtubePlayer.enterPictureInPicture()
        #else
        if !self.isPictureInPicture { self.isVideoPresented = false }
        self.isPictureInPicture.toggle()
        #endif
    }

    /// The video fills the window (macOS: window full screen, sidebar and player bar hidden).
    var isVideoFullScreen = false

    /// A video is what plays (or is paused): the shared transport acts on it.
    var isVideoActive: Bool {
        self.activeMedia == .video && self.youtubePlayer.state.videoId != nil
    }

    // MARK: - Transport of the active engine (menu bar, space bar, player bar)

    func togglePlayback() {
        if self.isVideoActive { self.youtubePlayer.togglePlayPause() } else { self.player.togglePlayPause() }
    }

    func skipToNext() {
        if self.isVideoActive { self.playNextVideo() } else { self.player.next() }
    }

    func skipToPrevious() {
        if self.isVideoActive { self.playPreviousVideo() } else { self.player.previous() }
    }

    func seek(by seconds: TimeInterval) {
        if self.isVideoActive {
            self.youtubePlayer.skip(by: seconds)
        } else {
            self.player.seek(to: max(0, self.player.state.position() + seconds))
        }
    }

    func seek(to seconds: TimeInterval) {
        if self.isVideoActive { self.youtubePlayer.seek(to: seconds) } else { self.player.seek(to: seconds) }
    }

    /// One volume for both engines (macOS; iOS uses the system volume).
    func setVolume(_ value: Double) {
        self.player.setVolume(value)
        self.youtubePlayer.setVolume(self.player.volume)
    }

    /// Full-screen Now Playing. Lives here so any screen can open it (e.g. cover quick-play).
    var isNowPlayingPresented = false

    /// Bumped after the user's library changes (playlist created, renamed, deleted) so the
    /// Library screen reloads.
    var libraryRevision = 0

    /// Last song liked by an intent, so an open Now Playing shows the heart.
    var likedFromOutside: String?

    /// Bumped after every switch of Google account or channel, so screens showing personal
    /// content (and the account pickers) reload.
    private(set) var accountRevision = 0

    /// Who the API currently answers for: changes on sign-in, sign-out and account switches.
    var contentScope: String { "\(self.auth.state)-\(self.accountRevision)" }

    /// `contentScope` and the state of the library: also changes when a playlist is created,
    /// renamed or deleted.
    var libraryScope: String { "\(self.contentScope)-\(self.libraryRevision)" }

    var isPlaybackDebugPresented = false

    /// Presents the sign-in sheet. Each presentation signs in to a fresh data store, so it
    /// adds an account; a cancelled sign-in throws that store away.
    var isLoginPresented = false {
        didSet {
            guard self.isLoginPresented != oldValue else { return }
            if self.isLoginPresented {
                // A plain "Sign in" while the active account's session is gone renews it.
                if self.reauthAccountID == nil, !self.addsNewAccount, self.auth.state == .signedOut {
                    self.reauthAccountID = self.accounts.activeID
                }
                self.addsNewAccount = false
                self.loginAccountID = self.reauthAccountID ?? UUID()
            } else if let id = self.loginAccountID {
                self.loginAccountID = nil
                if id != self.reauthAccountID {
                    Task { await AccountRegistry.removeDataStore(id) }
                }
                self.reauthAccountID = nil
            }
        }
    }

    /// Set while the sign-in sheet renews the session of an existing account (in its own store).
    @ObservationIgnored private var reauthAccountID: UUID?

    @ObservationIgnored private var addsNewAccount = false

    /// The active account's session expired: sign in again into that account's store.
    func signInAgain() {
        self.reauthAccountID = self.accounts.activeID
        self.isLoginPresented = true
    }

    /// Signs in to another Google account, kept alongside the existing ones.
    func addAccount() {
        self.addsNewAccount = true
        self.isLoginPresented = true
    }

    /// The data store of the sign-in in progress.
    @ObservationIgnored private(set) var loginAccountID: UUID?
    var loginDataStore: WKWebsiteDataStore {
        let id = self.loginAccountID ?? UUID()
        self.loginAccountID = id
        return AccountRegistry.dataStore(for: id)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.source = AppSource.stored(in: defaults)
        let accounts = AccountRegistry()
        self.accounts = accounts
        let auth = AuthStore(vault: accounts.activeVault, dataStore: accounts.activeDataStore)
        self.auth = auth
        self.client = YTMusicClient(auth: auth)
        self.youtube = YouTubeClient(auth: auth)
        self.youtubeHome = YouTubeHomeModel(client: self.youtube)
        self.youtubeWatch = YouTubeWatchModel(client: self.youtube)
        self.youtubeSearch = YouTubeSearchModel(client: self.youtube)
        self.youtubeSubscriptions = YouTubeSubscriptionsModel(client: self.youtube)
        self.youtubeExplore = YouTubeExploreModel(client: self.youtube)
        self.youtubeHistory = YouTubeHistoryModel(client: self.youtube)
        self.youtubeLibrary = YouTubeLibraryModel(client: self.youtube)
        self.youtubeShorts = YouTubeShortsModel(client: self.youtube)
        self.player = WebPlayer(dataStore: { accounts.activeDataStore })
        self.youtubePlayer = YouTubePlayer(dataStore: { accounts.activeDataStore })
        self.client.brandIdProvider = { accounts.active?.brandId }
        self.youtube.brandIdProvider = { accounts.active?.brandId }
        let listening = self.listening
        #if os(macOS)
        let trackNotifier = self.trackNotifier
        self.player.onStateChange = { state, date in
            listening.playbackChanged(state, at: date)
            trackNotifier.playbackChanged(state)
        }
        #else
        self.player.onStateChange = { state, date in listening.playbackChanged(state, at: date) }
        #endif
        self.observePlayers()
    }

    // MARK: - Music / video arbitration

    /// Plays a YouTube video: music pauses, the video takes the system controls.
    func playVideo(_ video: YouTubeVideo, opensWatchScreen: Bool = true, startAt position: TimeInterval? = nil) {
        if self.player.state.isPlaying { self.player.pause() }
        if self.youtubePlayer.state.videoId != video.videoId {
            self.youtubeWatch.leaving(self.currentVideo)
        }
        self.activeMedia = .video
        self.youtubePlayer.play(video, at: position)
        if opensWatchScreen { self.isVideoPresented = true }
    }

    /// The playing video, with the details the page or the watch page know.
    var currentVideo: YouTubeVideo? {
        let state = self.youtubePlayer.state
        guard let id = state.videoId else { return nil }
        return state.video ?? YouTubeVideo(
            videoId: id, title: state.title ?? "", channelName: state.channelName,
            thumbnailURL: state.thumbnailURL, isLive: state.isLive
        )
    }

    /// The first Up Next video (next button, lock screen, autoplay).
    func playNextVideo() {
        guard let next = self.youtubeWatch.nextVideo else { return }
        self.playVideo(next, opensWatchScreen: false)
    }

    /// Back to the start past the first seconds, else the video watched before.
    func playPreviousVideo() {
        if self.youtubePlayer.state.position(at: Date()) > 3 || self.youtubeWatch.history.isEmpty {
            self.youtubePlayer.seek(to: 0)
            return
        }
        guard let previous = self.youtubeWatch.popPrevious() else { return }
        self.activeMedia = .video
        self.youtubePlayer.play(previous)
    }

    /// A tap on a video: plays it, or only reopens the watch screen when it is already loaded.
    func openVideo(_ video: YouTubeVideo) {
        guard self.youtubePlayer.state.videoId == video.videoId else {
            self.playVideo(video)
            return
        }
        self.isVideoPresented = true
    }

    /// Closes the video for good (the watch screen's close button): music gets the controls back.
    func stopVideo() {
        self.isVideoPresented = false
        self.isPictureInPicture = false
        self.youtubePlayer.stop()
        self.youtubeWatch.reset()
        self.activeMedia = .music
    }

    /// Whichever engine starts playing pauses the other one, wherever the start came from
    /// (a tap, the lock screen, an intent, the page itself). Only a start counts: an engine
    /// still reporting "playing" while its pause is on the way must not take the controls back.
    private func observePlayers() {
        let musicChanged = self.player.onStateChange
        self.player.onStateChange = { [weak self] state, date in
            musicChanged?(state, date)
            guard let self else { return }
            defer { self.musicWasPlaying = state.isPlaying }
            guard state.isPlaying, !self.musicWasPlaying else { return }
            if self.youtubePlayer.state.isPlaying { self.youtubePlayer.pause() }
            self.activeMedia = .music
        }
        self.youtubePlayer.onStateChange = { [weak self] state in
            guard let self else { return }
            if state.videoId != self.watchedVideoId {
                self.watchedVideoId = state.videoId
                Task { await self.youtubeWatch.videoChanged(to: state.videoId) }
            }
            if state.hasEnded, !self.videoHadEnded, !state.isAd {
                if self.isShortsPagerActive {
                    // A short loops, as on YouTube: the next one is a swipe away.
                    self.youtubePlayer.seek(to: 0)
                    self.youtubePlayer.resume()
                } else if self.youtubeWatch.autoplay {
                    self.playNextVideo()
                }
            }
            self.videoHadEnded = state.hasEnded
            defer { self.videoWasPlaying = state.isPlaying }
            guard state.isPlaying, !self.videoWasPlaying else { return }
            if self.player.state.isPlaying { self.player.pause() }
            self.activeMedia = .video
        }
        // While the video owns the system controls, the music player forwards them here.
        self.player.forwardRemoteCommand = { [weak self] command in
            guard let self else { return }
            switch command {
            case "next": self.playNextVideo()
            case "previous": self.playPreviousVideo()
            case "play": self.youtubePlayer.resume()
            case "pause": self.youtubePlayer.pause()
            default: self.youtubePlayer.togglePlayPause()
            }
        }
    }

    @ObservationIgnored private var watchedVideoId: String?
    @ObservationIgnored private var videoHadEnded = false

    @ObservationIgnored private var musicWasPlaying = false
    @ObservationIgnored private var videoWasPlaying = false

    /// Plays an entity without opening its page. Playlists use their id as the queue; an album's
    /// playable `OLAK…` id is only known from its detail, so that is fetched first.
    func playEntity(_ entity: MediaEntity, opensNowPlaying: Bool = true) {
        if opensNowPlaying, entity.target.isPlayableCollection { self.isNowPlayingPresented = true }
        switch entity.target {
        case let .song(videoId):
            self.player.play(videoId: videoId, playlistId: "RDAMVM\(videoId)")
        case let .playlist(id):
            self.player.play(videoId: nil, playlistId: MediaEntity.watchPlaylistId(id))
        case let .album(id):
            Task {
                guard let detail = try? await self.client.getPlaylist(id: id).detail else { return }
                if let target = detail.libraryTargetId, !target.isEmpty {
                    self.player.play(videoId: nil, playlistId: MediaEntity.watchPlaylistId(target))
                } else if let first = detail.tracks.first(where: \.isPlayable) {
                    self.player.play(videoId: first.videoId, playlistId: "RDAMVM\(first.videoId)")
                }
            }
        case let .episode(videoId):
            self.player.play(videoId: videoId)
        case let .podcast(id):
            // A show plays from its newest episode.
            Task {
                guard let episode = try? await self.client.getPodcastShow(browseId: id).episodes.first else { return }
                self.player.play(videoId: episode.id)
            }
        case .artist, .mood, .unsupported:
            break
        }
    }

    /// Switches personal/brand identity within the active Google account: web session first,
    /// then API scope, then the player.
    func switchAccount(to account: UserAccount) async {
        guard let id = self.accounts.activeID else { return }
        await self.accountSwitcher.switchSession(to: account, in: self.accounts.activeDataStore)
        self.accounts.update(id) { $0.brandId = account.brandId }
        self.client.resetSessionState()
        self.youtube.resetSessionState()
        self.player.reload()
        self.resetVideo()
        self.accountRevision += 1
        await self.refreshAccount()
    }

    /// Makes another Google account (or the guest, `nil`) active. Every web view is rebuilt on
    /// that account's data store; the last-played session belongs to the previous account, so
    /// it is dropped.
    func switchGoogleAccount(to id: UUID?) async {
        guard id != self.accounts.activeID || self.auth.state != .signedIn else { return }
        self.accounts.setActive(id)
        await self.auth.activate(dataStore: self.accounts.activeDataStore, vault: self.accounts.activeVault)
        self.client.resetSessionState()
        self.youtube.resetSessionState()
        URLCache.shared.removeAllCachedResponses()
        self.player.reload(clearingSession: true)
        self.resetVideo()
        self.libraryRevision += 1
        self.accountRevision += 1
        await self.refreshAccount()
    }

    /// Another account: the video page is rebuilt on its data store, nothing keeps playing.
    private func resetVideo() {
        self.isVideoPresented = false
        self.youtubeWatch.reset()
        self.youtubePlayer.reload()
        self.activeMedia = .music
    }

    /// Launch work: put the archived session back, and reload the web view if it was missing.
    func start() async {
        await self.restoreSession()
        await self.refreshAccount()
        await self.accounts.removeOrphanedDataStores(keeping: Set([self.loginAccountID].compactMap { $0 }))
    }

    /// Runs once, whoever asks first: the launch, or an intent that arrives before it. A play
    /// issued after this is not lost to the reload.
    func restoreSession() async {
        let task = self.restoreTask ?? Task {
            let migrated = await self.accounts.migrateLegacySessionIfNeeded(
                legacyBrandIdKey: AccountSwitcher.legacyBrandIdKey
            )
            let restored = migrated
                ? await self.auth.activate(dataStore: self.accounts.activeDataStore, vault: self.accounts.activeVault)
                : await self.auth.restore()
            if migrated || restored {
                self.player.reload()
            }
        }
        self.restoreTask = task
        await task.value
    }

    func refreshAccount() async {
        defer {
            self.listening.use(accountID: self.accounts.activeID, email: self.accounts.active?.email)
            self.youtubeSearch.use(historyScope: self.accounts.activeID?.uuidString ?? "guest", email: self.accounts.active?.email)
        }
        guard self.auth.state == .signedIn, let id = self.accounts.activeID else {
            self.accountAvatarURL = nil
            self.accountName = nil
            return
        }
        let response = try? await self.client.fetchAccountsList()
        guard id == self.accounts.activeID else { return }
        let selected = response?.accounts.first(where: \.isSelected) ?? response?.accounts.first
        self.accountAvatarURL = selected?.thumbnailURL ?? self.accounts.active?.avatarURL
        self.accountName = selected?.name ?? self.accounts.active?.name
        let email = response?.googleEmail?.lowercased()
        self.accounts.update(id) {
            if let email { $0.email = email }
            if let selected {
                $0.name = selected.name
                $0.handle = selected.handle
                $0.avatarURL = selected.thumbnailURL
            }
        }
        // The same Google account signed in twice: keep the newest session (the active one).
        if let email {
            for duplicate in self.accounts.accounts where duplicate.id != id && duplicate.email == email {
                self.accounts.remove(duplicate.id)
                Task { await AccountRegistry.removeDataStore(duplicate.id) }
            }
        }
    }

    /// The sign-in sheet reached music.youtube.com: if its store holds a session, it becomes a
    /// new account and the active one.
    func loginFinished() async {
        guard let id = self.loginAccountID else { return }
        let cookies = await AccountRegistry.dataStore(for: id).httpCookieStore.allCookies()
        guard AuthCookies.material(from: cookies) != nil else { return }
        if !self.accounts.accounts.contains(where: { $0.id == id }) {
            self.accounts.add(GoogleAccount(id: id))
        }
        // Keep the store: it now belongs to the account.
        self.loginAccountID = nil
        self.reauthAccountID = nil
        self.isLoginPresented = false
        await self.switchGoogleAccount(to: id)
    }

    /// Signs the active account out and removes it from the device, then moves to the next
    /// account, or to the guest when it was the last one.
    func signOut() async {
        guard let id = self.accounts.activeID else {
            await self.auth.signOut()
            return
        }
        await self.auth.signOut()
        ArtworkCache.shared.removeAll()
        self.accounts.remove(id)
        await self.switchGoogleAccount(to: self.accounts.accounts.first?.id)
        await AccountRegistry.removeDataStore(id)
    }
}
