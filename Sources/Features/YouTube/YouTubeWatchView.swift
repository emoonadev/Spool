import SwiftUI

/// The video watch screen.
///
/// Portrait: the picture on top (controls drawn over it), then the title, the channel, the
/// description and Up Next. On a wide window (iPad, Mac) Up Next moves to a column on the right.
/// iPhone landscape, or the full-screen button, shows the picture alone, edge to edge. Dragging
/// the picture down hides the screen; the video keeps playing in the mini player.
struct YouTubeWatchView: View {
    @Environment(AppEnvironment.self) private var environment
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
        self.environment.isVideoFullScreen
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
        // Escape hides the screen (or leaves full screen) even while the controls are hidden.
        .background {
            Button("Hide", action: self.minimize)
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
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

    /// Hides the screen; the video keeps playing. On the Mac, full screen is left first.
    private func minimize() {
        if self.isEdgeToEdge {
            Platform.setVideoFullScreen(false)
            if Platform.isMac { return }
        }
        self.dragOffset = 0
        self.environment.isVideoPresented = false
    }
}

// MARK: - Picture and controls

/// The picture with the controls drawn over it.
///
/// - iOS: a tap shows or hides the controls; a double tap on the left or right half skips
///   10 s back or forward (YouTube's gesture). Buttons never hide the controls, they only
///   restart the hide timer.
/// - macOS: moving the mouse over the picture shows the controls, they fade out when the mouse
///   rests or leaves; a click plays or pauses, a double click toggles full screen.
///
/// While playing, the controls fade out after a few quiet seconds; paused, they stay.
struct YouTubeVideoPlayer: View {
    @Environment(AppEnvironment.self) private var environment

    let isFullScreen: Bool
    let onMinimize: () -> Void

    @State private var controlsVisible = true
    /// The "…" menu was just opened: the controls stay until then, so they don't fade under it.
    @State private var controlsHeldUntil = Date.distantPast
    /// Bumped by every interaction; restarts the hide timer.
    @State private var activity = 0
    @State private var isScrubbing = false
    /// macOS: the pointer rests on a button or the scrubber; the controls stay while it does.
    @State private var isPointerOnControls = false
    @State private var lastPointer: CGPoint?
    /// The last double-tap skip, for the brief "−10 s / +10 s" feedback.
    @State private var skipFeedback: SkipFeedback?

    private struct SkipFeedback: Equatable {
        let forward: Bool
        let id = UUID()
    }

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    var body: some View {
        let state = self.player.state

        ZStack {
            YouTubeVideoSurface(player: self.player)
                .allowsHitTesting(false)

            self.gestureLayer

            if !state.hasMedia, state.videoId != nil {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }

            if let feedback = self.skipFeedback {
                self.skipFeedbackView(feedback)
                    .allowsHitTesting(false)
            }

            // Faded rather than removed: removing them closed a menu opened from them.
            self.controls(state)
                .opacity(self.controlsVisible ? 1 : 0)
                .allowsHitTesting(self.controlsVisible)
                .accessibilityHidden(!self.controlsVisible)
        }
        .clipped()
        #if os(macOS)
        // Tracked on the whole player, controls included: moving onto a button or the scrubber
        // must not count as leaving (that hid the controls under the pointer, in a loop).
        .onContinuousHover { phase in
            switch phase {
            case let .active(location):
                // Only a real move restarts the timer: a resting pointer lets the controls fade.
                guard location != self.lastPointer else { return }
                self.lastPointer = location
                self.show()
            case .ended:
                self.lastPointer = nil
                self.isPointerOnControls = false
                // The pointer went into the open menu, which is outside the player.
                guard self.player.state.isPlaying, !self.isScrubbing, Date() >= self.controlsHeldUntil else { return }
                withAnimation(.easeOut(duration: 0.3)) { self.controlsVisible = false }
            }
        }
        #endif
        .onChange(of: state.isPlaying) { _, playing in
            // Paused: keep the controls up. Playing again: let them fade after a moment.
            if !playing { self.show() } else { self.activity += 1 }
        }
        .task(id: self.activity) {
            try? await Task.sleep(for: .seconds(Platform.isMac ? 2.5 : 3.5))
            // An open menu holds them; they fade once the hold is over.
            let held = self.controlsHeldUntil.timeIntervalSinceNow
            if held > 0 { try? await Task.sleep(for: .seconds(held)) }
            guard !Task.isCancelled, self.player.state.isPlaying, !self.isScrubbing,
                  !self.isPointerOnControls
            else { return }
            withAnimation(.easeOut(duration: 0.3)) { self.controlsVisible = false }
        }
    }

    // MARK: Gestures

