import SwiftUI

/// A feed in response order: loose videos as an adaptive grid, titled shelves as horizontal
/// rows. Shared by Home, Subscriptions and Explore; the caller owns the scroll view.
struct YouTubeFeedContent: View {
    @Environment(AppEnvironment.self) private var environment

    let feed: YouTubeFeed
    var isLoadingMore = false
    /// Called as each grid video appears: the caller loads the next page after the last one.
    var onAppear: (YouTubeVideo) async -> Void = { _ in }

    private static let gridMinimum: CGFloat = Platform.isMac ? 260 : 300
    private static let shelfCardWidth: CGFloat = Platform.isMac ? 260 : 240

    var body: some View {
        ForEach(self.feed.sections) { section in
            if let title = section.title {
                self.shelf(title: title, videos: section.videos)
            } else {
                self.grid(section.videos)
            }
        }
        if self.isLoadingMore {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func grid(_ videos: [YouTubeVideo]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Self.gridMinimum), spacing: 16, alignment: .top)],
            alignment: .leading,
            spacing: 24
        ) {
            ForEach(videos) { video in
                Button { self.environment.openVideo(video) } label: { VideoCard(video: video) }
                    .buttonStyle(.plain)
                    .task { await self.onAppear(video) }
            }
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
    }

    private func shelf(title: String, videos: [YouTubeVideo]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.bold))
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AdaptiveLayout.cardSpacing) {
                    ForEach(videos) { video in
                        Button { self.environment.openVideo(video) } label: { VideoCard(video: video) }
                            .buttonStyle(.plain)
                            .frame(width: Self.shelfCardWidth)
                    }
                }
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            }
        }
    }
}
