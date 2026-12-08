import Foundation
import Observation

/// The YouTube Music lookups behind Describe a Mix, behind a protocol so tests can fake them.
@MainActor
protocol DescribedMixSearching: Sendable {
    /// Loads what the user plays from YouTube Music (recent history) before ranking.
    func loadListening() async
    /// Artists of the YouTube Music playlists a query finds, most credited first, real artist pages only.
    func playlistArtists(for query: String) async throws -> [MixArtist]
    /// The artist whose name matches `name` exactly (normalized), or nil: made-up names resolve to nothing.
    func artist(named name: String) async throws -> MixArtist?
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

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func loadListening() async {
        guard self.environment.auth.state == .signedIn else { return }
        let history = await ArtistMixBuilder(client: self.environment.client).recentHistorySongs()
        self.historyCounts = Dictionary(
            ArtistMixBuilder.historyArtistCounts(history).map { ($0.artist.id, $0.count) },
            uniquingKeysWith: +
        )
    }

    func playlistArtists(for query: String) async throws -> [MixArtist] {
        let client = self.environment.client
        return try await Self.playlistArtists(
            for: query,
            searchPlaylists: { query, scope in try await client.search(query: query, params: scope.params).playlists },
            loadTracks: { id in try await client.getPlaylist(id: id).detail.tracks }
        )
    }

