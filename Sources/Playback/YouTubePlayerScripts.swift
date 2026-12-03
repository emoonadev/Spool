import Foundation

/// JavaScript for the video page (`www.youtube.com/watch`, full desktop player).
///
/// The extraction approach comes from kaset `YouTubeWatchWebView+Scripts.swift`: the page is
/// black from its first paint, then everything but the video's ancestor chain is hidden, so the
/// web view shows only the picture and docks into native screens. The bridge mirrors the media
/// element to the app and takes commands, like `PlayerScripts` does for the music page.
enum YouTubePlayerScripts {
    static let bridgeName = "youtubePlayer"

    /// Document start: a black page, so YouTube's layout never flashes before extraction.
    static let blackout = """
    (function () {
      const style = document.createElement('style');
      style.id = 'spool-yt-blackout';
      style.textContent = 'html, body { background: #000 !important; } html *, body * { visibility: hidden !important; }';
      document.documentElement.appendChild(style);
    })();
    """

    /// Keeps only the video visible, filling the web view. Re-applied when YouTube rebuilds its
    /// DOM (a new video, an ad, a layout change).
    static let extraction = """
    (function () {
      if (window.__spoolExtraction) { return; }
      window.__spoolExtraction = true;
      const css = `
        html, body, * { visibility: hidden !important; pointer-events: none !important; }
        .spool-visible {
          visibility: visible !important; opacity: 1 !important;
          padding: 0 !important; margin: 0 !important; background: #000 !important;
          width: 100vw !important; height: 100vh !important;
          position: fixed !important; top: 0 !important; left: 0 !important;
          overflow: visible !important; transform: none !important;
        }
        video.spool-visible { z-index: 2147483647 !important; object-fit: contain !important; }
        .ytp-caption-window-container, .ytp-caption-window-container *,
        .caption-window, .caption-window * { visibility: visible !important; z-index: 2147483647 !important; }
        .caption-window.ytp-caption-window-bottom { bottom: 4% !important; top: auto !important; margin-bottom: 0 !important; }
        .ytp-chrome-bottom, .ytp-chrome-top, .ytp-gradient-bottom, .ytp-gradient-top,
        .ytp-ce-element, .ytp-cards-teaser, .ytp-pause-overlay, .ytp-endscreen-content,
        .ytp-autonav-endscreen-countdown-overlay, .ytp-spinner { display: none !important; }
        html, body { background: #000 !important; overflow: hidden !important; visibility: visible !important; }
      `;
      const ensureStyle = () => {
        if (document.getElementById('spool-yt-video-style') || !document.head) { return; }
        const style = document.createElement('style');
        style.id = 'spool-yt-video-style';
        style.textContent = css;
        document.head.appendChild(style);
        const blackout = document.getElementById('spool-yt-blackout');
        if (blackout) { blackout.remove(); }
      };
      const mark = () => {
        ensureStyle();
        const video = document.querySelector('#movie_player video') || document.querySelector('video');
        if (!video) { return; }
        const chain = new Set();
        for (let node = video; node && node !== document.documentElement; node = node.parentElement) { chain.add(node); }
        document.querySelectorAll('.spool-visible').forEach((el) => { if (!chain.has(el)) { el.classList.remove('spool-visible'); } });
        chain.forEach((el) => { if (el !== document.body && !el.classList.contains('spool-visible')) { el.classList.add('spool-visible'); } });
      };
      mark();
      new MutationObserver(() => { requestAnimationFrame(mark); })
        .observe(document.documentElement, { childList: true, subtree: true });
      setInterval(mark, 1000);
    })();
    """

