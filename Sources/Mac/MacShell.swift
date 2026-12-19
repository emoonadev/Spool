import Observation
import SwiftUI

/// Sidebar destinations, in the order of Kaset for macOS.
enum MacSidebarItem: Hashable {
    case search, home
    case explore, charts, moodsAndGenres, newReleases, podcasts
    case library, likedMusic, history, recap
    case playlist(id: String, title: String)
    case youtube(YouTubeSection)

    /// Where each source opens.
    static func root(of source: AppSource) -> MacSidebarItem {
        switch source {
        case .music: .home
        case .youtube: .youtube(.home)
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .search: "Search"
        case .home: "Home"
        case .explore: "Explore"
        case .charts: "Charts"
        case .moodsAndGenres: "Moods & Genres"
        case .newReleases: "New Releases"
        case .podcasts: "Podcasts"
        case .library: "Library"
        case .likedMusic: "Liked Music"
        case .history: "History"
        case .recap: "Recap"
        case let .playlist(_, title): LocalizedStringKey(title)
        case let .youtube(section): section.title
        }
    }

    var systemImage: String {
        switch self {
        case .search: "magnifyingglass"
        case .home: "house"
        case .explore: "globe"
        case .charts: "chart.line.uptrend.xyaxis"
        case .moodsAndGenres: "theatermask.and.paintbrush"
        case .newReleases: "sparkles"
        case .podcasts: "mic"
        case .library: "square.stack"
        case .likedMusic: "heart"
        case .history: "clock"
        case .recap: "chart.bar.xaxis"
        case .playlist: "music.note.list"
        case let .youtube(section): section.systemImage
        }
    }

    /// Browse surface behind a Discover item.
    var browseType: PaginatedContentType? {
        switch self {
        case .explore: .explore
        case .charts: .charts
        case .moodsAndGenres: .moodsAndGenres
        case .newReleases: .newReleases
        case .history: .history
        default: nil
        }
    }

    var isYouTube: Bool {
        if case .youtube = self { true } else { false }
    }

    var requiresSignIn: Bool {
        switch self {
        case .library, .likedMusic, .history, .recap, .playlist: true
        case let .youtube(section): section.requiresSignIn
        default: false
        }
    }
}

/// The right-hand glass panel (mutually exclusive, like Kaset for macOS).
enum MacSidePanel: Hashable {
    case lyrics, queue
}

/// Window state for the macOS shell: selection, per-item navigation, side panel and the
/// now-playing extras (rating, lyrics) shared by the player bar and the lyrics panel.
@MainActor
@Observable
final class MacShell {
    /// The open main window's shell (nil while it is closed), for the menu bar commands and the menu bar player.
    static var current: MacShell?

    /// A side panel to open when the main window next appears, asked for while it was closed (menu bar player).
    static var pendingSidePanel: MacSidePanel?

    /// The selected item of each source, so switching source returns to where you were.
    private var selections: [AppSource: MacSidebarItem] = [:]

    /// The selected item of the source on screen.
    var selection: MacSidebarItem? {
        get {
            let source = AppEnvironment.shared.source
            return self.selections[source] ?? .root(of: source)
        }
        set { self.selections[AppEnvironment.shared.source] = newValue }
    }

    var sidePanel: MacSidePanel?
    /// One navigation stack per sidebar item, so switching items keeps where you were.
    var paths: [MacSidebarItem: NavigationPath] = [:]
    /// Library playlists listed under "Playlists" in the sidebar.
    private(set) var playlists: [Playlist] = []
    /// Bumped to focus the search field (⌘F, or selecting Search again).
    var searchFocusRequest = 0

    let nowPlaying: NowPlayingModel
    @ObservationIgnored private(set) lazy var search = SearchViewModel(client: self.client)
    @ObservationIgnored private var browseModels: [PaginatedContentType: BrowsePageModel] = [:]
    @ObservationIgnored private var podcastsModel: PodcastsModel?
    @ObservationIgnored private let client: YTMusicClient

    init(client: YTMusicClient) {
        self.client = client
        self.nowPlaying = NowPlayingModel(client: client)
    }

    /// Home reloads when the account changes; otherwise it is loaded once.
    func loadHome(scope: String) {
        let model = self.browseModel(for: .home)
        Task { await model.load(scope: scope) }
    }

    /// Starts a load owned by the shell, not by the view: SwiftUI can rebuild the detail view
    /// while it appears, which cancels a view `.task` and would leave the page on its spinner.
    func load(_ type: PaginatedContentType, force: Bool = false) {
        let model = self.browseModel(for: type)
        Task { await model.load(force: force) }
    }

