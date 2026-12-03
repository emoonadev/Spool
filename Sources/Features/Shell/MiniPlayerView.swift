import SwiftUI

/// Bottom accessory. Mirrors `PlaybackState`; buttons only send commands to the page.
struct MiniPlayerView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    let namespace: Namespace.ID
    /// Zoom source of Now Playing: one per tab bar, since each source has its own accessory.
    var transitionID: AppSource = .music
    let onTap: () -> Void

    var body: some View {
        if self.environment.activeMedia == .video, self.environment.youtubePlayer.state.videoId != nil {
            VideoMiniPlayer(placement: self.placement)
        } else {
            self.music
        }
    }

    private var music: some View {
        let state = self.environment.player.state
        return HStack(spacing: 12) {
            Button(action: self.onTap) {
                HStack(spacing: 12) {
                    ArtworkView(url: state.artworkURL, size: .row)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(state.title ?? "Not playing")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if self.placement != .inline, state.isAd {
                            Text("Advertisement")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if self.placement != .inline, let artist = state.artist {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Now Playing")

            Button {
                Haptics.tap()
                self.environment.player.togglePlayPause()
            } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 32, height: 32)
            }
            .foregroundStyle(.primary)
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")

            Button {
                Haptics.tap()
                self.environment.player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .frame(width: 32, height: 32)
            }
            .foregroundStyle(.primary)
            .disabled(!state.canGoNext)
            .accessibilityLabel("Next")
        }
        .padding(.horizontal, 12)
        .matchedTransitionSource(id: self.transitionID, in: self.namespace)
    }
}

/// The mini player while a video plays: 16:9 thumbnail, title and channel, play / pause and
/// Up Next. A tap opens the watch screen.
private struct VideoMiniPlayer: View {
    @Environment(AppEnvironment.self) private var environment
    let placement: TabViewBottomAccessoryPlacement?

    var body: some View {
        let state = self.environment.youtubePlayer.state

        HStack(spacing: 12) {
            Button { self.environment.isVideoPresented = true } label: {
                HStack(spacing: 12) {
                    ArtworkView(url: state.thumbnailURL, size: .row)
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(width: 56, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(state.title ?? "")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if self.placement != .inline {
                            Text(state.isAd ? String(localized: "Advertisement") : (state.channelName ?? ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Now Playing")

            Button {
                Haptics.tap()
                self.environment.youtubePlayer.togglePlayPause()
            } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 32, height: 32)
            }
            .foregroundStyle(.primary)
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")

            Button {
                Haptics.tap()
                self.environment.playNextVideo()
            } label: {
                Image(systemName: "forward.fill")
                    .frame(width: 32, height: 32)
            }
            .foregroundStyle(.primary)
            .disabled(self.environment.youtubeWatch.nextVideo == nil)
            .accessibilityLabel("Next")
        }
        .padding(.horizontal, 12)
    }
}