    /// The bridge: posts `state` messages and exposes `window.__spool` commands.
    static var page: String {
        """
        (function () {
          if (window.__spool) { return; }
          const post = (o) => {
            try { o.t = Date.now(); window.webkit.messageHandlers.\(self.bridgeName).postMessage(o); } catch (e) {}
          };
          const media = () => document.querySelector('#movie_player video') || document.querySelector('video');
          const api = () => document.getElementById('movie_player');
          \(AdDetectionScript.detection)
          window.__kasetAdAutoSkip = \(AdSkip.isEnabled ? "true" : "false");
          const adNow = () => { try { return !!isAdShowing(); } catch (e) { return false; } };
          const contentId = () => { try { return new URL(location.href).searchParams.get('v') || ''; } catch (e) { return ''; } };
          const videoData = () => {
            try { const p = api(); return (p && typeof p.getVideoData === 'function') ? (p.getVideoData() || {}) : {}; } catch (e) { return {}; }
          };
          const markUserAction = () => { window.__spoolUserActionAt = Date.now(); };

          const state = (ev) => {
            const d = videoData();
            const ad = adNow();
            const o = {
              kind: 'state', ev: ev,
              videoId: contentId() || null,
              title: ad ? null : (d.title || null),
              author: ad ? null : (d.author || null),
              live: !!d.isLive,
              ad: ad
            };
            const m = media();
            if (m) {
              o.paused = m.paused;
              o.ended = m.ended;
              o.currentTime = isFinite(m.currentTime) ? m.currentTime : 0;
              o.duration = isFinite(m.duration) ? m.duration : 0;
            } else {
              o.paused = null;
            }
            return o;
          };

          ['playing', 'pause', 'ended', 'loadedmetadata', 'durationchange', 'seeked', 'emptied', 'error', 'waiting']
            .forEach((ev) => {
              document.addEventListener(ev, (e) => {
                const t = e.target;
                if (t && t.tagName === 'VIDEO') { post(state(ev)); }
              }, true);
            });

          // Heartbeat: every second while playing (the scrubber), every 5 s otherwise.
          let lastBeat = 0;
          setInterval(() => {
            const m = media();
            const playing = !!m && !m.paused;
            const now = Date.now();
            if (now - lastBeat < (playing ? 950 : 4900)) { return; }
            lastBeat = now;
            post(Object.assign(state('hb'), { hb: true }));
          }, 500);

          // Backgrounding can make WebKit pause the media right after the app resigns active.
          // The app arms this guard just before; the pause is undone in the same JS turn.
          document.addEventListener('pause', (e) => {
            const until = window.__spoolBackgroundGuardUntil || 0;
            if (Date.now() > until) { return; }
            const t = e.target;
            if (!t || t.tagName !== 'VIDEO' || t.ended) { return; }
            if (Date.now() - (window.__spoolUserActionAt || 0) < 2000) { return; }
            const p = t.play();
            if (p && p.catch) { p.catch(() => {}); }
            post({ kind: 'bg', via: 'js-resume' });
          }, true);

          // The pause that comes with entering Picture in Picture (see `pictureInPicture`).
          document.addEventListener('pause', (e) => {
            const t = e.target;
            if (!t || t.tagName !== 'VIDEO' || t.ended) { return; }
            if (Date.now() > (window.__spoolPipResumeUntil || 0)) { return; }
            if (Date.now() - (window.__spoolUserActionAt || 0) < 1500) { return; }
            // Once: a later pause (from the Picture in Picture window) is the viewer's.
            window.__spoolPipResumeUntil = 0;
            setTimeout(() => {
              const p = t.play();
              if (p && p.catch) { p.catch((err) => post({ kind: 'playerr', msg: String(err) })); }
            }, 150);
          }, true);

          // Optional ad skipping. Each pass tries, in order:
          // 1. seek the ad to its end, whenever its duration is known (the reliable way);
          // 2. the skip button, only while it is on screen (it stays in the page, hidden, during
          //    the countdown, and a click on it then does nothing);
          // 3. for an ad whose duration is not known, play it at 16x until it ends.
          // Attempts are posted as `tried`; the end of the ad break is posted on its own, so the
          // log shows whether they worked. The rate is restored when the break ends.
          const skipButton = () => Array.from(document.querySelectorAll(
            '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, '
              + '.video-ads button, .ytp-ad-module button, .ytp-ad-player-overlay button'))
            .find((el) => el.offsetParent !== null && /skip/i.test(el.className || ''));
          let lastAdSkip = 0;
          let adBreak = null;
          const skipAdIfNeeded = () => {
            const m = media();
            if (!adNow()) {
              if (adBreak) {
                if (m && adBreak.rate !== null) { m.playbackRate = adBreak.rate; }
                post({ kind: 'ad', ended: true, ms: Date.now() - adBreak.at, attempts: adBreak.attempts, via: adBreak.via });
                adBreak = null;
              }
              return;
            }
            if (!window.__kasetAdAutoSkip) { return; }
            if (!adBreak) { adBreak = { at: Date.now(), attempts: 0, via: '', rate: null }; }
            const now = Date.now();
            if (now - lastAdSkip < 1000) { return; }
            lastAdSkip = now;
            // Last resort, for a break still on screen after 8 s: ask the app to load the video
            // again at its position. A reloaded watch page does not replay the ad break it was
            // interrupted by (as when moving to the next video and back). Once per break; the app
            // also limits it per video.
            if (!adBreak.reloadAsked && now - adBreak.at > 8000) {
              adBreak.reloadAsked = true;
              adBreak.attempts += 1;
              adBreak.via = 'reload';
              post({ kind: 'ad', via: 'reload', reload: true });
              return;
            }
            let via = null;
            if (m && isFinite(m.duration) && m.duration > 0 && m.currentTime < m.duration - 0.25) {
              m.currentTime = m.duration;
              via = 'seek-end';
            } else {
              const button = skipButton();
              if (button) {
                button.click();
                via = 'skip-button';
              } else if (m && m.playbackRate < 16) {
                if (adBreak.rate === null) { adBreak.rate = m.playbackRate; }
                m.playbackRate = 16;
                via = 'fast-forward';
              }
            }
            if (via) {
              adBreak.attempts += 1;
              adBreak.via = via;
              post({ kind: 'ad', via: via, duration: m && isFinite(m.duration) ? Math.round(m.duration * 10) / 10 : null });
            }
          };
          setInterval(skipAdIfNeeded, 500);

          // Ad diagnostics, for the shared log (Settings › Developer): what the player shows while
          // an ad plays, so an ad that was not skipped can be understood afterwards.
          let adReportedAt = 0;
          setInterval(() => {
            if (!adNow() || Date.now() - adReportedAt < 2000) { return; }
            adReportedAt = Date.now();
            const p = api();
            const m = media();
            let type = null;
            try { type = p.getPresentingPlayerType(true); } catch (e) {}
            const buttons = Array.from(document.querySelectorAll('[class*="skip"]'))
              .map((el) => (el.tagName + '.' + (el.className || '')).slice(0, 60) + (el.offsetParent ? '' : ' (hidden)'))
              .slice(0, 6);
            post({
              kind: 'adinfo',
              video: contentId(),
              classes: ((p && p.className) || '').split(' ').filter((c) => /ad|playing|paused/.test(c)).join(' '),
              type: type,
              buttons: buttons,
              time: m ? Math.round(m.currentTime * 10) / 10 : null,
              duration: m && isFinite(m.duration) ? Math.round(m.duration * 10) / 10 : null,
              rate: m ? m.playbackRate : null,
              autoSkip: !!window.__kasetAdAutoSkip
            });
          }, 500);
          document.addEventListener('playing', skipAdIfNeeded, true);

          // The app plays Up Next itself (with its own autoplay setting): turn YouTube's off.
          setInterval(() => {
            const toggle = document.querySelector('.ytp-autonav-toggle-button[aria-checked="true"]');
            if (toggle) { toggle.click(); }
          }, 2000);

          window.__spool = {
            state: () => state('poll'),
            play: () => {
              markUserAction();
              const m = media();
              if (m) { const p = m.play(); if (p && p.catch) { p.catch((e) => post({ kind: 'playerr', msg: String(e) })); } return 'media'; }
              const p = api();
              if (p && typeof p.playVideo === 'function') { p.playVideo(); return 'api'; }
              return 'no-media';
            },
            pause: () => {
              markUserAction();
              const m = media();
              if (m) { m.pause(); return 'media'; }
              const p = api();
              if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); return 'api'; }
              return 'no-media';
            },
            toggle: () => {
              const m = media();
              return (m && !m.paused) ? window.__spool.pause() : window.__spool.play();
            },
            seek: (seconds) => {
              const m = media();
              if (!m) { return 'no-media'; }
              m.currentTime = Math.max(0, seconds);
              return 'ok';
            },
            setVolume: (value) => {
              const m = media();
              if (!m) { return 'no-media'; }
              m.volume = Math.min(Math.max(value, 0), 1);
              m.muted = value <= 0;
              return 'ok';
            },
            setBackgroundGuard: (ms) => { window.__spoolBackgroundGuardUntil = Date.now() + ms; return 'ok'; },

            // Captions, quality, speed (the page's player API; from kaset's watch scripts).
            captionTracks: () => {
              const p = api();
              let tracks = [];
              try { tracks = p.getOption('captions', 'tracklist') || []; } catch (e) {}
              if (!tracks.length) {
                try {
                  const r = (p.getPlayerResponse && p.getPlayerResponse()) || window.ytInitialPlayerResponse;
                  tracks = (r && r.captions && r.captions.playerCaptionsTracklistRenderer
                    && r.captions.playerCaptionsTracklistRenderer.captionTracks) || [];
                } catch (e) {}
              }
              const text = (v) => !v ? '' : (typeof v === 'string' ? v : (v.simpleText || (v.runs || []).map((r) => r.text || '').join('')));
              return tracks.map((t) => ({
                lang: t.languageCode || '',
                name: text(t.displayName) || text(t.name) || t.languageName || t.languageCode || '',
                auto: t.kind === 'asr' || (t.vssId || '').indexOf('a.') === 0
              })).filter((t) => t.lang);
            },
            options: () => {
              const p = api();
              const m = media();
              const o = { captions: window.__spool.captionTracks(), caption: '', qualities: [], quality: '', rate: m ? m.playbackRate : 1 };
              try {
                const t = p.getOption('captions', 'track');
                o.caption = (t && t.languageCode) || '';
              } catch (e) {}
              try { o.qualities = (p.getAvailableQualityLevels() || []).filter((q) => q !== 'auto'); } catch (e) {}
              try { o.quality = p.getPlaybackQuality() || ''; } catch (e) {}
              return JSON.stringify(o);
            },
            setCaptions: (lang) => {
              const p = api();
              if (!p) { return 'no-player'; }
              if (!lang) {
                try { p.setOption('captions', 'track', {}); } catch (e) {}
                try { p.unloadModule('captions'); } catch (e) {}
                return 'off';
              }
              try { p.loadModule('captions'); } catch (e) {}
              const tracks = (() => { try { return p.getOption('captions', 'tracklist') || []; } catch (e) { return []; } })();
              const matches = tracks.filter((t) => t.languageCode === lang);
              const track = matches.find((t) => t.kind !== 'asr') || matches[0] || { languageCode: lang };
              try { p.setOption('captions', 'track', track); } catch (e) { return 'error'; }
              return 'ok';
            },
            setQuality: (level) => {
              const p = api();
              if (!p) { return 'no-player'; }
              try { p.setPlaybackQualityRange(level, level); } catch (e) {
                try { p.setPlaybackQuality(level); } catch (e2) { return 'error'; }
              }
              return 'ok';
            },
            pictureInPicture: () => {
              const m = media();
              if (!m || typeof m.webkitSetPresentationMode !== 'function') { return 'unsupported'; }
              const next = m.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture';
              // Entering Picture in Picture interrupts the audio session and WebKit pauses the
              // video; the window only shows once it plays again. A video that was playing is
              // resumed (the pause guard below).
              window.__spoolPipResumeUntil = (next === 'picture-in-picture' && !m.paused) ? Date.now() + 8000 : 0;
              try { m.webkitSetPresentationMode(next); } catch (e) { return 'error ' + e; }
              return next;
            },
            setRate: (rate) => {
              const p = api();
              try { if (p && typeof p.setPlaybackRate === 'function') { p.setPlaybackRate(rate); } } catch (e) {}
              const m = media();
              if (m) { m.playbackRate = rate; }
              return 'ok';
            }
          };
          post({ kind: 'boot', path: location.pathname });
        })();
        """
    }
}
