import SwiftUI

/// YouTube home: chips on top, then the feed in response order: loose recommendations as an
/// adaptive grid, titled shelves as horizontal rows.
struct YouTubeHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeHomeModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if !self.model.chips.isEmpty {
                    self.chipBar
                }
                self.content
            }
            .padding(.vertical)
        }
        .refreshable { await self.model.load(scope: self.environment.contentScope, force: true) }
        .task(id: self.environment.contentScope) {
            await self.model.load(scope: self.environment.contentScope)
            await self.environment.youtubeShorts.load(scope: self.environment.contentScope)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch self.model.phase {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 300)
        case let .failed(message):
            LoadFailureView(message: message) {
                Task { await self.model.load(scope: self.environment.contentScope, force: true) }
            }
        case .loaded:
            if self.model.feed.isEmpty {
                ContentUnavailableView("No videos yet.", systemImage: "play.rectangle")
            } else {
                YouTubeFeedContent(
                    feed: self.model.feed,
                    // The Shorts tab's list: the home response rarely carries any itself.
                    shortsShelf: self.model.selectedChip == .all ? Array(self.environment.youtubeShorts.shorts.prefix(15)) : [],
                    isLoadingMore: self.model.isLoadingMore
                ) { video in
                    await self.model.loadMoreIfNeeded(after: video)
                }
            }
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // iOS has no Explore tab: it opens from here, as in YouTube's app. The Mac has it
                // in the sidebar.
                if !Platform.isMac {
                    NavigationLink(value: YouTubeRoute.explore) {
                        Image(systemName: YouTubeSection.explore.systemImage)
                            .font(.subheadline.weight(.medium))
                            .frame(width: 18, height: 18)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(YouTubeSection.explore.title))
                    Divider().frame(height: 22)
                }
                ForEach(self.model.chips) { chip in
                    FilterChip(title: chip.title, isSelected: chip == self.model.selectedChip) {
                        Task { await self.model.select(chip) }
                    }
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        }
    }
}
