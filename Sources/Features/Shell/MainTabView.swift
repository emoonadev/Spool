import SwiftUI

/// iOS shell. Both sources keep their own tabs alive, so switching back returns to the same
/// tab and navigation; the YouTube tabs are only built the first time they are shown.
struct MainTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @Namespace private var nowPlayingNamespace
    @State private var hasShownYouTube = false

    var body: some View {
        let source = self.environment.source

        ZStack {
            MusicTabView(namespace: self.nowPlayingNamespace)
                .sourceLayer(isActive: source == .music)
            if self.hasShownYouTube {
                YouTubeTabView(namespace: self.nowPlayingNamespace)
                    .sourceLayer(isActive: source == .youtube)
            }
        }
        .fullScreenCover(isPresented: Bindable(self.environment).isVideoPresented) {
            NavigationStack { YouTubeWatchView() }
                // The cover hides the shell's banner and sheets: the watch actions' own.
                .queueNoticeBanner()
                .youtubeSaveSheet()
                .presentationBackground(.clear)
        }
        .onChange(of: source, initial: true) { _, source in
            if source == .youtube { self.hasShownYouTube = true }
        }
        .queueNoticeBanner()
        .youtubeSaveSheet(isActive: !self.environment.isVideoPresented)
        .addToPlaylistSheet(isActive: !self.environment.isNowPlayingPresented && !self.environment.isVideoPresented)
        // A notification opens music content: bring the music tabs forward.
        .onChange(of: NotificationRouter.shared.homeRequest) { self.environment.source = .music }
        .onChange(of: NotificationRouter.shared.pendingEntity) { _, entity in
            if entity != nil { self.environment.source = .music }
        }
        .fullScreenCover(isPresented: Bindable(self.environment).isNowPlayingPresented) {
            NowPlayingView()
                .navigationTransition(.zoom(sourceID: source, in: self.nowPlayingNamespace))
        }
    }
}

/// Apple Music-style shell: Home · Discover · Collections · Search, with the mini player as the
/// tab bar's bottom accessory (full pill, or compact inline when the bar minimizes).
private struct MusicTabView: View {
    enum Tab: Hashable {
        case home, discover, collections, search
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var selection: Tab = .home

    let namespace: Namespace.ID

    var body: some View {
        TabView(selection: self.$selection) {
            SwiftUI.Tab("Home", systemImage: "house", value: Tab.home) {
                HomeView()
            }
            SwiftUI.Tab("Discover", systemImage: "sparkles", value: Tab.discover) {
                DiscoverView()
            }
            SwiftUI.Tab("Collections", systemImage: "square.stack", value: Tab.collections) {
                CollectionsView()
            }
            SwiftUI.Tab("Search", systemImage: "magnifyingglass", value: Tab.search, role: .search) {
                SearchView()
            }
        }
        .onChange(of: NotificationRouter.shared.homeRequest) { self.selection = .home }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView(
                namespace: self.namespace,
                transitionID: AppSource.music,
                onTap: { self.environment.isNowPlayingPresented = true }
            )
        }
    }
}

private extension View {
    /// The source on screen; the other one stays alive underneath, hidden and inert.
    func sourceLayer(isActive: Bool) -> some View {
        self
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}