    @ViewBuilder
    private var gestureLayer: some View {
        #if os(iOS)
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { location in
                    self.skip(forward: location.x > proxy.size.width / 2)
                }
                .onTapGesture {
                    if self.controlsVisible {
                        withAnimation(.easeOut(duration: 0.2)) { self.controlsVisible = false }
                    } else {
                        self.show()
                    }
                }
        }
        #else
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                Platform.setVideoFullScreen(!self.isFullScreen)
            }
            .onTapGesture {
                self.player.togglePlayPause()
                self.show()
            }
        #endif
    }

    private func show() {
        if !self.controlsVisible {
            withAnimation(.easeOut(duration: 0.2)) { self.controlsVisible = true }
        }
        self.activity += 1
    }

    private func skip(forward: Bool) {
        guard !self.player.state.isLive, !self.player.state.isAd else { return }
        Haptics.tap()
        self.player.skip(by: forward ? YouTubePlayer.skipInterval : -YouTubePlayer.skipInterval)
        let feedback = SkipFeedback(forward: forward)
        withAnimation(.easeOut(duration: 0.15)) { self.skipFeedback = feedback }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if self.skipFeedback == feedback {
                withAnimation(.easeOut(duration: 0.3)) { self.skipFeedback = nil }
            }
        }
    }

    private func skipFeedbackView(_ feedback: SkipFeedback) -> some View {
        HStack {
            if feedback.forward { Spacer() }
            Label(feedback.forward ? "+10 s" : "−10 s", systemImage: feedback.forward ? "goforward" : "gobackward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(.horizontal, 40)
            if !feedback.forward { Spacer() }
        }
        .transition(.opacity)
        .id(feedback.id)
    }

    // MARK: Controls

    private var padding: CGFloat { self.isFullScreen ? 24 : 12 }

    private func controls(_ state: YouTubePlaybackState) -> some View {
        ZStack {
            // A dim at the top and bottom only, so the picture stays readable.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 80)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 90)
            }
            .allowsHitTesting(false)

            Color.black.opacity(0.15).allowsHitTesting(false)

            VStack(spacing: 0) {
                self.topBar(state)
                    .onHover { self.isPointerOnControls = $0 }
                Spacer(minLength: 0)
                self.bottomBar(state)
                    .onHover { self.isPointerOnControls = $0 }
            }
            .padding(.horizontal, self.padding)
            .padding(.vertical, self.isFullScreen ? 16 : 8)

            self.centerButtons(state)
                .onHover { self.isPointerOnControls = $0 }
        }
        .foregroundStyle(.white)
    }

    private func topBar(_ state: YouTubePlaybackState) -> some View {
        HStack(spacing: 12) {
            OverlayButton(title: "Hide", systemImage: "chevron.down", size: 32, action: self.onMinimize)
            if self.isFullScreen, let title = state.title {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 4)
            }
            Spacer(minLength: 0)
            if state.isAd {
                Text("Ad")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.yellow, in: Capsule())
                    .foregroundStyle(.black)
            }
            OverlayButton(title: "Picture in Picture", systemImage: "pip.enter", size: 32) {
                self.activity += 1
                self.environment.togglePictureInPicture()
            }
            .disabled(state.isAd || !state.hasMedia)
            Menu {
                if let url = self.environment.currentVideo?.watchURL {
                    ShareLink(item: url)
                }
                Toggle("Autoplay", systemImage: "infinity", isOn: Bindable(self.environment.youtubeWatch).autoplay)
                Divider()
                YouTubePlaybackOptionsMenu()
                Divider()
                Button("Close Video", systemImage: "xmark", role: .destructive) {
                    self.environment.stopVideo()
                }
            } label: {
                OverlayGlyph(systemImage: "ellipsis", size: 32)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .simultaneousGesture(TapGesture().onEnded {
                self.controlsHeldUntil = Date().addingTimeInterval(10)
                self.activity += 1
            })
            .accessibilityLabel("More")
        }
    }

    private func centerButtons(_ state: YouTubePlaybackState) -> some View {
        let large: CGFloat = self.isFullScreen ? 72 : (Platform.isMac ? 56 : 60)
        let small: CGFloat = self.isFullScreen ? 52 : (Platform.isMac ? 40 : 44)
        return HStack(spacing: self.isFullScreen ? 72 : 40) {
            OverlayButton(title: "Skip back 10 seconds", systemImage: "gobackward.10", size: small) {
                self.activity += 1
                self.player.skip(by: -YouTubePlayer.skipInterval)
            }
            .disabled(state.isLive || state.isAd)
            OverlayButton(
                title: state.isPlaying ? "Pause" : "Play",
                systemImage: state.isPlaying ? "pause.fill" : "play.fill",
                size: large
            ) {
                self.activity += 1
                self.player.togglePlayPause()
            }
            OverlayButton(title: "Skip forward 10 seconds", systemImage: "goforward.10", size: small) {
                self.activity += 1
                self.player.skip(by: YouTubePlayer.skipInterval)
            }
            .disabled(state.isLive || state.isAd)
        }
    }

    private func bottomBar(_ state: YouTubePlaybackState) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .center, spacing: 12) {
                if state.isLive {
                    HStack(spacing: 5) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text("LIVE").font(.caption.weight(.bold))
                    }
                } else {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        HStack(spacing: 6) {
                            Text(verbatim: YouTubeTransport.format(state.position(at: context.date)))
                            Text(verbatim: "/").foregroundStyle(.white.opacity(0.6))
                            Text(verbatim: YouTubeTransport.format(state.duration)).foregroundStyle(.white.opacity(0.8))
                        }
                        .font(.caption.monospacedDigit().weight(.medium))
                    }
                }
                Spacer(minLength: 0)
                OverlayButton(
                    title: self.isFullScreen ? "Exit Full Screen" : "Full Screen",
                    systemImage: self.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    size: 30,
                    filled: false
                ) {
                    Platform.setVideoFullScreen(!self.isFullScreen)
                }
            }
            if !state.isLive {
                VideoScrubber(
                    state: state,
                    onSeek: { self.player.seek(to: $0) },
                    onScrubbingChanged: { scrubbing in
                        self.isScrubbing = scrubbing
                        self.activity += 1
                    }
                )
                .disabled(state.isAd || state.duration <= 0)
            }
        }
    }
}

