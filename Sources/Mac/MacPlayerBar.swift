import AVKit
import SwiftUI

/// Player bar at the bottom of the content area, as in Kaset for macOS: one Liquid Glass capsule
/// with the track on the left, transport and progress in the middle, lyrics / queue on the right.
/// Every control is a command to the web player; what is drawn mirrors `PlaybackState`.
struct MacPlayerBar: View {
    private static let songInfoWidth: CGFloat = 234
    private static let compactSongInfoWidth: CGFloat = 116
    /// Below this width the title / artist column is dropped (Kaset's breakpoint).
    private static let compactBreakpoint: CGFloat = 760

    @Environment(AppEnvironment.self) private var environment
    @Environment(MacShell.self) private var shell

    var body: some View {
        // A video, when one is what plays: same bar, the video's details and transport.
        let isVideo = self.environment.isVideoActive
        let state = isVideo ? self.environment.youtubePlayer.state.nowPlaying : self.environment.player.state

        GeometryReader { proxy in
            let compact = proxy.size.width <= Self.compactBreakpoint
            HStack(spacing: 10) {
                Group {
                    if isVideo {
                        MacVideoInfo(compact: compact)
                    } else {
                        self.songInfo(state, compact: compact)
                    }
                }
                .frame(width: compact ? Self.compactSongInfoWidth : Self.songInfoWidth, height: 52)

                MacProgressSection(state: state, isVideo: isVideo)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)

                self.options
                    .frame(width: 142, height: 52)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: Song info

    private func songInfo(_ state: PlaybackState, compact: Bool) -> some View {
        HStack(spacing: 8) {
            ArtworkView(url: state.artworkURL, size: .row)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            if !compact {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title ?? String(localized: "Not Playing"))
                        .font(.system(size: 13))
                        .lineLimit(1)
                    self.artistButton(state)
                }
                .frame(width: 110, alignment: .leading)
            }

            self.likeButton(state)
            self.moreMenu(state)
        }
        .padding(.leading, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func artistButton(_ state: PlaybackState) -> some View {
        let text = Text(state.isAd ? String(localized: "Advertisement") : (state.artist ?? ""))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        if state.artist != nil, !state.isAd {
            Button {
                Task {
                    if let page = await self.shell.nowPlaying.authorPage(named: state.artist, videoId: state.videoId) {
                        self.shell.open(page)
                    }
                }
            } label: { text }
            .buttonStyle(.plain)
            .help("Go to Artist")
        } else {
            text
        }
    }

    @ViewBuilder
    private func likeButton(_ state: PlaybackState) -> some View {
        if self.environment.auth.state == .signedIn, let videoId = state.videoId {
            let liked = self.shell.nowPlaying.likeStatus == .like
            MacBarIconButton(label: liked ? "Unlike" : "Like") {
                Task { await self.shell.nowPlaying.toggleLike(videoId: videoId) }
            } icon: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 13))
                    .foregroundStyle(liked ? Color.brand : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
    }

    @ViewBuilder
    private func moreMenu(_ state: PlaybackState) -> some View {
        if let videoId = state.videoId {
            Menu {
                Button("Play Next", systemImage: "text.insert") { self.environment.player.playNext(videoId: videoId) }
                Button("Add to Queue", systemImage: "text.append") { self.environment.player.addToQueue(videoId: videoId) }
                Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                    self.environment.player.startRadio(videoId: videoId, fromCurrentTrack: true)
                }
                if let url = URL(string: "https://music.youtube.com/watch?v=\(videoId)") {
                    Divider()
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Copy Link", systemImage: "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help("More")
        }
    }

    // MARK: Options

    private var options: some View {
        HStack(spacing: 6) {
            if self.environment.isVideoActive {
                MacBarIconButton(label: "Show Video", isSelected: self.environment.isVideoPresented) {
                    self.environment.isVideoPresented.toggle()
                } icon: {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 15))
                        .foregroundStyle(self.environment.isVideoPresented ? Color.brand : .primary)
                }
            } else {
                MacBarIconButton(label: "Lyrics", isSelected: self.shell.sidePanel == .lyrics) {
                    self.shell.toggle(.lyrics)
                } icon: {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 15))
                        .foregroundStyle(self.shell.sidePanel == .lyrics ? Color.brand : .primary)
                }
            }
            MacBarIconButton(label: "Queue", isSelected: self.shell.sidePanel == .queue) {
                self.shell.toggle(.queue)
            } icon: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 15))
                    .foregroundStyle(self.shell.sidePanel == .queue ? Color.brand : .primary)
            }
        }
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

// MARK: - Video info

