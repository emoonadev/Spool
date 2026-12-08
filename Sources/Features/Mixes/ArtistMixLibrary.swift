import Foundation
import Observation

/// The user's artist mixes. Each one is a private YouTube Music playlist. The mapping
/// playlist id → settings is kept on the device (that is what Home lists and what tells a
/// playlist screen it is a mix); the settings are also written to the playlist description
/// so another device can pick the mix up.
@MainActor
@Observable
final class ArtistMixLibrary {
    private static let cacheKey = "mixes.cache"
    /// v2: v1 could record mix playlists as non-mixes (their description was not read). v3: 1.8
    /// recorded described mixes as non-mixes.
    private static let nonMixKey = "mixes.nonMixPlaylists.v3"

    private(set) var mixes: [ArtistMix]
    /// The playlist being created or regenerated, for progress indicators.
    private(set) var busyPlaylistId: String?
    private(set) var isCreating = false

    /// Composes a described mix's songs (sentence, length, video ids to avoid); replaced in tests.
    typealias DescribedSongs = @MainActor (String, ArtistMix.Length, Set<String>, AppEnvironment) async throws -> [Song]

    private let defaults: UserDefaults
    private let availability: @MainActor () -> DescribeMixAvailability
    private let describedSongs: DescribedSongs
    /// Library playlists already read and found not to be mixes (their description is not
    /// fetched again).
    private var nonMixIds: Set<String>

    /// How long a reading of the account stays good enough for Home.
    static let refreshInterval: TimeInterval = 10 * 60
    /// What the last reading was for (account and library revision), and when it succeeded.
    @ObservationIgnored private var refreshScope: String?
    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var refreshTask: Task<Bool, Never>?

    init(
        defaults: UserDefaults = .standard,
        availability: @escaping @MainActor () -> DescribeMixAvailability = { .current },
        describedSongs: DescribedSongs? = nil
    ) {
        self.defaults = defaults
        self.availability = availability
        self.describedSongs = describedSongs ?? { sentence, length, avoiding, environment in
            try await DescribedMixComposer(
                planner: AppleIntelligenceMixPlanner(), searcher: LiveDescribedMixSearch(environment: environment)
            )
            .compose(sentence: sentence, length: length, avoiding: avoiding).songs
        }
        self.mixes = defaults.data(forKey: Self.cacheKey)
            .flatMap { try? JSONDecoder().decode([ArtistMix].self, from: $0) } ?? []
        self.nonMixIds = Set(defaults.stringArray(forKey: Self.nonMixKey) ?? [])
    }

    /// Why Regenerate is off for this mix (a described mix without a ready Apple Intelligence), or nil when it can run.
    static func regenerationBlocker(for mix: ArtistMix, availability: DescribeMixAvailability) -> LocalizedStringResource? {
        mix.isDescribed && availability != .ready ? "Regenerating this mix needs Apple Intelligence" : nil
    }

    func mix(forPlaylistId id: String) -> ArtistMix? {
        let clean = MediaEntity.watchPlaylistId(id)
        return self.mixes.first { $0.playlistId.map(MediaEntity.watchPlaylistId) == clean }
    }

    // MARK: - Reading the account

    /// Reads the account again when the last reading is older than `refreshInterval` or was for
    /// another `scope`. Home's shelf asks each time it appears, and one reading can fetch the
    /// whole library and up to 60 playlists.
    func refreshIfNeeded(client: YTMusicClient, scope: String) async {
        await self.refreshIfNeeded(scope: scope) { await self.refresh(client: client) }
    }

    /// `read` returns whether the account could be read; a failure is retried on the next call.
    func refreshIfNeeded(scope: String, now: Date = .now, read: @escaping @MainActor () async -> Bool) async {
        if scope == self.refreshScope {
            if let refreshTask {
                _ = await refreshTask.value
                return
            }
            if let lastRefresh, now.timeIntervalSince(lastRefresh) < Self.refreshInterval { return }
        }
        self.refreshTask?.cancel()
        self.refreshScope = scope
        self.lastRefresh = nil
        // Owned by the library, not by the shelf's task: scrolling the shelf away would cancel
        // it halfway, and the playlists not read yet would be taken for missing.
        let task = Task { await read() }
        self.refreshTask = task
        let succeeded = await task.value
        guard self.refreshTask == task else { return }
        self.refreshTask = nil
        self.lastRefresh = succeeded ? now : nil
    }

