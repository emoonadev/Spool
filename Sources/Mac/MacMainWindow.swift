import SwiftUI

/// Main window, laid out like Kaset for macOS: sidebar, content with the player bar floating at
/// its bottom, and the lyrics / queue glass panel sliding in from the right.
struct MacMainWindow: View {
    static let minimumWidth: CGFloat = 980
    static let minimumHeight: CGFloat = 600

    @Environment(AppEnvironment.self) private var environment
    @State private var shell: MacShell?

    var body: some View {
        Group {
            if let shell {
                MacMainContent()
                    .environment(shell)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .onAppear {
            let shell = self.shell ?? MacShell(client: self.environment.client)
            self.shell = shell
            MacShell.current = shell
            if let panel = MacShell.pendingSidePanel {
                MacShell.pendingSidePanel = nil
                shell.show(panel)
            }
        }
        .onDisappear {
            if MacShell.current === self.shell { MacShell.current = nil }
        }
    }
}

private struct MacMainContent: View {
    /// Player bar height (52) + its bottom padding (8) + a little air.
    private static let playerBarClearance: CGFloat = 72

    @Environment(AppEnvironment.self) private var environment
    @Environment(MacShell.self) private var shell
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Detail column frame in the window, where the player bar is laid out.
    @State private var detailFrame: CGRect = .zero
    @State private var containerFrame: CGRect = .zero

    /// The detail column in this view's coordinates, or the whole view until it is measured.
    private var detailRect: CGRect {
        self.detailFrame.width > 0 && self.containerFrame.width > 0
            ? self.detailFrame.offsetBy(dx: -self.containerFrame.minX, dy: -self.containerFrame.minY)
            : CGRect(origin: .zero, size: self.containerFrame.size)
    }

    var body: some View {
        let state = self.environment.player.state

        ZStack(alignment: .trailing) {
            NavigationSplitView(columnVisibility: self.$columnVisibility) {
                MacSidebar()
            } detail: {
                MacDetailView(item: self.shell.selection ?? .home)
                    // Fill the column: an empty state (ContentUnavailableView) is only as big
                    // as its text, and the player bar is laid out from this measured frame.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // The player bar floats over the content: scroll views get a bottom margin
                    // so their last rows can still scroll clear of it.
                    .contentMargins(.bottom, Self.playerBarClearance, for: .scrollContent)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        self.detailFrame = frame
                    }
            }

            if let panel = self.shell.sidePanel {
                MacSidePanelView(panel: panel)
                    .padding(.top, 12)
                    .padding(.bottom, 76) // Room for the player bar.
                    .padding(.trailing, 16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // The player bar sits above the whole split view, not inside the detail column: on macOS
        // each page pushed on a NavigationStack is hosted in its own AppKit view, drawn over
        // anything SwiftUI layers inside the column (inset or overlay), which hid the bar.
        // It is laid out over the detail column's frame so it never covers the sidebar.
        // Window (global) coordinates: a named coordinate space does not reach through the
        // split view's AppKit columns. Until the detail column is measured, the bar spans the
        // whole bottom rather than not showing at all.
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            self.containerFrame = frame
        }
        // The video watch screen covers the content column from here too, for the same reason:
        // inside the column it was drawn under a pushed page (a playlist, a channel), or never
        // reached the window at all when it replaced the stack. The stack stays as it was, so
        // hiding the video returns to the same page.
        .overlay(alignment: .topLeading) {
            let detail = self.detailRect
            let isFullScreen = self.environment.isVideoFullScreen
            ZStack {
                if self.environment.isVideoPresented {
                    YouTubeWatchView()
                        .contentMargins(.bottom, isFullScreen ? 0 : Self.playerBarClearance, for: .scrollContent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: isFullScreen ? nil : detail.width, height: isFullScreen ? nil : detail.height)
            .padding(.leading, isFullScreen ? 0 : max(0, detail.minX))
            .padding(.top, isFullScreen ? 0 : max(0, detail.minY))
            .ignoresSafeArea(edges: isFullScreen ? .all : [])
            .animation(.easeInOut(duration: 0.25), value: self.environment.isVideoPresented)
        }
        .overlay(alignment: .bottomLeading) {
            let detail = self.detailRect
            MacPlayerBar()
                .opacity(self.environment.isVideoFullScreen ? 0 : 1)
                .allowsHitTesting(!self.environment.isVideoFullScreen)
                .frame(width: detail.width > 0 ? detail.width : nil)
                .padding(.leading, max(0, detail.minX))
                .padding(.bottom, max(0, self.containerFrame.height - detail.maxY))
        }
        .animation(.easeInOut(duration: 0.25), value: self.shell.sidePanel)
        .queueNoticeBanner()
        .youtubeSaveSheet()
        .addToPlaylistSheet()
        .task(id: state.videoId) {
            await self.shell.nowPlaying.trackChanged(to: state.videoId)
            self.environment.player.applyVolume()
        }
        .onChange(of: self.environment.likedFromOutside) { _, videoId in
            if let videoId { self.shell.nowPlaying.likedElsewhere(videoId: videoId) }
        }
        .onChange(of: NotificationRouter.shared.homeRequest) {
            self.environment.source = .music
            self.shell.select(.home)
        }
        .onChange(of: NotificationRouter.shared.pendingEntity, initial: true) { _, entity in
            guard let entity else { return }
            NotificationRouter.shared.pendingEntity = nil
            if entity.isPlayableItem {
                self.environment.playEntity(entity, opensNowPlaying: false)
            } else {
                self.environment.source = .music
                self.shell.selection = .home
                self.shell.paths[.home] = NavigationPath([entity])
            }
        }
        .onChange(of: self.environment.auth.state) { _, newState in
            if newState == .signedOut { self.shell.resetForSignOut() }
        }
        // Video full screen: the content column alone, as in a video player.
        .onChange(of: self.environment.isVideoFullScreen) { _, full in
            withAnimation(.easeInOut(duration: 0.25)) { self.columnVisibility = full ? .detailOnly : .all }
            if full { self.environment.isVideoPresented = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            self.environment.isVideoFullScreen = false
        }
        // A channel or playlist opened from the watch screen or a menu: pushed on the YouTube
        // item on screen (Home when the music source was showing).
        .onChange(of: self.environment.pendingYouTubeRoute) { _, route in
            guard let route else { return }
            self.environment.pendingYouTubeRoute = nil
            var item = self.shell.selection ?? .youtube(.home)
            if !item.isYouTube { item = .youtube(.home) }
            self.shell.selection = item
            self.shell.paths[item, default: NavigationPath()].append(route)
        }
        .onChange(of: self.environment.isVideoPresented) { _, presented in
            if !presented, self.environment.isVideoFullScreen { Platform.setVideoFullScreen(false) }
        }
        // Picture in Picture: the floating window takes the video while it is shown.
        .onChange(of: self.environment.isPictureInPicture) { _, on in
            if on {
                MacPictureInPicture.shared.show(environment: self.environment)
            } else {
                MacPictureInPicture.shared.hide()
            }
        }
        // Opening the watch screen brings the video back from the floating window.
        .onChange(of: self.environment.isVideoPresented) { _, presented in
            if presented, self.environment.isPictureInPicture { self.environment.isPictureInPicture = false }
        }
        // A short tapped in Home's shelf: the Shorts page starts on it.
        .onChange(of: self.environment.pendingShort) { _, short in
            if short != nil { self.shell.selection = .youtube(.shorts) }
        }
    }
}

/// Content for one sidebar item, in its own navigation stack.
private struct MacDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(MacShell.self) private var shell

    let item: MacSidebarItem

    var body: some View {
        NavigationStack(path: self.shell.path(for: self.item)) {
            self.root
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(Text(self.item.title))
                .entityNavigation(path: self.shell.path(for: self.item))
                .youtubeNavigation()
        }
        // ⌘R rebuilds the stack (the path is kept), so the pages on it load again.
        .id("\(self.item)-\(self.shell.refreshGeneration)")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    self.shell.refreshCurrent()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh (⌘R)")
            }
        }
    }

    @ViewBuilder
    private var root: some View {
        if self.item.requiresSignIn, !self.item.isYouTube, self.environment.auth.state != .signedIn {
            ContentUnavailableView {
                Label("Sign in to use \(Text(self.item.title))", systemImage: "person.crop.circle")
            } description: {
                Text("Kaset works without an account for browsing, search and playback. Sign in to see your library, liked songs and history.")
            } actions: {
                Button("Sign in") { self.environment.isLoginPresented = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            switch self.item {
            case .search:
                SearchContent(model: self.shell.search)
            case .home:
                let model = self.shell.browseModel(for: .home)
                BrowsePageView(model: model, emptyMessage: "No recommendations yet.") {
                    MixesShelf()
                    NewReleasesShelf()
                }
                .onAppear { self.shell.loadHome(scope: self.environment.contentScope) }
                .onChange(of: self.environment.contentScope) { _, scope in self.shell.loadHome(scope: scope) }
            case .explore, .charts, .moodsAndGenres, .newReleases:
                if let type = self.item.browseType {
                    let model = self.shell.browseModel(for: type)
                    BrowsePageView(model: model)
                        .onAppear { self.shell.load(type) }
                }
            case .podcasts:
                PodcastsView(model: self.shell.podcasts())
                    .onAppear { self.shell.loadPodcasts() }
            case .history:
                let model = self.shell.browseModel(for: .history)
                HistoryView(model: model)
                    .onAppear { self.shell.load(.history, force: true) }
            case .library:
                LibraryContentView().id(self.environment.libraryRevision)
            case .likedMusic:
                LikedMusicView()
            case .recap:
                RecapView()
            case let .playlist(id, title):
                PlaylistDetailView(id: id, fallbackTitle: title)
            case let .youtube(section):
                YouTubeSectionView(section: section)
            }
        }
    }
}
