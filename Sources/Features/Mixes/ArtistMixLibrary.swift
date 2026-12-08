import Foundation
import Observation

/// The reads and writes behind changing a mix's playlist; replaced in tests.
struct MixPlaylistAccess {
    /// The description as the account holds it now.
    var description: @MainActor (_ id: String) async throws -> String?
    var songIds: @MainActor (_ id: String) async throws -> [String]
    var replaceSongs: @MainActor (_ id: String, _ videoIds: [String]) async throws -> Void
    var rename: @MainActor (_ id: String, _ title: String) async throws -> Void
    var setDescription: @MainActor (_ id: String, _ description: String) async throws -> Void

    /// The account's playlists, read past the cache.
    @MainActor
    static func live(_ client: YTMusicClient) -> MixPlaylistAccess {
        MixPlaylistAccess(
            description: { try await client.getPlaylist(id: $0, fresh: true).detail.description },
            songIds: { try await client.getPlaylist(id: $0, fresh: true).detail.tracks.map(\.videoId) },
            replaceSongs: { try await client.replacePlaylistSongs(id: $0, with: $1) },
            rename: { try await client.renamePlaylist(id: $0, title: $1) },
            setDescription: { try await client.setPlaylistDescription(id: $0, description: $1) }
        )
    }
}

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
    /// The playlists being changed or regenerated: progress indicators, and one run at a time each.
    private(set) var busyPlaylistIds: Set<String> = []
    private(set) var isCreating = false

    /// Composes a described mix's songs (sentence, length, video ids to avoid); replaced in tests.
    typealias DescribedSongs = @MainActor (String, ArtistMix.Length, Set<String>, AppEnvironment) async throws -> [Song]

    private let defaults: UserDefaults
    private let availability: @MainActor () -> DescribeMixAvailability
    private let describedSongs: DescribedSongs
    private let playlists: @MainActor (YTMusicClient) -> MixPlaylistAccess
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
        describedSongs: DescribedSongs? = nil,
        playlists: @escaping @MainActor (YTMusicClient) -> MixPlaylistAccess = { .live($0) }
    ) {
        self.defaults = defaults
        self.availability = availability
        self.playlists = playlists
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

    /// Whether the mix's playlist is being changed or regenerated.
    func isBusy(_ mix: ArtistMix) -> Bool {
        mix.playlistId.map(self.busyPlaylistIds.contains) ?? false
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

    /// Saves edited settings. New songs, when the selection changed, are picked before anything is
    /// written and written first, so a failure never leaves new settings over old songs; then the
    /// name and the description. Only the settings edited here replace the account's.
    func update(_ mix: ArtistMix, from previous: ArtistMix, environment: AppEnvironment) async throws {
        guard let id = mix.playlistId else { return }
        guard self.busyPlaylistIds.insert(id).inserted else { throw MixError.busy }
        defer { self.busyPlaylistIds.remove(id) }
        let access = self.playlists(environment.client)
        let stored = try await self.storedMix(previous, id: id, access: access)
        let wanted = Self.merging(mix, from: previous, over: stored)
        let songs = wanted.hasSameSelection(as: stored)
            ? nil : try await self.buildSongs(for: wanted, environment: environment)

        // The cache follows what the account holds after each write.
        var cached = stored
        self.replace(cached)
        var hasWritten = false
        defer { if hasWritten { environment.libraryRevision += 1 } }
        if let songs {
            try await access.replaceSongs(id, songs.map(\.videoId))
            hasWritten = true
            cached.thumbnailURL = songs.first?.thumbnailURL ?? cached.thumbnailURL
            self.replace(cached)
        }
        if wanted.displayName != previous.displayName {
            try await access.rename(id, wanted.displayName)
            hasWritten = true
            cached.name = wanted.displayName
            self.replace(cached)
        }
        try await access.setDescription(id, ArtistMixMarker.description(for: wanted))
        hasWritten = true
        var saved = wanted
        saved.name = wanted.displayName
        saved.thumbnailURL = cached.thumbnailURL
        self.replace(saved)
    }

    /// Replaces the playlist's songs with a new pick, from the settings the account holds now.
    /// Does nothing while the mix is already being changed.
    func regenerate(_ mix: ArtistMix, environment: AppEnvironment) async throws {
        guard let id = mix.playlistId, self.busyPlaylistIds.insert(id).inserted else { return }
        defer { self.busyPlaylistIds.remove(id) }
        let access = self.playlists(environment.client)
        let stored = try await self.storedMix(mix, id: id, access: access)
        self.replace(stored)
        // A described mix prefers songs the playlist does not hold yet.
        var current: Set<String> = []
        if stored.isDescribed, self.availability() == .ready {
            current = Set((try? await access.songIds(id)) ?? [])
        }
        let songs = try await self.buildSongs(for: stored, avoiding: current, environment: environment)
        try await access.replaceSongs(id, songs.map(\.videoId))
        var updated = stored
        updated.thumbnailURL = songs.first?.thumbnailURL ?? stored.thumbnailURL
        self.replace(updated)
        environment.libraryRevision += 1
        SpikeLog.shared.log("mix", "regenerated \(Self.logName(stored)) (\(songs.count) songs)")
    }

    /// `mix` with the settings its playlist description holds now (another device may have changed
    /// them); unchanged when the description no longer has them. A failed read throws: nothing is
    /// written from settings that may be stale.
    private func storedMix(_ mix: ArtistMix, id: String, access: MixPlaylistAccess) async throws -> ArtistMix {
        let description = try await access.description(id)
        guard var stored = ArtistMixMarker.mix(
            from: description, playlistId: id, title: mix.name, thumbnailURL: mix.thumbnailURL
        ) else { return mix }
        // The description has no artist photos.
        stored.artists = stored.artists.map { artist in mix.artists.first { $0.id == artist.id } ?? artist }
        return stored
    }

    /// The edits made from `previous` applied to `stored`: a setting left alone keeps the account's value.
    static func merging(_ edited: ArtistMix, from previous: ArtistMix, over stored: ArtistMix) -> ArtistMix {
        var result = edited
        if edited.artists.map(\.id) == previous.artists.map(\.id) { result.artists = stored.artists }
        if edited.length == previous.length { result.length = stored.length }
        if edited.includesSimilarArtists == previous.includesSimilarArtists {
            result.includesSimilarArtists = stored.includesSimilarArtists
        }
        if edited.skipsRecentlyPlayed == previous.skipsRecentlyPlayed {
            result.skipsRecentlyPlayed = stored.skipsRecentlyPlayed
        }
        if edited.discoveryPercent == previous.discoveryPercent { result.discoveryPercent = stored.discoveryPercent }
        if edited.sentence == previous.sentence { result.sentence = stored.sentence }
        return result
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
        case busy

        var errorDescription: String? {
            switch self {
            case .noSongs: String(localized: "Couldn't find songs for this mix")
            case .needsAppleIntelligence: String(localized: "Regenerating this mix needs Apple Intelligence")
            case .busy: String(localized: "This mix is already being updated")
            }
        }
    }
}
