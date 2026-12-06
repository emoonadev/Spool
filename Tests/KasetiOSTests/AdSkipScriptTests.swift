import JavaScriptCore
import Testing

@testable import KasetiOS

/// The ad skippers of the music page and the video page, run through JavaScriptCore with a fake
/// player: what each one presses, in which order, how often, and what it reports.
struct AdSkipScriptTests {
    /// Fake player state and a clock the tests move by hand, on top of the page prelude.
    private static let fakePlayer = """
    var __now = 1000000;
    Date.now = function () { return __now; };
    var __intervals = [];
    function setInterval(f) { __intervals.push(f); return __intervals.length; }
    function tick() { __intervals.forEach(function (f) { try { f(); } catch (e) {} }); }
    var __ad = false;
    var __media = { duration: 14, currentTime: 0, playbackRate: 1, paused: false };
    var __next = { clicks: 0, click: function () { this.clicks += 1; } };
    var __skip = { clicks: 0, className: 'ytp-ad-skip-button', offsetParent: null, click: function () { this.clicks += 1; } };
    var __player = { className: '', classList: { contains: function (c) { return __ad && c === 'ad-showing'; } } };
    document.getElementById = function (id) { return id === 'movie_player' ? __player : null; };
    document.querySelector = function (s) {
      if (s === 'video' || s === '#movie_player video') { return __media; }
      if (s.indexOf('next-button') !== -1) { return __next; }
      return null;
    };
    document.querySelectorAll = function (s) { return s.indexOf('ytp-ad-skip-button') !== -1 ? [__skip] : []; };
    function __record(o) { __posts.push(o); }
    window.webkit.messageHandlers.kaset.postMessage = __record;
    window.webkit.messageHandlers.youtubePlayer = { postMessage: __record };
    """

    private func boot(_ script: String) -> JSContext {
        let context = JSContext()!
        context.exceptionHandler = { context, exception in context?.exception = exception }
        context.evaluateScript(PageScriptTests.prelude)
        context.evaluateScript(Self.fakePlayer)
        context.evaluateScript(script)
        #expect(context.exception == nil, "page script threw: \(context.exception?.toString() ?? "")")
        context.evaluateScript("window.__kasetAdAutoSkip = true;")
        return context
    }

    private func number(_ context: JSContext, _ expression: String) -> Double {
        context.evaluateScript(expression).toDouble()
    }

    private func string(_ context: JSContext, _ expression: String) -> String {
        context.evaluateScript(expression).toString() ?? ""
    }

    /// Attempts posted so far (not the end of the break).
    private let attempts = "__posts.filter(function (p) { return p.kind === 'ad' && !p.ended; })"

    private func vias(_ context: JSContext) -> String {
        self.string(context, "\(self.attempts).map(function (p) { return p.via; }).join()")
    }

    // MARK: Music page

    @Test func musicClicksTheSkipButtonWhenItIsOnScreen() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; __skip.offsetParent = {}; tick();")
        #expect(self.number(context, "__skip.clicks") == 1)
        #expect(self.number(context, "__next.clicks") == 0)
        #expect(self.vias(context) == "skip-button")
    }

    @Test func musicSeeksToTheEndOfTheAdAndNeverPressesNext() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("__ad = true; tick();")
        #expect(self.number(context, "__next.clicks") == 0)
        #expect(self.number(context, "__media.currentTime") == 14)
        #expect(self.vias(context) == "seek-end")
    }

    @Test func musicDoesNothingToAnAdWithoutDurationOrSkipButton() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; tick();")
        #expect(self.number(context, "__next.clicks") == 0)
        #expect(self.number(context, "\(self.attempts).length") == 0)
    }

    @Test func musicAttemptsAreThrottledToOneEveryFourSeconds() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; __skip.offsetParent = {}; tick();")
        context.evaluateScript("__now += 3999; tick();")
        #expect(self.number(context, "\(self.attempts).length") == 1)
        context.evaluateScript("__now += 2; tick();")
        #expect(self.number(context, "\(self.attempts).length") == 2)
    }

    @Test func musicReportsTheEndOfTheAd() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("__ad = true; tick(); __now += 2000; __ad = false; tick();")
        #expect(self.number(context, "__posts.filter(function (p) { return p.kind === 'ad' && p.ended === true; }).length") == 1)
    }

    @Test func musicDoesNothingWhenAutoSkipIsOff() {
        let context = self.boot(PlayerScripts.page)
        context.evaluateScript("window.__kasetAdAutoSkip = false; __ad = true; __skip.offsetParent = {}; tick();")
        #expect(self.number(context, "__skip.clicks + __next.clicks") == 0)
        #expect(self.number(context, "__posts.filter(function (p) { return p.kind === 'ad'; }).length") == 0)
    }

    // MARK: Video page

    @Test func videoSeeksAnAdOfKnownDurationToItsEnd() {
        let context = self.boot(YouTubePlayerScripts.page)
        context.evaluateScript("__ad = true; __skip.offsetParent = {}; tick();")
        #expect(self.number(context, "__media.currentTime") == 14)
        #expect(self.number(context, "__skip.clicks") == 0)
        #expect(self.vias(context) == "seek-end")
    }

    @Test func videoClicksTheSkipButtonWhenTheDurationIsUnknown() {
        let context = self.boot(YouTubePlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; __skip.offsetParent = {}; tick();")
        #expect(self.number(context, "__skip.clicks") == 1)
        #expect(self.vias(context) == "skip-button")
    }

    @Test func videoFastForwardsAnUnknownAdAndRestoresTheRate() {
        let context = self.boot(YouTubePlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; tick();")
        #expect(self.number(context, "__media.playbackRate") == 16)
        #expect(self.vias(context) == "fast-forward")
        context.evaluateScript("__now += 2000; __ad = false; tick();")
        #expect(self.number(context, "__media.playbackRate") == 1)
        #expect(self.string(context, "__posts.filter(function (p) { return p.ended === true; })[0].via") == "fast-forward")
    }

    @Test func videoAsksForOneReloadWhenTheBreakLastsTooLong() {
        let context = self.boot(YouTubePlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; tick();")
        context.evaluateScript("__now += 8001; tick();")
        #expect(self.number(context, "__posts.filter(function (p) { return p.reload === true; }).length") == 1)
        context.evaluateScript("__now += 1100; tick(); __now += 1100; tick();")
        #expect(self.number(context, "__posts.filter(function (p) { return p.reload === true; }).length") == 1)
    }

    @Test func videoAttemptsAreThrottledToOneEverySecond() {
        let context = self.boot(YouTubePlayerScripts.page)
        context.evaluateScript("__media.duration = NaN; __ad = true; __skip.offsetParent = {}; tick();")
        context.evaluateScript("__now += 999; tick();")
        #expect(self.number(context, "\(self.attempts).length") == 1)
        context.evaluateScript("__now += 2; tick();")
        #expect(self.number(context, "\(self.attempts).length") == 2)
    }
}
