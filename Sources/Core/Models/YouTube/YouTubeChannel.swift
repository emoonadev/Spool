import Foundation

// From kaset: Models/YouTube/YouTubeChannel.swift.

/// A YouTube channel as it appears in search results and on watch pages.
struct YouTubeChannel: Identifiable, Hashable, Sendable {
    let channelId: String
    let name: String
    /// Channel handle, e.g. "@veritasium".
    let handle: String?
    /// Display subscriber count, e.g. "20.8M subscribers".
    let subscriberCountText: String?
    let descriptionSnippet: String?
    let thumbnailURL: URL?

    var id: String { self.channelId }

    init(
        channelId: String,
        name: String,
        handle: String? = nil,
        subscriberCountText: String? = nil,
        descriptionSnippet: String? = nil,
        thumbnailURL: URL? = nil
    ) {
        self.channelId = channelId
        self.name = name
        self.handle = handle
        self.subscriberCountText = subscriberCountText
        self.descriptionSnippet = descriptionSnippet
        self.thumbnailURL = thumbnailURL
    }
}

/// A channel the account subscribes to, as the guide lists it: most recently active first.
struct YouTubeSubscription: Identifiable, Hashable, Sendable {
    let channel: YouTubeChannel
    /// The guide's dot: the channel posted something not watched yet.
    let hasNewContent: Bool
    let isLive: Bool

    var id: String { self.channel.channelId }
}
