#if os(iOS)
import UIKit
#endif
import MediaPlayer
import Observation
import WebKit

@MainActor
private final class YouTubeMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: YouTubePlayer?

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        self.target?.handle(body)
    }
}

/// The video engine: a `www.youtube.com/watch` web view, sibling of `WebPlayer`.
///
/// Same contract as the music player: commands go to the page, `state` only changes when the
/// page reports back. The page is cropped to the video (`YouTubePlayerScripts.extraction`) so the
/// watch screen can show the web view itself; otherwise it stays attached hidden, and audio
/// keeps playing in the background and on the lock screen. `AppEnvironment` makes sure music and
/// video never play at the same time.
@MainActor
@Observable
final class YouTubePlayer: NSObject {
    private(set) var webView: WKWebView
    private(set) var state = YouTubePlaybackState()
    /// Bumped when the web view is rebuilt (account switch), so hosts re-attach it.
    private(set) var generation = 0
    /// Bumped when a visible surface (the watch screen) lets the web view go, so the hidden host
    /// takes it back (`YouTubeVideoSurface`).
    private(set) var surfaceEpoch = 0
    /// Captions, quality and speed the page offers for the current video.
    private(set) var options = YouTubePlaybackOptions()
    /// Called with every state the page reports (the arbiter listens).
    @ObservationIgnored var onStateChange: ((YouTubePlaybackState) -> Void)?

    /// Whether this player publishes Now Playing and answers the remote commands. Set by the
    /// arbiter: only the engine that played last owns the system controls.
    var ownsSystemControls = false {
        didSet {
            guard self.ownsSystemControls != oldValue else { return }
            self.configureRemoteCommands()
            self.publishNowPlaying()
        }
    }

    @ObservationIgnored private let log = SpikeLog.shared
    /// When the app last sent the page a command or a load; explains a pause that follows it.
    @ObservationIgnored private var lastCommandAt = Date.distantPast
    /// When the page last reported a different track; a pause around it is the track change.
    @ObservationIgnored private var lastTrackChangeAt = Date.distantPast
    @ObservationIgnored private let proxy = YouTubeMessageProxy()
    @ObservationIgnored private let dataStore: @MainActor () -> WKWebsiteDataStore
    @ObservationIgnored private let nowPlaying = NowPlayingPublisher()
    /// The video just asked for, until the page reports it.
    @ObservationIgnored private var expectedVideoId: String?
    @ObservationIgnored private var expectedSince = Date.distantPast
    /// The last reload past an ad that could not be skipped, so it never loops on one video.
    @ObservationIgnored private var lastAdReload: (videoId: String, at: Date)?
    @ObservationIgnored private var remoteTargets: [(MPRemoteCommand, Any)] = []
    #if os(iOS)
    @ObservationIgnored private var playingWhenBackgrounded = false
    @ObservationIgnored private var backgroundedAt = Date.distantPast
    #endif

    static let skipInterval: TimeInterval = 10

    init(dataStore: @escaping @MainActor () -> WKWebsiteDataStore = { .default() }) {
        self.dataStore = dataStore
        self.webView = Self.makeWebView(proxy: self.proxy, dataStore: dataStore())
        super.init()
        self.proxy.target = self
        self.attach(self.webView)
        #if os(iOS)
        self.observeLifecycle()
        #endif
    }

    // MARK: - Web view

    private static func makeWebView(proxy: YouTubeMessageProxy, dataStore: WKWebsiteDataStore) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        #if os(iOS)
        // Inline, or iOS promotes the video to its own full-screen player. Picture in Picture is
        // the system's, asked of the page's video by the player's button.
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true

        let preferences = WKWebpagePreferences()
        preferences.preferredContentMode = .desktop
        configuration.defaultWebpagePreferences = preferences

