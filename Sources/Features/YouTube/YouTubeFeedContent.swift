import SwiftUI

/// A feed in response order: loose videos as an adaptive grid, titled shelves as horizontal
/// rows. Shared by Home, Subscriptions and Explore; the caller owns the scroll view.
struct YouTubeFeedContent: View {
    @Environment(AppEnvironment.self) private var environment

    let feed: YouTubeFeed
    /// Shorts shown as a shelf of portrait cards after the first section (Home).
    var shortsShelf: [YouTubeVideo] = []
    var isLoadingMore = false
    /// Called as each grid video appears: the caller loads the next page after the last one.
    var onAppear: (YouTubeVideo) async -> Void = { _ in }

    private static let gridMinimum: CGFloat = Platform.isMac ? 260 : 300
    /// About two rows: three columns on a Mac window, one or two on iPhone and iPad.
    private static let videosBeforeShorts = Platform.isMac ? 6 : 3
    private static let shelfCardWidth: CGFloat = Platform.isMac ? 260 : 240

    var body: some View {
        ForEach(Array(self.feed.sections.enumerated()), id: \.element.id) { index, section in
            if let title = section.title {
                self.shelf(title: title, videos: section.videos)
                if index == 0, !self.shortsShelf.isEmpty { self.shorts }
            } else if index == 0, !self.shortsShelf.isEmpty {
                // As on YouTube: the Shorts shelf comes after the first rows of videos.
                self.grid(Array(section.videos.prefix(Self.videosBeforeShorts)))
                self.shorts
                self.grid(Array(section.videos.dropFirst(Self.videosBeforeShorts)))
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

    /// Portrait cards; a tap opens the Shorts pager on that short.
    private var shorts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Shorts", systemImage: YouTubeSection.shorts.systemImage)
                .font(.title3.weight(.bold))
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(self.shortsShelf) { short in
                        Button { self.environment.openShorts(at: short) } label: { ShortCard(short: short, width: ShortCard.shelfWidth) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            }
            .onAppear { ArtworkCache.shared.prefetch(self.shortsShelf.prefix(6).map(\.thumbnailURL), size: .card) }
        }
    }

    private func shelf(title: String, videos: [YouTubeVideo]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.bold))
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AdaptiveLayout.cardSpacing) {
                    ForEach(videos) { video in
                        Button { self.environment.openVideo(video) } label: { VideoCard(video: video, isInShelf: true) }
                            .buttonStyle(.plain)
                            .frame(width: Self.shelfCardWidth)
                    }
                }
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
            }
            .onAppear { ArtworkCache.shared.prefetch(videos.prefix(6).map(\.thumbnailURL), size: .card) }
        }
    }
}

/// A short as a portrait card: 9:16 thumbnail with the title and views over it, fixed width in a shelf or the cell's width in a grid.
struct ShortCard: View {
    /// The card width in a horizontal shelf.
    static let shelfWidth: CGFloat = Platform.isMac ? 180 : 160

    let short: YouTubeVideo
    /// A fixed width (a shelf); `nil` takes the width offered (a grid cell).
    var width: CGFloat?

    var body: some View {
        Color.black
            .overlay { ArtworkView(url: self.short.thumbnailURL) }
            .aspectRatio(9 / 16, contentMode: .fit)
            .frame(width: self.width)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.short.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    if let views = self.short.viewCountText {
                        Text(views).font(.caption).opacity(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .contextMenu { YouTubeVideoContextMenu(video: self.short) }
    }
}
