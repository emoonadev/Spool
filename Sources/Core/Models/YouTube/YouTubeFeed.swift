import Foundation
import SwiftUI

/// A page of a YouTube browse feed (Home, a topic chip, a destination), in response order.
struct YouTubeFeed: Hashable, Sendable {
    var sections: [YouTubeFeedSection]
    /// Shorts found in the feed, kept apart so grids stay uniform (the Shorts pager shows them).
    var shorts: [YouTubeVideo]
    /// Token for the next page, `nil` at the end.
    var continuation: String?
    /// The watch history only: each video's "Remove from watch history" token, by video id.
    var removalTokens: [String: String] = [:]

    static let empty = YouTubeFeed(sections: [], shorts: [], continuation: nil)

    var videos: [YouTubeVideo] { self.sections.flatMap(\.videos) }
    var isEmpty: Bool { self.sections.allSatisfy(\.videos.isEmpty) }

    /// Appends a continuation page: loose videos extend the last grid, shelves follow, and a day
    /// of the history split across two pages stays one section.
    mutating func append(_ page: YouTubeFeed) {
        var known = Set(self.videos.map(\.videoId))
        for var section in page.sections {
            section.videos = section.videos.filter { known.insert($0.videoId).inserted }
            guard !section.videos.isEmpty else { continue }
            if let last = self.sections.indices.last, self.sections[last].title == section.title {
                self.sections[last].videos += section.videos
            } else {
                self.sections.append(section)
            }
        }
        self.shorts += page.shorts
        self.continuation = page.continuation
        self.removalTokens.merge(page.removalTokens) { current, _ in current }
    }
}

/// Loose recommendations (no title, shown as a grid) or a titled shelf (a horizontal row).
struct YouTubeFeedSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String?
    var videos: [YouTubeVideo]
}

/// A topic chip of the signed-in home ("Music", "Gaming", …): its token reloads the feed.
struct YouTubeHomeChip: Identifiable, Hashable, Sendable {
    let title: String
    let continuation: String

    var id: String { self.title }
}

/// Public destination feeds, the successors of the retired Trending page (from kaset). They work
/// as a guest, so they fill Home when there is no personal feed. Gaming is left out: it only
/// holds Shorts.
enum YouTubeDestination: String, CaseIterable, Identifiable, Sendable {
    case live, news, sports, learning, fashion

    var id: String { self.rawValue }
    var browseId: String { "FE\(self.rawValue)_destination" }

    var title: LocalizedStringKey {
        switch self {
        case .live: "Live"
        case .news: "News"
        case .sports: "Sports"
        case .learning: "Learning"
        case .fashion: "Fashion & Beauty"
        }
    }
}
