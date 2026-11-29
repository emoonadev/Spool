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
                YouTubeSectionStack(section: .home)
            }
            SwiftUI.Tab("Subscriptions", systemImage: "play.square.stack", value: YouTubeSection.subscriptions) {
                YouTubeSectionStack(section: .subscriptions)
            }
            SwiftUI.Tab("Library", systemImage: "square.stack", value: YouTubeSection.library) {
                YouTubeSectionStack(section: .library)
            }
            SwiftUI.Tab("Search", systemImage: "magnifyingglass", value: YouTubeSection.search, role: .search) {
                YouTubeSectionStack(section: .search)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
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
    let section: YouTubeSection
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: self.$path) {
            YouTubeSectionView(section: self.section)
                .navigationTitle(self.section.title)
                .toolbar {
                    SourceToolbarItem()
                    SettingsToolbarButton()
                }
        }
    }
}
