import Foundation

/// Ad signal detection, copied from kaset `Services/WebKit/PlaybackAdDetectionScript.swift`
/// (`detection`; the observation hook is not needed: the page script polls instead).
enum AdDetectionScript {
    nonisolated static var detection: String {
        """
        function adPlayerAPIs() {
            const moviePlayer = document.getElementById('movie_player');
            const musicPlayer = document.querySelector('ytmusic-player');
            const musicAPI = musicPlayer && musicPlayer.playerApi;
            return [moviePlayer, musicAPI].filter(function(api, index, apis) {
                return api && apis.indexOf(api) === index;
            });
        }

        function hasAdPlayerSignal() {
            const moviePlayer = document.getElementById('movie_player');
            if (moviePlayer && moviePlayer.classList
                && (moviePlayer.classList.contains('ad-showing')
                    || moviePlayer.classList.contains('ad-interrupting'))) {
                return true;
            }
            for (const api of adPlayerAPIs()) {
                try {
                    // Player type 2 is ad media. Passing true also includes
                    // server-stitched segments when supported by the player.
                    if (typeof api.getPresentingPlayerType === 'function'
                        && api.getPresentingPlayerType(true) === 2) {
                        return true;
                    }
                } catch (e) {}
            }
            return false;
        }

        function isAdShowing() {
            const isAd = hasAdPlayerSignal();
            let contentVideoId = '';
            try {
                contentVideoId = new URL(window.location.href).searchParams.get('v') || '';
            } catch (e) {}

            let videoId = '';
            // Match the bridges' metadata preference: Music API, then movie player.
            for (const api of adPlayerAPIs().reverse()) {
                try {
                    const data = typeof api.getVideoData === 'function' ? api.getVideoData() : null;
                    const id = data && (data.video_id || data.videoId);
                    if (typeof id === 'string' && id) {
                        videoId = id;
                        break;
                    }
                } catch (e) {}
            }
            if (isAd && contentVideoId && videoId && videoId !== contentVideoId) {
                window.__kasetAdVideoId = videoId;
            }
            // Ad-end signals can precede the return of content media. Share the
            // known creative ID with end-event and recovery-seek scripts too.
            const adVideoId = window.__kasetAdVideoId || '';
            const video = document.querySelector('#movie_player video') || document.querySelector('video');
            const boundVideoId = video && video.__kasetBoundVideoId;
            // An ad pod can change creatives while ad signals briefly clear.
            // Wait for the requested content's metadata and physical media.
            const awaitingContent = adVideoId !== ''
                && adVideoId !== contentVideoId
                && (videoId !== contentVideoId
                    || (!!boundVideoId && boundVideoId !== contentVideoId));
            if (!isAd && !awaitingContent) delete window.__kasetAdVideoId;
            return isAd || awaitingContent;
        }
        """
    }

    /// Shared ad skipper: a JS factory each page configures with its own media element, skip steps and extras.
    nonisolated static var skipper: String {
        """
        function __kasetAdSkipper(o) {
            let lastAdSkip = 0;
            let adBreak = null;
            const skipButton = () => Array.from(document.querySelectorAll(o.skipButtons))
                .find((el) => el.offsetParent !== null && (!o.skipButtonClass || o.skipButtonClass.test(el.className || '')));
            const steps = {
                seekEnd: (m) => {
                    if (m && isFinite(m.duration) && m.duration > 0 && m.currentTime < m.duration - 0.25) {
                        m.currentTime = m.duration;
                        return 'seek-end';
                    }
                    return null;
                },
                skipButton: () => {
                    const button = skipButton();
                    if (!button) { return null; }
                    button.click();
                    return 'skip-button';
                },
                next: () => (o.next && o.next() === 'clicked' ? 'next' : null),
                fastForward: (m) => {
                    if (m && m.playbackRate < 16) {
                        if (adBreak.rate === null) { adBreak.rate = m.playbackRate; }
                        m.playbackRate = 16;
                        return 'fast-forward';
                    }
                    return null;
                }
            };
            const pass = () => {
                const m = o.media();
                if (!o.adNow()) {
                    if (adBreak) {
                        if (m && adBreak.rate !== null) { m.playbackRate = adBreak.rate; }
                        o.post({ kind: 'ad', ended: true, ms: Date.now() - adBreak.at, attempts: adBreak.attempts, via: adBreak.via });
                        adBreak = null;
                    }
                    return;
                }
                if (!window.__kasetAdAutoSkip) { return; }
                if (!adBreak) { adBreak = { at: Date.now(), attempts: 0, via: '', rate: null, reloadAsked: false }; }
                const now = Date.now();
                if (now - lastAdSkip < o.throttleMs) { return; }
                lastAdSkip = now;
                // Last resort, for a break still on screen too long: ask the app to load the video
                // again at its position. Once per break.
                if (o.reloadAfterMs && !adBreak.reloadAsked && now - adBreak.at > o.reloadAfterMs) {
                    adBreak.reloadAsked = true;
                    adBreak.attempts += 1;
                    adBreak.via = 'reload';
                    o.post({ kind: 'ad', via: 'reload', reload: true });
                    return;
                }
                let via = null;
                for (const name of o.steps) {
                    via = steps[name](m);
                    if (via) { break; }
                }
                if (via) {
                    adBreak.attempts += 1;
                    adBreak.via = via;
                    o.post({ kind: 'ad', via: via, duration: m && isFinite(m.duration) ? Math.round(m.duration * 10) / 10 : null });
                }
            };
            setInterval(pass, 500);
            document.addEventListener('playing', pass, true);
            return pass;
        }
        """
    }
}

/// "Skip ads automatically" preference. Off by default: skipping ads may go against
/// YouTube's terms, so it is an explicit opt-in.
enum AdSkip {
    static let storageKey = "settings.adAutoSkip"

    /// On unless the user turned it off.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: self.storageKey) as? Bool ?? true
    }

    /// The log line for an `ad` message from a page script: either an attempt to skip
    /// (`tried via seek-end`), or the end of the ad break with how long it lasted, so the log
    /// shows whether the attempts worked.
    static func logLine(_ message: [String: Any]) -> String {
        let via = message["via"] as? String
        if message["ended"] as? Bool == true {
            let seconds = ((message["ms"] as? NSNumber)?.doubleValue ?? 0) / 1000
            let attempts = (message["attempts"] as? NSNumber)?.intValue ?? 0
            let last = via.flatMap { $0.isEmpty ? nil : ", last: \($0)" } ?? ""
            return "ad ended after \(String(format: "%.1f", seconds))s (attempts: \(attempts)\(last))"
        }
        let duration = (message["duration"] as? NSNumber).map { " (ad \(String(format: "%.1f", $0.doubleValue))s)" } ?? ""
        return "tried via \(via ?? "?")\(duration)"
    }
}
