import Foundation
import Observation

/// The YouTube Music lookups behind Describe a Mix, behind a protocol so tests can fake them.
@MainActor
protocol DescribedMixSearching: Sendable {
    /// Loads what the user plays from YouTube Music (recent history) before ranking.
    func loadListening() async
    /// The artists credited on the YouTube Music playlists a query finds, real artist pages only; with a language code, only playlists whose titles are in that language count.
    func playlistCredits(for query: String, languageCode: String?) async throws -> [DescribedMixCredit]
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

    func playlistCredits(for query: String, languageCode: String?) async throws -> [DescribedMixCredit] {
        let client = self.environment.client
        return try await Self.playlistCredits(
            for: query, languageCode: languageCode,
            searchPlaylists: { query, scope in try await client.search(query: query, params: scope.params).playlists },
            loadTracks: { id in try await client.getPlaylist(id: id).detail.tracks }
        )
    }

    /// The query's artist credits from its playlists, with the two network calls injected so tests can fake them: both searches failing, or every page failing, throws; a cancellation always throws.
    static func playlistCredits(
        for query: String, languageCode: String?,
        searchPlaylists: @escaping @Sendable (String, PlaylistSearchScope) async throws -> [Playlist],
        loadTracks: @escaping @Sendable (String) async throws -> [Song]
    ) async throws -> [DescribedMixCredit] {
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

        // With a language, a playlist whose titles are mostly in another language does not count.
        let loaded = zip(unique, pages).compactMap { playlist, page -> (id: String, tracks: [Song])? in
            guard let tracks = try? page.get() else { return nil }
            if let languageCode, !DescribedMixLanguages.matches(tracks, languageCode: languageCode) { return nil }
            return (playlist.id, tracks)
        }
        let credits = DescribedMixRanker.credits(loaded)
        let elapsed = (ContinuousClock.now - started).wholeMilliseconds
        DiagnosticsLogger.mixes.info(
            "[describe] query: \(loaded.count)/\(unique.count) playlists kept, \(credits.count) artists in \(elapsed)ms"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] query \"\(query, privacy: .public)\": \(credits.map(\.artist.name).joined(separator: ", "), privacy: .public)"
            )
        #endif
        return credits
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
        case playlists(Int, Result<[DescribedMixCredit], any Error>)
        case named(Int, Result<MixArtist?, any Error>)
    }

    private static let readingRow = 0
    private static let understandingRow = 1
    /// The search rows come after the two first ones.
    private static let firstSearchRow = 2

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
            // The two first rows run side by side: the history is read while the model thinks.
            let planStart = ContinuousClock.now
            async let planned = Self.timedPlan(planner, sentence: sentence)
            async let listening: Void = self.readListening(searcher, runID: runID)
            let (plan, modelMilliseconds) = try await planned
            try self.checkCurrent(runID)
            self.rows[Self.understandingRow].isDone = true
            await listening
            try self.checkCurrent(runID)
            Self.logPlan(plan, milliseconds: (ContinuousClock.now - planStart).wholeMilliseconds, modelMilliseconds: modelMilliseconds)
            let searchStart = ContinuousClock.now
            let slots = plan.searchSlots
            for (offset, slot) in slots.enumerated() {
                self.rows.append(ProgressRow(id: Self.firstSearchRow + offset, kind: .searching(slot.query), isDone: false))
            }

            var results = [Result<[DescribedMixCredit], any Error>?](repeating: nil, count: slots.count)
            var named = [MixArtist?](repeating: nil, count: plan.namedArtists.count)
            await withTaskGroup(of: Lookup.self) { group in
                for (index, slot) in slots.enumerated() {
                    let code = plan.groups[slot.group].languageCode
                    group.addTask {
                        .playlists(index, await Self.capture { try await searcher.playlistCredits(for: slot.query, languageCode: code) })
                    }
                }
                for (index, name) in plan.namedArtists.enumerated() {
                    group.addTask { .named(index, await Self.capture { try await searcher.artist(named: name) }) }
                }
                for await lookup in group {
                    switch lookup {
                    case let .playlists(index, result):
                        results[index] = result
                        if case let .failure(error) = result, !(error is CancellationError) {
                            DiagnosticsLogger.mixes.error("[describe] query #\(index) failed: \(String(describing: type(of: error)), privacy: .public)")
                        }
                        if runID == self.runID { self.rows[Self.firstSearchRow + index].isDone = true }
                    case let .named(index, result):
                        named[index] = (try? result.get()) ?? nil
                    }
                }
            }
            try self.checkCurrent(runID)

            // Partial failures continue with what returned; only a run where every search failed is a failure.
            let completed = results.compactMap { $0 }
            let failures = completed.compactMap { result -> (any Error)? in
                if case let .failure(error) = result { error } else { nil }
            }
            let namedArtists = named.compactMap { $0 }
            // Named artists that resolved still make a mix when every search failed.
            if let firstError = failures.first, failures.count == completed.count, namedArtists.isEmpty { throw firstError }
            var perGroup = [[[DescribedMixCredit]]](repeating: [], count: plan.groups.count)
            for (index, slot) in slots.enumerated() {
                if case let .success(credits)? = results[index] { perGroup[slot.group].append(credits) }
            }
            let groupCredits = perGroup.map(DescribedMixRanker.merged)
            Self.logGroups(plan, groupCredits)

            // The model's queries that name no language only run when the languages found too few artists
            // that the mix can still take (a heavy listener's candidates may be mostly played before).
            let groupArtists = groupCredits.map { $0.map(\.artist) }
            var familiarity: [String: Double] = [:]
            for artist in namedArtists + groupArtists.joined() where familiarity[artist.id] == nil {
                familiarity[artist.id] = searcher.familiarity(of: artist)
            }
            let namedIds = Set(namedArtists.map(\.id))
            var seenIds = namedIds
            let candidates = groupArtists.joined().filter { seenIds.insert($0.id).inserted }
            let needed = DescribedMixRanker.artistLimit - namedArtists.count
            let usesFallback = DescribedMixRanker.pickableCount(candidates, familiarity: familiarity) < needed
                && !plan.fallbackSearches.isEmpty
            DiagnosticsLogger.mixes.info("[describe] fallback used: \(usesFallback)")
            var fallbackCredits: [DescribedMixCredit] = []
            if usesFallback {
                fallbackCredits = try await self.runFallback(plan.fallbackSearches, runID: runID, searcher: searcher)
            }
            // The search rows stay on screen for a minimum time; a stopped or replaced run drops out here.
            let remaining = self.minimumSearchDisplay - (ContinuousClock.now - searchStart)
            if remaining > .zero {
                try await self.sleep(remaining)
                try self.checkCurrent(runID)
            }

            let fallbackArtists = fallbackCredits.map(\.artist)
            for artist in fallbackArtists where familiarity[artist.id] == nil {
                familiarity[artist.id] = searcher.familiarity(of: artist)
            }
            let artists = DescribedMixRanker.pick(
                named: namedArtists, groups: groupArtists, fallback: fallbackArtists, familiarity: familiarity
            )
            guard !artists.isEmpty else { throw DescribeMixNotice.nothingFound }
            Self.logPicked(artists, named: namedArtists.count, played: artists.filter { (familiarity[$0.id] ?? 0) > 0 }.count)
            self.generated = GeneratedMix(mix: plan.mix(with: artists), sentence: sentence)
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

    /// Reads the user's listening and ticks its row as soon as it is back.
    private func readListening(_ searcher: any DescribedMixSearching, runID: UUID) async {
        await searcher.loadListening()
        if runID == self.runID, !Task.isCancelled, self.rows.first?.kind == .readingListening {
            self.rows[Self.readingRow].isDone = true
        }
    }

    /// Searches the language-less fallback queries and merges what they find; their rows join the progress list.
    private func runFallback(
        _ queries: [String], runID: UUID, searcher: any DescribedMixSearching
    ) async throws -> [DescribedMixCredit] {
        let firstRow = self.rows.count
        for (offset, query) in queries.enumerated() {
            self.rows.append(ProgressRow(id: firstRow + offset, kind: .searching(query), isDone: false))
        }
        var lists = [[DescribedMixCredit]](repeating: [], count: queries.count)
        await withTaskGroup(of: (Int, Result<[DescribedMixCredit], any Error>).self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask { (index, await Self.capture { try await searcher.playlistCredits(for: query, languageCode: nil) }) }
            }
            for await (index, result) in group {
                lists[index] = (try? result.get()) ?? []
                if runID == self.runID { self.rows[firstRow + index].isDone = true }
            }
        }
        try self.checkCurrent(runID)
        return DescribedMixRanker.merged(lists)
    }

    /// Times the model alone (the run's own clock also covers the history fetch).
    private static func timedPlan(_ planner: any DescribedMixPlanning, sentence: String) async throws -> (DescribedMixPlan, Int) {
        let start = ContinuousClock.now
        let plan = try await planner.plan(for: sentence)
        return (plan, (ContinuousClock.now - start).wholeMilliseconds)
    }

    /// Logs the candidates found per language group: counts only.
    private static func logGroups(_ plan: DescribedMixPlan, _ credits: [[DescribedMixCredit]]) {
        for (group, found) in zip(plan.groups, credits) {
            DiagnosticsLogger.mixes.info(
                "[describe] group \(group.languageCode ?? "none", privacy: .public): \(group.queries.count) queries, \(found.count) candidates"
            )
        }
    }

    /// Logs what the model planned: counts always, the queries only in debug builds. Never the sentence.
    private static func logPlan(_ plan: DescribedMixPlan, milliseconds: Int, modelMilliseconds: Int) {
        DiagnosticsLogger.mixes.info(
            "[describe] model in \(modelMilliseconds)ms"
        )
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
