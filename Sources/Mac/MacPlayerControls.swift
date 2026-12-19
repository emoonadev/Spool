import SwiftUI

/// Time and volume symbols shared by the Mac player bar and the menu bar player.
enum MacPlayerFormat {
    /// `m:ss`, or `h:mm:ss` from one hour (videos run past an hour).
    static func time(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        // Videos run past an hour.
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// The speaker symbol for a volume from 0 to 1.
    static func volumeIcon(_ volume: Double) -> String {
        switch volume {
        case 0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

/// The fill behind Mac player controls: light on hover, lighter when selected, following the colour scheme.
enum MacControlFill {
    /// The fill colour for the current hover, selection and enabled state.
    static func color(colorScheme: ColorScheme, isHovering: Bool, isSelected: Bool, isEnabled: Bool) -> Color {
        let base: Color = colorScheme == .dark ? .white : .black
        if isHovering, isEnabled { return base.opacity(0.08) }
        if isSelected { return base.opacity(0.06) }
        return .clear
    }
}

/// Elapsed time, seek lane and remaining time of the item that plays: drag to seek, and the target
/// is held for a moment while the player catches up.
struct MacSeekLane: View {
    @Environment(AppEnvironment.self) private var environment

    let state: PlaybackState

    /// The height of the lane, so a view that replaces it can keep the layout steady.
    static let height: CGFloat = 30

    @State private var dragFraction: Double?
    @State private var pendingSeek: (target: TimeInterval, until: Date)?
    @State private var isHovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = max(self.state.duration, 0)
            let position = duration > 0 ? self.displayedPosition(at: context.date, duration: duration) : 0
            let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text(MacPlayerFormat.time(position))
                    Spacer(minLength: 8)
                    Text(duration > 0 ? "-" + MacPlayerFormat.time(max(0, duration - position)) : MacPlayerFormat.time(0))
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: 12)

                GeometryReader { proxy in
                    let width = proxy.size.width
                    let thumb: CGFloat = self.dragFraction != nil ? 12 : (self.isHovering ? 10 : 0)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.14))
                        Capsule().fill(Color.brand).frame(width: max(width * fraction, 0))
                        Circle()
                            .fill(Color.brand)
                            .frame(width: thumb, height: thumb)
                            .offset(x: width * fraction - thumb / 2)
                            .opacity(thumb > 0 ? 1 : 0)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .contentShape(Rectangle().inset(by: -6))
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.12)) { self.isHovering = hovering && duration > 0 }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard duration > 0 else { return }
                                self.dragFraction = min(max(value.location.x / width, 0), 1)
                            }
                            .onEnded { value in
                                guard duration > 0 else { return }
                                let target = min(max(value.location.x / width, 0), 1) * duration
                                self.dragFraction = nil
                                self.pendingSeek = (target, Date().addingTimeInterval(3))
                                self.environment.seek(to: target)
                            }
                    )
                }
                .frame(height: 12)
            }
            .frame(height: Self.height)
        }
        .padding(.horizontal, 4)
        .opacity(self.state.duration > 0 ? 1 : 0.5)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(
            "\(MacPlayerFormat.time(self.state.displayedPosition())) of \(MacPlayerFormat.time(self.state.duration))"
        )
        .accessibilityAdjustableAction { direction in
            guard self.state.duration > 0, !self.state.isAd else { return }
            switch direction {
            case .increment: self.environment.seek(by: YouTubePlayer.skipInterval)
            case .decrement: self.environment.seek(by: -YouTubePlayer.skipInterval)
            @unknown default: break
            }
        }
    }

    private func displayedPosition(at date: Date, duration: TimeInterval) -> TimeInterval {
        if let dragFraction { return dragFraction * duration }
        let live = self.state.displayedPosition(at: date)
        if let pending = self.pendingSeek, date < pending.until, abs(live - pending.target) > 2 {
            return pending.target
        }
        return live
    }
}

/// The five transport buttons of the engine that plays: shuffle, previous, play / pause, next and
/// repeat for music; back 10 s, previous, play / pause, next and forward 10 s for a video.
struct MacTransportControls: View {
    @Environment(AppEnvironment.self) private var environment

    let state: PlaybackState
    var isVideo = false

