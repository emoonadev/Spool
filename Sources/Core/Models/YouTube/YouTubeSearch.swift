import SwiftUI

/// A page of YouTube search results, in YouTube's order (videos, channels and playlists mixed).
struct YouTubeSearchResults: Hashable, Sendable {
    var items: [YouTubeItem]
    var continuation: String?

    static let empty = YouTubeSearchResults(items: [], continuation: nil)
}

/// What a search can be restricted to. `params` are YouTube's own filter values (from kaset,
/// confirmed against the live service).
enum YouTubeSearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all, videos, channels, playlists

    var id: String { self.rawValue }

    var params: String? {
        switch self {
        case .all: nil
        case .videos: "EgIQAQ=="
        case .channels: "EgIQAg=="
        case .playlists: "EgIQAw=="
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .videos: "Videos"
        case .channels: "Channels"
        case .playlists: "Playlists"
        }
    }

    /// Whether an item belongs in this filter's list (YouTube sometimes mixes in other kinds).
    func accepts(_ item: YouTubeItem) -> Bool {
        switch (self, item) {
        case (.all, _), (.videos, .video), (.channels, .channel), (.playlists, .playlist): true
        default: false
        }
    }
}
