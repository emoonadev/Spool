import JavaScriptCore
import Testing

@testable import KasetiOS

/// The page scripts are Swift string literals holding JavaScript: an escape such as `\n`
/// becomes a real newline inside a JS string and silently breaks the whole script on a device.
/// These tests run the scripts through JavaScriptCore (the same engine as the web view).
struct PageScriptTests {
    /// A tiny stand-in for the browser objects the page script touches at load time.
    static let prelude = """
    var __posts = [];
    function setInterval() { return 0; }
    function setTimeout() { return 0; }
    function clearInterval() {}
    function clearTimeout() {}
    var document = {
      querySelector: function () { return null; },
      querySelectorAll: function () { return []; },
      getElementById: function () { return null; },
      addEventListener: function () {},
      body: { click: function () {} },
      hasFocus: function () { return true; }
    };
    function Document() {}
    Object.defineProperty(Document.prototype, 'visibilityState', { get: function () { return 'visible'; }, configurable: true });
    var HTMLElement = function () {};
    var MutationObserver = function () { this.observe = function () {}; this.disconnect = function () {}; };
    var navigator = { mediaSession: { setActionHandler: function () {}, metadata: null } };
    var location = { pathname: '/', search: '' };
    var window = {
      webkit: { messageHandlers: { kaset: { postMessage: function (o) { __posts.push(o); } } } },
      addEventListener: function () {},
      location: location,
      navigator: navigator
    };
    """

    private func makeContext() -> JSContext {
        let context = JSContext()!
        context.exceptionHandler = { context, exception in context?.exception = exception }
        context.evaluateScript(Self.prelude)
        return context
    }

