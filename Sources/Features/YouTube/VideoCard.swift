import SwiftUI

/// A YouTube video in a feed: 16:9 thumbnail with its duration or live badge and the watched
/// progress, then the title, the channel and the view count with the date.
struct VideoCard: View {
    let video: YouTubeVideo
    /// In a horizontal shelf every card must be as tall as the first one, which sets the row's
    /// height: a longer title shrank the thumbnail.
    var isInShelf = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkView(url: self.video.thumbnailURL)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) { self.badge }
                .overlay(alignment: .bottom) { self.progress }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(self.video.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2, reservesSpace: self.isInShelf)
                    .multilineTextAlignment(.leading)
                if let channel = self.video.channelName {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let stats = self.stats {
                    Text(stats)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu { YouTubeVideoContextMenu(video: self.video) }
        .accessibilityElement(children: .combine)
    }

    private var stats: String? {
        let parts = [self.video.viewCountText, self.video.publishedText].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var badge: some View {
        if self.video.isLive {
            Text("LIVE")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.red, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.white)
                .padding(6)
        } else if let length = self.video.lengthText {
            Text(length)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.white)
                .padding(6)
        }
    }

    @ViewBuilder
    private var progress: some View {
        if let percent = self.video.watchedPercent {
            GeometryReader { proxy in
                Rectangle()
                    .fill(.red)
                    .frame(width: proxy.size.width * CGFloat(percent) / 100)
            }
            .frame(height: 3)
            .background(.white.opacity(0.35))
        }
    }
}

extension YouTubeVideo {
    /// The video's page on youtube.com (Shorts open in the Shorts player).
    var watchURL: URL? {
        URL(string: self.isShort
            ? "https://www.youtube.com/shorts/\(self.videoId)"
            : "https://www.youtube.com/watch?v=\(self.videoId)")
    }
}
