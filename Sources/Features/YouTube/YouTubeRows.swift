import SwiftUI

/// A compact video entry (Up Next, search, lists): thumbnail with its badge, then title,
/// channel and counts.
struct YouTubeVideoRow: View {
    let video: YouTubeVideo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ArtworkView(url: self.video.thumbnailURL)
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(width: 168, height: 94.5)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if self.video.isLive {
                        VideoBadge(text: Text("LIVE"), background: .red)
                    } else if let length = self.video.lengthText {
                        VideoBadge(text: Text(verbatim: length), background: .black.opacity(0.75))
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(self.video.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = self.video.channelName {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                let stats = [self.video.viewCountText, self.video.publishedText].compactMap(\.self).joined(separator: " · ")
                if !stats.isEmpty {
                    Text(stats)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A channel in a list: round avatar, name, handle and subscribers.
struct YouTubeChannelRow: View {
    let channel: YouTubeChannel

    var body: some View {
        HStack(spacing: 14) {
            AsyncImage(url: self.channel.thumbnailURL) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(.quaternary)
                        .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())
            .frame(width: 168)

            VStack(alignment: .leading, spacing: 3) {
                Text(self.channel.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                let details = [self.channel.handle, self.channel.subscriberCountText].compactMap(\.self)
                    .joined(separator: " · ")
                if !details.isEmpty {
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let description = self.channel.descriptionSnippet {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A playlist in a list: stacked thumbnail with its video count, title and channel.
struct YouTubePlaylistRow: View {
    let playlist: YouTubePlaylist

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                // A second card behind the thumbnail marks a collection.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 148, height: 84)
                    .offset(y: -5)
                ArtworkView(url: self.playlist.thumbnailURL)
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .frame(width: 168, height: 94.5)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let count = self.playlist.videoCountText {
                            VideoBadge(text: Text(verbatim: count), background: .black.opacity(0.75))
                        }
                    }
            }
            .frame(width: 168, height: 99.5, alignment: .bottom)

            VStack(alignment: .leading, spacing: 3) {
                Text(self.playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = self.playlist.channelName {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("Playlist")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
