import SwiftUI

/// The video watch screen.
///
/// Portrait: the picture on top (controls drawn over it), then the title, the channel, the
/// description and Up Next. On a wide window (iPad, Mac) Up Next moves to a column on the right.
/// iPhone landscape, or the full-screen button, shows the picture alone, edge to edge. Dragging
/// the picture down hides the screen; the video keeps playing in the mini player.
struct YouTubeWatchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    @State private var dragOffset: CGFloat = 0

    private static let sideColumnWidth: CGFloat = 380
    private static let wideLayoutMinimum: CGFloat = 900

    private var isEdgeToEdge: Bool {
        #if os(iOS)
        self.verticalSizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if self.isEdgeToEdge {
                YouTubeVideoPlayer(isFullScreen: true, onMinimize: self.minimize)
                    .ignoresSafeArea()
                    .background(.black)
                    .persistentSystemOverlays(.hidden)
            } else {
                GeometryReader { proxy in
                    if proxy.size.width >= Self.wideLayoutMinimum {
                        HStack(alignment: .top, spacing: 0) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) {
                                    self.player
                                    YouTubeWatchDetailsView(showsUpNext: false)
                                }
                            }
                            Divider()
                            ScrollView {
                                YouTubeUpNextList()
                                    .padding(.vertical)
                            }
                            .frame(width: Self.sideColumnWidth)
                        }
                    } else {
                        VStack(spacing: 0) {
                            self.player
                            ScrollView {
                                YouTubeWatchDetailsView(showsUpNext: true)
                            }
                        }
                    }
                }
                .background(.background)
            }
        }
        .offset(y: self.dragOffset)
        #if os(iOS)
            .statusBarHidden(self.isEdgeToEdge)
        #endif
            .toolbar(.hidden)
    }

    private var player: some View {
        YouTubeVideoPlayer(isFullScreen: false, onMinimize: self.minimize)
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(.black)
            .gesture(self.dismissDrag)
    }

    /// Pull the picture down to hide the screen.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !Platform.isMac else { return }
                self.dragOffset = max(0, value.translation.height)
            }
            .onEnded { value in
                guard !Platform.isMac else { return }
                if value.translation.height > 140 || value.predictedEndTranslation.height > 400 {
                    self.minimize()
                } else {
                    withAnimation(.spring(duration: 0.3)) { self.dragOffset = 0 }
                }
            }
    }

    private func minimize() {
        if self.isEdgeToEdge { Platform.setVideoFullScreen(false) }
        self.dismiss()
    }
}

// MARK: - Picture and controls

/// The picture with YouTube-style controls over it: a tap shows them, they fade out after a few
/// seconds while playing. Center: ±10 s around play / pause. Bottom: time, scrubber, full screen.
struct YouTubeVideoPlayer: View {
    @Environment(AppEnvironment.self) private var environment

    let isFullScreen: Bool
    let onMinimize: () -> Void

