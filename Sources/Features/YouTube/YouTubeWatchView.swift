import SwiftUI

/// The video watch screen: the page's picture on top, then the title, the channel and the
/// transport. A first version; the full players (Up Next, landscape, mini player, the Mac
/// player bar) build on it.
struct YouTubeWatchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    var body: some View {
        let state = self.player.state

        VStack(spacing: 0) {
            YouTubeVideoSurface(player: self.player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(.black)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title ?? "")
                            .font(.title3.weight(.semibold))
                            .textSelection(.enabled)
                        if let channel = state.channelName {
                            Text(channel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    YouTubeTransport(player: self.player)
                }
                .padding(AdaptiveLayout.horizontalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Hide", systemImage: "chevron.down") { self.dismiss() }
                    .help("Hide the video; it keeps playing")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Close", systemImage: "xmark") { self.environment.stopVideo() }
                    .help("Stop the video")
            }
        }
    }
}

/// Scrubber with elapsed / total time, and ±10 s around play / pause. A live stream has no
/// scrubber, only its badge.
struct YouTubeTransport: View {
    let player: YouTubePlayer

    @State private var scrubPosition: Double?

    var body: some View {
        let state = self.player.state

        VStack(spacing: 12) {
            if state.isLive {
                Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let position = self.scrubPosition ?? state.position(at: context.date)
                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { position },
                                set: { self.scrubPosition = $0 }
                            ),
                            in: 0 ... max(state.duration, 1)
                        ) { editing in
                            if !editing, let target = self.scrubPosition {
                                self.player.seek(to: target)
                                self.scrubPosition = nil
                            }
                        }
                        .disabled(state.duration <= 0 || state.isAd)
                        HStack {
                            Text(Self.format(position))
                            Spacer()
                            Text(Self.format(state.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 40) {
                Button("Skip back 10 seconds", systemImage: "gobackward.10") {
                    Haptics.tap()
                    self.player.skip(by: -YouTubePlayer.skipInterval)
                }
                .disabled(state.isLive || state.isAd)
                Button(state.isPlaying ? "Pause" : "Play", systemImage: state.isPlaying ? "pause.fill" : "play.fill") {
                    Haptics.tap()
                    self.player.togglePlayPause()
                }
                .font(.largeTitle)
                Button("Skip forward 10 seconds", systemImage: "goforward.10") {
                    Haptics.tap()
                    self.player.skip(by: YouTubePlayer.skipInterval)
                }
                .disabled(state.isLive || state.isAd)
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            if state.isAd {
                Text("Advertisement")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
