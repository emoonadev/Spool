import Foundation

/// Explains pauses nobody asked for: the page-side watcher script and the log line built from it.
enum PauseDiagnostics {
    /// A command, user action or track change this close to a pause explains it (seconds).
    static let explainedWindow: TimeInterval = 2
    /// A pause this close to the end of the track is the track ending (seconds).
    static let endMargin: TimeInterval = 1.5

    /// What the app knew at the moment of the pause; ages are seconds before the pause, `nil` for never.
    struct NativeContext: Equatable {
        var commandAge: TimeInterval?
        var remoteAge: TimeInterval?
        var trackChangeAge: TimeInterval?
        var appState: String
        var output: String
        var system: String

        /// The context with the device facts (app state, audio output, lock state) read now.
        @MainActor
        static func current(commandAge: TimeInterval?, remoteAge: TimeInterval?, trackChangeAge: TimeInterval?) -> Self {
            Self(
                commandAge: commandAge, remoteAge: remoteAge, trackChangeAge: trackChangeAge,
                appState: DeviceContext.appState, output: DeviceContext.audioOutput, system: DeviceContext.lockState
            )
        }
    }

    /// Seconds from `date` to `now`, or `nil` when `date` is `.distantPast` (never happened).
    static func age(of date: Date, at now: Date) -> TimeInterval? {
        date == .distantPast ? nil : now.timeIntervalSince(date)
    }

    /// When the pause happened: the page posts its context `waitMs` after it.
    static func pauseDate(_ page: [String: Any], receivedAt: Date) -> Date {
        receivedAt.addingTimeInterval(-((page["waitMs"] as? NSNumber)?.doubleValue ?? 0) / 1000)
    }

    /// The `[pause]` line for a `pausectx` message, or `nil` when the pause is explained
    /// (recent app command, remote command, page input, track change, or the end of the track).
    /// A recent page Media Session action does not explain it: it comes from the system.
    static func logLine(_ page: [String: Any], native: NativeContext) -> String? {
        func number(_ key: String) -> Double? { (page[key] as? NSNumber)?.doubleValue }
        func text(_ key: String) -> String {
            let value = page[key] as? String ?? ""
            return value.isEmpty ? "-" : value
        }
        func int(_ key: String) -> String { number(key).map { String(Int($0)) } ?? "-" }
        func flag(_ key: String) -> String {
            (page[key] as? Bool).map { $0 ? "true" : "false" } ?? "?"
        }

        let userAge = number("userMs").map { $0 / 1000 }
        let inputAge = number("inputMs").map { $0 / 1000 }
        let actionAge = number("msActMs").map { $0 / 1000 }
        let recent = [userAge, inputAge, native.commandAge, native.remoteAge]
        if recent.contains(where: { ($0 ?? -1) >= 0 && ($0 ?? -1) < self.explainedWindow }) { return nil }
        if let change = native.trackChangeAge, abs(change) < self.explainedWindow { return nil }
        let ct = number("ct") ?? 0
        let dur = number("dur") ?? 0
        if dur > 0, dur - ct < self.endMargin { return nil }

        return "unrequested \(Int(ct))/\(Int(dur))s ahead=\(int("ahead"))s rs=\(int("rs")) ns=\(int("ns")) "
            + "err=\(int("err")) vis=\(text("vis")) focus=\(flag("focus")) still=\(flag("still")) "
            + "ad=\(flag("ad")) muted=\(flag("muted")) ms=\(text("msState")) "
            + "msAct=\(text("msAct"))@\(self.format(actionAge)) user=\(self.format(userAge)) "
            + "input=\(self.format(inputAge)) cmd=\(self.format(native.commandAge)) "
            + "remote=\(self.format(native.remoteAge)) track=\(self.format(native.trackChangeAge)) "
            + "app=\(native.appState) out=\(native.output) sys=\(native.system) flags=\(text("flags")) "
            + "dialogs=\(text("dialogs")) later=\(text("later"))"
    }

