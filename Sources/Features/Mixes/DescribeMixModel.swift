import Foundation
import Observation

/// The YouTube Music lookups behind Describe a Mix, behind a protocol so tests can fake them.
@MainActor
protocol DescribedMixSearching: Sendable {
    /// Loads what the user plays from YouTube Music (recent history) before picking.
    func loadListening() async
    /// Video ids on the first page of the history, read by `loadListening` (empty signed out).
    var recentVideoIds: Set<String> { get }
    /// The first page of the featured and community playlists a query finds; with a language code, only playlists whose titles are mostly in that language.
    func playlistTracks(for query: String, languageCode: String?) async throws -> [DescribedMixSource]
    /// The artist whose name matches `name` exactly (normalized) and their most popular songs, or nil: made-up names resolve to nothing.
    func artistSongs(named name: String) async throws -> DescribedMixNamedArtist?
    /// How much the user plays an artist (0 = never): on-device play log plus YouTube Music history.
    func familiarity(of artist: MixArtist) -> Double
}

/// The live lookups: `YTMusicClient` searches, the on-device play log and the YouTube Music history.
@MainActor
final class LiveDescribedMixSearch: DescribedMixSearching {
    /// Featured (YouTube Music's own) playlists whose tracks are read per query.
    static let featuredPerQuery = 2
    /// Community playlists whose tracks are read per query.
    static let communityPerQuery = 2
    private let environment: AppEnvironment
    private var historyCounts: [String: Int] = [:]
    private(set) var recentVideoIds: Set<String> = []

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func loadListening() async {
        guard self.environment.auth.state == .signedIn else { return }
        let history = await ArtistMixBuilder(client: self.environment.client).recentHistorySongs()
        self.recentVideoIds = Set(history.map(\.videoId))
        self.historyCounts = Dictionary(
            ArtistMixBuilder.historyArtistCounts(history).map { ($0.artist.id, $0.count) },
            uniquingKeysWith: +
        )
    }

    func playlistTracks(for query: String, languageCode: String?) async throws -> [DescribedMixSource] {
        let client = self.environment.client
        return try await Self.playlistTracks(
            for: query, languageCode: languageCode,
            searchPlaylists: { query, scope in try await client.search(query: query, params: scope.params).playlists },
            loadTracks: { id in try await client.getPlaylist(id: id).detail.tracks }
        )
    }

