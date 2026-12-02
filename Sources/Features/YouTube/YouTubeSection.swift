import SwiftUI

/// Top-level YouTube destinations: the iOS tabs and the macOS sidebar rows.
enum YouTubeSection: Hashable, CaseIterable, Sendable {
    case search, home, explore, shorts
    case subscriptions, library, history, watchLater, likedVideos

    var title: LocalizedStringKey {
        switch self {
        case .search: "Search"
        case .home: "Home"
        case .explore: "Explore"
        case .shorts: "Shorts"
        case .subscriptions: "Subscriptions"
        case .library: "Library"
        case .history: "History"
        case .watchLater: "Watch Later"
        case .likedVideos: "Liked Videos"
        }
    }

    var systemImage: String {
        switch self {
        case .search: "magnifyingglass"
        case .home: "house"
        case .explore: "globe"
        case .shorts: "rectangle.portrait.on.rectangle.portrait.angled"
        case .subscriptions: "play.square.stack"
        case .library: "square.stack"
        case .history: "clock"
        case .watchLater: "clock.badge"
        case .likedVideos: "hand.thumbsup"
        }
    }

    /// Personal pages: a guest is asked to sign in.
    var requiresSignIn: Bool {
        switch self {
        case .search, .home, .explore, .shorts: false
        case .subscriptions, .library, .history, .watchLater, .likedVideos: true
        }
    }
}