        let scripts = configuration.userContentController
        scripts.addUserScript(WKUserScript(source: YouTubePlayerScripts.blackout, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: YouTubePlayerScripts.page, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: YouTubePlayerScripts.extraction, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        scripts.add(proxy, name: YouTubePlayerScripts.bridgeName)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = WebPlayer.desktopUserAgent
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        #if DEBUG
            webView.isInspectable = true
        #endif
        return webView
    }

    func surfaceReleased() {
        // After the release finishes: the hidden host re-checks on its next update.
        Task { @MainActor in self.surfaceEpoch += 1 }
    }

    private func attach(_ webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    /// Rebuilds the web view on the active account's data store (sign-in, account switch).
    /// Whatever was playing belonged to the previous account: it stops.
    func reload() {
        self.stop()
        let old = self.webView
        old.configuration.userContentController.removeScriptMessageHandler(forName: YouTubePlayerScripts.bridgeName)
        let fresh = Self.makeWebView(proxy: self.proxy, dataStore: self.dataStore())
        self.attach(fresh)
        self.webView = fresh
        self.generation += 1
        self.log.log("yt", "web view rebuilt")
    }

    // MARK: - Commands (forwarded to the page)

    /// Loads a video. Its known details show right away; the page fills in the rest.
    func play(_ video: YouTubeVideo, at position: TimeInterval? = nil) {
        self.lastCommandAt = Date()
        self.expectedVideoId = video.videoId
        self.expectedSince = Date()
        self.state = .loading(video)
        self.options = YouTubePlaybackOptions()
        self.publishNowPlaying()
        var components = URLComponents(string: "https://www.youtube.com/watch")!
        var items = [URLQueryItem(name: "v", value: video.videoId)]
        if let position, position > 3 { items.append(URLQueryItem(name: "t", value: "\(Int(position))s")) }
        components.queryItems = items
        guard let url = components.url else { return }
        self.log.log("yt", "load \(video.videoId)")
        self.webView.load(URLRequest(url: url))
    }

    /// Last resort for an ad that could not be skipped: load the video again at its position.
    /// The reloaded page does not replay the ad break it was interrupted by. At most once every
    /// 2 minutes per video, so an ad that comes back does not cause a reload loop.
    private func reloadPastAd() {
        self.lastCommandAt = Date()
        guard let video = self.state.video else { return }
        if let last = self.lastAdReload, last.videoId == video.videoId, Date().timeIntervalSince(last.at) < 120 {
            self.log.log("ad", "reload skipped: already reloaded \(video.videoId) recently")
            return
        }
        self.lastAdReload = (video.videoId, Date())
        self.log.log("ad", "reloading \(video.videoId) at \(Int(self.state.position))s")
        self.play(video, at: self.state.position)
    }

    func togglePlayPause() {
        if !self.state.hasMedia, let video = self.state.video {
            self.play(video, at: self.state.position)
            return
        }
        self.command("toggle")
    }

    func resume() { self.command("play") }
    func pause() { self.command("pause") }

    func seek(to seconds: TimeInterval) {
        let target = max(0, self.state.duration > 0 ? min(seconds, self.state.duration) : seconds)
        self.state.position = target
        self.state.updatedAt = Date()
        self.command("seek", argument: String(target))
        self.publishNowPlaying()
    }

    func skip(by seconds: TimeInterval) {
        self.seek(to: self.state.position(at: Date()) + seconds)
    }

    /// Page volume (0…1), shared with the music player on macOS; 1 on iOS (system volume).
    private(set) var volume: Double = UserDefaults.standard.object(forKey: WebPlayer.volumeKey) as? Double ?? 1

    func setVolume(_ value: Double) {
        self.volume = min(max(value, 0), 1)
        self.command("setVolume", argument: String(self.volume))
    }

    /// Stops the video and blanks the page (closing it, account switch).
    func stop() {
        Task { [webView] in await webView.pauseAllMediaPlayback() }
        self.webView.stopLoading()
        self.webView.load(URLRequest(url: URL(string: "about:blank")!))
        self.expectedVideoId = nil
        self.state = YouTubePlaybackState()
        self.onStateChange?(self.state)
        if self.ownsSystemControls { self.nowPlaying.clear() }
    }

    // MARK: - Captions, quality, speed

    /// Reads what the page offers now (the menus call it as they open, and it runs after each
    /// video loads).
    func refreshOptions() async {
        guard let json = try? await self.webView.evaluateJavaScript("window.__spool ? window.__spool.options() : ''") as? String,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        var options = YouTubePlaybackOptions()
        let tracks = object["captions"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        options.captionTracks = tracks.compactMap { track in
            guard let lang = track["lang"] as? String, !lang.isEmpty else { return nil }
            let entry = YouTubeCaptionTrack(
                languageCode: lang,
                name: (track["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? lang,
                isAutomatic: track["auto"] as? Bool == true
            )
            return seen.insert(entry.id).inserted ? entry : nil
        }
        options.captionLanguage = (object["caption"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        options.qualities = object["qualities"] as? [String] ?? []
        options.quality = (object["quality"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        options.rate = object["rate"] as? Double ?? 1
        self.options = options
    }

    /// Shows captions in a language (`nil`: off), and remembers it for the next videos.
    func setCaptions(_ languageCode: String?) {
        YouTubePlaybackPreferences.captions = languageCode ?? ""
        self.options.captionLanguage = languageCode
        self.command("setCaptions", argument: Self.jsString(languageCode ?? ""))
        self.refreshSoon()
    }

    /// Plays at a quality level (`nil`: auto), and remembers it.
    func setQuality(_ level: String?) {
        YouTubePlaybackPreferences.quality = level
        if let level {
            self.options.quality = level
            self.command("setQuality", argument: Self.jsString(level))
        } else {
            self.command("setQuality", argument: Self.jsString("auto"))
        }
        self.refreshSoon()
    }

    /// Plays at a speed, and remembers it.
    func setRate(_ rate: Double) {
        YouTubePlaybackPreferences.rate = rate
        self.options.rate = rate
        self.command("setRate", argument: String(rate))
    }

    /// The viewer's choices, applied to a video that just loaded. Captions are left to YouTube
    /// until a choice is made here.
    private func applyPreferences() {
        if let quality = YouTubePlaybackPreferences.quality {
            self.command("setQuality", argument: Self.jsString(quality))
        }
        let rate = YouTubePlaybackPreferences.rate
        if rate != 1 { self.command("setRate", argument: String(rate)) }
        if let captions = YouTubePlaybackPreferences.captions {
            self.command("setCaptions", argument: Self.jsString(captions))
        }
        self.refreshSoon()
    }

    /// The page needs a moment to apply a change (and to load its caption list).
    private func refreshSoon() {
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await self.refreshOptions()
        }
    }

    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8)
        else { return "''" }
        return String(array.dropFirst().dropLast())
    }

    /// iOS: the system's Picture in Picture, for the page's video (a second call leaves it).
    func enterPictureInPicture() {
        self.command("pictureInPicture")
    }

    func applyAdSkipSetting() {
        self.webView.evaluateJavaScript("window.__kasetAdAutoSkip = \(AdSkip.isEnabled ? "true" : "false");", completionHandler: nil)
    }

    private func command(_ name: String, argument: String? = nil) {
        self.lastCommandAt = Date()
        let call = "\(name)(\(argument ?? ""))"
        let js = "window.__spool ? String(window.__spool.\(call)) : 'no-page'"
        Task {
            let result = (try? await self.webView.evaluateJavaScript(js) as? String) ?? "error"
            self.log.log("yt", "\(call) → \(result)")
        }
    }

    // MARK: - Page messages

    fileprivate func handle(_ message: [String: Any]) {
        guard let kind = message["kind"] as? String else { return }
        switch kind {
        case "state":
            // The old page can still report after a new video was asked for: wait for the new one.
            // A page that never reports it (a redirect) is accepted after a while.
            if let expected = self.expectedVideoId {
                let waited = Date().timeIntervalSince(self.expectedSince)
                guard message["videoId"] as? String == expected || waited > 15 else { return }
                self.expectedVideoId = nil
            }
            let previous = self.state
            self.state = self.state.applying(message)
            if self.state.videoId != previous.videoId {
                self.lastTrackChangeAt = Date()
                self.log.log("yt", "video \(self.state.videoId ?? "-")")
            }
            if message["hb"] as? Bool != true {
                self.log.log("yt", "\(message["ev"] as? String ?? "?") playing=\(self.state.isPlaying) "
                    + "\(Int(self.state.position))/\(Int(self.state.duration))s ad=\(self.state.isAd)")
            }
            #if os(iOS)
            if message["ev"] as? String == "pause" { self.resumeIfPausedByBackgrounding() }
            #else
            // Each new media element starts at YouTube's volume: apply the app's.
            if message["ev"] as? String == "loadedmetadata", self.volume < 1 {
                self.command("setVolume", argument: String(self.volume))
            }
            #endif
            if message["ev"] as? String == "loadedmetadata", !self.state.isAd {
                self.applyPreferences()
            }
            self.onStateChange?(self.state)
            self.publishNowPlaying()
        case "adinfo":
            var info = message
            info["kind"] = nil
            info["t"] = nil
            if let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8)
            {
                self.log.log("ad", text)
            }
        case "ad":
            self.log.log("ad", AdSkip.logLine(message))
            if message["reload"] as? Bool == true { self.reloadPastAd() }
        case "bg":
            self.log.log("yt", "page undid a pause caused by backgrounding")
        case "playerr":
            self.log.log("yt", "play() rejected: \(message["msg"] as? String ?? "?")")
        case "boot":
            self.log.log("yt", "page script booted \(message["path"] as? String ?? "")")
        case "pausectx":
            let pausedAt = PauseDiagnostics.pauseDate(message, receivedAt: Date())
            let native = PauseDiagnostics.NativeContext(
                commandAge: PauseDiagnostics.age(of: self.lastCommandAt, at: pausedAt),
                remoteAge: nil,  // remote commands reach this player through `command`, already counted
                trackChangeAge: PauseDiagnostics.age(of: self.lastTrackChangeAt, at: pausedAt),
                appState: DeviceContext.appState, output: DeviceContext.audioOutput, system: DeviceContext.lockState
            )
            if let line = PauseDiagnostics.logLine(message, native: native) { self.log.log("pause", "video \(line)") }
        case "ms":
            self.log.log("remote", "video mediaSession \(message["action"] as? String ?? "?") \(message["msg"] as? String ?? "")")
        default:
            break
        }
    }

    // MARK: - Now Playing / remote commands

    private func publishNowPlaying() {
        guard self.ownsSystemControls else { return }
        guard self.state.videoId != nil else {
            self.nowPlaying.clear()
            return
        }
        self.nowPlaying.update(from: self.state.nowPlaying)
    }

    /// Scrubbing from the lock screen is this player's own command. Next / previous and the Mac
    /// media keys stay registered by `WebPlayer`, which forwards them here while it yields
    /// (one handler per command, so a press never acts twice).
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        for (command, target) in self.remoteTargets { command.removeTarget(target) }
        self.remoteTargets = []
        center.changePlaybackPositionCommand.isEnabled = self.ownsSystemControls
        guard self.ownsSystemControls else { return }
        let target = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, self.ownsSystemControls, !self.state.isLive,
                  let event = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            self.seek(to: event.positionTime)
            return .success
        }
        self.remoteTargets.append((center.changePlaybackPositionCommand, target))
    }

    #if os(iOS)
    // MARK: - Background

    private func observeLifecycle() {
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.willResignActiveNotification) {
                guard let self, self.state.isPlaying else { continue }
                // Arm the page's guard before iOS gets the chance to pause the media.
                self.webView.evaluateJavaScript("window.__spool ? window.__spool.setBackgroundGuard(6000) : 0", completionHandler: nil)
            }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) {
                guard let self else { continue }
                self.playingWhenBackgrounded = self.state.isPlaying
                self.backgroundedAt = Date()
            }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
                self?.playingWhenBackgrounded = false
            }
        }
    }

    /// A pause right after going to the background was WebKit's, not the user's: play again
    /// (the page guard usually catches it first).
    private func resumeIfPausedByBackgrounding() {
        guard self.playingWhenBackgrounded, Date().timeIntervalSince(self.backgroundedAt) < 4 else { return }
        self.playingWhenBackgrounded = false
        self.log.log("yt", "paused by backgrounding: resuming")
        Task {
            for _ in 1 ... 3 {
                self.command("play")
                try? await Task.sleep(for: .milliseconds(900))
                if self.state.isPlaying { break }
            }
        }
    }
    #endif
}

extension YouTubePlayer: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        self.log.log("yt", "didFinish \(webView.url?.absoluteString.prefix(80) ?? "")")
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
        self.log.log("yt", "didFail \(error.localizedDescription)")
    }

    /// iOS killed the page's process: load the same video where it was.
    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        self.log.log("yt", "WEBCONTENT PROCESS TERMINATED")
        guard let id = self.state.videoId else { return }
        let video = self.state.video ?? YouTubeVideo(videoId: id, title: self.state.title ?? "")
        self.play(video, at: self.state.position(at: Date()))
    }

    /// Links that open a new window (the page's own links) stay out: the page is only a player.
    func webView(
        _: WKWebView,
        createWebViewWith _: WKWebViewConfiguration,
        for _: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }
}