    /// The next `refreshIfNeeded` reads the account again (pull to refresh, ⌘R).
    func expireRefresh() {
        self.lastRefresh = nil
    }

    /// Updates the known mixes from the library: covers and titles, drops mixes whose playlist
    /// is gone, and adds mixes created on another device (found by their description).
    private func refresh(client: YTMusicClient) async -> Bool {
        guard let content = try? await client.getLibraryContent() else { return false }
        guard !content.playlists.isEmpty else { return true }
        let library = Dictionary(
            content.playlists.map { (MediaEntity.watchPlaylistId($0.id), $0) }, uniquingKeysWith: { first, _ in first }
        )

        var mixes: [ArtistMix] = []
        for mix in self.mixes {
            guard let id = mix.playlistId else { continue }
            if let playlist = library[id] {
                var updated = mix
                updated.name = playlist.title
                updated.thumbnailURL = playlist.thumbnailURL ?? mix.thumbnailURL
                mixes.append(updated)
            } else if (try? await client.getPlaylist(id: id)) != nil {
                // Not listed yet (a new playlist takes a moment to show up) but still there.
                mixes.append(mix)
            }
        }

        let known = Set(mixes.compactMap(\.playlistId))
        let unknown = library.values.filter { playlist in
            let id = MediaEntity.watchPlaylistId(playlist.id)
            return id.hasPrefix("PL") && !known.contains(id) && !self.nonMixIds.contains(id)
        }
        var notMixes: [String] = []
        await withTaskGroup(of: (String, ArtistMix?).self) { group in
            for playlist in unknown.prefix(60) {
                group.addTask {
                    let id = MediaEntity.watchPlaylistId(playlist.id)
                    guard let detail = try? await client.getPlaylist(id: id).detail else { return (id, nil) }
                    return (id, ArtistMixMarker.mix(
                        from: detail.description, playlistId: id, title: playlist.title,
                        thumbnailURL: playlist.thumbnailURL ?? detail.thumbnailURL
                    ))
                }
            }
            for await (id, mix) in group {
                if let mix { mixes.append(mix) } else { notMixes.append(id) }
            }
        }
        // Replaced by a reading for another account: what failed was cancelled, not missing.
        guard !Task.isCancelled else { return false }
        self.mixes = mixes
        self.nonMixIds.formUnion(notMixes)
        self.persist()
        return true
    }

    // MARK: - Changes

    /// Builds the songs and creates the playlist. Returns the created mix.
    func create(_ mix: ArtistMix, environment: AppEnvironment) async throws -> ArtistMix {
        self.isCreating = true
        defer { self.isCreating = false }
        let songs = try await self.buildSongs(for: mix, environment: environment)
        return try await self.create(mix, songs: songs, environment: environment)
    }

    /// Creates the private playlist with exactly `songs` (a described mix's kept songs).
    func create(_ mix: ArtistMix, songs: [Song], environment: AppEnvironment) async throws -> ArtistMix {
        guard !songs.isEmpty else { throw MixError.noSongs }
        self.isCreating = true
        defer { self.isCreating = false }
        let id = try await environment.client.createPlaylist(
            title: mix.displayName, description: ArtistMixMarker.description(for: mix),
            videoIds: songs.map(\.videoId)
        )
        var created = mix
        created.playlistId = MediaEntity.watchPlaylistId(id)
        created.name = mix.displayName
        created.thumbnailURL = songs.first?.thumbnailURL
        self.mixes.insert(created, at: 0)
        self.persist()
        environment.libraryRevision += 1
        SpikeLog.shared.log("mix", "created \(Self.logName(created)) (\(songs.count) songs) → \(id)")
        return created
    }

