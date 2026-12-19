import SwiftUI

/// YouTube search: recent searches until something is searched, then the results with their
/// filters. The field suggests completions while typing.
struct YouTubeSearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var model: YouTubeSearchModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        Group {
            if self.model.hasSubmitted {
                self.results
            } else {
                self.idle
            }
        }
        .searchable(text: self.$model.query, placement: .permanent, prompt: "Search YouTube")
        .searchFocused(self.$isSearchFocused)
        .searchSuggestions {
            // A tap searches right away, as in the YouTube app.
            ForEach(self.model.suggestions, id: \.self) { suggestion in
                Button { self.search(suggestion) } label: {
                    Label(suggestion, systemImage: "magnifyingglass")
                }
            }
        }
        .onSubmit(of: .search) { self.search(nil) }
        .onChange(of: self.model.query) { _, text in
            if text.isEmpty { self.model.clearResults() }
        }
        .task(id: self.model.query) { await self.model.updateSuggestions() }
    }

    private func search(_ text: String?) {
        self.isSearchFocused = false
        // A pasted YouTube link opens what it points to instead of searching for it.
        if let link = YouTubeLink(string: text ?? self.model.query) {
            Task {
                if await !self.environment.open(link) {
                    self.environment.player.showNotice(String(localized: "This link can't be opened."))
                }
            }
            return
        }
        Task { await self.model.submit(text) }
    }

    // MARK: Idle

    @ViewBuilder
    private var idle: some View {
        if self.model.recentSearches.isEmpty {
            ContentUnavailableView(
                "Search YouTube", systemImage: "magnifyingglass",
                description: Text("Videos, channels and playlists.")
            )
        } else {
            List {
                Section {
                    ForEach(self.model.recentSearches, id: \.self) { query in
                        Button { self.search(query) } label: {
                            Label(query, systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(.primary)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { self.model.removeRecent(query) }
                        }
                        .contextMenu {
                            Button("Remove", role: .destructive) { self.model.removeRecent(query) }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent searches").font(.headline).textCase(nil)
                        Spacer()
                        Button("Clear") { self.model.clearRecents() }
                            .font(.subheadline)
                            .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: Results

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                self.filterBar
                    .padding(.bottom, 8)
                switch self.model.current.phase {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                case let .failed(message):
                    LoadFailureView(message: message) { Task { await self.model.retry() } }
                case .loaded:
                    if self.model.current.results.items.isEmpty {
                        ContentUnavailableView.search(text: self.model.submittedQuery)
                    } else {
                        ForEach(self.model.current.results.items) { item in
                            self.row(item)
                                .task { await self.model.loadMoreIfNeeded(after: item) }
                        }
                        if self.model.current.isLoadingMore {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(YouTubeSearchFilter.allCases) { filter in
                    FilterChip(title: filter.title, isSelected: filter == self.model.filter) {
                        Task { await self.model.select(filter) }
                    }
                }
            }
            .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        }
    }

    @ViewBuilder
    private func row(_ item: YouTubeItem) -> some View {
        switch item {
        case let .video(video):
            Button { self.environment.openVideo(video) } label: { YouTubeVideoRow(video: video) }
                .buttonStyle(.plain)
                .contextMenu { YouTubeVideoContextMenu(video: video) }
        case let .channel(channel):
            NavigationLink(value: YouTubeRoute.channel(id: channel.channelId, name: channel.name)) {
                YouTubeChannelRow(channel: channel)
            }
            .buttonStyle(.plain)
        case let .playlist(playlist):
            YouTubePlaylistLink(playlist: playlist)
        }
    }
}

/// A capsule filter, filled when selected (Home chips, search filters).
struct FilterChip: View {
    private let title: Text
    let isSelected: Bool
    let action: () -> Void

    init(title: LocalizedStringKey, isSelected: Bool, action: @escaping () -> Void) {
        self.title = Text(title)
        self.isSelected = isSelected
        self.action = action
    }

    /// A chip titled with a localized resource, translated once (a model's title, not a lookup key).
    init(title: LocalizedStringResource, isSelected: Bool, action: @escaping () -> Void) {
        self.title = Text(title)
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: self.action) {
            self.title
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(self.isSelected ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.quaternary), in: Capsule())
                .foregroundStyle(self.isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(self.isSelected ? .isSelected : [])
    }
}