    @State private var controlsVisible = true
    @State private var interaction = 0

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    var body: some View {
        let state = self.player.state

        ZStack {
            YouTubeVideoSurface(player: self.player)

            if !state.hasMedia, state.videoId != nil {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            if self.controlsVisible || !state.isPlaying {
                self.controls(state)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) { self.controlsVisible.toggle() }
            self.interaction += 1
        }
        #if os(macOS)
        .onContinuousHover { phase in
            if case .active = phase {
                if !self.controlsVisible { withAnimation(.easeInOut(duration: 0.2)) { self.controlsVisible = true } }
                self.interaction += 1
            }
        }
        #endif
        .task(id: self.interaction) {
            // Hide again after a few quiet seconds while playing.
            try? await Task.sleep(for: .seconds(3.5))
            guard self.player.state.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.3)) { self.controlsVisible = false }
        }
    }

    private func controls(_ state: YouTubePlaybackState) -> some View {
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0.55), .black.opacity(0.15), .black.opacity(0.6)],
                startPoint: .top, endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                self.topBar(state)
                Spacer(minLength: 0)
                self.centerButtons(state)
                Spacer(minLength: 0)
                self.bottomBar(state)
            }
            .padding(self.isFullScreen ? 20 : 12)
        }
        .foregroundStyle(.white)
    }

    private func topBar(_ state: YouTubePlaybackState) -> some View {
        HStack {
            self.roundButton("Hide", systemImage: "chevron.down", size: 34) {
                self.onMinimize()
            }
            .keyboardShortcut(.cancelAction)
            if self.isFullScreen, let title = state.title {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .shadow(radius: 4)
            }
            Spacer()
            if state.isAd {
                Text("Ad")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.yellow, in: Capsule())
                    .foregroundStyle(.black)
            }
            Menu {
                if let url = self.environment.currentVideo?.watchURL {
                    ShareLink(item: url)
                }
                Toggle("Autoplay", systemImage: "infinity", isOn: Bindable(self.environment.youtubeWatch).autoplay)
                Divider()
                Button("Close Video", systemImage: "xmark", role: .destructive) {
                    self.environment.stopVideo()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
    }

    private func centerButtons(_ state: YouTubePlaybackState) -> some View {
        HStack(spacing: self.isFullScreen ? 64 : 44) {
            self.roundButton("Skip back 10 seconds", systemImage: "gobackward.10", size: 44) {
                self.player.skip(by: -YouTubePlayer.skipInterval)
            }
            .disabled(state.isLive || state.isAd)
            self.roundButton(state.isPlaying ? "Pause" : "Play", systemImage: state.isPlaying ? "pause.fill" : "play.fill", size: 64) {
                self.player.togglePlayPause()
            }
            self.roundButton("Skip forward 10 seconds", systemImage: "goforward.10", size: 44) {
                self.player.skip(by: YouTubePlayer.skipInterval)
            }
            .disabled(state.isLive || state.isAd)
        }
    }

    private func bottomBar(_ state: YouTubePlaybackState) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .center) {
                if state.isLive {
                    Label("LIVE", systemImage: "circle.fill")
                        .font(.caption.weight(.bold))
                        .labelStyle(LiveLabelStyle())
                } else {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        Text("\(YouTubeTransport.format(state.position(at: context.date))) / \(YouTubeTransport.format(state.duration))")
                            .font(.caption.monospacedDigit().weight(.medium))
                    }
                }
                Spacer()
                self.roundButton(
                    self.isFullScreen ? "Exit Full Screen" : "Full Screen",
                    systemImage: self.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    size: 30
                ) {
                    Platform.setVideoFullScreen(!self.isFullScreen)
                }
            }
            if !state.isLive {
                VideoScrubber(state: state) { self.player.seek(to: $0) } onScrub: { self.interaction += 1 }
                    .disabled(state.isAd || state.duration <= 0)
            }
        }
    }

    private func roundButton(_ title: LocalizedStringKey, systemImage: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            self.interaction += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .background(.black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

private struct LiveLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7)).foregroundStyle(.red)
            configuration.title
        }
    }
}

/// A thin red progress line that thickens and grows a knob while dragged.
struct VideoScrubber: View {
    let state: YouTubePlaybackState
    let onSeek: (TimeInterval) -> Void
    var onScrub: () -> Void = {}

    @State private var dragFraction: Double?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            GeometryReader { proxy in
                let duration = max(self.state.duration, 1)
                let fraction = self.dragFraction ?? min(1, self.state.position(at: context.date) / duration)
                let height: CGFloat = self.dragFraction == nil ? 3 : 6
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.red).frame(width: proxy.size.width * fraction)
                    Circle()
                        .fill(.red)
                        .frame(width: 13, height: 13)
                        .offset(x: proxy.size.width * fraction - 6.5)
                        .opacity(self.isEnabled ? 1 : 0)
                }
                .frame(height: height)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            self.dragFraction = min(max(value.location.x / max(proxy.size.width, 1), 0), 1)
                            self.onScrub()
                        }
                        .onEnded { _ in
                            if let fraction = self.dragFraction { self.onSeek(fraction * duration) }
                            self.dragFraction = nil
                        }
                )
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.15), value: self.dragFraction == nil)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(YouTubeTransport.format(self.state.position()))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: self.onSeek(self.state.position() + YouTubePlayer.skipInterval)
            case .decrement: self.onSeek(self.state.position() - YouTubePlayer.skipInterval)
            @unknown default: break
            }
        }
    }
}

