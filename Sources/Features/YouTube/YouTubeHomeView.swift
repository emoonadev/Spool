import SwiftUI

/// YouTube home: chips on top, then the feed in response order: loose recommendations as an
/// adaptive grid, titled shelves as horizontal rows.
struct YouTubeHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeHomeModel

    private static let gridMinimum: CGFloat = Platform.isMac ? 260 : 300
    private static let shelfCardWidth: CGFloat = Platform.isMac ? 260 : 240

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
                ForEach(self.model.feed.sections) { section in
                    if let title = section.title {
                        self.shelf(title: title, videos: section.videos)
                    } else {
                        self.grid(section.videos)
                    }
                }
                if self.model.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(self.model.chips) { chip in
                    let isSelected = chip == self.model.selectedChip
                    Button {
                        Task { await self.model.select(chip) }
                    } label: {
                        Text(chip.title)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(isSelected ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.quaternary), in: Capsule())
                            .foregroundStyle(isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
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
                    .task { await self.model.loadMoreIfNeeded(after: video) }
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
