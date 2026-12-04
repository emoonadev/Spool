import Foundation
import WebKit
#if os(iOS)
import UIKit
@testable import KasetiOS
#else
import AppKit
@testable import Spool
#endif

/// Plays a song and a video with the app's real players and checks what the pages report back.
@MainActor
enum LivePlayers {
    private static let videoId = LiveChecks.videoId
    private static let nextVideoId = "djV11Xbc914"

    // MARK: - YouTube Music

    static func music(store: WKWebsiteDataStore) async -> [LiveResult] {
        let player = WebPlayer(dataStore: { store })
        // Same viewport as `RootView`: the page drops its player bar in other layouts.
        let window = self.host(player.webView, size: Platform.isMac ? CGSize(width: 1280, height: 800) : CGSize(width: 390, height: 844))
        defer { self.close(player.webView, window) }
        var results: [LiveResult] = []
        func add(_ id: String, _ status: LiveStatus, _ detail: String) {
            results.append(LiveResult(id: "musicPlayer.\(id)", status: status, detail: detail))
        }

        _ = await self.wait(60) { !player.webView.isLoading && player.webView.url != nil }
        try? await Task.sleep(for: .seconds(4))
        player.play(videoId: self.videoId, playlistId: "RDAMVM\(self.videoId)")
        let started = await self.wait(60) {
            player.state.videoId == self.videoId && player.state.isPlaying && player.state.position > 1 && !player.state.isAd
        }
        let page = await self.pageState(player.webView)
        guard page.isYouTube else {
            add("page", .unknown, "landed on \(page.host)")
            return results
        }
        // Without media, YouTube's bot check is the reason to look for before blaming the app.
        let blocked = !started && page.isBotCheck
        let start = player.state.position
        try? await Task.sleep(for: .seconds(8))
        let advanced = player.state.position - start
        add("playback", started && advanced > 4 ? .ok : (blocked ? .unknown : .broken),
            blocked ? "bot check: \(page.playability)" : "started=\(started) advanced=\(Int(advanced))s \(page.playability)")

        // The queue and the player bar fill in after the track: poll before calling them missing.
        var health = await player.checkHealth()
        for _ in 0 ..< 10 where !health.failing.isEmpty {
            try? await Task.sleep(for: .seconds(2))
            health = await player.checkHealth()
        }
        for check in health.checks {
            let needsMedia = check.needsTrack && blocked
            add(check.id, check.ok ? .ok : (needsMedia ? .unknown : .broken), check.ok ? "" : check.detail)
        }
        if health.failing.contains(where: { $0.id == "playPause" }) {
            add("playerBarDump", .unknown, await self.js(player.webView, self.playerBarDump))
        }

        _ = player.playNext(videoId: self.nextVideoId)
        let answered = await self.wait(25) { player.lastQueueResult?.videoId == self.nextVideoId }
        add("playNext", answered && player.lastQueueResult?.success == true ? .ok : .broken, player.lastQueueResult?.reason ?? "no answer")
        player.next()
        let moved = await self.wait(20) { player.state.videoId != nil && player.state.videoId != self.videoId }
        add("skipToNext", moved ? .ok : .broken, "moved=\(moved)")
        if !blocked {
            player.pause()
            let paused = await self.wait(8) { !player.state.isPlaying }
            add("pause", paused ? .ok : .broken, "paused=\(paused)")
        }
        return results
    }

    /// Tags, classes and labels of the player bar's buttons: enough to update a selector.
    private static let playerBarDump = """
    (function () {
      const bar = document.querySelector('[slot="player-bar"]') || document.querySelector('ytmusic-player-bar');
      const buttons = Array.from((bar || document).querySelectorAll('button')).slice(0, 12)
        .map((b) => (b.getAttribute('aria-label') || '?') + '<' + String((b.parentElement || b).className).slice(0, 50));
      return (bar ? bar.tagName + '.' + String(bar.className).slice(0, 60) : 'no bar') + ' w=' + innerWidth + ' ' + buttons.join(' | ');
    })()
    """

    // MARK: - YouTube

