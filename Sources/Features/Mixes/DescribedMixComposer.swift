import Foundation

/// Runs Describe a Mix for one sentence: the plan, the playlist searches, the named artists' songs and the song pick; reports each step so the sheet can show it.
@MainActor
struct DescribedMixComposer {
    /// A step of a run, for the progress rows.
    enum Event: Equatable {
        case listeningRead
        case understood
        /// Searches that start now; their indexes continue those of earlier `searchesStarted` events.
        case searchesStarted([String])
        case searchFinished(Int)
        case choosingSongs
    }

    /// The songs picked and the plan they came from.
    struct Composition {
        let plan: DescribedMixPlan
        let songs: [Song]
    }

    /// The result of one lookup of a run.
    private enum Lookup: Sendable {
        case playlists(Int, Result<[DescribedMixSource], any Error>)
        case named(Int, Result<DescribedMixNamedArtist?, any Error>)
    }

    let planner: any DescribedMixPlanning
    let searcher: any DescribedMixSearching

    /// - Parameters:
    ///   - length: the stored length (Regenerate, Edit); nil takes the plan's (25, or 50 when the sentence asks for a long mix).
    ///   - avoiding: video ids picked last (Regenerate: the playlist's current songs).
    ///   - beforeChoosing: runs after the searches, before the pick (the sheet's minimum display time); throws to stop.
    func compose(
        sentence: String, length: ArtistMix.Length? = nil, avoiding: Set<String> = [],
        beforeChoosing: @MainActor () async throws -> Void = {},
        onEvent: @escaping @MainActor (Event) -> Void = { _ in }
    ) async throws -> Composition {
        let planner = self.planner
        let searcher = self.searcher
        guard DescribeMixLanguageGate.accepts(sentence, supportedLanguageCodes: planner.supportedLanguageCodes) else {
            throw DescribeMixNotice.unsupportedLanguage
        }
        // The two first steps run side by side: the history is read while the model thinks.
        let planStart = ContinuousClock.now
        async let planned = Self.timedPlan(planner, sentence: sentence)
        async let listening: Void = Self.readListening(searcher, onEvent: onEvent)
        let (plan, modelMilliseconds) = try await planned
        try Task.checkCancellation()
        onEvent(.understood)
        await listening
        try Task.checkCancellation()
        Self.logPlan(plan, milliseconds: (ContinuousClock.now - planStart).wholeMilliseconds, modelMilliseconds: modelMilliseconds)

        let slots = plan.searchSlots
        onEvent(.searchesStarted(plan.searches))
        var results = [Result<[DescribedMixSource], any Error>?](repeating: nil, count: slots.count)
        var resolved = [DescribedMixNamedArtist?](repeating: nil, count: plan.namedArtists.count)
        await withTaskGroup(of: Lookup.self) { group in
            for (index, slot) in slots.enumerated() {
                let code = plan.groups[slot.group].languageCode
                group.addTask {
                    .playlists(index, await Self.capture { try await searcher.playlistTracks(for: slot.query, languageCode: code) })
                }
            }
            for (index, name) in plan.namedArtists.enumerated() {
                group.addTask { .named(index, await Self.capture { try await searcher.artistSongs(named: name) }) }
            }
            for await lookup in group {
                switch lookup {
                case let .playlists(index, result):
                    results[index] = result
                    if case let .failure(error) = result, !(error is CancellationError) {
                        DiagnosticsLogger.mixes.error("[describe] query #\(index) failed: \(String(describing: type(of: error)), privacy: .public)")
                    }
                    onEvent(.searchFinished(index))
                case let .named(index, result):
                    resolved[index] = (try? result.get()) ?? nil
                }
            }
        }
        try Task.checkCancellation()

        // Partial failures continue with what returned; only a run where every search failed is a failure.
        let completed = results.compactMap { $0 }
        let failures = completed.compactMap { result -> (any Error)? in
            if case let .failure(error) = result { error } else { nil }
        }
        if let cancelled = failures.first(where: { $0 is CancellationError }) { throw cancelled }
        let named = resolved.compactMap { $0 }
        // Named artists that resolved still make a mix when every search failed.
        if let firstError = failures.first, failures.count == completed.count, named.isEmpty { throw firstError }

        var sources = [[DescribedMixSource]](repeating: [], count: plan.groups.count)
        for (index, slot) in slots.enumerated() {
            if case let .success(found)? = results[index] { sources[slot.group] += found }
        }
        let groups = zip(sources, plan.groups).map {
            DescribedMixSongPicker.candidates($0, languageCode: $1.languageCode)
        }
        Self.logGroups(plan, groups)

        var familiarity: [String: Double] = [:]
        func rate(_ artists: [MixArtist]) {
            for artist in artists where familiarity[artist.id] == nil {
                familiarity[artist.id] = searcher.familiarity(of: artist)
            }
        }
        rate(named.map(\.artist) + groups.joined().map(\.artist))

        // The model's queries that name no language only run when the languages found too few songs
        // the mix can still take (a heavy listener's candidates may be mostly played before).
        let count = (length ?? (plan.longMix ? .long : .short)).trackCount
        let usesFallback = DescribedMixSongPicker.pickableCount(groups, familiarity: familiarity, count: count) < count
            && !plan.fallbackSearches.isEmpty
        DiagnosticsLogger.mixes.info("[describe] fallback used: \(usesFallback)")
        var fallback: [DescribedMixCandidate] = []
        if usesFallback {
            fallback = try await self.runFallback(plan.fallbackSearches, firstIndex: slots.count, onEvent: onEvent)
            rate(fallback.map(\.artist))
        }

        onEvent(.choosingSongs)
        try await beforeChoosing()
        try Task.checkCancellation()

        var generator = SystemRandomNumberGenerator()
        let songs = DescribedMixSongPicker.pick(
            named: named, groups: groups, fallback: fallback, familiarity: familiarity,
            recent: plan.skipRecentlyPlayed ? searcher.recentVideoIds : [], avoiding: avoiding,
            count: count, using: &generator
        )
        guard !songs.isEmpty else { throw DescribeMixNotice.nothingFound }
        Self.logPicked(songs, named: named, groups: groups, fallback: fallback, familiarity: familiarity)
        return Composition(plan: plan, songs: songs)
    }

