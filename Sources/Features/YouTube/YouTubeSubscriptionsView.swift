import SwiftUI

/// Subscriptions: a row of the subscribed channels (a dot marks new uploads, a red ring a live
/// stream), then the feed of their videos.
struct YouTubeSubscriptionsView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: YouTubeSubscriptionsModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if !self.model.channels.isEmpty {
                    self.channelRow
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
                ContentUnavailableView(
                    "No videos yet.",
                    systemImage: "play.square.stack",
                    description: Text("Videos from the channels you subscribe to show up here.")
                )
            } else {
                YouTubeFeedContent(feed: self.model.feed, isLoadingMore: self.model.isLoadingMore) { video in
                    await self.model.loadMoreIfNeeded(after: video)
                }
            }
        }
    }

    private var channelRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(self.model.channels) { subscription in
                    NavigationLink(value: YouTubeRoute.channel(id: subscription.channel.channelId, name: subscription.channel.name)) {
                        SubscriptionAvatar(subscription: subscription)
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: YouTubeRoute.subscribedChannels) {
                    Text("All")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(height: SubscriptionAvatar.size)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        }
    }
}

/// A subscribed channel in the row: avatar, name, and the new-content dot.
private struct SubscriptionAvatar: View {
    static let size: CGFloat = Platform.isMac ? 56 : 60

    let subscription: YouTubeSubscription

    var body: some View {
        VStack(spacing: 6) {
            AsyncImage(url: self.subscription.channel.thumbnailURL) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(.quaternary)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .clipShape(Circle())
            .padding(3)
            .overlay {
                if self.subscription.isLive {
                    Circle().strokeBorder(.red, lineWidth: 2.5)
                }
            }

            HStack(spacing: 4) {
                if self.subscription.hasNewContent {
                    Circle()
                        .fill(.tint)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(self.subscription.channel.name)
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(maxWidth: Self.size + 16)
        }
        .frame(width: Self.size + 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(self.subscription.hasNewContent ? Text("New videos") : Text(verbatim: ""))
    }
}

/// Every subscribed channel, most relevant first or by name.
struct YouTubeSubscribedChannelsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sortsByName = false

    private var model: YouTubeSubscriptionsModel { self.environment.youtubeSubscriptions }

    private var channels: [YouTubeSubscription] {
        guard self.sortsByName else { return self.model.channels }
        return self.model.channels.sorted {
            $0.channel.name.localizedStandardCompare($1.channel.name) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(self.channels) { subscription in
                    NavigationLink(value: YouTubeRoute.channel(id: subscription.channel.channelId, name: subscription.channel.name)) {
                        YouTubeChannelRow(channel: subscription.channel)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
        }
        .overlay {
            if self.model.channels.isEmpty {
                ContentUnavailableView("No subscriptions.", systemImage: "person.2")
            }
        }
        .navigationTitle("Channels")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker(selection: self.$sortsByName) {
                    Text("Most relevant").tag(false)
                    Text("A–Z").tag(true)
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .pickerStyle(.menu)
            }
        }
        .task(id: self.environment.contentScope) {
            await self.model.load(scope: self.environment.contentScope)
        }
    }
}

/// Explore: the public destination feeds, one chip each.
struct YouTubeExploreView: View {
    let model: YouTubeExploreModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(YouTubeDestination.allCases) { destination in
                            FilterChip(title: destination.title, isSelected: destination == self.model.selected) {
                                Task { await self.model.select(destination) }
                            }
                        }
                    }
                    .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                }
                self.content
            }
            .padding(.vertical)
        }
        .refreshable { await self.model.load(force: true) }
        .task { await self.model.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch self.model.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 300)
        case let .failed(message):
            LoadFailureView(message: message) {
                Task { await self.model.load(force: true) }
            }
        case .loaded:
            if self.model.feed.isEmpty {
                ContentUnavailableView("Nothing here right now.", systemImage: "globe")
            } else {
                YouTubeFeedContent(feed: self.model.feed, isLoadingMore: self.model.isLoadingMore) { video in
                    await self.model.loadMoreIfNeeded(after: video)
                }
            }
        }
    }
}