    static func youtube(store: WKWebsiteDataStore) async -> [LiveResult] {
        let player = YouTubePlayer(dataStore: { store })
        let window = self.host(player.webView, size: CGSize(width: 640, height: 360))
        defer { self.close(player.webView, window) }
        var results: [LiveResult] = []
        func add(_ id: String, _ status: LiveStatus, _ detail: String) {
            results.append(LiveResult(id: "youtubePlayer.\(id)", status: status, detail: detail))
        }

        player.play(YouTubeVideo(videoId: self.videoId, title: ""))
        _ = await self.wait(60) {
            player.state.videoId == self.videoId && player.state.isPlaying && player.state.duration > 0 && !player.state.isAd
        }
        let start = player.state.position
        try? await Task.sleep(for: .seconds(10))
        let state = player.state
        let page = await self.pageState(player.webView)
        guard page.isYouTube else {
            add("page", .unknown, "landed on \(page.host)")
            return results
        }
        let blocked = !state.isPlaying && page.isBotCheck
        let advanced = state.position - start
        let detail = "playing=\(state.isPlaying) advanced=\(Int(advanced))s \(page.playability)"
        if state.isPlaying, advanced > 4 {
            add("playback", .ok, detail)
        } else if blocked {
            add("playback", .unknown, "bot check: \(page.playability)")
        } else if Platform.isMac, state.isPlaying, page.playability.hasPrefix("OK") {
            // GitHub's Macs have no audio output: the video plays but its clock stays at 0. The
            // iOS run covers the clock.
            add("playback", .unknown, "clock stopped (no audio output?) \(detail)")
        } else {
            add("playback", .broken, detail)
        }
        if blocked { return results }

        for method in [
            "getVideoData", "getOption", "setOption", "getPlayerResponse", "loadModule", "unloadModule",
            "getAvailableQualityLevels", "getPlaybackQuality", "setPlaybackQualityRange", "setPlaybackRate",
        ] {
            let type = await self.js(player.webView, "String(typeof (document.getElementById('movie_player') || {}).\(method))")
            add("api.\(method)", type == "function" ? .ok : .broken, type)
        }
        await player.refreshOptions()
        let options = player.options
        add("options", !options.qualities.isEmpty && !options.captionTracks.isEmpty ? .ok : .broken,
            "qualities=\(options.qualities.count) captions=\(options.captionTracks.count)")
        let extracted = await self.js(player.webView, "String(!!document.querySelector('video.spool-visible'))")
        add("videoExtraction", extracted == "true" ? .ok : .broken, extracted)
        let title = state.title?.isEmpty == false
        add("title", title ? .ok : .broken, "present=\(title)")

        _ = await self.js(player.webView, "window.__spool ? window.__spool.seek(60) : 'no-page'")
        try? await Task.sleep(for: .seconds(4))
        let time = Double(await self.js(player.webView, "String((document.querySelector('#movie_player video') || {}).currentTime)")) ?? 0
        add("seek", time >= 59 ? .ok : .broken, "time=\(Int(time))s")
        player.pause()
        let paused = await self.wait(8) { !player.state.isPlaying }
        add("pause", paused ? .ok : .broken, "paused=\(paused)")
        return results
    }

    // MARK: - Page

    private struct PageState {
        let host: String
        let playability: String

        var isYouTube: Bool { self.host == "youtube.com" || self.host.hasSuffix(".youtube.com") && !self.host.hasPrefix("consent.") }
        var isBotCheck: Bool { self.playability.hasPrefix("LOGIN_REQUIRED") }
    }

    private static func pageState(_ webView: WKWebView) async -> PageState {
        let playability = await self.js(webView, """
        (function () {
          try {
            const s = document.getElementById('movie_player').getPlayerResponse().playabilityStatus;
            return s.status + (s.reason ? ' (' + s.reason + ')' : '');
          } catch (e) { return 'no player response'; }
        })()
        """)
        return PageState(host: webView.url?.host() ?? "nothing", playability: playability)
    }

    private static func js(_ webView: WKWebView, _ script: String) async -> String {
        do {
            return try await webView.evaluateJavaScript(script) as? String ?? "nil"
        } catch {
            return "script error"
        }
    }

    private static func wait(_ seconds: Int, until condition: () -> Bool) async -> Bool {
        for _ in 0 ..< seconds * 2 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return condition()
    }

    // MARK: - Window

    /// The pages only run normally inside a window, as in the app.
    private static func host(_ webView: WKWebView, size: CGSize) -> AnyObject? {
        let frame = CGRect(origin: .zero, size: size)
        webView.frame = frame
        #if os(iOS)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        window.addSubview(webView)
        window.isHidden = false
        return window
        #else
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(webView)
        window.orderFrontRegardless()
        return window
        #endif
    }

    private static func close(_ webView: WKWebView, _ window: AnyObject?) {
        webView.load(URLRequest(url: URL(string: "about:blank")!))
        #if os(iOS)
        (window as? UIWindow)?.isHidden = true
        #else
        (window as? NSWindow)?.orderOut(nil)
        #endif
    }
}