    var body: some View {
        let player = self.environment.player
        let hasTrack = self.state.videoId != nil
        HStack(spacing: 6) {
            if self.isVideo {
                MacBarIconButton(label: "Skip back 10 seconds") { self.environment.seek(by: -YouTubePlayer.skipInterval) } icon: {
                    Image(systemName: "gobackward.10").font(.system(size: 14))
                }
                .disabled(self.state.duration <= 0 || self.state.isAd)
            } else {
                MacBarIconButton(label: "Shuffle", isSelected: self.state.isShuffleEnabled) {
                    player.toggleShuffle()
                } icon: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 14))
                        .foregroundStyle(self.state.isShuffleEnabled ? Color.brand : .primary)
                }
                .disabled(!hasTrack)
            }

            MacBarIconButton(label: "Previous") { self.environment.skipToPrevious() } icon: {
                Image(systemName: "backward.fill").font(.system(size: 13))
            }
            .disabled(!hasTrack)

            MacBarIconButton(label: self.state.isPlaying ? "Pause" : "Play") { self.environment.togglePlayback() } icon: {
                Image(systemName: self.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18))
                    .contentTransition(.symbolEffect(.replace))
            }

            MacBarIconButton(label: "Next") { self.environment.skipToNext() } icon: {
                Image(systemName: "forward.fill").font(.system(size: 13))
            }
            .disabled(!hasTrack || (self.isVideo && self.environment.youtubeWatch.nextVideo == nil))

            if self.isVideo {
                MacBarIconButton(label: "Skip forward 10 seconds") { self.environment.seek(by: YouTubePlayer.skipInterval) } icon: {
                    Image(systemName: "goforward.10").font(.system(size: 14))
                }
                .disabled(self.state.duration <= 0 || self.state.isAd)
            } else {
                MacBarIconButton(label: "Repeat", isSelected: self.state.repeatMode != .off) {
                    player.cycleRepeat()
                } icon: {
                    Image(systemName: self.state.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.system(size: 14))
                        .foregroundStyle(self.state.repeatMode == .off ? .primary : Color.brand)
                        .contentTransition(.symbolEffect(.replace))
                }
                .disabled(!hasTrack)
            }
        }
    }
}

/// One row of an up next list as a button: an optional leading view (position or equalizer), the
/// title and the artist or channel; used by the queue side panel and the menu bar player.
struct MacQueueRow<Leading: View>: View {
    let title: String
    let subtitle: String
    var isCurrent = false
    /// Played entries before the current one are drawn in the secondary colour.
    var isDimmed = false
    /// Hover fill like `MacBarIconButton` (menu bar player); the side panel list has none.
    var highlightsOnHover = false
    let action: () -> Void
    @ViewBuilder let leading: () -> Leading

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        let row = Button(action: self.action) {
            HStack(spacing: 10) {
                self.leading()

                VStack(alignment: .leading, spacing: 2) {
                    Text(self.title)
                        .font(.system(size: 13, weight: self.isCurrent ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(self.isDimmed ? Color.secondary : Color.primary)
                    if !self.subtitle.isEmpty {
                        Text(self.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if self.highlightsOnHover {
            row
                .padding(.horizontal, 8)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(
                        MacControlFill.color(
                            colorScheme: self.colorScheme, isHovering: self.isHovering, isSelected: false, isEnabled: true
                        )
                    )
                }
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) { self.isHovering = hovering }
                }
        } else {
            row
        }
    }
}

extension MacQueueRow where Leading == EmptyView {
    /// A row without a leading view.
    init(title: String, subtitle: String, highlightsOnHover: Bool = false, action: @escaping () -> Void) {
        self.init(
            title: title, subtitle: subtitle, highlightsOnHover: highlightsOnHover, action: action
        ) { EmptyView() }
    }
}

/// Play and Remove from Queue for one queue entry, shared by the side panel and the menu bar player.
struct MacQueueEntryMenu: View {
    @Environment(AppEnvironment.self) private var environment

    let entry: PlaybackState.QueueEntry
    /// Only entries after the current one can be removed.
    let canRemove: Bool

    var body: some View {
        let player = self.environment.player
        Button("Play") { player.playQueueEntry(at: self.entry.index) }
        if self.canRemove {
            Button("Remove from Queue", role: .destructive) {
                player.removeQueueEntry(at: self.entry.index)
            }
        }
    }
}