    /// The query's playlists and their tracks, with the two network calls injected so tests can fake them: both searches failing, or every page failing, throws; a cancellation always throws.
    static func playlistTracks(
        for query: String, languageCode: String?,
        searchPlaylists: @escaping @Sendable (String, PlaylistSearchScope) async throws -> [Playlist],
        loadTracks: @escaping @Sendable (String) async throws -> [Song]
    ) async throws -> [DescribedMixSource] {
        let started = ContinuousClock.now
        async let featuredSearch = DescribedMixComposer.capture { try await searchPlaylists(query, .featured) }
        async let communitySearch = DescribedMixComposer.capture { try await searchPlaylists(query, .community) }
        let (featured, community) = await (featuredSearch, communitySearch)
        for case let .failure(error) in [featured, community] where error is CancellationError { throw error }
        if case let .failure(error) = featured, case .failure = community { throw error }

        var seen = Set<String>()
        let playlists = Array((try? featured.get())?.prefix(Self.featuredPerQuery) ?? [])
            + Array((try? community.get())?.prefix(Self.communityPerQuery) ?? [])
        let unique = playlists.filter { seen.insert($0.id).inserted }

        // First page of each playlist, in playlist order; a failed page is skipped, a cancellation is not.
        var pages = [Result<[Song], any Error>](repeating: .success([]), count: unique.count)
        await withTaskGroup(of: (Int, Result<[Song], any Error>).self) { group in
            for (index, playlist) in unique.enumerated() {
                group.addTask { (index, await DescribedMixComposer.capture { try await loadTracks(playlist.id) }) }
            }
            for await (index, result) in group { pages[index] = result }
        }
        let failures = pages.compactMap { result -> (any Error)? in
            if case let .failure(error) = result { error } else { nil }
        }
        if let cancelled = failures.first(where: { $0 is CancellationError }) { throw cancelled }
        if !failures.isEmpty {
            let types = Set(failures.map { String(describing: type(of: $0)) }).sorted().joined(separator: ", ")
            DiagnosticsLogger.mixes.error(
                "[describe] \(failures.count) of \(unique.count) playlist pages failed: \(types, privacy: .public)"
            )
        }
        // Every page failing is a failure (connection lost), not an empty result.
        if let first = failures.first, failures.count == unique.count { throw first }

        // With a language, a playlist whose titles are mostly in another language does not count.
        let loaded = zip(unique, pages).compactMap { playlist, page -> DescribedMixSource? in
            guard let tracks = try? page.get() else { return nil }
            if let languageCode, !DescribedMixLanguages.matches(tracks, languageCode: languageCode) { return nil }
            return DescribedMixSource(playlistId: playlist.id, title: playlist.title, query: query, tracks: tracks)
        }
        let trackCount = loaded.reduce(0) { $0 + $1.tracks.count }
        let elapsed = (ContinuousClock.now - started).wholeMilliseconds
        DiagnosticsLogger.mixes.info(
            "[describe] query: \(loaded.count)/\(unique.count) playlists kept, \(trackCount) tracks in \(elapsed)ms"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] query \"\(query, privacy: .public)\": \(loaded.map(\.title).joined(separator: ", "), privacy: .public)"
            )
        #endif
        return loaded
    }

    func artistSongs(named name: String) async throws -> DescribedMixNamedArtist? {
        let wanted = ArtistListening.normalized(name)
        let response = try await self.environment.client.search(query: name, filter: .artists)
        // Only the top result counts: a lower one with the same name is a different, lesser artist.
        guard let first = response.artists.first, first.hasNavigableId, first.profileKind == .artist,
              ArtistListening.normalized(first.name) == wanted
        else { return nil }
        let artist = MixArtist(first)
        let songs = await ArtistMixBuilder(client: self.environment.client).songs(ofArtist: artist.id).songs
        return DescribedMixNamedArtist(artist: artist, songs: Array(songs.prefix(ArtistMixBuilder.poolSize)))
    }

    func familiarity(of artist: MixArtist) -> Double {
        // Minutes in the play log, plus two per appearance in the recent history.
        let seconds = self.environment.listening.artistListening(ids: [artist.id], name: artist.name)?.seconds ?? 0
        return seconds / 60 + Double(self.historyCounts[artist.id] ?? 0) * 2
    }
}