    @Test func pageScriptBootsAndExposesTheCommandAPI() {
        let context = self.makeContext()
        context.evaluateScript(PlayerScripts.page)

        #expect(context.exception == nil, "page script threw: \(context.exception?.toString() ?? "")")
        #expect(context.evaluateScript("typeof window.__kaset").toString() == "object")
        #expect(context.evaluateScript("__posts.length > 0 && __posts[0].kind").toString() == "boot")
        for command in ["play", "pause", "toggle", "next", "previous", "seek", "state",
                        "playQueueIndex", "removeQueueIndexAsync", "inspectQueue", "health", "shuffle", "setShuffle", "repeat", "setInterrupted", "setBackgroundGuard"]
        {
            #expect(
                context.evaluateScript("typeof window.__kaset.\(command)").toString() == "function",
                "missing command \(command)"
            )
        }
    }

    @Test func commandsDegradeGracefullyWithoutADOM() {
        let context = self.makeContext()
        context.evaluateScript(PlayerScripts.page)
        #expect(context.evaluateScript("window.__kaset.toggle()").toString() == "missing:playPause")
        #expect(context.evaluateScript("window.__kaset.seek(10)").toString() == "no-media")
        #expect(context.evaluateScript("typeof window.__kaset.inspectQueue()").toString() == "string")
        #expect(context.exception == nil)
    }

    @Test func healthProbeReportsMissingPartsWithoutADOM() throws {
        let context = self.makeContext()
        context.evaluateScript(PlayerScripts.page)
        let json = try #require(context.evaluateScript("JSON.stringify(window.__kaset.health())").toString())
        #expect(context.exception == nil, "health() threw: \(context.exception?.toString() ?? "")")

        let report = try #require(PlayerHealthReport.parse(json))
        #expect(report.hasTrack == false)
        #expect(report.checks.first?.id == "page")
        #expect(report.checks.first?.status == .ok)
        let byId = Dictionary(uniqueKeysWithValues: report.checks.map { ($0.id, $0) })
        #expect(byId["media"]?.status == .failing)
        #expect(byId["next"]?.status == .failing)
        // Track-only checks wait for a track instead of failing.
        #expect(byId["queue"]?.status == .needsTrack)
        #expect(byId["menu"]?.status == .needsTrack)
        #expect(byId["shuffle"]?.status == .needsTrack)
        #expect(byId["shuffleState"]?.status == .needsTrack)
        #expect(report.failing.allSatisfy { !$0.needsTrack })
    }

    @Test("Add to queue uses the page's own entry, and appends through Play next when YouTube answers it with nothing",
          arguments: [true, false])
    func addToQueueEndsUpLast(endEntryWorks: Bool) throws {
        let context = JSContext()!
        context.exceptionHandler = { context, exception in context?.exception = exception }
        context.evaluateScript("const endEntryWorks = \(endEntryWorks);" + Self.queuePage)
        context.evaluateScript(PlayerScripts.addToQueue(videoId: "NEW"))
        context.evaluateScript("__run(30000)")

        #expect(context.exception == nil, "addToQueue threw: \(context.exception?.toString() ?? "")")
        #expect(context.evaluateScript("__queue.join()").toString() == "NOW,LATER,NEW")
        #expect(context.evaluateScript("__results.map((r) => r.success + ':' + r.reason).join()").toString()
            == (endEntryWorks ? "true:queue-readback-confirmed" : "true:queue-appended"))
        #expect(context.evaluateScript("__clicks.join()").toString() == (endEntryWorks ? "end" : "end,next"))
    }

    /// A queue of two songs and the player's menu, with a manual clock.
    private static let queuePage = """
    var __now = 0, __timers = [], __results = [], __clicks = [], __queue = ['NOW', 'LATER'];
    Date.now = () => __now;
    var setTimeout = (fn, ms) => __timers.push({ at: __now + (ms || 0), fn: fn });
    function __run(until) {
        while (__timers.length) {
            __timers.sort((a, b) => a.at - b.at);
            if (__timers[0].at > until) { return; }
            const timer = __timers.shift();
            __now = timer.at;
            timer.fn();
        }
    }
    var window = { webkit: { messageHandlers: { kaset: { postMessage: (m) => __results.push(m) } } } };
    const store = {
        getState: () => ({ queue: { items: __queue } }),
        dispatch: (a) => { if (a.type === 'ADD_ITEMS') { __queue.splice(a.payload.index, 0, ...a.payload.items); } }
    };
    function entry(name, position, index) {
        const target = { videoId: 'NOW' };
        return {
            data: { serviceEndpoint: { queueAddEndpoint: { queueInsertPosition: position, queueTarget: target } } },
            click: () => {
                const video = target.videoId;
                __clicks.push(name);
                setTimeout(() => {
                    store.dispatch({ type: 'SET_QUEUE_CONTEXT_PARAMS' });
                    if (name === 'next' || endEntryWorks) {
                        store.dispatch({ type: 'ADD_ITEMS', payload: { index: index(), items: [video] } });
                    }
                }, 200);
            }
        };
    }
    const entries = [
        entry('next', 'INSERT_AFTER_CURRENT_VIDEO', () => 1),
        entry('end', 'INSERT_AT_END', () => __queue.length)
    ];
    const bar = { querySelector: () => ({ click: () => {} }) };
    var document = {
        body: { click: () => {} },
        querySelector: (s) => s === 'ytmusic-player-queue' ? { queue: { store: store } } : (s.includes('player-bar') ? bar : null),
        querySelectorAll: (s) => s.includes('menu-popup') ? entries : __queue.map((id) => ({ data: { videoId: id } })),
        getElementById: () => ({ getVideoData: () => ({ video_id: 'NOW' }) })
    };
    """

    /// "Remove from playlist" is listed first and would delete from the user's playlist.
    @Test func queueRemovalNeverPicksRemoveFromPlaylist() {
        let context = JSContext()!
        context.evaluateScript(PlayerScripts.removeFromQueueEntry)
        context.evaluateScript("""
        const entries = [
          { textContent: 'Remove from playlist', data: { serviceEndpoint: { playlistEditEndpoint: {} } } },
          { textContent: 'Remove from queue', data: { serviceEndpoint: { removeFromQueueEndpoint: {} } } }
        ];
        """)
        #expect(context.evaluateScript("entries.findIndex(__kasetIsRemoveFromQueueEntry)").toInt32() == 1)
        // Without data, only the full label counts.
        #expect(context.evaluateScript("__kasetIsRemoveFromQueueEntry({ textContent: 'Remove from playlist' })").toBool() == false)
        #expect(context.evaluateScript("__kasetIsRemoveFromQueueEntry({ textContent: 'Retirer de la file d’attente' })").toBool())
    }

    @Test func controlsMissingFromTheNarrowMiniPlayerComeFromThePlayerPage() {
        let context = JSContext()!
        context.evaluateScript("""
        const document = { querySelector: (selector) => selector.startsWith('ytmusic-player') ? 'page:' + selector : null };
        const emptyBar = { querySelector: () => null };
        """)
        context.evaluateScript(PlayerScripts.playerBarLookup)
        #expect(context.evaluateScript("__kasetPlayerBarElement('previous', emptyBar)").toString()
            == "page:ytmusic-player-controls .previous-button")
        #expect(context.evaluateScript("__kasetPlayerBarElement('menu', emptyBar)").toString()
            .hasSuffix("context-menu-button button"))
        #expect(context.evaluateScript("__kasetPlayerBarElement('title', emptyBar)").isNull)
    }

    /// The player switches video before the web app updates the Media Session: the state must
    /// never pair the new video with the previous track's title or artwork.
    @Test func stateNeverPairsANewVideoWithThePreviousTracksMetadata() throws {
        let context = self.makeContext()
        context.evaluateScript("""
        function URLSearchParams() { this.get = function () { return null; }; }
        var __video = { video_id: 'A', title: 'Song A', author: 'Artist A - Topic' };
        var __player = { getVideoData: function () { return __video; } };
        document.getElementById = function (id) { return id === 'movie_player' ? __player : null; };
        navigator.mediaSession.metadata = {
          title: 'Song A', artist: 'Artist A', album: 'Album A', artwork: [{ src: 'https://example.com/a.jpg' }]
        };
        """)
        context.evaluateScript(PlayerScripts.page)
        func state() throws -> PlaybackState {
            let json = try #require(context.evaluateScript("JSON.stringify(window.__kaset.state())").toString())
            let message = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            return PlaybackState().applying(message)
        }

        let first = try state()
        #expect(first.videoId == "A" && first.title == "Song A" && first.album == "Album A")
        #expect(first.isMetadataCurrent)

        // Next song: the player has B, the Media Session still describes A.
        context.evaluateScript("__video = { video_id: 'B', title: 'Song B', author: 'Artist B - Topic' };")
        let switching = try state()
        #expect(switching.videoId == "B")
        #expect(!switching.isMetadataCurrent)
        #expect(switching.title == "Song B" && switching.artist == "Artist B")
        #expect(switching.album == nil && switching.artworkURL == nil)

        // The web app sets B's metadata.
        context.evaluateScript("""
        navigator.mediaSession.metadata = {
          title: 'Song B', artist: 'Artist B', album: 'Album B', artwork: [{ src: 'https://example.com/b.jpg' }]
        };
        """)
        let settled = try state()
        #expect(settled.isMetadataCurrent && settled.title == "Song B" && settled.album == "Album B")
        #expect(settled.artworkURL?.absoluteString == "https://example.com/b.jpg")

        // Titles that differ between the player and the Media Session: replacing the metadata
        // after the video changed is enough.
        context.evaluateScript("__video = { video_id: 'C', title: 'Song C (Official Audio)', author: 'Artist C' };")
        #expect(try !state().isMetadataCurrent)
        context.evaluateScript("navigator.mediaSession.metadata = { title: 'Song C', artist: 'Artist C', album: '', artwork: [] };")
        let renamed = try state()
        #expect(renamed.isMetadataCurrent && renamed.title == "Song C")
        #expect(context.exception == nil, "page script threw: \(context.exception?.toString() ?? "")")
    }

    /// The credited artists come from the queue item of the playing video, never from another one.
    @Test func stateReportsTheArtistsOfTheQueueItemOfThePlayingVideo() throws {
        let context = self.makeContext()
        context.evaluateScript("""
        function URLSearchParams() { this.get = function () { return null; }; }
        var __video = { video_id: 'B', title: 'Song B', author: 'Artist B' };
        var __player = { getVideoData: function () { return __video; } };
        document.getElementById = function (id) { return id === 'movie_player' ? __player : null; };
        var __run = function (text, id) {
          return id ? { text: text, navigationEndpoint: { browseEndpoint: { browseId: id } } } : { text: text };
        };
        var __item = function (data) {
          return { data: data, hasAttribute: function () { return false; }, getAttribute: function () { return null; },
            classList: { contains: function () { return false; } }, querySelector: function () { return null; } };
        };
        var __items = [
          __item({ videoId: 'A', longBylineText: { runs: [__run('Someone', 'UCaaaaaaaaaaaaaaaaaaaaaa')] } }),
          __item({ playlistPanelVideoRenderer: { videoId: 'B', longBylineText: { runs: [
            __run('One', 'UCbbbbbbbbbbbbbbbbbbbbbb'), __run(' & ', null), __run('Two', 'MPLAUCcccccccccccccccccccccc')
          ] } } })
        ];
        document.querySelectorAll = function () { return __items; };
        """)
        context.evaluateScript(PlayerScripts.page)
        func state() throws -> PlaybackState {
            let json = try #require(context.evaluateScript("JSON.stringify(window.__kaset.state())").toString())
            let message = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            return PlaybackState().applying(message)
        }

        #expect(try state().artistIds == ["UCbbbbbbbbbbbbbbbbbbbbbb", "UCcccccccccccccccccccccc"])
        // A video without a queue item gets no ids.
        context.evaluateScript("__video = { video_id: 'Z', title: 'Song Z', author: 'Artist Z' };")
        #expect(try state().artistIds == nil)
        context.evaluateScript("__video = { video_id: 'A', title: 'Song A', author: 'Someone' };")
        #expect(try state().artistIds == ["UCaaaaaaaaaaaaaaaaaaaaaa"])
        #expect(context.exception == nil, "page script threw: \(context.exception?.toString() ?? "")")
    }

    /// The queue reads each item's video id at whatever depth the renderer holds it.
    @Test func queueReadsVideoIdsAtAnyDepth() throws {
        let context = self.makeContext()
        context.evaluateScript("""
        function URLSearchParams() { this.get = function () { return null; }; }
        var __player = { getVideoData: function () { return { video_id: 'A', title: 'Song A', author: 'X' }; } };
        document.getElementById = function (id) { return id === 'movie_player' ? __player : null; };
        var __deep = { a: { b: { c: { d: { e: { videoId: 'DEEP' } } } } } };
        var __tooDeep = { a: { b: { c: { d: { e: { f: { g: { h: { videoId: 'LOST' } } } } } } } } };
        var __first = { videoId: 'TOP', nested: { videoId: 'OTHER' } };
        var __items = [{ data: __deep }, { __data: __first }, { data: __tooDeep }, { data: { video_id: 'SNAKE' } }];
        document.querySelectorAll = function (s) {
          return s.includes('ytmusic-player-queue-item') ? __items.map(function (d) {
            return Object.assign({ hasAttribute: function () { return false; }, getAttribute: function () { return null; },
              classList: { contains: function () { return false; } }, querySelector: function () { return null; } }, d);
          }) : [];
        };
        """)
        context.evaluateScript(PlayerScripts.page)
        let json = try #require(context.evaluateScript("JSON.stringify(window.__kaset.state(null, true).queue)").toString())
        let items = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        #expect(items.map { $0["videoId"] as? String } == ["DEEP", "TOP", "", "SNAKE"])
        #expect(context.exception == nil, "page script threw: \(context.exception?.toString() ?? "")")
    }

    /// A context whose `document.querySelector` answers from `elements` (keyed by selector).
    private func makeShuffleContext(elements: String) -> JSContext {
        let context = self.makeContext()
        context.evaluateScript("""
        var __calls = [];
        var __elements = \(elements);
        document.querySelector = function (selector) { return __elements[selector] || null; };
        """)
        context.evaluateScript(PlayerScripts.page)
        return context
    }

    private static let queueElement = """
    { queue: { shuffle: function () { __calls.push('queue.shuffle'); } } }
    """

    @Test func shuffleFallsBackToTheQueueWhenTheButtonAndPlayerBarAreGone() {
        let context = self.makeShuffleContext(elements: "{ 'ytmusic-player-queue': \(Self.queueElement) }")
        #expect(context.evaluateScript("window.__kaset.shuffle()").toString() == "queue-shuffle")
        #expect(context.evaluateScript("__calls.join(',')").toString() == "queue.shuffle")
        #expect(context.exception == nil)
    }

    @Test func shufflePrefersThePlayerBarHandlerOverTheQueue() {
        let context = self.makeShuffleContext(elements: """
        { 'ytmusic-miniplayer': { tagName: 'YTMUSIC-MINIPLAYER', onShuffleButtonClick: function () { __calls.push('bar'); } },
          'ytmusic-player-queue': \(Self.queueElement) }
        """)
        #expect(context.evaluateScript("window.__kaset.shuffle()").toString() == "component")
        #expect(context.evaluateScript("__calls.join(',')").toString() == "bar")
        #expect(context.exception == nil)
    }

    @Test func shuffleStillClicksTheButtonFirst() {
        let context = self.makeShuffleContext(elements: """
        { 'ytmusic-player-bar': {
            querySelector: function (sel) {
              return sel === '.shuffle' ? { click: function () { __calls.push('click'); }, getAttribute: function () { return null; },
                hasAttribute: function () { return false; }, classList: { contains: function () { return false; } } } : null;
            },
            onShuffleButtonClick: function () { __calls.push('bar'); } },
          'ytmusic-player-queue': \(Self.queueElement) }
        """)
        #expect(context.evaluateScript("window.__kaset.shuffle()").toString() == "clicked")
        #expect(context.evaluateScript("__calls.join(',')").toString() == "click")
        #expect(context.exception == nil)
    }

    @Test func setShuffleOnlyTogglesWhenNeeded() {
        // Already on: nothing to do.
        let on = self.makeShuffleContext(elements: """
        { 'ytmusic-player-bar': { tagName: 'YTMUSIC-PLAYER-BAR', querySelector: function () { return null; }, shuffleOn: true, onShuffleButtonClick: function () { __calls.push('bar'); } } }
        """)
        #expect(on.evaluateScript("window.__kaset.setShuffle(true)").toString() == "already")
        #expect(on.evaluateScript("__calls.length").toInt32() == 0)
        // Off, and only the queue can toggle it.
        let off = self.makeShuffleContext(elements: """
        { 'ytmusic-player-queue': { queue: { shuffle: function () { __calls.push('queue.shuffle'); },
          store: { getState: function () { return { shuffleOn: false }; } } } } }
        """)
        #expect(off.evaluateScript("window.__kaset.setShuffle(true)").toString() == "queue-shuffle")
        #expect(off.evaluateScript("window.__kaset.setShuffle('true')").toString() == "queue-shuffle")
        // Nothing on the page.
        let none = self.makeShuffleContext(elements: "{}")
        #expect(none.evaluateScript("window.__kaset.setShuffle(true)").toString() == "unknown")
        #expect(none.evaluateScript("window.__kaset.shuffle()").toString() == "missing:shuffle")
        #expect(none.exception == nil)
    }

    @Test func setShuffleLeavesAnUnreadableStateAlone() {
        // No readable state at all: toggling could turn shuffle off.
        let context = self.makeShuffleContext(elements: "{ 'ytmusic-player-queue': \(Self.queueElement) }")
        #expect(context.evaluateScript("window.__kaset.setShuffle(true)").toString() == "unknown")
        #expect(context.evaluateScript("__calls.length").toInt32() == 0)
        // A store that only says shuffle is available is not a shuffle state.
        let store = self.makeShuffleContext(elements: """
        { 'ytmusic-player-queue': { queue: { shuffle: function () { __calls.push('queue.shuffle'); },
          store: { getState: function () { return { shuffleAvailable: true, nested: { shuffleEnabled: true } }; } } } } }
        """)
        #expect(store.evaluateScript("window.__kaset.setShuffle(true)").toString() == "unknown")
        #expect(store.evaluateScript("__calls.length").toInt32() == 0)
        #expect(store.exception == nil)
    }

    @Test func shuffleStateReadsThePlayerBarBeforeTheButtonAttributes() {
        let context = self.makeShuffleContext(elements: """
        { 'ytmusic-player-bar': { tagName: 'YTMUSIC-PLAYER-BAR', shuffleOn: true,
            hasAttribute: function () { return false; }, getAttribute: function () { return null; },
            querySelector: function (sel) {
              return sel === '.shuffle' ? { click: function () {}, getAttribute: function () { return null; },
                hasAttribute: function () { return false; }, classList: { contains: function () { return false; } } } : null;
            } } }
        """)
        #expect(context.evaluateScript("window.__kaset.setShuffle(true)").toString() == "already")
        // The button reads off, so "already" proves the player bar's own flag was read first.
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
    }

    @Test func injectedScriptsAreSyntacticallyValid() {
        let scripts: [(String, String)] = [
            ("playNext", PlayerScripts.playNext(videoId: "abc", afterVideoId: "def", attempt: 1)),
            ("addToQueue", PlayerScripts.addToQueue(videoId: "abc", attempt: 2)),
            ("watchEndpoint", PlayerScripts.watchEndpointScript(videoId: "abc", playlistId: "RDAMVMabc")),
            ("shuffledPlaylist", PlayerScripts.shuffledPlaylistScript(playlistId: "PLabc")),
            ("audioQualityOverride", PlaybackAudioQualityScripts.playbackAudioQualityOverrideScript),
            ("bufferBootstrap", BufferScripts.bootstrap(extended: true)),
            ("audioQualityBootstrap", PlaybackAudioQualityScripts.playbackAudioQualityBootstrapScript(quality: .high)),
            ("youtubePage", YouTubePlayerScripts.page),
            ("pauseWatcher", PauseDiagnostics.watcher),
        ]
        for (name, source) in scripts {
            let context = JSContext()!
            context.exceptionHandler = { context, exception in context?.exception = exception }
            // `new Function` parses without running it.
            context.evaluateScript("new Function(\(PlayerScripts.literal(source)))")
            #expect(context.exception == nil, "\(name) is not valid JavaScript: \(context.exception?.toString() ?? "")")
        }
    }

    @Test func adLogLinesTellAttemptsFromTheEndOfTheAd() {
        #expect(AdSkip.logLine(["kind": "ad", "via": "seek-end", "duration": 10.9]) == "tried via seek-end (ad 10.9s)")
        #expect(AdSkip.logLine(["kind": "ad", "via": "next"]) == "tried via next")
        #expect(AdSkip.logLine(["kind": "ad", "ended": true, "ms": 19_000, "attempts": 3, "via": "skip-button"])
            == "ad ended after 19.0s (attempts: 3, last: skip-button)")
        #expect(AdSkip.logLine(["kind": "ad", "ended": true, "ms": 1500, "attempts": 1]) == "ad ended after 1.5s (attempts: 1)")
    }
}