    /// Saves edited settings: new songs if the selection changed (picked first, so a failed pick
    /// changes nothing), rename and new description.
    func update(_ mix: ArtistMix, from previous: ArtistMix, environment: AppEnvironment) async throws {
        guard let id = mix.playlistId else { return }
        self.busyPlaylistId = id
        defer { self.busyPlaylistId = nil }
        let client = environment.client
        let songs = mix.hasSameSelection(as: previous)
            ? nil : try await self.buildSongs(for: mix, environment: environment)
        if mix.displayName != previous.displayName {
            try await client.renamePlaylist(id: id, title: mix.displayName)
        }
        try await client.setPlaylistDescription(id: id, description: ArtistMixMarker.description(for: mix))
        var saved = mix
        saved.name = mix.displayName
        if let songs {
            try await client.replacePlaylistSongs(id: id, with: songs.map(\.videoId))
            saved.thumbnailURL = songs.first?.thumbnailURL ?? saved.thumbnailURL
        }
        self.replace(saved)
        environment.libraryRevision += 1
    }

    /// Replaces the playlist's songs with a new pick.
    func regenerate(_ mix: ArtistMix, environment: AppEnvironment) async throws {
        guard let id = mix.playlistId else { return }
        self.busyPlaylistId = id
        defer { self.busyPlaylistId = nil }
        // A described mix prefers songs the playlist does not hold yet.
        var current: Set<String> = []
        if mix.isDescribed, self.availability() == .ready {
            current = Set((try? await environment.client.getPlaylist(id: id).detail.tracks)?.map(\.videoId) ?? [])
        }
        let songs = try await self.buildSongs(for: mix, avoiding: current, environment: environment)
        try await environment.client.replacePlaylistSongs(id: id, with: songs.map(\.videoId))
        var updated = mix
        updated.thumbnailURL = songs.first?.thumbnailURL ?? mix.thumbnailURL
        self.replace(updated)
        environment.libraryRevision += 1
        SpikeLog.shared.log("mix", "regenerated \(Self.logName(mix)) (\(songs.count) songs)")
    }

    func delete(_ mix: ArtistMix, environment: AppEnvironment) async throws {
        guard let id = mix.playlistId else { return }
        try await environment.client.deletePlaylist(id: id)
        self.forget(playlistId: id)
        environment.libraryRevision += 1
    }

    /// Drops the mix backed by a playlist deleted elsewhere (e.g. from the playlist screen).
    func forget(playlistId id: String) {
        let clean = MediaEntity.watchPlaylistId(id)
        self.mixes.removeAll { $0.playlistId.map(MediaEntity.watchPlaylistId) == clean }
        self.persist()
    }

    /// Plays the mix's playlist from the top.
    func play(_ mix: ArtistMix, environment: AppEnvironment) {
        guard let id = mix.playlistId else { return }
        environment.player.play(videoId: nil, playlistId: id)
        environment.isNowPlayingPresented = true
    }

    // MARK: - Helpers

    private func buildSongs(
        for mix: ArtistMix, avoiding: Set<String> = [], environment: AppEnvironment
    ) async throws -> [Song] {
        let songs: [Song]
        if let sentence = mix.sentence {
            guard self.availability() == .ready else { throw MixError.needsAppleIntelligence }
            do {
                songs = try await self.describedSongs(sentence, mix.length, avoiding, environment)
            } catch DescribeMixNotice.nothingFound {
                throw MixError.noSongs
            }
        } else {
            songs = await ArtistMixBuilder(client: environment.client).build(mix).songs
        }
        guard !songs.isEmpty else { throw MixError.noSongs }
        return songs
    }

    /// A described mix's name can quote its sentence, which is never logged.
    private static func logName(_ mix: ArtistMix) -> String {
        mix.isDescribed ? "a described mix" : mix.displayName
    }

    private func replace(_ mix: ArtistMix) {
        if let index = self.mixes.firstIndex(where: { $0.playlistId == mix.playlistId }) {
            self.mixes[index] = mix
        }
        self.persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(self.mixes) {
            self.defaults.set(data, forKey: Self.cacheKey)
        }
        self.defaults.set(Array(self.nonMixIds), forKey: Self.nonMixKey)
    }

    enum MixError: LocalizedError {
        case noSongs
        case needsAppleIntelligence

        var errorDescription: String? {
            switch self {
            case .noSongs: String(localized: "Couldn't find songs for this mix")
            case .needsAppleIntelligence: String(localized: "Regenerating this mix needs Apple Intelligence")
            }
        }
    }
}