extension Duration {
    /// The duration in whole milliseconds, for timing logs.
    var wholeMilliseconds: Int {
        Int(self.components.seconds * 1000 + self.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// State and run of the Describe a Mix sheet: the sentence, the progress rows, and the composed draft handed to the result screen.
@MainActor
@Observable
final class DescribeMixModel {
    nonisolated static let maxLength = 200

    /// Where the sheet is: writing (with an optional notice under the field), working, or failed.
    enum Step: Equatable {
        case describe(DescribeMixNotice?)
        case working
        case failed(String)
    }

    /// One line of the working step.
    struct ProgressRow: Identifiable, Equatable {
        /// What the row stands for.
        enum Kind: Equatable {
            case readingListening
            case understandingRequest
            case searching(String)
            case choosingSongs
        }

        let id: Int
        let kind: Kind
        var isDone: Bool
    }

    private static let readingRow = 0
    private static let understandingRow = 1
    /// The search rows come after the two first ones.
    private static let firstSearchRow = 2

    var sentence = ""
    private(set) var step: Step = .describe(nil)
    private(set) var rows: [ProgressRow] = []
    /// Settable because the iOS navigation destination clears it on Back.
    var draft: DescribedMixDraft?

    private let planner: any DescribedMixPlanning
    private var runID = UUID()
    private var task: Task<Void, Never>?
    /// When the current run's searches started, for the minimum display time.
    @ObservationIgnored private var searchStart = ContinuousClock.now
    /// How long the search rows stay on screen at least, so a fast or cached run still shows them.
    private let minimumSearchDisplay: Duration
    /// Waits out the rest of that time; tests replace it to hold a run there without a clock.
    private let sleep: @Sendable (Duration) async throws -> Void

    init(
        planner: any DescribedMixPlanning, minimumSearchDisplay: Duration = .milliseconds(1200),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.planner = planner
        self.minimumSearchDisplay = minimumSearchDisplay
        self.sleep = sleep
    }

    var canSubmit: Bool {
        !self.sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && self.step != .working
    }

    /// Loads the model ahead of a run, while the user is still typing.
    func prewarm() {
        self.planner.prewarm()
    }

    /// Applies a field edit: a typed Return is removed and submits; longer text is cut to `maxLength`. Returns true when Return was typed.
    static func sanitized(_ text: String) -> (text: String, submitted: Bool) {
        let submitted = text.contains("\n")
        let single = text.replacingOccurrences(of: "\n", with: "")
        return (String(single.prefix(Self.maxLength)), submitted)
    }

    /// Starts a run (also Try Again) and cancels the previous one; returns the run's task so tests can await it.
    @discardableResult
    func start(searcher: any DescribedMixSearching) -> Task<Void, Never> {
        self.task?.cancel()
        let trimmed = self.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let runID = UUID()
        self.runID = runID
        self.step = .working
        self.rows = [
            ProgressRow(id: 0, kind: .readingListening, isDone: false),
            ProgressRow(id: 1, kind: .understandingRequest, isDone: false),
        ]
        self.draft = nil
        let task = Task { await self.run(runID: runID, sentence: trimmed, searcher: searcher) }
        self.task = task
        return task
    }

    /// Cancels the run and returns to the field with the sentence kept.
    func stop() {
        self.task?.cancel()
        self.task = nil
        self.runID = UUID()
        self.rows = []
        if self.step == .working { self.step = .describe(nil) }
    }

    // MARK: - Run

    private func run(runID: UUID, sentence: String, searcher: any DescribedMixSearching) async {
        let planner = self.planner
        do {
            let composition = try await DescribedMixComposer(planner: planner, searcher: searcher).compose(
                sentence: sentence,
                beforeChoosing: {
                    // The search rows stay on screen for a minimum time; a stopped or replaced run drops out here.
                    let remaining = self.minimumSearchDisplay - (ContinuousClock.now - self.searchStart)
                    if remaining > .zero { try await self.sleep(remaining) }
                    try self.checkCurrent(runID)
                },
                onEvent: { self.apply($0, runID: runID) }
            )
            try self.checkCurrent(runID)
            let plan = composition.plan
            self.draft = DescribedMixDraft(
                sentence: sentence, name: plan.name, length: plan.longMix ? .long : .short, songs: composition.songs
            )
            self.step = .describe(nil)
            self.rows = []
            // Warm the model again so Try Again starts fast.
            planner.prewarm()
        } catch {
            // A run that was replaced or stopped writes nothing.
            guard runID == self.runID else { return }
            if Task.isCancelled || error is CancellationError {
                self.step = .describe(nil)
            } else if let notice = error as? DescribeMixNotice {
                self.step = .describe(notice)
                planner.prewarm()
            } else {
                self.step = .failed(error.localizedDescription)
            }
            self.rows = []
        }
    }

    /// Turns a step of the run into progress rows; a replaced or stopped run changes nothing.
    private func apply(_ event: DescribedMixComposer.Event, runID: UUID) {
        guard runID == self.runID else { return }
        switch event {
        case .listeningRead:
            if !Task.isCancelled, self.rows.first?.kind == .readingListening { self.rows[Self.readingRow].isDone = true }
        case .understood:
            self.rows[Self.understandingRow].isDone = true
        case let .searchesStarted(queries):
            if self.rows.count == Self.firstSearchRow { self.searchStart = .now }
            for query in queries {
                self.rows.append(ProgressRow(id: self.rows.count, kind: .searching(query), isDone: false))
            }
        case let .searchFinished(index):
            self.rows[Self.firstSearchRow + index].isDone = true
        case .choosingSongs:
            self.rows.append(ProgressRow(id: self.rows.count, kind: .choosingSongs, isDone: false))
        }
    }

    /// Throws when the run was replaced or cancelled, so its results are dropped.
    private func checkCurrent(_ runID: UUID) throws {
        try Task.checkCancellation()
        if runID != self.runID { throw CancellationError() }
    }
}
