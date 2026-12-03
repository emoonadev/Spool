import SwiftUI

/// iOS shell of the YouTube source: Home · Subscriptions · Library · Search, with the same mini
/// player accessory as the music tabs.
struct YouTubeTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selection: YouTubeSection = .home

    let namespace: Namespace.ID

    var body: some View {
        TabView(selection: self.$selection) {
            SwiftUI.Tab("Home", systemImage: "house", value: YouTubeSection.home) {
                YouTubeSectionStack(section: .home, isActive: self.selection == .home)
            }
            SwiftUI.Tab("Shorts", systemImage: YouTubeSection.shorts.systemImage, value: YouTubeSection.shorts) {
                YouTubeSectionStack(section: .shorts, isActive: self.selection == .shorts)
            }
            SwiftUI.Tab("Subscriptions", systemImage: "play.square.stack", value: YouTubeSection.subscriptions) {
                YouTubeSectionStack(section: .subscriptions, isActive: self.selection == .subscriptions)
            }
            SwiftUI.Tab("Library", systemImage: "square.stack", value: YouTubeSection.library) {
                YouTubeSectionStack(section: .library, isActive: self.selection == .library)
            }
            SwiftUI.Tab("Search", systemImage: "magnifyingglass", value: YouTubeSection.search, role: .search) {
                YouTubeSectionStack(section: .search, isActive: self.selection == .search)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: self.environment.pendingShort) { _, short in
            if short != nil { self.selection = .shorts }
        }
        .tabViewBottomAccessory {
            MiniPlayerView(
                namespace: self.namespace,
                transitionID: AppSource.youtube,
                onTap: { self.environment.isNowPlayingPresented = true }
            )
        }
    }
}

private struct YouTubeSectionStack: View {
    @Environment(AppEnvironment.self) private var environment
    let section: YouTubeSection
    /// The tab on screen: it pushes the channels and playlists opened from elsewhere.
    let isActive: Bool
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: self.$path) {
            YouTubeSectionView(section: self.section)
                .navigationTitle(self.section.title)
                .youtubeNavigation()
                .toolbar {
                    SourceToolbarItem()
                    SettingsToolbarButton()
                }
        }
        .onChange(of: self.environment.pendingYouTubeRoute, initial: true) { _, route in
            guard self.isActive, let route else { return }
            self.environment.pendingYouTubeRoute = nil
            self.path.append(route)
        }
    }
}
