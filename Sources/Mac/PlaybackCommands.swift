import SwiftUI

/// Menu bar: a Controls menu with the usual music app shortcuts, and View items for the side
/// panels and sidebar destinations.
struct PlaybackCommands: Commands {
    let environment: AppEnvironment

    private var player: WebPlayer { self.environment.player }

    private var isPlaying: Bool {
        self.environment.isVideoActive ? self.environment.youtubePlayer.state.isPlaying : self.player.state.isPlaying
    }

    var body: some Commands {
        CommandMenu("Controls") {
            // Space is handled by `SpaceBarMonitor` so it still types in text fields.
            // These act on whichever engine plays: a video or music.
            Button(self.isPlaying ? "Pause" : "Play") { self.environment.togglePlayback() }
            Button("Next") { self.environment.skipToNext() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Previous") { self.environment.skipToPrevious() }
                .keyboardShortcut(.leftArrow, modifiers: .command)

            Divider()

            Button("Go Forward 10 Seconds") { self.environment.seek(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Go Back 10 Seconds") { self.environment.seek(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

            Divider()

            Button("Increase Volume") { self.environment.setVolume(self.player.volume + 0.1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("Decrease Volume") { self.environment.setVolume(self.player.volume - 0.1) }
                .keyboardShortcut(.downArrow, modifiers: .command)

            Divider()

            Button(self.player.state.isShuffleEnabled ? "Turn Off Shuffle" : "Shuffle") { self.player.toggleShuffle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button("Repeat: \(self.repeatLabel)") { self.player.cycleRepeat() }
                .keyboardShortcut("r", modifiers: [.command, .control])

            Divider()

            Button("Like Song") {
                guard let videoId = self.player.state.videoId else { return }
                Task { await MacShell.current?.nowPlaying.toggleLike(videoId: videoId) }
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(self.player.state.videoId == nil || self.environment.auth.state != .signedIn || MacShell.current == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Show Video") { self.environment.isVideoPresented.toggle() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(!self.environment.isVideoActive)
            Button("Video Full Screen") { Platform.setVideoFullScreen(!self.environment.isVideoFullScreen) }
                .keyboardShortcut("f", modifiers: [.command, .control])
                .disabled(!self.environment.isVideoActive)
            Button("Lyrics") { MacShell.current?.toggle(.lyrics) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Queue") { MacShell.current?.toggle(.queue) }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Divider()
            Button("Refresh") { MacShell.current?.refreshCurrent() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Search") { MacShell.current?.focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
            Button("Home") { MacShell.current?.select(.home) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Explore") { MacShell.current?.select(.explore) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Library") { MacShell.current?.select(.library) }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(self.environment.auth.state != .signedIn)
            Divider()
        }

        CommandGroup(replacing: .newItem) {
            Button("Open YouTube Link from Clipboard") {
                guard let text = NSPasteboard.general.string(forType: .string), let link = YouTubeLink(string: text) else {
                    self.environment.player.showNotice(String(localized: "The clipboard has no YouTube link."))
                    return
                }
                Task { await self.environment.open(link) }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
        }
    }

    private var repeatLabel: String {
        switch self.player.state.repeatMode {
        case .off: String(localized: "Off")
        case .all: String(localized: "All")
        case .one: String(localized: "One")
        }
    }
}

/// Space toggles playback anywhere in the window except while typing.
@MainActor
enum SpaceBarMonitor {
    private static var monitor: Any?

    static func install() {
        guard self.monitor == nil else { return }
        self.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard event.keyCode == 49, modifiers.isEmpty, !event.isARepeat else { return event }
            // Local monitors run on the main thread.
            let isTyping = event.window.map { $0.attachedSheet != nil || $0.firstResponder is NSText } ?? true
            guard !isTyping else { return event }
            MainActor.assumeIsolated { AppEnvironment.shared.togglePlayback() }
            return nil
        }
    }
}
