import AppKit
import SwiftUI

/// The Mac's Picture in Picture: a small floating window, over every app and Space, that takes
/// the video's web view (`YouTubeVideoSurface`). Hover for controls; drag anywhere to move it,
/// resize from its edges (16:9 kept); double-click to go back to the watch screen.
@MainActor
final class MacPictureInPicture {
    static let shared = MacPictureInPicture()

    private var panel: NSPanel?

    func show(environment: AppEnvironment) {
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let size = NSSize(width: 400, height: 225)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.contentAspectRatio = size
        panel.minSize = NSSize(width: 240, height: 135)
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false

        let host = NSHostingView(rootView: MacPictureInPictureView().environment(environment))
        host.wantsLayer = true
        host.layer?.cornerRadius = 12
        host.layer?.masksToBounds = true
        panel.contentView = host

        // Bottom right of the screen the app is on, like the system's.
        if let screen = NSApp.mainWindow?.screen ?? NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.maxX - size.width - 24, y: area.minY + 24))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        self.panel?.orderOut(nil)
        self.panel?.contentView = nil
        self.panel = nil
    }
}

/// The floating window's content: the picture, and controls while the pointer is over it.
private struct MacPictureInPictureView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isHovering = false

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    var body: some View {
        let state = self.player.state
        ZStack {
            Color.black
            YouTubeVideoSurface(player: self.player)
                .allowsHitTesting(false)
            // Drags move the window; a double-click goes back to the watch screen.
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) { self.backToApp() }
            if self.isHovering {
                self.controls(state)
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { self.isHovering = hovering }
        }
        .ignoresSafeArea()
    }

    private func controls(_ state: YouTubePlaybackState) -> some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.5), .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack {
                HStack {
                    self.button("Back to Spool", systemImage: "pip.exit", action: self.backToApp)
                    Spacer()
                    self.button("Close", systemImage: "xmark") {
                        self.player.pause()
                        self.environment.isPictureInPicture = false
                    }
                }
                Spacer()
                HStack(spacing: 28) {
                    self.button("Skip back 10 seconds", systemImage: "gobackward.10") {
                        self.player.skip(by: -YouTubePlayer.skipInterval)
                    }
                    .disabled(state.isLive || state.isAd)
                    self.button(state.isPlaying ? "Pause" : "Play", systemImage: state.isPlaying ? "pause.fill" : "play.fill", size: 30) {
                        self.player.togglePlayPause()
                    }
                    self.button("Skip forward 10 seconds", systemImage: "goforward.10") {
                        self.player.skip(by: YouTubePlayer.skipInterval)
                    }
                    .disabled(state.isLive || state.isAd)
                }
                Spacer()
            }
            .padding(10)
        }
        .foregroundStyle(.white)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, size: CGFloat = 18, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .frame(width: size + 16, height: size + 16)
                .contentShape(Rectangle())
                .shadow(color: .black.opacity(0.5), radius: 4)
        }
        .buttonStyle(.plain)
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }

    /// Closes the floating window and shows the video in the app again.
    private func backToApp() {
        self.environment.isPictureInPicture = false
        self.environment.isVideoPresented = true
        NSApp.activate()
        TrackChangeNotifier.showMainWindow()
    }
}
