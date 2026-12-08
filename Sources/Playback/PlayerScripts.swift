import Foundation

/// JavaScript for the playback page (`music.youtube.com`, full desktop player, hidden 1×1).
///
/// Evolved from the spike's `PageScript` (see `docs/spike-findings.md`): same Media Session
/// ownership and keep-alive, plus a structured `state` message the native side mirrors.
/// Player-bar selectors come from kaset `SingletonPlayerWebView+ObserverScript.swift`.
enum PlayerScripts {
    static let bridgeName = "kaset"

    static func literal(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let json = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    /// Locates the slotted player bar and its parts (kaset `playerBarLookupFunctionJS`).
    static let playerBarLookup = """
    const __kasetPlayerBarSelectors = {
        title: '.ytmusic-player-bar.title, .ytmusicTrackInfoTitle',
        byline: '.ytmusic-player-bar.byline, .ytmusicTrackInfoByline',
        thumbnail: '.ytmusic-player-bar .thumbnail img, ytmusic-player-bar .image, img.ytmusicTrackInfoThumbnail',
        playPause: '.play-pause-button.ytmusic-player-bar, .ytmusicPlayerControlsPlayPauseButton button, '
            + '.ytMusicSmallViewportMiniplayerPlayPauseButton button',
        next: '.next-button.ytmusic-player-bar, .ytmusicPlayerControlsNextButton button, '
            + '.ytMusicSmallViewportMiniplayerNextButton button',
        previous: '.previous-button.ytmusic-player-bar, .ytmusicPlayerControlsPreviousButton button',
        menu: '.middle-controls-buttons.ytmusic-player-bar ytmusic-menu-renderer button, '
            + '.ytMusicMiniPlayerMenuButton button',
        likeRenderer: 'ytmusic-like-button-renderer',
        likeButton: 'like-button-view-model button',
        dislikeButton: 'dislike-button-view-model button'
    };
    // The narrow mini player only has play/pause and next: the rest sits on the player page.
    const __kasetPlayerPageSelectors = {
        playPause: 'ytmusic-player-controls .play-pause-button',
        next: 'ytmusic-player-controls .next-button',
        previous: 'ytmusic-player-controls .previous-button',
        menu: 'ytmusic-player-page ytmusic-menu-renderer.context-menu-button button'
    };
    function __kasetPlayerBar() {
        return document.querySelector('[slot="player-bar"]') || document.querySelector('ytmusic-player-bar');
    }
    function __kasetPlayerBarElement(name, playerBar = __kasetPlayerBar()) {
        if (!playerBar) { return null; }
        const onPage = __kasetPlayerPageSelectors[name];
        return playerBar.querySelector(__kasetPlayerBarSelectors[name])
            || (onPage ? document.querySelector(onPage) : null);
    }
    """

    /// Whether a menu entry removes the track from the queue. "Remove from playlist" sits above
    /// it and edits the user's playlist, so the word "remove" alone must never match.
    static let removeFromQueueEntry = """
    function __kasetIsRemoveFromQueueEntry(entry) {
        const data = entry.data || entry.__data || null;
        if (data) {
            try { return JSON.stringify(data).indexOf('removeFromQueue') !== -1; } catch (e) { return false; }
        }
        return /remove from queue|(retirer|supprimer) de la file|quitar de la (fila|cola)|aus der warteschlange entfernen/i
            .test(entry.textContent || '');
    }
    """

    /// Starts a track inside the loaded web app, without a page load: by firing the app's own
    /// `yt-navigate` event, or through the older router (`ytmusic-app.resolveCommand`, as kaset
    /// does) where a page still has it. Returns the mechanism used, or `false` when neither exists;
    /// the caller checks that the track really changed.
    static func watchEndpointScript(videoId: String, playlistId: String?) -> String {
        let list = playlistId.map { ", playlistId: \(self.literal($0))" } ?? ""
        return self.navigateScript(endpointJSON: "{ watchEndpoint: { videoId: \(self.literal(videoId))\(list) } }")
    }

    /// Sends `endpointJSON` (a JS object literal) to the loaded web app: through `resolveCommand`
    /// where the page still has it, else through a `yt-navigate` event.
    private static func navigateScript(endpointJSON: String) -> String {
        """
        (function () {
          const app = document.querySelector('ytmusic-app');
          if (!app) { return false; }
          const endpoint = \(endpointJSON);
          try {
            if (typeof app.resolveCommand === 'function') { app.resolveCommand(endpoint); return 'resolveCommand'; }
          } catch (e) {}
          try {
            app.dispatchEvent(new CustomEvent('yt-navigate', { bubbles: true, composed: true, detail: { endpoint: endpoint } }));
            return 'yt-navigate';
          } catch (e) { return false; }
        })();
        """
    }

    /// `params` of YouTube Music's own "Shuffle" on a playlist (ytmusicapi uses the same value):
    /// the server returns the list already shuffled, starting on a random track.
    static let shuffleParams = "wAEB8gECKAE%3D"

    /// Starts a playlist shuffled, inside the loaded web app (same mechanisms as
    /// `watchEndpointScript`).
    static func shuffledPlaylistScript(playlistId: String) -> String {
        self.navigateScript(endpointJSON: "{ watchPlaylistEndpoint: { playlistId: \(self.literal(playlistId)), params: \(self.literal(self.shuffleParams)) } }")
    }

    /// Names on `ytmusic-app` that look like a navigation entry point; logged when in-page
    /// navigation did not work so a replacement can be found.
    static let routerCandidatesScript = """
    (function () {
      const app = document.querySelector('ytmusic-app');
      if (!app) { return 'no ytmusic-app'; }
      const names = new Set();
      let p = app;
      for (let d = 0; p && d < 6 && p !== HTMLElement.prototype; d += 1) {
        Object.getOwnPropertyNames(p).forEach((n) => names.add(n));
        p = Object.getPrototypeOf(p);
      }
      return Array.from(names).filter((n) => /command|navigat|resolve|endpoint|route/i.test(n)).slice(0, 40).join(',');
    })();
    """

    /// Injected at document start into every document of the playback web view.
    static var page: String {
        """
        (function () {
          if (window.__kaset) { return; }
          \(self.playerBarLookup)
          \(self.removeFromQueueEntry)

          const post = (o) => {
            try { o.t = Date.now(); window.webkit.messageHandlers.\(self.bridgeName).postMessage(o); } catch (e) {}
          };
          const visDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState');
          const realVis = () => { try { return visDesc.get.call(document); } catch (e) { return 'unknown'; } };
          const media = () => document.querySelector('video') || document.querySelector('audio');
          // The slotted-bar lookup (kaset) is tried first; the spike's plain selectors and the
          // player API are fallbacks so controls keep working if the DOM shape differs.
          const legacy = {
            playPause: '.play-pause-button.ytmusic-player-bar',
            next: '.next-button.ytmusic-player-bar',
            previous: '.previous-button.ytmusic-player-bar'
          };
          const control = (name) => {
            let b = null;
            try { b = __kasetPlayerBarElement(name); } catch (e) {}
            if (!b && legacy[name]) { b = document.querySelector(legacy[name]); }
            return b;
          };
          const playerApi = () => {
            const p = document.querySelector('ytmusic-player');
            if (p && p.playerApi) { return p.playerApi; }
            return document.getElementById('movie_player');
          };
          // When the user (or a command from the app) caused a pause, the guard below must not undo it.
          const markUserAction = () => { window.__kasetUserActionAt = Date.now(); };
          const click = (name) => {
            if (name === 'playPause') { markUserAction(); }
            const b = control(name);
            if (b) { b.click(); return 'clicked'; }
            const m = media();
            const api = playerApi();
            try {
              if (name === 'playPause' && m) { if (m.paused) { m.play(); } else { m.pause(); } return 'media-toggle'; }
              if (name === 'next' && api && api.nextVideo) { api.nextVideo(); return 'api-next'; }
              if (name === 'previous' && api && api.previousVideo) { api.previousVideo(); return 'api-previous'; }
            } catch (e) { return 'error:' + String(e); }
            return 'missing:' + name;
          };
          const enabled = (name) => {
            const b = control(name);
            if (!b) { return true; }
            return !b.disabled && b.getAttribute('aria-disabled') !== 'true';
          };

          // The player's own record of the loaded video: id, title and author come from the same
          // object, so they always describe the same track.
          const videoData = () => {
            const read = (api) => {
              if (!api || typeof api.getVideoData !== 'function') { return null; }
              const d = api.getVideoData();
              const id = d && (d.video_id || d.videoId);
              return id ? { id: id, title: d.title || null, author: d.author || null } : null;
            };
            try {
              const p = document.querySelector('ytmusic-player');
              const d = read(p && p.playerApi);
              if (d) { return d; }
            } catch (e) {}
            try {
              const d = read(document.getElementById('movie_player'));
              if (d) { return d; }
            } catch (e) {}
            const id = new URLSearchParams(location.search).get('v');
            return { id: id, title: null, author: null };
          };

          // The Media Session metadata (title, artist, album, artwork) is set by the web app a
          // moment after the player switches video. Until then it still describes the previous
          // track, so it is only trusted once it changed since the video did, or when its title
          // matches the player's.
          let metaVideo = { id: undefined, staleMeta: null, staleTitle: null };
          const metadata = (track) => {
            const m = navigator.mediaSession && navigator.mediaSession.metadata;
            if (track.id !== metaVideo.id) {
              // Only a previous real video can leave stale details behind (not the page load).
              const stale = metaVideo.id ? m : null;
              metaVideo = { id: track.id, staleMeta: stale || null, staleTitle: stale ? stale.title : null };
            }
            const fresh = !!m && !!m.title && (
              (!!track.title && m.title === track.title)
              || m !== metaVideo.staleMeta || m.title !== metaVideo.staleTitle
            );
            if (fresh) {
              const art = m.artwork || [];
              return {
                fresh: true,
                title: m.title || null,
                artist: m.artist || null,
                album: m.album || null,
                artwork: art.length ? art[art.length - 1].src : null
              };
            }
            // Never pair the new video with the previous track's details: use the player's.
            const author = track.author ? track.author.replace(/ - Topic$/, '') : null;
            return { fresh: false, title: track.title, artist: author, album: null, artwork: null };
          };

          const text = (el, sel) => {
            const n = el.querySelector(sel);
            return n ? n.textContent.trim() : '';
          };
          // Bounded depth-first walk over a renderer's data (the fields sit at a varying depth):
          // `pick(node)` returns a value to stop with, or undefined/null to keep searching.
          const findInData = (root, pick) => {
            const seen = new Set();
            const visit = (value, depth) => {
              if (!value || typeof value !== 'object' || depth > 7 || seen.has(value)) { return undefined; }
              seen.add(value);
              const picked = pick(value);
              if (picked !== undefined && picked !== null) { return picked; }
              for (const child of Object.values(value)) {
                const found = visit(child, depth + 1);
                if (found !== undefined && found !== null) { return found; }
              }
              return undefined;
            };
            return visit(root, 0);
          };
          // Same reading as kaset's queue injection: the video id sits at a varying depth.
          const firstVideoId = (root) => findInData(root, (node) => {
            for (const [key, child] of Object.entries(node)) {
              if ((key === 'videoId' || key === 'video_id') && typeof child === 'string' && child) { return child; }
            }
            return undefined;
          }) || '';
          const QUEUE_ITEMS = 'ytmusic-player-queue-item, ytmusic-player-queue-item-renderer, '
            + 'ytmusic-player-queue ytmusic-responsive-list-item-renderer';
          // Credited artists of a track, from the byline runs of its queue item: the video id and the
          // runs come from the same renderer, so they never belong to different tracks. Cached per
          // video once found (the queue may not be rendered yet when the track starts).
          const artistRunsCache = {};
          const artistRuns = (id) => {
            if (!id) { return null; }
            if (artistRunsCache[id]) { return artistRunsCache[id]; }
            const items = document.querySelectorAll(QUEUE_ITEMS);
            for (const el of items) {
              const runs = findInData(el.data || el.__data || null, (node) => {
                const bylineRuns = node.longBylineText && node.longBylineText.runs;
                return node.videoId === id && Array.isArray(bylineRuns) ? bylineRuns : undefined;
              });
              if (runs) {
                const mapped = runs.map((run) => {
                  const endpoint = run && run.navigationEndpoint && run.navigationEndpoint.browseEndpoint;
                  return {
                    text: run && run.text,
                    navigationEndpoint: { browseEndpoint: { browseId: endpoint ? endpoint.browseId : null } }
                  };
                });
                artistRunsCache[id] = mapped;
                return mapped;
              }
            }
            return null;
          };
          const queueItemIsCurrent = (el) => {
            if (el.__kasetIsCurrent === true) { return true; }
            if (el.hasAttribute('selected') || el.hasAttribute('is-playlist-panel-video-renderer-selected')) { return true; }
            const aria = el.getAttribute('aria-current');
            if (aria === 'true' || aria === 'page') { return true; }
            return el.classList.contains('selected');
          };
          const queue = () => {
            const items = Array.from(document.querySelectorAll(QUEUE_ITEMS));
            return items.slice(0, 200).map((el) => ({
              videoId: firstVideoId(el.data || el.__data || null),
              title: text(el, '.song-title') || text(el, 'yt-formatted-string.title'),
              artist: text(el, '.byline') || text(el, 'yt-formatted-string.byline'),
              current: queueItemIsCurrent(el)
            }));
          };

          // Shuffle / repeat live on the player bar. Selectors and attributes are best effort.
          const barEl = () => document.querySelector('ytmusic-player-bar');
          // Newer web player: `ytmusic-wiz-player-controls` with `.ytmusicPlayerControls…Button` wrappers.
          const wizButton = (name) => document.querySelector('.ytmusicPlayerControls' + name + 'Button button');
          // Narrow layout: shuffle and repeat are on the player page's controls.
          const pageControls = () => document.querySelector('ytmusic-player-controls');
          const pageButton = (cls) => { const c = pageControls(); return c ? c.querySelector(cls) : null; };
          const shuffleButton = () => {
            const b = barEl();
            return (b ? b.querySelector('.shuffle') : null) || wizButton('Shuffle') || pageButton('.shuffle');
          };
          const repeatButton = () => {
            const b = barEl();
            return (b ? b.querySelector('.repeat') : null) || wizButton('Repeat') || pageButton('.repeat');
          };
          // Components that own the shuffle handler when the button is gone from the DOM (the
          // slotted mini player, then the player bar), and the queue object behind the queue list.
          const shuffleHosts = () => ['[slot="player-bar"]', 'ytmusic-player-bar', 'ytmusic-miniplayer']
            .map((sel) => document.querySelector(sel)).filter((el) => !!el);
          const shuffleComponent = () => shuffleHosts().find((el) => typeof el.onShuffleButtonClick === 'function') || null;
          const pageQueue = () => {
            const q = document.querySelector('ytmusic-player-queue');
            const qq = q && q.queue;
            return qq && typeof qq.shuffle === 'function' ? qq : null;
          };
          const SHUFFLE_KEYS = ['shuffleOn', 'isShuffleOn', 'isShuffled', 'shuffled'];
          // A boolean under one of the exact shuffle keys, in the queue store's state (two levels deep).
          const storeShuffle = () => {
            try {
              const q = document.querySelector('ytmusic-player-queue');
              const store = q && q.queue && q.queue.store;
              const state = store && typeof store.getState === 'function' ? store.getState() : null;
              if (!state || typeof state !== 'object') { return null; }
              const scan = (o, depth) => {
                for (const k of Object.keys(o)) {
                  const v = o[k];
                  if (SHUFFLE_KEYS.indexOf(k) !== -1 && typeof v === 'boolean') { return v; }
                  if (depth < 2 && v && typeof v === 'object') {
                    const found = scan(v, depth + 1);
                    if (found !== null) { return found; }
                  }
                }
                return null;
              };
              return scan(state, 1);
            } catch (e) { return null; }
          };
          // Whether shuffle is on, and which part of the page said so.
          const shuffleState = () => {
            for (const el of shuffleHosts()) {
              if (typeof el.shuffleOn === 'boolean') { return { on: el.shuffleOn, via: el.tagName.toLowerCase() + '.shuffleOn' }; }
            }
            const b = shuffleButton();
            if (b) {
              return { on: b.getAttribute('aria-pressed') === 'true' || b.hasAttribute('active') || b.classList.contains('active'), via: 'button' };
            }
            const stored = storeShuffle();
            if (stored !== null) { return { on: stored, via: 'queue-store' }; }
            return { on: null, via: 'none' };
          };
          const shuffleOn = () => shuffleState().on;
          // Clicks the shuffle button, else calls the handler the player bar runs for it, else
          // the queue's own shuffle.
          const toggleShuffle = () => {
            try {
              const b = shuffleButton();
              if (b) { b.click(); return 'clicked'; }
              const c = shuffleComponent();
              if (c) { c.onShuffleButtonClick(); return 'component'; }
              const qq = pageQueue();
              if (qq) { qq.shuffle(); return 'queue-shuffle'; }
            } catch (e) { return 'error:' + String(e); }
            return 'missing:shuffle';
          };
          const repeatMode = () => {
            const b = barEl() || (wizButton('Repeat') ? null : pageControls());
            const raw = b ? (b.getAttribute('repeat-mode_') || b.getAttribute('repeat-mode') || '') : '';
            const v = raw.toUpperCase();
            if (v) { return v === 'ALL' ? 'all' : (v === 'ONE' ? 'one' : 'off'); }
            // Newer controls: pressed state plus the label (one / all), in any language.
            const w = wizButton('Repeat');
            if (!w || w.getAttribute('aria-pressed') !== 'true') { return 'off'; }
            const label = (w.getAttribute('aria-label') || w.getAttribute('title') || '').toLowerCase();
            return / 1$|one|titre|song|track|morceau|canción|brano|einen/.test(label) ? 'one' : 'all';
          };

          \(AdDetectionScript.detection)
          \(AdDetectionScript.skipper)
          window.__kasetAdAutoSkip = \(AdSkip.isEnabled ? "true" : "false");
          const adNow = () => { try { return !!isAdShowing(); } catch (e) { return false; } };

          \(DataSaver.script)

          // Seconds of the current track already loaded past the playhead (BufferScripts).
          const bufferAhead = () => {
            try { return window.__kasetBuffer ? window.__kasetBuffer.ahead() : null; } catch (e) { return null; }
          };

          let lastQueueKey = '';
          // What identifies the reported track and its details, to post as soon as either moves.
          let lastTrackKey = '';
          const trackKey = (track, meta) => [track.id, meta.fresh, meta.title, meta.artwork].join('|');
          const state = (ev, withQueue) => {
            const m = media();
            const track = videoData();
            const meta = metadata(track);
            lastTrackKey = trackKey(track, meta);
            const out = {
              kind: 'state', ev: ev,
              paused: m ? m.paused : null,
              ended: m ? m.ended : null,
              currentTime: m ? Math.round(m.currentTime * 10) / 10 : null,
              duration: (m && isFinite(m.duration)) ? Math.round(m.duration * 10) / 10 : null,
              videoId: track.id,
              artistRuns: artistRuns(track.id),
              listId: new URLSearchParams(location.search).get('list'),
              title: meta.title, artist: meta.artist, album: meta.album, artwork: meta.artwork,
              metaFresh: meta.fresh,
              canNext: enabled('next'), canPrevious: enabled('previous'),
              shuffle: shuffleOn(), repeat: repeatMode(), ad: adNow(),
              buf: bufferAhead(),
              vis: realVis()
            };
            if (withQueue) {
              const q = queue();
              const key = JSON.stringify(q.map((e) => e.videoId + (e.current ? '*' : '')));
              if (key !== lastQueueKey) { lastQueueKey = key; out.queue = q; }
            }
            return out;
          };

          ['play', 'playing', 'pause', 'ended', 'waiting', 'stalled', 'error', 'emptied', 'loadedmetadata', 'seeked'].forEach((ev) => {
            document.addEventListener(ev, (e) => {
              const t = e.target;
              if (t && t.tagName && /^(VIDEO|AUDIO)$/.test(t.tagName)) {
                post(state(ev, ev === 'playing' || ev === 'loadedmetadata' || ev === 'emptied'));
              }
            }, true);
          });
          // Backgrounding can make WebKit pause the media a few milliseconds after the app resigns
          // active. The app arms this guard just before that; the pause is undone inside the same
          // JS turn, so the gap is a few milliseconds instead of a round trip through Swift.
          document.addEventListener('pause', (e) => {
            const until = window.__kasetBackgroundGuardUntil || 0;
            if (Date.now() > until || window.__kasetInterrupted) { return; }
            const t = e.target;
            if (!t || !t.tagName || !/^(VIDEO|AUDIO)$/.test(t.tagName) || t.ended) { return; }
            if (Date.now() - (window.__kasetUserActionAt || 0) < 2000) { return; }
            const p = t.play();
            if (p && p.catch) { p.catch(() => {}); }
            post({ kind: 'bg', via: 'js-resume' });
          }, true);
          window.addEventListener('visibilitychange', () => {
            post(state('visibilitychange', false));
            keepAlive();
          }, true);

          // Position/heartbeat: 2 s while playing, 5 s otherwise. Gaps in these are how
          // throttling or suspension shows up natively.
          let lastBeat = 0;
          setInterval(() => {
            const m = media();
            const playing = !!m && !m.paused;
            const now = Date.now();
            if (now - lastBeat < (playing ? 1900 : 4900)) { return; }
            lastBeat = now;
            post(Object.assign(state('hb', true), { kind: 'state', hb: true }));
          }, 1000);

          // The track's details settle after the media events of a track change, and nothing in
          // the media element signals it: post a state as soon as the Media Session metadata is
          // replaced, and check every 500 ms in case the web app edits it in place instead.
          const postIfTrackMoved = () => {
            try {
              const track = videoData();
              if (trackKey(track, metadata(track)) !== lastTrackKey) { post(state('track', true)); }
            } catch (e) {}
          };
          setInterval(postIfTrackMoved, 500);
          (function () {
            try {
              const ms = navigator.mediaSession;
              const desc = ms && typeof MediaSession !== 'undefined'
                ? Object.getOwnPropertyDescriptor(MediaSession.prototype, 'metadata') : null;
              if (!desc || !desc.get || !desc.set) { return; }
              Object.defineProperty(ms, 'metadata', {
                configurable: true,
                enumerable: true,
                get: function () { return desc.get.call(this); },
                set: function (value) {
                  desc.set.call(this, value);
                  setTimeout(postIfTrackMoved, 0);
                }
              });
            } catch (e) {}
          })();

          // Optional ad skipping (shared with the video page): seek the ad to its end, or press
          // its skip button when it is on screen. Next skips the track the ad comes with: never
          // use it. Rate limited so a wrong detection cannot act more than once every few seconds.
          // Attempts are posted as `tried`; the end of the ad is posted on its own, so the log
          // shows whether they worked.
          __kasetAdSkipper({
            adNow: adNow, media: media, post: post, throttleMs: 4000,
            steps: ['seekEnd', 'skipButton'],
            skipButtons: '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button',
            skipButtonClass: null, reloadAfterMs: null
          });

          // "Are you still listening?" (ytmusic-you-there-renderer) after a long session without
          // touching the page. While it is open YouTube pauses every new track right after it
          // starts. 1) keep the page's last-activity stamp fresh so it does not come up,
          // 2) press its button if it does, 3) resume a track it paused.
          setInterval(() => { try { window._lact = Date.now(); } catch (e) {} }, 30000);
          const STILL_THERE = 'ytmusic-you-there-renderer, yt-confirm-dialog-renderer';
          let dialogPausedAt = 0;
          document.addEventListener('pause', (e) => {
            const t = e.target;
            if (!t || !t.tagName || !/^(VIDEO|AUDIO)$/.test(t.tagName) || t.ended) { return; }
            if (Date.now() - (window.__kasetUserActionAt || 0) < 2000) { return; }
            const dlg = document.querySelector(STILL_THERE);
            if (dlg && dlg.offsetParent !== null) { dialogPausedAt = Date.now(); }
          }, true);
          let lastDialogReport = '';
          const dismissStillThere = () => {
            const dlg = document.querySelector(STILL_THERE);
            // Only a dialog on screen: templates of closed dialogs stay in the page.
            if (!dlg || dlg.offsetParent === null) { return; }
            const b = dlg.querySelector('#confirm-button button, #confirm-button, yt-button-renderer button, '
              + 'button-view-model button, tp-yt-paper-button, button, [role="button"]');
            const label = b ? ((b.getAttribute('aria-label') || b.textContent || b.tagName).trim().slice(0, 30)) : '';
            const report = dlg.tagName + '|' + label;
            if (report !== lastDialogReport) {
              lastDialogReport = report;
              post({ kind: 'dialog', tag: dlg.tagName.toLowerCase(), clicked: !!b, button: label });
            }
            if (b) { b.click(); }
            try { window._lact = Date.now(); } catch (e) {}
            setTimeout(() => {
              const m = media();
              if (m && m.paused && !m.ended && Date.now() - dialogPausedAt < 15000) {
                dialogPausedAt = 0;
                const p = m.play();
                if (p && p.catch) { p.catch(() => {}); }
                post({ kind: 'dialog', tag: 'resumed', clicked: true, button: '' });
              }
            }, 600);
          };
          setInterval(dismissStillThere, 2000);
          document.addEventListener('playing', () => setTimeout(dismissStillThere, 300), true);

          // Lock screen: own next/previous, neutralise ±10 s seek handlers.
          (function () {
            const ms = navigator.mediaSession;
            if (!ms || !ms.setActionHandler) { return; }
            const orig = ms.setActionHandler.bind(ms);
            const ours = {
              nexttrack: () => { post({ kind: 'ms', action: 'nexttrack' }); click('next'); },
              previoustrack: () => { post({ kind: 'ms', action: 'previoustrack' }); click('previous'); }
            };
            const apply = () => {
              try {
                orig('nexttrack', ours.nexttrack);
                orig('previoustrack', ours.previoustrack);
                orig('seekforward', null);
                orig('seekbackward', null);
              } catch (e) { post({ kind: 'ms', action: 'apply-failed', msg: String(e) }); }
            };
            ms.setActionHandler = (name, handler) => {
              if (name === 'nexttrack' || name === 'previoustrack') { return; }
              if (name === 'seekforward' || name === 'seekbackward') { return orig(name, null); }
              return orig(name, handler);
            };
            apply();
            document.addEventListener('playing', apply, true);
            setInterval(apply, 5000);
          })();

          // Unrequested pauses: post their context so the log says who paused (PauseDiagnostics).
          \(PauseDiagnostics.watcher)
          __kasetPauseWatch({
            post: post, adNow: adNow, vis: realVis,
            isMedia: (t) => !!t && !!t.tagName && /^(VIDEO|AUDIO)$/.test(t.tagName),
            userActionKey: '__kasetUserActionAt',
            flags: () => [
              Date.now() < (window.__kasetBackgroundGuardUntil || 0) ? 'guard' : '',
              window.__kasetInterrupted ? 'interrupted' : ''
            ].filter(Boolean).join(',')
          });

          // Keep the page alive while paused: an inaudible AudioContext that is never torn
          // down and is resumed whenever it is interrupted/suspended (spike findings §2).
          let ctx = null;
          function keepAlive() {
            // While a phone call (or other takeover) owns the audio, stay out of the way.
            if (window.__kasetInterrupted) { return; }
            try {
              if (!ctx) {
                const AC = window.AudioContext || window.webkitAudioContext;
                if (!AC) { return; }
                ctx = new AC();
                const gain = ctx.createGain();
                gain.gain.value = 0.00001;
                const osc = ctx.createOscillator();
                osc.frequency.value = 20;
                osc.connect(gain);
                gain.connect(ctx.destination);
                osc.start();
                ctx.onstatechange = () => {
                  post({ kind: 'ka', state: ctx.state });
                  if (window.__kasetInterrupted) { return; }
                  if (ctx.state === 'interrupted' || ctx.state === 'suspended') { ctx.resume().catch(() => {}); }
                };
              }
              if (ctx.state !== 'running') { ctx.resume().catch(() => {}); }
            } catch (e) { post({ kind: 'ka', state: 'error ' + String(e) }); }
          }
          document.addEventListener('playing', keepAlive, true);
          document.addEventListener('pause', keepAlive, true);

          window.__kaset = {
            state: () => state('poll', true),
            play: () => {
              const m = media();
              if (!m) { return 'no-media'; }
              const p = m.play();
              if (p && p.catch) { p.catch((err) => post({ kind: 'playerr', msg: String(err) })); }
              return 'play()';
            },
            pause: () => { const m = media(); if (!m) { return 'no-media'; } markUserAction(); m.pause(); return 'pause()'; },
            toggle: () => click('playPause'),
            // Page volume (0…1), used by the macOS player bar. The YouTube player keeps its own
            // volume and reapplies it, so it is set there too.
            // Audio diagnostics: element and YouTube player volume / mute, page visibility.
            audio: () => {
              const m = media();
              const p = document.getElementById('movie_player');
              const parts = [];
              if (m) {
                parts.push('el=' + m.tagName.toLowerCase(), 'muted=' + m.muted, 'vol=' + m.volume.toFixed(2),
                  'paused=' + m.paused, 'rs=' + m.readyState, 'src=' + (m.currentSrc ? m.currentSrc.slice(0, 5) : 'none'));
              } else {
                parts.push('el=none');
              }
              if (p && p.isMuted) { parts.push('yt.muted=' + p.isMuted(), 'yt.vol=' + p.getVolume()); } else { parts.push('yt=none'); }
              parts.push('vis=' + document.visibilityState, 'media#=' + document.querySelectorAll('video,audio').length);
              return parts.join(' ');
            },
            setVolume: (v) => {
              const value = Math.max(0, Math.min(1, Number(v) || 0));
              const player = document.getElementById('movie_player');
              if (player && player.setVolume) { player.setVolume(Math.round(value * 100)); }
              if (player && player.unMute && value > 0) { player.unMute(); }
              const m = media();
              if (m) { m.volume = value; m.muted = value === 0; }
              return 'volume ' + value;
            },
            next: () => click('next'),
            previous: () => click('previous'),
            // Queue editing goes through the page's own queue items (selectors best effort).
            playQueueIndex: (i) => {
              const items = Array.from(document.querySelectorAll(QUEUE_ITEMS));
              const el = items[i];
              if (!el) { return 'missing:queue-item'; }
              const play = el.querySelector('ytmusic-play-button-renderer') || el;
              play.click();
              return 'clicked';
            },
            // Awaitable removal used by queue editing: opens the entry's own menu, presses
            // "Remove from queue" and resolves once the queue shrank. On failure the result
            // carries what was found, so the app can show *why*.
            removeQueueIndexAsync: (i) => new Promise((resolve) => {
              const items = Array.from(document.querySelectorAll(QUEUE_ITEMS));
              const before = items.length;
              const el = items[i];
              if (!el) { return resolve('missing:queue-item(' + i + '/' + before + ')'); }

              const describe = (n) => n ? (n.tagName.toLowerCase() + (n.className ? '.' + String(n.className).split(' ').join('.') : '')) : 'none';
              const candidates = [
                'ytmusic-menu-renderer button',
                'ytmusic-menu-renderer tp-yt-paper-icon-button',
                'ytmusic-menu-renderer yt-icon-button',
                'ytmusic-menu-renderer',
                '[aria-label*="menu" i]',
                '[aria-label*="action" i]',
                '.menu button',
                '.menu'
              ];
              let menuButton = null;
              for (const sel of candidates) {
                menuButton = el.querySelector(sel);
                if (menuButton) { break; }
              }
              if (!menuButton) {
                return resolve('missing:menu in ' + describe(el) + ' children=' +
                  Array.from(el.children).map(describe).join(',').slice(0, 140));
              }
              // Menus can be hidden until hover/selection; make the row "active" first.
              try { el.dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); } catch (e) {}
              menuButton.click();

              let tries = 0;
              const poll = setInterval(() => {
                tries += 1;
                const entries = Array.from(document.querySelectorAll(
                  'ytmusic-menu-popup-renderer ytmusic-menu-service-item-renderer, '
                  + 'tp-yt-paper-listbox ytmusic-menu-service-item-renderer, '
                  + 'ytmusic-menu-service-item-renderer'
                ));
                const target = entries.find(__kasetIsRemoveFromQueueEntry);
                if (target) {
                  clearInterval(poll);
                  target.click();
                  let checks = 0;
                  const verify = setInterval(() => {
                    checks += 1;
                    if (document.querySelectorAll(QUEUE_ITEMS).length < before) {
                      clearInterval(verify);
                      resolve('removed');
                    } else if (checks > 30) {
                      clearInterval(verify);
                      resolve('readback-timeout(' + before + ')');
                    }
                  }, 100);
                } else if (tries > 25) {
                  clearInterval(poll);
                  try { document.body.click(); } catch (e) {}
                  resolve('menu-timeout entries=[' +
                    entries.map((e) => (e.textContent || '').trim().slice(0, 18)).join('|').slice(0, 120) + ']');
                }
              }, 100);
            }),
            inspectQueue: () => {
              const out = [];
              // The unified log truncates long lines: emit long values in pieces.
              const chunk = (label, value) => {
                const text = String(value === undefined ? 'undefined' : value).replace(/\\s+/g, ' ');
                for (let i = 0; i < text.length && i < 1500; i += 500) {
                  out.push(label + '[' + (i / 500) + ']: ' + text.slice(i, i + 500));
                }
              };
              const interesting = /reorder|move|drag|drop|swap|insert|remove|splice|queue|shuffle|index/i;
              const names = (o) => {
                const set = new Set();
                let p = o;
                for (let depth = 0; p && depth < 6 && p !== Object.prototype && p !== HTMLElement.prototype; depth += 1) {
                  Object.getOwnPropertyNames(p).forEach((n) => set.add(n));
                  p = Object.getPrototypeOf(p);
                }
                return Array.from(set).filter((n) => interesting.test(n)).slice(0, 60);
              };
              const targets = ['ytmusic-player-queue', 'ytmusic-queue', 'ytmusic-player-page', 'ytmusic-app', 'ytmusic-player-bar'];
              targets.forEach((tag) => {
                const el = document.querySelector(tag);
                out.push(tag + ': ' + (el ? names(el).join(',') : 'absent'));
              });
              const item = document.querySelector(QUEUE_ITEMS);
              if (item) {
                out.push('item: ' + item.tagName.toLowerCase() + ' attrs=' + Array.from(item.attributes).map((a) => a.name).join(','));
                out.push('item.methods: ' + names(item).join(','));
                const d = item.data || item.__data;
                out.push('item.data keys: ' + (d ? Object.keys(d).join(',') : 'none'));
                out.push('draggable=' + item.getAttribute('draggable') + ' handle=' + (item.querySelector('.drag-handle, [draggable], #drag-handle') ? 'yes' : 'no'));
                try {
                  out.push('item.data.canReorder=' + d.canReorder + ' playlistSetVideoId=' + (d.playlistSetVideoId ? 'yes' : 'no')
                    + ' playlistEditParams=' + (d.playlistEditParams ? 'yes' : 'no'));
                  chunk('item.data.queueNavigationEndpoint', JSON.stringify(d.queueNavigationEndpoint));
                } catch (e) { out.push('item.data error ' + e); }
              } else { out.push('no queue item'); }

              // What the queue component does on a drop, and what its queue object offers.
              const q = document.querySelector('ytmusic-player-queue');
              if (q) {
                const src = (name, f) => { if (typeof f === 'function') { chunk(name, Function.prototype.toString.call(f)); } else { out.push(name + ': ' + typeof f); } };
                src('q.onDrop', q.onDrop);
                out.push('q.selectedQueueItemIndex=' + q.selectedQueueItemIndex);
                const qq = q.queue;
                out.push('q.queue: ' + typeof qq + ' ctor=' + (qq && qq.constructor && qq.constructor.name)
                  + ' keys=' + Object.keys(qq || {}).slice(0, 40).join(','));
                if (qq && typeof qq === 'object') {
                  const all = new Set();
                  let p = qq;
                  for (let depth = 0; p && depth < 4 && p !== Object.prototype; depth += 1) {
                    Object.getOwnPropertyNames(p).forEach((n) => all.add(n));
                    p = Object.getPrototypeOf(p);
                  }
                  out.push('q.queue.members: ' + Array.from(all).slice(0, 90).join(','));
                }
                // The Polymer wrappers above are opaque proxies; the queue class's own methods and the
                // APIs behind it are plain code, so read those.
                if (qq && typeof qq === 'object') {
                  src('q.queue.removeItem', qq.removeItem);
                  src('q.queue.selectQueueItem', qq.selectQueueItem);
                  src('q.queue.shuffle', qq.shuffle);
                  src('q.queue.getItems', qq.getItems);
                  const interesting2 = /move|reorder|insert|add|swap|splice|update|replace|set.*items/i;
                  Object.keys(qq).filter((k) => /queueApi|serverQueueApi|store/i.test(k)).forEach((k) => {
                    const obj = qq[k];
                    if (!obj || typeof obj !== 'object') { out.push('q.queue.' + k + ': ' + typeof obj); return; }
                    const names = new Set();
                    let o = obj;
                    for (let depth = 0; o && depth < 4 && o !== Object.prototype; depth += 1) {
                      Object.getOwnPropertyNames(o).forEach((n) => names.add(n));
                      o = Object.getPrototypeOf(o);
                    }
                    const list = Array.from(names);
                    out.push('q.queue.' + k + ' ctor=' + (obj.constructor && obj.constructor.name) + ' members: ' + list.slice(0, 100).join(','));
                    list.filter((n) => interesting2.test(n) && typeof obj[n] === 'function').slice(0, 6).forEach((n) => {
                      src('q.queue.' + k + '.' + n, obj[n]);
                    });
                  });
                }
              } else { out.push('no ytmusic-player-queue'); }

              // Shuffle and repeat members, read-only: where the page keeps them today.
              const shuffleRepeat = /shuffle|repeat/i;
              ['[slot="player-bar"]', 'ytmusic-player-bar', 'ytmusic-miniplayer'].forEach((sel) => {
                const el = document.querySelector(sel);
                if (!el) { out.push(sel + ' shuffle/repeat: absent'); return; }
                const all = new Set();
                let p = el;
                for (let depth = 0; p && depth < 6 && p !== Object.prototype && p !== HTMLElement.prototype; depth += 1) {
                  Object.getOwnPropertyNames(p).forEach((n) => all.add(n));
                  p = Object.getPrototypeOf(p);
                }
                const found = Array.from(all).filter((n) => shuffleRepeat.test(n)).slice(0, 40).map((n) => {
                  let v;
                  try { v = typeof el[n] === 'function' ? 'fn' : String(el[n]).slice(0, 30); } catch (e) { v = 'unreadable'; }
                  return n + '=' + v;
                });
                out.push(sel + ' shuffle/repeat: ' + found.join(','));
              });
              try {
                const sq = document.querySelector('ytmusic-player-queue');
                const state = sq && sq.queue && sq.queue.store && sq.queue.store.getState();
                const keys = [];
                const walk = (o, path, depth) => {
                  if (!o || typeof o !== 'object') { return; }
                  Object.keys(o).forEach((k) => {
                    const v = o[k];
                    if (shuffleRepeat.test(k)) { keys.push(path + k + '=' + (v && typeof v === 'object' ? typeof v : String(v).slice(0, 30))); }
                    if (depth < 2) { walk(v, path + k + '.', depth + 1); }
                  });
                };
                walk(state, '', 1);
                out.push('queue store shuffle/repeat: ' + (keys.slice(0, 40).join(',') || 'none'));
              } catch (e) { out.push('queue store error ' + e); }
              return out.join('\\n');
            },
            // A phone call (or similar) takes the audio: pause the media and the keep-alive
            // context, and keep the page from resuming either until it is over.
            setBackgroundGuard: (ms) => {
              window.__kasetBackgroundGuardUntil = Date.now() + ms;
              return 'armed';
            },
            setInterrupted: (flag) => {
              window.__kasetInterrupted = !!flag;
              const m = media();
              if (flag) {
                if (m && !m.paused) { m.pause(); }
                if (ctx && ctx.state === 'running') { ctx.suspend().catch(() => {}); }
              } else if (ctx && ctx.state !== 'running') {
                ctx.resume().catch(() => {});
              }
              return flag ? 'interrupted' : 'cleared';
            },
            // Read-only probe of every page part the app drives, for the player health screen.
            // Nothing is clicked; `track` marks checks that only make sense with a track loaded.
            health: () => {
              const checks = [];
              const add = (id, ok, detail, track) => checks.push({ id: id, ok: !!ok, detail: detail || '', track: !!track });
              const m = media();
              const hasTrack = !!m && isFinite(m.duration) && m.duration > 0;
              add('media', m, m ? m.tagName.toLowerCase() + ' readyState=' + m.readyState : 'no video/audio element', false);
              const api = playerApi();
              const apiOk = !!api && typeof api.seekTo === 'function' && typeof api.getVideoData === 'function';
              add('playerApi', apiOk, api ? (api.id || api.tagName || 'playerApi') + (apiOk ? '' : ' without seekTo/getVideoData') : 'absent', false);
              const app = document.querySelector('ytmusic-app');
              // Either entry point: the router, or the handler behind the `yt-navigate` event.
              const routes = !!app && (typeof app.resolveCommand === 'function' || typeof app.handleNavigationEndpoint === 'function');
              add('router', routes,
                routes ? (typeof app.resolveCommand === 'function' ? 'resolveCommand' : 'yt-navigate') : (app ? 'no navigation handler' : 'no ytmusic-app'), false);
              const md = navigator.mediaSession && navigator.mediaSession.metadata;
              add('mediaSession', md && md.title, md && md.title ? md.title : 'no metadata', true);
              let bar = null;
              try { bar = __kasetPlayerBar(); } catch (e) {}
              add('playerBar', bar, bar ? bar.tagName.toLowerCase() : 'absent', false);
              ['playPause', 'next', 'previous'].forEach((name) => {
                let el = null;
                try { el = __kasetPlayerBarElement(name); } catch (e) {}
                const fallback = !el && legacy[name] ? document.querySelector(legacy[name]) : null;
                add(name, el || fallback, el ? '' : (fallback ? 'legacy selector only' : 'not found'), false);
              });
              const sb = shuffleButton();
              const sc = shuffleComponent();
              const sq = pageQueue();
              add('shuffle', sb || sc || sq,
                sb ? 'button' : (sc ? sc.tagName.toLowerCase() + '.onShuffleButtonClick' : (sq ? 'queue.shuffle()' : 'not found')), true);
              const ss = shuffleState();
              add('shuffleState', ss.on !== null, ss.on === null ? 'unknown' : 'on=' + ss.on + ' via ' + ss.via
                + (ss.via === 'button' && sb ? ' label=' + String(sb.getAttribute('aria-label') || sb.getAttribute('title') || '').slice(0, 40) : ''), true);
              const repeatAttr = (bar && (bar.hasAttribute('repeat-mode_') || bar.hasAttribute('repeat-mode'))) || !!wizButton('Repeat')
                || !!(pageControls() && pageControls().hasAttribute('repeat-mode'));
              add('repeat', repeatButton() && repeatAttr, (repeatButton() ? 'button' : 'no button') + ', ' + (repeatAttr ? 'mode=' + repeatMode() : 'no repeat-mode attribute'), false);
              let menu = null;
              try { menu = __kasetPlayerBarElement('menu'); } catch (e) {}
              if (!menu && bar) {
                menu = Array.from(bar.querySelectorAll('button')).find((b) => (b.getAttribute('aria-label') || '').toLowerCase() === 'action menu') || null;
              }
              add('menu', menu, menu ? '' : 'not found', true);
              const queueEl = document.querySelector('ytmusic-player-queue');
              const items = queue();
              add('queue', queueEl && items.length > 0, (queueEl ? 'component ok' : 'no ytmusic-player-queue') + ', ' + items.length + ' items', true);
              const withIds = items.filter((e) => e.videoId).length;
              add('queueIds', items.length > 0 && withIds === items.length, withIds + '/' + items.length + ' with a video id', true);
              const current = items.filter((e) => e.current).length;
              add('queueCurrent', current === 1, current + ' marked current', true);
              let summary = 'buffer script not loaded';
              try { if (window.__kasetBuffer) { summary = window.__kasetBuffer.summary(); } } catch (e) {}
              const ahead = bufferAhead();
              // Informational: an empty buffer at the end of a track is normal; only a missing readout fails.
              add('buffer', ahead !== null, (ahead === null ? '?' : ahead) + ' s ahead · ' + summary, true);
              return { hasTrack: hasTrack, checks: checks };
            },
            shuffle: () => toggleShuffle(),
            // Turns shuffle on or off, toggling only when the page is not already there.
            setShuffle: (on) => {
              const want = on === true || on === 'true';
              const now = shuffleOn();
              if (now === null) { return 'unknown'; }
              if (now === want) { return 'already'; }
              return toggleShuffle();
            },
            repeat: () => { const b = repeatButton(); if (!b) { return 'missing:repeat'; } b.click(); return 'clicked'; },
            seek: (t) => {
              const api = playerApi();
              try {
                if (api && typeof api.seekTo === 'function') { api.seekTo(t, true); return 'api-seek'; }
              } catch (e) {}
              const m = media();
              if (!m) { return 'no-media'; }
              m.currentTime = t;
              return 'media-seek';
            }
          };
          post({ kind: 'boot', path: location.pathname + location.search.slice(0, 40), vis: realVis() });
        })();
        """
    }
}
