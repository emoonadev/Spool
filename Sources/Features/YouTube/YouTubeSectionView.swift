import SwiftUI

/// Root content of a YouTube section. The pages are filled in step by step; until then each
/// one shows what it will be.
struct YouTubeSectionView: View {
    @Environment(AppEnvironment.self) private var environment

    let section: YouTubeSection

    var body: some View {
        if self.section.requiresSignIn, self.environment.auth.state != .signedIn {
            ContentUnavailableView {
                Label("Sign in to use \(Text(self.section.title))", systemImage: "person.crop.circle")
            } description: {
                Text("Sign in to see your subscriptions, library and history.")
            } actions: {
                Button("Sign in") { self.environment.isLoginPresented = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if self.section == .home {
            YouTubeHomeView(model: self.environment.youtubeHome)
        } else if self.section == .search {
            YouTubeSearchView(model: self.environment.youtubeSearch)
        } else if self.section == .subscriptions {
            YouTubeSubscriptionsView(model: self.environment.youtubeSubscriptions)
        } else if self.section == .explore {
            YouTubeExploreView(model: self.environment.youtubeExplore)
        } else if self.section == .shorts {
            YouTubeShortsView(model: self.environment.youtubeShorts)
        } else if self.section == .library {
            YouTubeLibraryView(model: self.environment.youtubeLibrary)
        } else if self.section == .history {
            YouTubeHistoryView(model: self.environment.youtubeHistory)
        } else if self.section == .watchLater {
            YouTubePlaylistView(playlistId: "WL", fallbackTitle: nil)
        } else if self.section == .likedVideos {
            YouTubePlaylistView(playlistId: "LL", fallbackTitle: nil)
        } else {
            ContentUnavailableView {
                Label(self.section.title, systemImage: self.section.systemImage)
            } description: {
                Text("This page is coming soon.")
            }
        }
    }
}