// MARK: - Details and Up Next

/// Title, counts, channel, actions, description, and (in the single-column layout) Up Next.
struct YouTubeWatchDetailsView: View {
    @Environment(AppEnvironment.self) private var environment
    let showsUpNext: Bool

    @State private var isDescriptionExpanded = false

    var body: some View {
        let state = self.environment.youtubePlayer.state
        let details = self.environment.youtubeWatch.details?.videoId == state.videoId
            ? self.environment.youtubeWatch.details : nil

        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(details?.title ?? state.title ?? "")
                    .font(.title3.weight(.bold))
                    .lineLimit(self.isDescriptionExpanded ? nil : 2)
                    .textSelection(.enabled)
                let stats = [details?.shortViewCountText ?? details?.viewCountText, details?.publishedText]
                    .compactMap(\.self).joined(separator: " · ")
                if !stats.isEmpty {
                    Text(stats)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            self.channelRow(details: details, state: state)

            if let url = self.environment.currentVideo?.watchURL {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(WatchActionStyle())
                    }
                }
            }

            if let description = details?.description {
                self.descriptionCard(description, details: details)
            }

            if self.showsUpNext {
                YouTubeUpNextList()
                    .padding(.horizontal, -AdaptiveLayout.horizontalPadding)
            }
        }
        .padding(AdaptiveLayout.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func channelRow(details: YouTubeWatchDetails?, state: YouTubePlaybackState) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: details?.channel?.thumbnailURL) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(.quaternary)
                        .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(details?.channel?.name ?? state.channelName ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let subscribers = details?.channel?.subscriberCountText {
                    Text(subscribers)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func descriptionCard(_ text: String, details: YouTubeWatchDetails?) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { self.isDescriptionExpanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if self.isDescriptionExpanded, let views = details?.viewCountText {
                    Text(views).font(.subheadline.weight(.semibold))
                }
                Text(text)
                    .font(.subheadline)
                    .lineLimit(self.isDescriptionExpanded ? nil : 3)
                    .multilineTextAlignment(.leading)
                Text(self.isDescriptionExpanded ? "Show less" : "More")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct WatchActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(configuration.isPressed ? 1 : 0.6), in: Capsule())
    }
}

/// "Up Next" with the autoplay switch, then the suggested videos as compact rows.
struct YouTubeUpNextList: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let watch = self.environment.youtubeWatch

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Up Next")
                    .font(.title3.weight(.bold))
                Spacer()
                Toggle("Autoplay", isOn: Bindable(watch).autoplay)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)

            if watch.upNext.isEmpty {
                if watch.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(watch.upNext) { video in
                        Button {
                            self.environment.playVideo(video, opensWatchScreen: false)
                        } label: {
                            UpNextRow(video: video)
                        }
                        .buttonStyle(.plain)
                        .task { await watch.loadMoreIfNeeded(after: video) }
                    }
                    if watch.isLoadingMore {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// A compact Up Next entry: thumbnail with its badge, then title, channel and counts.
private struct UpNextRow: View {
    let video: YouTubeVideo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ArtworkView(url: self.video.thumbnailURL)
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(width: 168, height: 94.5)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if self.video.isLive {
                        VideoBadge(text: Text("LIVE"), background: .red)
                    } else if let length = self.video.lengthText {
                        VideoBadge(text: Text(verbatim: length), background: .black.opacity(0.75))
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(self.video.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = self.video.channelName {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                let stats = [self.video.viewCountText, self.video.publishedText].compactMap(\.self).joined(separator: " · ")
                if !stats.isEmpty {
                    Text(stats)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// Duration / live badge drawn on a thumbnail.
struct VideoBadge: View {
    let text: Text
    let background: Color

    var body: some View {
        self.text
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(self.background, in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(.white)
            .padding(6)
    }
}

/// Time formatting shared by the video controls.
enum YouTubeTransport {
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