    /// Compact age for the log: `never`, `1.2s` under 10 s, `45s` under an hour, else `12m`.
    static func format(_ age: TimeInterval?) -> String {
        guard let age else { return "never" }
        if age < 10 { return String(format: "%.1fs", age) }
        if age < 3600 { return "\(Int(age))s" }
        return "\(Int(age / 60))m"
    }

    /// Shared JS factory `__kasetPauseWatch(o)`: posts the page context of every pause that is not the track ending.
    nonisolated static var watcher: String {
        """
        function __kasetPauseWatch(o) {
          let inputAt = 0;
          let msAction = null;
          // Real clicks or keys inside the page (the web view can be on screen on the watch page).
          const mark = (e) => { if (e && e.isTrusted) { inputAt = Date.now(); } };
          ['pointerdown', 'keydown'].forEach((ev) => document.addEventListener(ev, mark, true));
          // The system (lock screen, headphones, media keys) calls the page's own play / pause
          // handlers without going through the app: report each call.
          try {
            const ms = navigator.mediaSession;
            if (ms && ms.setActionHandler) {
              const prev = ms.setActionHandler;
              ms.setActionHandler = function (name, handler) {
                let h = handler;
                if (typeof handler === 'function' && (name === 'play' || name === 'pause' || name === 'stop')) {
                  h = function () {
                    msAction = { name: name, at: Date.now() };
                    o.post({ kind: 'ms', action: name, msg: 'page handler' });
                    return handler.apply(this, arguments);
                  };
                }
                return prev.call(ms, name, h);
              };
            }
          } catch (e) {}
          const age = (at) => (at ? Date.now() - at : null);
          const ahead = (m) => {
            try {
              const b = m.buffered;
              for (let i = 0; i < b.length; i += 1) {
                if (b.start(i) <= m.currentTime + 0.5 && m.currentTime <= b.end(i)) { return Math.round(b.end(i) - m.currentTime); }
              }
              return 0;
            } catch (e) { return null; }
          };
          const DIALOGS = 'ytmusic-you-there-renderer, yt-confirm-dialog-renderer, tp-yt-paper-dialog, '
            + 'ytmusic-popup-container > *, tp-yt-iron-dropdown';
          // Tag names of dialogs and popups on screen (closed ones stay in the page, hidden).
          const dialogs = () => {
            try {
              const tags = [];
              Array.from(document.querySelectorAll(DIALOGS)).forEach((el) => {
                if (el.offsetParent === null) { return; }
                const tag = String(el.tagName || '').toLowerCase();
                if (tag && tags.indexOf(tag) === -1 && tags.length < 5) { tags.push(tag); }
              });
              return tags.join(',');
            } catch (e) { return ''; }
          };
          document.addEventListener('pause', (e) => {
            const t = e.target;
            if (!o.isMedia(t) || t.ended) { return; }
            const at = Date.now();
            let focus = null;
            try { focus = document.hasFocus(); } catch (err) {}
            const ctx = {
              kind: 'pausectx',
              ct: Math.round(t.currentTime * 10) / 10,
              dur: isFinite(t.duration) ? Math.round(t.duration * 10) / 10 : null,
              ahead: ahead(t), rs: t.readyState, ns: t.networkState, err: t.error ? t.error.code : null,
              muted: !!t.muted,
              vis: o.vis ? o.vis() : (document.visibilityState || 'unknown'),
              focus: focus,
              userMs: age(window[o.userActionKey]), inputMs: age(inputAt),
              msAct: msAction ? msAction.name : null, msActMs: msAction ? at - msAction.at : null,
              msState: (navigator.mediaSession && navigator.mediaSession.playbackState) || null,
              ad: o.adNow(), flags: o.flags ? o.flags() : '', dialogs: dialogs()
            };
            setTimeout(() => {
              ctx.later = dialogs();
              ctx.still = !!t.paused;
              ctx.waitMs = Date.now() - at;
              o.post(ctx);
            }, 1000);
          }, true);
        }
        """
    }
}