    /// Loaded once per type and kept, so returning to an item does not reload it.
    func browseModel(for type: PaginatedContentType) -> BrowsePageModel {
        if let model = self.browseModels[type] { return model }
        let model = BrowsePageModel(type: type, client: self.client)
        self.browseModels[type] = model
        return model
    }

    /// The Podcasts page, loaded once and kept like the browse pages.
    func podcasts() -> PodcastsModel {
        if let podcastsModel { return podcastsModel }
        let model = PodcastsModel(client: self.client) { AppEnvironment.shared.auth.state == .signedIn }
        self.podcastsModel = model
        return model
    }

    func loadPodcasts(force: Bool = false) {
        let model = self.podcasts()
        Task { await model.load(force: force) }
    }

    /// Another account: its own podcasts page.
    func resetPodcasts() {
        self.podcastsModel = nil
        if self.selection == .podcasts { self.loadPodcasts() }
    }

    func path(for item: MacSidebarItem) -> Binding<NavigationPath> {
        Binding(
            get: { self.paths[item, default: NavigationPath()] },
            set: { self.paths[item] = $0 }
        )
    }

    /// Selecting the current item again goes back to its root.
    func select(_ item: MacSidebarItem) {
        if self.selection == item {
            self.paths[item] = NavigationPath()
            if item == .search { self.searchFocusRequest += 1 }
        } else {
            self.selection = item
        }
    }

    /// ⌘R: reloads the browse page on screen (there is no pull to refresh on the Mac).
    /// Bumped by ⌘R: the detail stack is rebuilt, so every page on it (library, liked songs,
    /// playlist, artist…) loads again; browse pages are fetched bypassing the cache.
    private(set) var refreshGeneration = 0

    func refreshCurrent() {
        if let type = self.selection == .home ? .home : self.selection?.browseType {
            self.load(type, force: true)
        }
        // The stack is rebuilt below: the mixes shelf appears again and reads the account.
        if self.selection == .home { AppEnvironment.shared.mixes.expireRefresh() }
        if self.selection == .podcasts { self.loadPodcasts(force: true) }
        if self.selection == .youtube(.home) {
            let environment = AppEnvironment.shared
            Task { await environment.youtubeHome.load(scope: environment.contentScope, force: true) }
        }
        if self.selection == .library { AppEnvironment.shared.libraryRevision += 1 }
        self.refreshGeneration += 1
        Task { await self.loadPlaylists(signedIn: AppEnvironment.shared.auth.state == .signedIn) }
    }

    func focusSearch() {
        if self.selection != .search { self.selection = .search }
        self.searchFocusRequest += 1
    }

    /// Opens a side panel and leaves it open if it already is (unlike `toggle(_:)`).
    func show(_ panel: MacSidePanel) {
        guard self.sidePanel != panel else { return }
        withAnimation(.easeInOut(duration: 0.25)) { self.sidePanel = panel }
    }

    func toggle(_ panel: MacSidePanel) {
        withAnimation(.easeInOut(duration: 0.25)) {
            self.sidePanel = self.sidePanel == panel ? nil : panel
        }
    }

    /// Opens an album / playlist / artist from anywhere (player bar, menus) on top of the
    /// current item's stack.
    func open(_ entity: MediaEntity) {
        let item = self.selection ?? .home
        if self.selection == nil { self.selection = item }
        self.paths[item, default: NavigationPath()].append(entity)
    }

    func loadPlaylists(signedIn: Bool) async {
        guard signedIn else {
            self.playlists = []
            return
        }
        guard let content = try? await self.client.getLibraryContent() else { return }
        // Liked Music has its own row; uploads are not a playlist the user made.
        self.playlists = content.playlists.filter { playlist in
            playlist.id != "LM" && playlist.id != "VLLM" && playlist.id != Playlist.uploadedSongsBrowseID
        }
        // A deleted playlist leaves the sidebar: do not keep showing it.
        if case let .playlist(id, _) = self.selections[.music], !self.playlists.contains(where: { $0.id == id }) {
            self.selections[.music] = .library
        }
    }

    /// Back to Home after sign-out, so a personal page does not stay on screen.
    func resetForSignOut() {
        self.paths = [:]
        for (source, item) in self.selections where item.requiresSignIn {
            self.selections[source] = .root(of: source)
        }
    }
}