/// The playing video in the bar: thumbnail, title and channel (a click shows the watch screen),
/// and a menu to share it or close it.
private struct MacVideoInfo: View {
    @Environment(AppEnvironment.self) private var environment
    let compact: Bool

    /// The playing video's channel: from its details once loaded, else from the card it came from.
    private var channelRoute: YouTubeRoute? {
        let details = self.environment.youtubeWatch.details
        if details?.videoId == self.environment.youtubePlayer.state.videoId, let channel = details?.channel {
            return .channel(id: channel.channelId, name: channel.name)
        }
        return self.environment.currentVideo?.channelRoute
    }

    var body: some View {
        let state = self.environment.youtubePlayer.state

        HStack(spacing: 8) {
            Button { self.environment.isVideoPresented = true } label: {
                HStack(spacing: 8) {
                    ArtworkView(url: state.thumbnailURL, size: .row)
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(width: 50, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    if !self.compact {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.title ?? "")
                                .font(.system(size: 13))
                                .lineLimit(1)
                            YouTubeChannelSubtitle(
                                name: state.isAd ? String(localized: "Advertisement") : (state.channelName ?? ""),
                                route: state.isAd ? nil : self.channelRoute,
                                font: .system(size: 11)
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show Video")

            Menu {
                Button("Show Video", systemImage: "play.rectangle") { self.environment.isVideoPresented = true }
                if let url = self.environment.currentVideo?.watchURL {
                    Divider()
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Copy Link", systemImage: "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    }
                }
                Divider()
                Toggle("Autoplay", isOn: Bindable(self.environment.youtubeWatch).autoplay)
                Divider()
                YouTubePlaybackOptionsMenu()
                Divider()
                Button("Close Video", systemImage: "xmark") { self.environment.stopVideo() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help("More")
        }
        .padding(.leading, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Progress and transport

/// Transport row on top, elapsed / remaining at its sides and the seek lane under it.
private struct MacProgressSection: View {
    @Environment(AppEnvironment.self) private var environment

    let state: PlaybackState
    var isVideo = false

    @State private var isVolumePresented = false

    var body: some View {
        ZStack(alignment: .top) {
            if self.state.isAd {
                Text("Advertisement")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 34)
            } else {
                MacSeekLane(state: self.state).padding(.top, 18)
            }
            self.controls.padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        let player = self.environment.player
        return HStack(spacing: 6) {
            AirPlayRouteButton()
                .frame(width: 28, height: 28)
                .help("AirPlay")

            MacTransportControls(state: self.state, isVideo: self.isVideo)

            MacBarIconButton(label: "Volume") { self.isVolumePresented.toggle() } icon: {
                Image(systemName: MacPlayerFormat.volumeIcon(player.volume))
                    .font(.system(size: 14))
                    .contentTransition(.symbolEffect(.replace))
            }
            .popover(isPresented: self.$isVolumePresented, arrowEdge: .top) {
                MacVolumePopover()
            }
        }
    }
}

/// Vertical volume slider in a small popover above the volume button.
private struct MacVolumePopover: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let player = self.environment.player
        VStack(spacing: 10) {
            Image(systemName: MacPlayerFormat.volumeIcon(player.volume))
                .font(.system(size: 13))
                .frame(width: 16, height: 16)
            Slider(
                value: Binding(get: { player.volume }, set: { self.environment.setVolume($0) }),
                in: 0 ... 1
            )
            .rotationEffect(.degrees(-90))
            .frame(width: 120)
            .frame(width: 24, height: 120)
            .tint(Color.brand)
            .accessibilityLabel("Volume")
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
    }
}

/// 28 pt square icon button with a hover / selected fill, like Kaset's `PlayerBarIconButton`.
struct MacBarIconButton<Icon: View>: View {
    let label: LocalizedStringKey
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        Button(action: self.action) {
            self.icon()
                .frame(width: 28, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(self.fill)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(MacPressStyle())
        .foregroundStyle(.primary)
        .opacity(self.isEnabled ? 1 : 0.38)
        .help(Text(self.label))
        .accessibilityLabel(Text(self.label))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { self.isHovering = hovering }
        }
    }

    private var fill: Color {
        MacControlFill.color(
            colorScheme: self.colorScheme, isHovering: self.isHovering, isSelected: self.isSelected, isEnabled: self.isEnabled
        )
    }
}

private struct MacPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.18), value: configuration.isPressed)
    }
}

/// The system AirPlay / output picker.
private struct AirPlayRouteButton: NSViewRepresentable {
    func makeNSView(context _: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_: AVRoutePickerView, context _: Context) {}
}