/// A control over the video: a white glyph, on a dark translucent disc when `filled`.
private struct OverlayButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let size: CGFloat
    var filled = true
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            Haptics.tap()
            self.action()
        } label: {
            OverlayGlyph(systemImage: self.systemImage, size: self.size, filled: self.filled)
        }
        .buttonStyle(OverlayPressStyle())
        .opacity(self.isEnabled ? 1 : 0.4)
        .help(Text(self.title))
        .accessibilityLabel(Text(self.title))
    }
}

private struct OverlayGlyph: View {
    let systemImage: String
    let size: CGFloat
    var filled = true

    var body: some View {
        ZStack {
            if self.filled {
                Circle().fill(Color.black.opacity(0.38))
            }
            Image(systemName: self.systemImage)
                .font(.system(size: self.size * (self.filled ? 0.42 : 0.5), weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(self.filled ? 0 : 0.5), radius: 3)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: self.size, height: self.size)
        .contentShape(Circle())
    }
}

private struct OverlayPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// A thin progress line, as on YouTube: 2 pt at rest, 4 pt with a knob while hovered (Mac) or
/// dragged, and a time bubble above the finger while dragging. The touch area is taller than
/// the line.
struct VideoScrubber: View {
    let state: YouTubePlaybackState
    let onSeek: (TimeInterval) -> Void
    var onScrubbingChanged: (Bool) -> Void = { _ in }

    @State private var dragFraction: Double?
    @State private var isHovering = false
    /// Holds the bar at the seek target until the page reports it.
    @State private var pendingSeek: (fraction: Double, until: Date)?
    @Environment(\.isEnabled) private var isEnabled

    private var isActive: Bool { self.dragFraction != nil || self.isHovering }

    var body: some View {
        self.track
            .frame(height: 22)
            .animation(.easeOut(duration: 0.15), value: self.isActive)
            .opacity(self.isEnabled ? 1 : 0.5)
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue(YouTubeTransport.format(self.state.position()))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: self.onSeek(self.state.position() + YouTubePlayer.skipInterval)
                case .decrement: self.onSeek(max(0, self.state.position() - YouTubePlayer.skipInterval))
                @unknown default: break
                }
            }
    }

    /// The line, its progress, the knob and the time bubble.
    private var track: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let duration = max(self.state.duration, 1)
                let fraction = self.fraction(at: context.date, duration: duration)
                let line: CGFloat = self.isActive ? 4 : 2
                let knob: CGFloat = self.dragFraction != nil ? 14 : (self.isActive ? 11 : 0)

                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28))
                        .frame(height: line)
                    Capsule().fill(.red)
                        .frame(width: width * fraction, height: line)
                    Circle().fill(.red)
                        .frame(width: knob, height: knob)
                        .offset(x: width * fraction - knob / 2)
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    if let dragFraction {
                        Text(YouTubeTransport.format(dragFraction * duration))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.7), in: Capsule())
                            .fixedSize()
                            .position(x: min(max(width * dragFraction, 30), width - 30), y: -14)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard self.isEnabled else { return }
                            if self.dragFraction == nil { self.onScrubbingChanged(true) }
                            self.dragFraction = min(max(Double(value.location.x / width), 0), 1)
                        }
                        .onEnded { value in
                            guard self.isEnabled else { return }
                            let target = min(max(Double(value.location.x / width), 0), 1)
                            self.pendingSeek = (target, Date().addingTimeInterval(2.5))
                            self.dragFraction = nil
                            self.onSeek(target * duration)
                            self.onScrubbingChanged(false)
                        }
                )
                #if os(macOS)
                .onHover { hovering in self.isHovering = hovering && self.isEnabled }
                #endif
            }
        }
    }

    private func fraction(at date: Date, duration: TimeInterval) -> Double {
        if let dragFraction { return dragFraction }
        let live = min(1, max(0, self.state.position(at: date) / duration))
        if let pending = self.pendingSeek, date < pending.until, abs(live - pending.fraction) * duration > 2 {
            return pending.fraction
        }
        return live
    }
}

