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
    private static let queuedVideoId = "9bZkp7q19f0"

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
        let botCheck = !started && page.isBotCheck
        let start = player.state.position
        try? await Task.sleep(for: .seconds(8))
        let advanced = player.state.position - start
        let state = player.state
        // GitHub's Macs often have no audio output: the song loads and plays but its clock stays
        // at 0, as in the YouTube check below. The iOS run covers the clock.
        let clockStopped = Platform.isMac && !botCheck && !(started && advanced > 4) && state.videoId == self.videoId
            && state.isPlaying && !state.isAd && state.position <= 1 && page.playability.hasPrefix("OK")
        // Either way the page has no media to act on: checks that need it cannot conclude.
        let blocked = botCheck || clockStopped
        let detail = "started=\(started) playing=\(state.isPlaying) advanced=\(Int(advanced))s \(page.playability)"
        if started, advanced > 4 {
            add("playback", .ok, detail)
        } else if botCheck {
            add("playback", .unknown, "bot check: \(page.playability)")
        } else if clockStopped {
            add("playback", .unknown, "clock stopped (no audio output?) \(detail)")
        } else {
            add("playback", .broken, detail)
        }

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
        await self.musicControls(player, blocked: blocked, add: add)
        // The app reloads the page when its in-page navigation does nothing, which hides the
        // breakage: a mark left on the document tells the two apart.
        _ = await self.js(player.webView, "window.__liveDocument = 'kept'")
        let target = player.state.videoId == self.videoId ? self.nextVideoId : self.videoId
        player.play(videoId: target)
        let reached = await self.wait(20) { player.state.videoId == target }
        let document = await self.js(player.webView, "String(window.__liveDocument)")
        let inPage = reached && document == "kept"
        add("inPageNavigation", inPage ? .ok : (blocked ? .unknown : .broken), inPage ? "" : "reached=\(reached) document=\(document)")
        return results
    }

    /// Every other command the app sends to the Music page, by its effect on the page's state.
    private static func musicControls(_ player: WebPlayer, blocked: Bool, add: (String, LiveStatus, String) -> Void) async {
        // Without media (bot check, or no audio on a Mac), a command that has no effect proves nothing.
        let failure: LiveStatus = blocked ? .unknown : .broken
        func effect(_ id: String, seconds: Int = 15, note: String? = nil, otherwise: LiveStatus? = nil, _ condition: () -> Bool) async {
            var done = false
            for _ in 0 ..< seconds {
                player.refreshState()
                try? await Task.sleep(for: .seconds(1))
                if condition() { done = true; break }
            }
            let state = player.state
            add(id, done ? .ok : (otherwise ?? failure),
                done ? "" : "no effect: queue=\(state.queue.count) shuffle=\(state.isShuffleEnabled) repeat=\(state.repeatMode) ad=\(state.isAd) t=\(Int(state.position)) \(note ?? player.lastQueueResult?.reason ?? "")")
        }
        func ids() -> [String] { player.state.queue.map(\.videoId) }

        // The skip above started another song, possibly with an ad first: commands wait for it.
        // YouTube can ask a guest for the bot check on this song after letting the first one play.
        var nextSongBlocked = blocked
        if !blocked {
            let ready = await self.wait(120) {
                player.state.isPlaying && !player.state.isAd && !player.state.isChangingTrack && player.state.position > 1
            }
            if !ready {
                let state = player.state
                let page = await self.pageState(player.webView)
                nextSongBlocked = page.isBotCheck
                let dump = await self.js(player.webView, "JSON.stringify(window.__kaset ? window.__kaset.state() : null).slice(0, 300)")
                add("nextSongPlays", nextSongBlocked ? .unknown : .broken, nextSongBlocked
                    ? "bot check: \(page.playability)"
                    : "playing=\(state.isPlaying) ad=\(state.isAd) changing=\(state.isChangingTrack) t=\(Int(state.position)) \(page.playability) page=\(dump)")
            } else {
                add("nextSongPlays", .ok, "")
            }
        }

        func seek(otherwise: LiveStatus? = nil) async {
            player.seek(to: 90)
            await effect("seek", otherwise: otherwise) { player.state.position >= 89 }
        }
        // Seeking needs media: when this song has none, it waits for a later one (below).
        let seekLater = nextSongBlocked && !blocked
        if !seekLater { await seek() }

        // The queue: append, move, remove, jump, go back.
        _ = player.addToQueue(videoId: self.queuedVideoId)
        await effect("addToQueue", seconds: 30) { ids().contains(self.queuedVideoId) }
        if !ids().contains(self.queuedVideoId) {
            _ = await self.js(player.webView, self.openPlayerMenu)
            try? await Task.sleep(for: .seconds(3))
            add("playerMenuDump", .unknown, await self.js(player.webView, self.playerMenuDump))
        }
        if let current = player.state.queue.firstIndex(where: \.isCurrent), player.state.queue.count > current + 3 {
            let moved = ids()[current + 2]
            await player.moveQueueEntry(from: current + 2, to: current + 1)
            // The app says why it gave up in its notice, which only shows for a moment.
            let notice = player.queueNotice
            await effect("reorderQueue", note: notice) { ids().indices.contains(current + 1) && ids()[current + 1] == moved }
        } else {
            add("reorderQueue", failure, "queue too short or no current entry")
        }
        // The added song, or the last one when adding failed.
        let count = ids().count
        if let index = ids().lastIndex(of: self.queuedVideoId) ?? ids().indices.last, count > 1 {
            player.removeQueueEntry(at: index)
            await effect("removeFromQueue") { ids().count == count - 1 }
        } else {
            add("removeFromQueue", failure, "empty queue")
        }
        if let current = player.state.queue.firstIndex(where: \.isCurrent), player.state.queue.count > current + 2 {
            let target = ids()[current + 2]
            player.playQueueEntry(at: current + 2)
            await effect("jumpInQueue", seconds: 20) { player.state.videoId == target }
            // The first press can restart the song: the second one goes back.
            let before = player.state.videoId
            player.previous()
            try? await Task.sleep(for: .seconds(4))
            if player.state.videoId == before { player.previous() }
            await effect("previous", seconds: 20) { player.state.videoId != before }
        } else {
            add("jumpInQueue", failure, "queue too short or no current entry")
        }

        let wasRepeating = player.state.repeatMode
        player.cycleRepeat()
        await effect("repeatMode") { player.state.repeatMode != wasRepeating }
        let wasShuffled = player.state.isShuffleEnabled, order = ids()
        player.toggleShuffle()
        // Depending on the page's version, the button stays on or only reorders the queue.
        await effect("shuffleQueue") { player.state.isShuffleEnabled != wasShuffled || ids() != order }

        if !blocked {
            _ = await self.wait(15) { player.state.isPlaying }
            if seekLater {
                _ = await self.wait(15) { player.state.position > 1 }
                await seek(otherwise: await self.pageState(player.webView).isBotCheck ? .unknown : nil)
            }
            player.pause()
            let paused = await self.wait(8) { !player.state.isPlaying }
            add("pause", paused ? .ok : .broken, "paused=\(paused)")
            player.resume()
            let resumed = await self.wait(10) { player.state.isPlaying }
            add("resume", resumed ? .ok : .broken, "resumed=\(resumed)")
        }
    }

    private static let openPlayerMenu = """
    (function () {
      \(PlayerScripts.playerBarLookup)
      const bar = __kasetPlayerBar();
      const button = __kasetPlayerBarElement('menu') || (bar && bar.querySelector('ytmusic-menu-renderer button'));
      if (button) { button.click(); }
      return button ? 'opened' : 'no menu button';
    })()
    """

    /// The open menu's entries: label, then what each one does.
    private static let playerMenuDump = """
    (function () {
      const items = Array.from(document.querySelectorAll('ytmusic-menu-popup-renderer ytmusic-menu-service-item-renderer'));
      const text = items.map((item) => {
        const data = item.data || item.__data || {};
        const endpoint = data.serviceEndpoint || data.navigationEndpoint || data.endpoint || {};
        const add = endpoint.queueAddEndpoint;
        return (item.textContent || '').trim().slice(0, 30) + ' = '
          + (add ? add.queueInsertPosition + ' ' + Object.keys(add.queueTarget || {}).join('+') : Object.keys(endpoint).filter((k) => /Endpoint/.test(k)).join('+'));
      }).join(' ; ');
      const popups = Array.from(document.querySelectorAll('ytmusic-menu-popup-renderer')).map((p) => p.children.length).join(',');
      document.body.click();
      return 'items=' + items.length + ' popups=' + popups + ' ' + text;
    })()
    """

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

        // The choices are remembered by the app: back to the defaults at the end.
        defer {
            YouTubePlaybackPreferences.quality = nil
            YouTubePlaybackPreferences.rate = 1
            UserDefaults.standard.removeObject(forKey: YouTubePlaybackPreferences.captionsKey)
        }
        func option(_ id: String, _ condition: () -> Bool) async {
            var done = false
            for _ in 0 ..< 10 where !done {
                try? await Task.sleep(for: .seconds(2))
                await player.refreshOptions()
                done = condition()
            }
            let now = player.options
            add(id, done ? .ok : .broken, done ? "" : "quality=\(now.quality ?? "-") captions=\(now.captionLanguage ?? "-") rate=\(now.rate)")
        }
        if let level = options.qualities.first(where: { $0 != options.quality && ["medium", "small", "large"].contains($0) }) {
            player.setQuality(level)
            await option("setQuality") { player.options.quality == level }
        }
        if let track = options.captionTracks.first {
            player.setCaptions(track.languageCode)
            await option("setCaptions") { player.options.captionLanguage == track.languageCode }
            player.setCaptions(nil)
            await option("captionsOff") { player.options.captionLanguage == nil }
        }
        player.setRate(1.5)
        await option("setRate") { player.options.rate == 1.5 }
        player.setRate(1)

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