    /// Searches the language-less fallback queries; a failed one is ignored.
    private func runFallback(
        _ queries: [String], firstIndex: Int, onEvent: @MainActor (Event) -> Void
    ) async throws -> [DescribedMixCandidate] {
        let searcher = self.searcher
        onEvent(.searchesStarted(queries))
        var lists = [[DescribedMixSource]](repeating: [], count: queries.count)
        await withTaskGroup(of: (Int, Result<[DescribedMixSource], any Error>).self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask { (index, await Self.capture { try await searcher.playlistTracks(for: query, languageCode: nil) }) }
            }
            for await (index, result) in group {
                lists[index] = (try? result.get()) ?? []
                onEvent(.searchFinished(firstIndex + index))
            }
        }
        try Task.checkCancellation()
        return DescribedMixSongPicker.candidates(lists.flatMap { $0 }, languageCode: nil)
    }

    /// Reads the user's listening and reports it as soon as it is back.
    private static func readListening(
        _ searcher: any DescribedMixSearching, onEvent: @MainActor (Event) -> Void
    ) async {
        await searcher.loadListening()
        onEvent(.listeningRead)
    }

    /// Runs a lookup and keeps its failure as a value, so one failed search does not end the run.
    nonisolated static func capture<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// Times the model alone (the run's own clock also covers the history fetch).
    private static func timedPlan(_ planner: any DescribedMixPlanning, sentence: String) async throws -> (DescribedMixPlan, Int) {
        let start = ContinuousClock.now
        let plan = try await planner.plan(for: sentence)
        return (plan, (ContinuousClock.now - start).wholeMilliseconds)
    }

    // MARK: - Logs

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

    /// Logs the candidates found per language group: counts only.
    private static func logGroups(_ plan: DescribedMixPlan, _ candidates: [[DescribedMixCandidate]]) {
        for (group, found) in zip(plan.groups, candidates) {
            DiagnosticsLogger.mixes.info(
                "[describe] group \(group.languageCode ?? "none", privacy: .public): \(group.queries.count) queries, \(found.count) candidates"
            )
        }
    }

    /// Logs the pick: counts always, the songs only in debug builds.
    private static func logPicked(
        _ songs: [Song], named: [DescribedMixNamedArtist], groups: [[DescribedMixCandidate]],
        fallback: [DescribedMixCandidate], familiarity: [String: Double]
    ) {
        let namedIds = Set(named.flatMap { $0.songs.map(\.videoId) })
        let grouped = Set(groups.joined().map(\.song.videoId))
        let fallbackOnly = Set(fallback.map(\.song.videoId)).subtracting(grouped)
        let artistIds = Dictionary(
            (groups.joined() + fallback).map { ($0.song.videoId, $0.artist.id) }, uniquingKeysWith: { first, _ in first }
        )
        let fromNamed = songs.filter { namedIds.contains($0.videoId) }.count
        let played = songs.filter { (artistIds[$0.videoId].flatMap { familiarity[$0] } ?? 0) > 0 }.count
        let fromFallback = songs.filter { fallbackOnly.contains($0.videoId) }.count
        DiagnosticsLogger.mixes.info(
            "[describe] picked \(songs.count) songs (\(fromNamed) named, \(played) played before, \(fromFallback) fallback)"
        )
        #if DEBUG
            DiagnosticsLogger.mixes.info(
                "[describe] picked: \(songs.map { "\($0.artistsDisplay) - \($0.title)" }.joined(separator: " | "), privacy: .public)"
            )
        #endif
    }
}