    /// The query's artists from its playlists, with the two network calls injected so tests can fake them: both searches failing, or every page failing, throws; a cancellation always throws.
    static func playlistArtists(
        for query: String,
        searchPlaylists: @escaping @Sendable (String, PlaylistSearchScope) async throws -> [Playlist],
        loadTracks: @escaping @Sendable (String) async throws -> [Song]
    ) async throws -> [MixArtist] {
        let started = ContinuousClock.now
        async let featuredSearch = DescribeMixModel.capture { try await searchPlaylists(query, .featured) }
        async let communitySearch = DescribeMixModel.capture { try await searchPlaylists(query, .community) }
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
                group.addTask { (index, await DescribeMixModel.capture { try await loadTracks(playlist.id) }) }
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

        let artists = DescribedMixRanker.playlistArtists(pages.map { (try? $0.get()) ?? [] })
        let elapsed = (ContinuousClock.now - started).wholeMilliseconds
        DiagnosticsLogger.mixes.info(
            "[describe] query: \(unique.count) playlists, \(artists.count) artists in \(elapsed)ms"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] query \"\(query, privacy: .public)\": \(artists.map(\.name).joined(separator: ", "), privacy: .public)"
            )
        #endif
        return artists
    }

    func artist(named name: String) async throws -> MixArtist? {
        let wanted = ArtistListening.normalized(name)
        let response = try await self.environment.client.search(query: name, filter: .artists)
        // Only the top result counts: a lower one with the same name is a different, lesser artist.
        guard let first = response.artists.first, first.hasNavigableId, first.profileKind == .artist,
              ArtistListening.normalized(first.name) == wanted
        else { return nil }
        return MixArtist(first)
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

/// State and run of the Describe a Mix sheet: the sentence, the progress rows, and the generated mix handed to the editor.
@MainActor
@Observable
final class DescribeMixModel {
    static let maxLength = 200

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
            case searching(String)
        }

        let id: Int
        let kind: Kind
        var isDone: Bool
    }

    /// A generated, unsaved mix and the sentence it came from.
    struct GeneratedMix: Identifiable, Hashable {
        let id = UUID()
        let mix: ArtistMix
        let sentence: String
    }

    /// The result of one lookup of a run.
    private enum Lookup: Sendable {
        case playlists(Int, Result<[MixArtist], any Error>)
        case named(Int, Result<MixArtist?, any Error>)
    }

    var sentence = ""
    private(set) var step: Step = .describe(nil)
    private(set) var rows: [ProgressRow] = []
    /// Settable because the iOS navigation destination clears it on Back.
    var generated: GeneratedMix?

    private let planner: any DescribedMixPlanning
    private var runID = UUID()
    private var task: Task<Void, Never>?
    /// How long the search rows stay on screen at least, so a fast or cached run still shows them.
    private let minimumSearchDisplay: Duration

    init(planner: any DescribedMixPlanning, minimumSearchDisplay: Duration = .milliseconds(1200)) {
        self.planner = planner
        self.minimumSearchDisplay = minimumSearchDisplay
    }

    var canSubmit: Bool {
        !self.sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && self.step != .working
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
        self.rows = [ProgressRow(id: 0, kind: .readingListening, isDone: false)]
        self.generated = nil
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
            guard DescribeMixLanguageGate.accepts(sentence, supportedLanguageCodes: planner.supportedLanguageCodes) else {
                throw DescribeMixNotice.unsupportedLanguage
            }
            // The first row covers the model's thinking time too.
            let planStart = ContinuousClock.now
            async let planned = planner.plan(for: sentence)
            async let listening: Void = searcher.loadListening()
            let plan = try await planned
            await listening
            try self.checkCurrent(runID)
            self.rows[0].isDone = true
            Self.logPlan(plan, milliseconds: (ContinuousClock.now - planStart).wholeMilliseconds)
            let searchStart = ContinuousClock.now
            for (offset, query) in plan.searches.enumerated() {
                self.rows.append(ProgressRow(id: offset + 1, kind: .searching(query), isDone: false))
            }

            var perQuery = [Result<[MixArtist], any Error>?](repeating: nil, count: plan.searches.count)
            var named = [MixArtist?](repeating: nil, count: plan.namedArtists.count)
            await withTaskGroup(of: Lookup.self) { group in
                for (index, query) in plan.searches.enumerated() {
                    group.addTask { .playlists(index, await Self.capture { try await searcher.playlistArtists(for: query) }) }
                }
                for (index, name) in plan.namedArtists.enumerated() {
                    group.addTask { .named(index, await Self.capture { try await searcher.artist(named: name) }) }
                }
                for await lookup in group {
                    switch lookup {
                    case let .playlists(index, result):
                        perQuery[index] = result
                        if case let .failure(error) = result, !(error is CancellationError) {
                            DiagnosticsLogger.mixes.error("[describe] query #\(index) failed: \(String(describing: type(of: error)), privacy: .public)")
                        }
                        if runID == self.runID { self.rows[index + 1].isDone = true }
                    case let .named(index, result):
                        named[index] = (try? result.get()) ?? nil
                    }
                }
            }
            try self.checkCurrent(runID)
            // The search rows stay on screen for a minimum time; a stopped or replaced run drops out here.
            let remaining = self.minimumSearchDisplay - (ContinuousClock.now - searchStart)
            if remaining > .zero {
                try await Task.sleep(for: remaining)
                try self.checkCurrent(runID)
            }

            // Partial failures continue with what returned; only a run where every search failed is a failure.
            let songResults = perQuery.compactMap { $0 }
            let failures = songResults.compactMap { result -> (any Error)? in
                if case let .failure(error) = result { error } else { nil }
            }
            let lists = songResults.map { (try? $0.get()) ?? [] }
            let namedArtists = named.compactMap { $0 }
            // Named artists that resolved still make a mix when every song search failed.
            if let firstError = failures.first, failures.count == songResults.count, namedArtists.isEmpty { throw firstError }
            var familiarity: [String: Double] = [:]
            for artist in namedArtists + lists.flatMap({ $0 }) where familiarity[artist.id] == nil {
                familiarity[artist.id] = searcher.familiarity(of: artist)
            }
            let artists = DescribedMixRanker.pick(named: namedArtists, perQuery: lists, familiarity: familiarity)
            guard !artists.isEmpty else { throw DescribeMixNotice.nothingFound }
            Self.logPicked(artists, named: namedArtists.count, played: artists.filter { (familiarity[$0.id] ?? 0) > 0 }.count)
            self.generated = GeneratedMix(mix: plan.mix(with: artists), sentence: sentence)
            self.step = .describe(nil)
            self.rows = []
        } catch {
            // A run that was replaced or stopped writes nothing.
            guard runID == self.runID else { return }
            if Task.isCancelled || error is CancellationError {
                self.step = .describe(nil)
            } else if let notice = error as? DescribeMixNotice {
                self.step = .describe(notice)
            } else {
                self.step = .failed(error.localizedDescription)
            }
            self.rows = []
        }
    }

    /// Logs what the model planned: counts always, the queries only in debug builds. Never the sentence.
    private static func logPlan(_ plan: DescribedMixPlan, milliseconds: Int) {
        DiagnosticsLogger.mixes.info(
            "[describe] plan in \(milliseconds)ms: \(plan.searches.count) queries, \(plan.namedArtists.count) named"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] queries: \(plan.searches.joined(separator: " | "), privacy: .public)"
            )
        #endif
    }

    /// Logs the picked artists: counts always, the names only in debug builds.
    private static func logPicked(_ artists: [MixArtist], named: Int, played: Int) {
        DiagnosticsLogger.mixes.info(
            "[describe] picked \(artists.count) artists (\(named) named, \(played) played before)"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] picked: \(artists.map(\.name).joined(separator: ", "), privacy: .public)"
            )
        #endif
    }

    /// Runs a lookup and keeps its failure as a value, so one failed search does not end the run.
    nonisolated static func capture<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// Throws when the run was replaced or cancelled, so its results are dropped.
    private func checkCurrent(_ runID: UUID) throws {
        try Task.checkCancellation()
        if runID != self.runID { throw CancellationError() }
    }
}
