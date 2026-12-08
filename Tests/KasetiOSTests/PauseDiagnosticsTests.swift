import Foundation
import JavaScriptCore
import Testing

@testable import KasetiOS

struct PauseDiagnosticsTests {
    private let page: [String: Any] = [
        "kind": "pausectx", "ct": 141.2, "dur": 177.0, "ahead": 36, "rs": 4, "ns": 2, "vis": "visible",
        "focus": false, "still": true, "ad": false, "muted": false, "msState": "playing",
        "dialogs": "", "later": "", "flags": "", "waitMs": 1000,
    ]
    private let native = PauseDiagnostics.NativeContext(
        commandAge: 45, remoteAge: nil, trackChangeAge: 60,
        appState: "active", output: "bluetooth#93", system: "unlocked"
    )

    @Test func unrequestedPauseLineCarriesPageAndNativeContext() {
        #expect(
            PauseDiagnostics.logLine(self.page, native: self.native)
                == "unrequested 141/177s ahead=36s rs=4 ns=2 err=- vis=visible focus=false still=true ad=false "
                + "muted=false ms=playing msAct=-@never user=never input=never cmd=45s remote=never track=60s "
                + "app=active out=bluetooth#93 sys=unlocked flags=- dialogs=- later=-"
        )
    }

    @Test func pausesExplainedByARecentActionAreNotLogged() {
        func line(_ extra: [String: Any], _ change: (inout PauseDiagnostics.NativeContext) -> Void = { _ in }) -> String? {
            var native = self.native
            change(&native)
            return PauseDiagnostics.logLine(self.page.merging(extra) { $1 }, native: native)
        }
        #expect(line(["userMs": 500]) == nil)
        #expect(line(["inputMs": 800]) == nil)
        #expect(line([:]) { $0.commandAge = 1.0 } == nil)
        #expect(line([:]) { $0.remoteAge = 0.5 } == nil)
        #expect(line([:]) { $0.trackChangeAge = -0.8 } == nil)
    }

    @Test func pauseFromTheSystemHandlerIsLoggedWithItsAge() throws {
        let line = try #require(PauseDiagnostics.logLine(
            self.page.merging(["msAct": "pause", "msActMs": 300]) { $1 }, native: self.native
        ))
        #expect(line.contains("msAct=pause@0.3s"))
        #expect(line.contains("out=bluetooth#93"))
    }

    @Test func olderActionsDoNotExplainAPause() throws {
        var native = self.native
        native.commandAge = 3
        let line = try #require(PauseDiagnostics.logLine(self.page.merging(["userMs": 2500]) { $1 }, native: native))
        #expect(line.contains("user=2.5s"))
        #expect(line.contains("cmd=3.0s"))
    }

    @Test func pauseAtTheEndOfTheTrackIsNotLogged() {
        #expect(PauseDiagnostics.logLine(self.page.merging(["ct": 176.0]) { $1 }, native: self.native) == nil)
        var live = self.page.merging(["ct": 10.0]) { $1 }
        live["dur"] = nil
        #expect(PauseDiagnostics.logLine(live, native: self.native) != nil)
    }

    @Test func agesAreCompact() {
        #expect(PauseDiagnostics.format(nil) == "never")
        #expect(PauseDiagnostics.format(1.24) == "1.2s")
        #expect(PauseDiagnostics.format(45.9) == "45s")
        #expect(PauseDiagnostics.format(7200) == "120m")
        #expect(PauseDiagnostics.age(of: .distantPast, at: Date()) == nil)
        let date = Date()
        #expect(PauseDiagnostics.pauseDate(["waitMs": 1000], receivedAt: date) == date.addingTimeInterval(-1))
    }

    private static let bootWatcher = """
    var __listeners = {};
    document.addEventListener = function (n, f) { (__listeners[n] = __listeners[n] || []).push(f); };
    var __timers = [];
    setTimeout = function (f) { __timers.push(f); return 1; };
    function fire(n, e) { (__listeners[n] || []).forEach(function (f) { f(e); }); }
    function runTimers() { var t = __timers; __timers = []; t.forEach(function (f) { f(); }); }
    var __media = { tagName: 'AUDIO', ended: false, paused: true, muted: false, currentTime: 141, duration: 177,
      readyState: 4, networkState: 2, error: null,
      buffered: { length: 1, start: function () { return 0; }, end: function () { return 177; } } };
    """

    private static let startWatcher = """
    __kasetPauseWatch({ post: function (o) { __posts.push(o); }, adNow: function () { return false; },
      isMedia: function (t) { return !!t && t.tagName === 'AUDIO'; }, userActionKey: '__kasetUserActionAt' });
    """

    private func makeContext(beforeWatcher: String = "") -> JSContext {
        let context = JSContext()!
        context.exceptionHandler = { context, exception in context?.exception = exception }
        context.evaluateScript(PageScriptTests.prelude)
        context.evaluateScript(Self.bootWatcher)
        context.evaluateScript(beforeWatcher)
        context.evaluateScript(PauseDiagnostics.watcher)
        context.evaluateScript(Self.startWatcher)
        return context
    }

    @Test func watcherPostsThePauseContextOnceTheDialogsHadTimeToShow() {
        let context = self.makeContext()
        let count = "__posts.filter(function (p) { return p.kind === 'pausectx'; }).length"

        context.evaluateScript("fire('pause', { target: __media });")
        #expect(context.evaluateScript(count).toInt32() == 0)
        context.evaluateScript("runTimers();")
        #expect(context.evaluateScript(count).toInt32() == 1)
        #expect(context.evaluateScript("var __ctx = __posts[__posts.length - 1]; __ctx.ct === 141 && __ctx.dur === 177 "
                + "&& __ctx.ahead === 36 && __ctx.still === true && __ctx.userMs === null").toBool())

        context.evaluateScript("__media.ended = true; fire('pause', { target: __media }); runTimers();")
        #expect(context.evaluateScript(count).toInt32() == 1)
        #expect(context.exception == nil)
    }

    @Test func mediaSessionPauseHandlerIsReportedAndStillRuns() {
        let context = self.makeContext(beforeWatcher: """
        var __registered = {};
        navigator.mediaSession.setActionHandler = function (n, h) { __registered[n] = h; };
        """)
        context.evaluateScript("""
        var __ran = 0;
        var __next = function () {};
        navigator.mediaSession.setActionHandler('pause', function () { __ran += 1; });
        navigator.mediaSession.setActionHandler('nexttrack', __next);
        __registered.pause();
        """)
        #expect(context.evaluateScript("__ran").toInt32() == 1)
        #expect(context.evaluateScript("__posts.filter(function (p) { return p.kind === 'ms' && p.action === 'pause'; }).length")
            .toInt32() == 1)
        #expect(context.evaluateScript("__registered.nexttrack === __next").toBool())
        #expect(context.exception == nil)
    }
}