// MARK: - Details and Up Next

/// Title, counts, channel, actions, description, and (in the single-column layout) Up Next.
struct YouTubeWatchDetailsView: View {
    @Environment(AppEnvironment.self) private var environment
    let showsUpNext: Bool

    @State private var isDescriptionExpanded = false
    @State private var isConfirmingUnsubscribe = false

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

            HStack(spacing: 12) {
                if let channel = details?.channel {
                    Button {
                        self.environment.openYouTube(.channel(id: channel.channelId, name: channel.name))
                    } label: {
                        self.channelRow(details: details, state: state)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    self.channelRow(details: details, state: state)
                }
                if self.environment.auth.state == .signedIn, let subscribed = details?.isSubscribed {
                    self.subscribeButton(isSubscribed: subscribed, channelName: details?.channel?.name)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if self.environment.auth.state == .signedIn, let status = details?.likeStatus {
                        self.rateButtons(status)
                    }
                    if self.environment.auth.state == .signedIn, let video = self.environment.currentVideo {
                        Button {
                            self.environment.videoToSave = video
                        } label: {
                            Label("Save", systemImage: "text.badge.plus")
                        }
                        .buttonStyle(WatchActionStyle())
                    }
                    if let url = self.environment.currentVideo?.watchURL {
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

            if let comments = self.environment.youtubeWatch.comments, comments.videoId == state.videoId {
                YouTubeCommentsCard(model: comments)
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

    /// Like and dislike: a second tap on the active one clears the rating.
    private func rateButtons(_ status: YouTubeLikeStatus) -> some View {
        HStack(spacing: 0) {
            Button {
                self.rate(status == .like ? .indifferent : .like)
            } label: {
                Label("Like", systemImage: status == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .accessibilityAddTraits(status == .like ? .isSelected : [])
            Divider().frame(height: 18).padding(.horizontal, 2)
            Button {
                self.rate(status == .dislike ? .indifferent : .dislike)
            } label: {
                Label("Dislike", systemImage: status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .labelStyle(.iconOnly)
            }
            .accessibilityAddTraits(status == .dislike ? .isSelected : [])
        }
        .buttonStyle(WatchActionStyle(isGrouped: true))
        .background(.quaternary.opacity(0.6), in: Capsule())
    }

    private func rate(_ status: YouTubeLikeStatus) {
        Task {
            do {
                try await self.environment.youtubeWatch.rate(status)
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't update the rating"))
            }
        }
    }

    private func subscribeButton(isSubscribed: Bool, channelName: String?) -> some View {
        Button {
            if isSubscribed {
                self.isConfirmingUnsubscribe = true
            } else {
                self.setSubscribed(true)
            }
        } label: {
            Text(isSubscribed ? "Subscribed" : "Subscribe")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSubscribed ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(Color.primary), in: Capsule())
                .foregroundStyle(isSubscribed ? AnyShapeStyle(.primary) : AnyShapeStyle(.background))
        }
        .buttonStyle(.plain)
        .confirmationDialog(
            Text("Unsubscribe from \(channelName ?? "")?"),
            isPresented: self.$isConfirmingUnsubscribe,
            titleVisibility: .visible
        ) {
            Button("Unsubscribe", role: .destructive) { self.setSubscribed(false) }
        }
    }

    private func setSubscribed(_ subscribed: Bool) {
        Task {
            do {
                try await self.environment.youtubeWatch.setSubscribed(subscribed)
                self.environment.youtubeSubscriptions.markStale()
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't update the subscription"))
            }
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
    /// Inside a shared capsule (like / dislike): no capsule of its own.
    var isGrouped = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                .quaternary.opacity(self.isGrouped ? (configuration.isPressed ? 0.6 : 0) : (configuration.isPressed ? 1 : 0.6)),
                in: Capsule()
            )
            .contentShape(Capsule())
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

            if !watch.queueAhead.isEmpty {
                Text(watch.queueTitle ?? "")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(watch.queueAhead) { video in
                        Button {
                            self.environment.playVideo(video, opensWatchScreen: false)
                        } label: {
                            YouTubeVideoRow(video: video)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Suggestions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                    .padding(.top, 8)
            }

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
                            YouTubeVideoRow(video: video)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { YouTubeVideoContextMenu(video: video) }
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
