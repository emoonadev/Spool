import SwiftUI

/// The player in the menu bar (macOS): what plays, its transport, volume, the next five entries, and
/// a way back to the main window; it draws the engine that played last and keeps no state of its own.
struct MacMenuBarPlayer: View {
    /// The setting that inserts the menu bar item (default on).
    static let storageKey = "settings.menuBarPlayer"

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var isMoreHovering = false

    var body: some View {
        let isVideo = self.environment.isVideoActive
        let state = isVideo ? self.environment.youtubePlayer.state.nowPlaying : self.environment.player.state
        let now = MenuBarNowPlaying(state: state)

        VStack(alignment: .leading, spacing: 12) {
            self.header(now, isVideo: isVideo)

            if state.isAd {
                Text("Advertisement")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: MacSeekLane.height, maxHeight: MacSeekLane.height)
            } else {
                MacSeekLane(state: state)
            }

            MacTransportControls(state: state, isVideo: isVideo)
                .frame(maxWidth: .infinity)
                // The lane leaves about 8 pt empty under its bar; pull the transport row up to the 12 pt rhythm.
                .padding(.top, -8)
                .disabled(now.isIdle)

            self.volume

            if !now.isIdle {
                Divider().opacity(0.5)
                self.upNext(isVideo: isVideo, currentVideoId: state.videoId)
            }

            Divider().opacity(0.5)
            self.footer
        }
        .padding(16)
        .frame(width: 320)
        .onExitCommand { self.dismiss() }
    }

    // MARK: Header

    private func header(_ now: MenuBarNowPlaying, isVideo: Bool) -> some View {
        let title = now.title ?? String(localized: "Not Playing")
        let subtitle = switch now.subtitle {
        case let .text(text): text
        case .advertisement: String(localized: "Advertisement")
        case .idleHint: String(localized: "Play something in Spool to control it here.")
        }
        let full = subtitle.isEmpty ? title : "\(title)\n\(subtitle)"

        return Button { if !now.isIdle { self.openMainWindow(presentsVideo: isVideo) } } label: {
            HStack(spacing: 10) {
                Group {
                    if isVideo {
                        self.artwork(now.artworkURL)
                            .aspectRatio(16 / 9, contentMode: .fill)
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        self.artwork(now.artworkURL)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(full)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            now.isIdle ? Text("Not Playing")
                : subtitle.isEmpty ? Text("Now playing, \(title)") : Text("Now playing, \(title), \(subtitle)")
        )
    }

    @ViewBuilder
    private func artwork(_ url: URL?) -> some View {
        if let url {
            ArtworkView(url: url, size: .row)
        } else {
            MusicPlaceholder()
        }
    }

    // MARK: Volume

    private var volume: some View {
        let player = self.environment.player
        return HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Slider(
                value: Binding(get: { player.volume }, set: { self.environment.setVolume($0) }),
                in: 0 ... 1
            )
            .tint(Color.brand)
            .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    // MARK: Up next

    private func upNext(isVideo: Bool, currentVideoId: String?) -> some View {
        let watch = self.environment.youtubeWatch
        let list = isVideo
            ? MenuBarUpNext.video(
                currentVideoId: currentVideoId, queueAhead: watch.queueAhead, suggestions: watch.upNext,
                isLoading: watch.isLoading
            )
            : MenuBarUpNext.music(queue: self.environment.player.state.queue)
        let currentIndex = self.environment.player.state.queue.firstIndex(where: \.isCurrent) ?? -1

        return VStack(alignment: .leading, spacing: 4) {
            Text("Up Next").font(.headline)

            if list.isLoading {
                ProgressView().controlSize(.small)
            } else if list.items.isEmpty {
                Text("Nothing up next.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(list.items) { item in
                    let row = MacQueueRow(title: item.title, subtitle: item.subtitle, highlightsOnHover: true) {
                        self.play(item)
                    }
                    .accessibilityLabel(item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)")
                    Group {
                        if case let .track(entry) = item {
                            row.contextMenu {
                                MacQueueEntryMenu(entry: entry, canRemove: entry.index > currentIndex)
                            }
                        } else {
                            row
                        }
                    }
                    // The row pads itself by 8 pt for its hover fill; cancel it so the text sits at 16 pt.
                    .padding(.horizontal, -8)
                }
            }

            Button("Show Full Queue") { self.openMainWindow(showing: .queue) }
                .buttonStyle(.link)
                .foregroundStyle(Color.brand)
                .padding(.top, 4)
        }
    }

    private func play(_ item: MenuBarUpNext.Item) {
        switch item {
        case let .track(entry): self.environment.player.playQueueEntry(at: entry.index)
        case let .video(video): self.environment.playVideo(video, opensWatchScreen: false)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button("Open Spool") { self.openMainWindow() }
                .buttonStyle(.bordered)
            Spacer()
            Menu {
                Button("Settings…") {
                    self.dismiss()
                    NSApp.activate()
                    self.openSettings()
                }
                Divider()
                Button("Quit Spool") { NSApp.terminate(nil) }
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
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(
                    MacControlFill.color(
                        colorScheme: self.colorScheme, isHovering: self.isMoreHovering, isSelected: false, isEnabled: true
                    )
                )
            }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) { self.isMoreHovering = hovering }
            }
            .help("More")
            .accessibilityLabel("More")
        }
    }

    // MARK: Main window

    /// Brings the main window forward, reopening it when it was closed, optionally with a side panel
    /// open or the video on screen.
    private func openMainWindow(showing panel: MacSidePanel? = nil, presentsVideo: Bool = false) {
        if presentsVideo { self.environment.isVideoPresented = true }
        if let panel {
            // Window open: its shell shows the panel. Window closed: the next shell picks it up on appear.
            if let shell = MacShell.current { shell.show(panel) } else { MacShell.pendingSidePanel = panel }
        }
        self.dismiss()
        NSApp.activate()
        self.openWindow(id: "main")
    }
}
