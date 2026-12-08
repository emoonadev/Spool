import Foundation
import FoundationModels
import Testing

@testable import KasetiOS

// MARK: - Fakes

@MainActor
private final class FakePlanner: DescribedMixPlanning {
    var result: Result<DescribedMixPlan, any Error>
    var delay: Duration?
    private(set) var calls = 0
    var supportedLanguageCodes: Set<String> { ["en", "fr"] }

    init(_ result: Result<DescribedMixPlan, any Error>, delay: Duration? = nil) {
        self.result = result
        self.delay = delay
    }

    func plan(for sentence: String) async throws -> DescribedMixPlan {
        self.calls += 1
        if let delay { try await Task.sleep(for: delay) }
        return try self.result.get()
    }
}

@MainActor
private final class FakeSearcher: DescribedMixSearching {
    var playlists: [String: Result<[MixArtist], any Error>] = [:]
    var named: [String: MixArtist] = [:]
    var played: [String: Double] = [:]
    weak var model: DescribeMixModel?
    private(set) var rowsWhenRanking: [DescribeMixModel.ProgressRow] = []

    func loadListening() async {}

    func playlistArtists(for query: String) async throws -> [MixArtist] {
        try (self.playlists[query] ?? .success([])).get()
    }

    func artist(named name: String) async throws -> MixArtist? { self.named[name] }

    func familiarity(of artist: MixArtist) -> Double {
        if let model { self.rowsWhenRanking = model.rows }
        return self.played[artist.id] ?? 0
    }
}

private struct SearchFailure: Error {}

// MARK: - Tests

@MainActor
struct DescribeMixTests {
    private static let english = "Calm music for night driving, with French songs"

    private static func artist(_ id: String) -> MixArtist {
        MixArtist(id: id, name: id.uppercased(), thumbnailURL: nil)
    }

    private static func plan(
        sentence: String = english, searches: [String] = ["calm driving", "french night"], named: [String] = [],
        languages: [String] = [], mood: String = "none", name: String = "Night Drive",
        shortMix: Bool = false, similar: Bool = false, skip: Bool = true
    ) -> DescribedMixPlan {
        DescribedMixPlan(
            sentence: sentence, searches: searches, songLanguages: languages, mood: mood, namedArtists: named,
            name: name, shortMix: shortMix, similarArtists: similar, skipRecentlyPlayed: skip
        )
    }

    // MARK: Plan

    @Test func planCleansSearchesAndNames() {
        let plan = Self.plan(
            searches: ["Chill French", "chill french ", "", "  ", "jazz", "rock", "folk", "soul", "funk"],
            name: "  " + String(repeating: "x", count: 60) + "  "
        )
        #expect(plan.searches == ["Chill French", "jazz", "rock", "folk"])
        #expect(plan.name.count == DescribedMixPlan.maxNameLength)

        let many = Self.plan(sentence: "a b c d e f g", named: ["a", "b", "c", "d", "e", "f", "g"])
        #expect(many.namedArtists.count == DescribedMixPlan.maxNamedArtists)
    }

    @Test func planKeepsOnlyArtistsTheSentenceNames() {
        let plan = Self.plan(sentence: "like Stromae, calm", named: ["stromae", "Coldplay"])
        #expect(plan.namedArtists == ["stromae"])
    }

    @Test func planMapsOptionsToMix() {
        let artists = [Self.artist("UCa")]
        let tuned = Self.plan(shortMix: true, similar: true, skip: false).mix(with: artists)
        #expect(tuned.discoveryPercent == 0)
        #expect(tuned.length == .short)
        #expect(tuned.includesSimilarArtists)
        #expect(!tuned.skipsRecentlyPlayed)

        let plain = Self.plan().mix(with: artists)
        #expect(plain.discoveryPercent == 0)
        #expect(plain.length == .long)
        #expect(plain.skipsRecentlyPlayed)
        #expect(!plain.includesSimilarArtists)
        #expect(plain.playlistId == nil)
        #expect(plain.name == "Night Drive")
        #expect(plain.artists == artists)
    }

    @Test func planPutsLanguageQueriesFirst() {
        let plan = Self.plan(
            sentence: "Calm music for night driving, Hebrew and French",
            searches: ["night driving", "calm music"], languages: ["Hebrew", "French"], mood: "calm"
        )
        #expect(plan.searches == ["Hebrew calm", "French calm", "night driving", "calm music"])
    }

    @Test func planUsesMusicWithoutAMood() {
        let plan = Self.plan(sentence: "Songs in Spanish", searches: ["fiesta"], languages: ["Spanish"], mood: "none")
        #expect(plan.searches.first == "Spanish music")
    }

    @Test func planDedupesQueriesByWords() {
        let plan = Self.plan(searches: ["90s rock playlist", "90s rock mix", "grunge"])
        #expect(plan.searches == ["90s rock playlist", "grunge"])
        let reordered = Self.plan(searches: ["sad songs for a rainy day", "rainy day sad songs"])
        #expect(reordered.searches == ["sad songs for a rainy day"])
    }

    @Test func planCapsQueriesAtFour() {
        let plan = Self.plan(
            sentence: "Calm music in Hebrew, French and Spanish",
            searches: ["night driving", "jazz", "folk"], languages: ["Hebrew", "French", "Spanish"], mood: "calm"
        )
        #expect(plan.searches.count == 4)
        #expect(plan.searches.prefix(3) == ["Hebrew calm", "French calm", "Spanish calm"])
    }

    @Test func planDropsNamedArtistsThatAreLanguagesOrMoods() {
        let plan = Self.plan(
            sentence: "calm Hebrew songs like Idan Raichel", named: ["Hebrew", "calm", "Idan Raichel", "none"],
            languages: ["Hebrew"], mood: "calm"
        )
        #expect(plan.namedArtists == ["Idan Raichel"])
        let long = Self.plan(sentence: "songs for a very long night drive", named: ["songs for a very long night drive"])
        #expect(long.namedArtists.isEmpty)
    }

    @Test func languagesResolveNamesAndCodes() {
        let resolved = DescribedMixLanguages.resolve(
            ["fr", "Hebrew", "English", "none", "90s"], sentence: "Calm music, Hebrew and French"
        )
        #expect(resolved == ["French", "Hebrew"])
    }

    @Test func languagesDropTheSentenceLanguageUnlessNamed() {
        let dropped = DescribedMixLanguages.resolve(
            ["French", "Portuguese"], sentence: "musique douce pour le dîner, jazz et bossa nova"
        )
        #expect(dropped == ["Portuguese"])
        let kept = DescribedMixLanguages.resolve(["French"], sentence: "des chansons françaises pour un dimanche matin")
        #expect(kept == ["French"])
    }

    @Test func languagesKeepEnglishWhenTheSentenceNamesIt() {
        let named = DescribedMixLanguages.resolve(["Hebrew", "English"], sentence: "calm Hebrew and English songs")
        #expect(named == ["Hebrew", "English"])
        let own = DescribedMixLanguages.resolve(["Hebrew", "English"], sentence: "calm music for night driving in Hebrew")
        #expect(own == ["Hebrew"])
    }

    // MARK: Playlist artists

    private nonisolated static func song(_ id: String, _ artists: [Artist], type: MusicVideoType? = nil) -> Song {
        Song(id: id, title: id, artists: artists, videoId: id, musicVideoType: type)
    }

    private nonisolated static func real(_ id: String) -> Artist {
        Artist(id: "UC" + id, name: id, profileKind: .artist)
    }

    @Test func playlistArtistsCapEachPlaylistAndRankByCoverage() {
        let x = Self.real("X"), y = Self.real("Y"), z = Self.real("Z")
        let first = (1 ... 5).map { Self.song("x\($0)", [x]) } + [Self.song("y1", [y])]
        let second = [Self.song("y2", [y]), Self.song("y3", [y]), Self.song("z1", [z])]
        let picked = DescribedMixRanker.playlistArtists([first, second])
        #expect(picked.map(\.name) == ["X", "Y", "Z"])
    }

    @Test func playlistArtistsSkipUploadsAndChannels() {
        let channel = Artist(id: "UCchannel", name: "Channel", profileKind: .profile)
        let unresolved = Artist(id: "generated-1", name: "Nobody", profileKind: .artist)
        let tracks = [
            Self.song("a", [Self.real("Upload")], type: .ugc),
            Self.song("b", [Self.real("Podcast")], type: .podcastEpisode),
            Self.song("c", [channel, unresolved]),
            Self.song("d", [Self.real("Plain")], type: nil),
            Self.song("e", [Self.real("Audio")], type: .atv),
        ]
        #expect(DescribedMixRanker.playlistArtists([tracks]).map(\.name) == ["Plain", "Audio"])
    }

    private nonisolated static func playlist(_ id: String) -> Playlist {
        Playlist(id: id, title: id, description: nil, thumbnailURL: nil, trackCount: nil, author: nil)
    }

    @Test func playlistPagesFailingInPartStillGiveArtists() async throws {
        let tracks = [Self.song("a", [Self.real("A")])]
        let artists = try await LiveDescribedMixSearch.playlistArtists(
            for: "q",
            searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1"), Self.playlist("P2")] : [] },
            loadTracks: { id in
                if id == "P1" { throw SearchFailure() }
                return tracks
            }
        )
        #expect(artists.map(\.name) == ["A"])
    }

    @Test func playlistPagesAllFailingThrows() async {
        do {
            _ = try await LiveDescribedMixSearch.playlistArtists(
                for: "q",
                searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1"), Self.playlist("P2")] : [] },
                loadTracks: { _ in throw SearchFailure() }
            )
            Issue.record("expected a failure")
        } catch {
            #expect(error is SearchFailure)
        }
    }

    @Test func playlistPageCancellationIsRethrown() async {
        do {
            _ = try await LiveDescribedMixSearch.playlistArtists(
                for: "q",
                searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1"), Self.playlist("P2")] : [] },
                loadTracks: { id in
                    if id == "P1" { throw CancellationError() }
                    return [Self.song("a", [Self.real("A")])]
                }
            )
            Issue.record("expected a cancellation")
        } catch {
            #expect(error is CancellationError)
        }
    }

    @Test func noPlaylistsIsAnEmptyResultNotAFailure() async throws {
        let artists = try await LiveDescribedMixSearch.playlistArtists(
            for: "q", searchPlaylists: { _, _ in [] }, loadTracks: { _ in throw SearchFailure() }
        )
        #expect(artists.isEmpty)
    }

    @Test func featuredPlaylistSearchParses() throws {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "search_featured_playlists", withExtension: "json"))
        let data = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let playlists = SearchResponseParser.parse(data).playlists
        #expect(playlists.count == 3)
        #expect(playlists.allSatisfy { !$0.id.isEmpty })
        #expect(playlists.allSatisfy { YTMusicClient.playlistBrowseId(for: $0.id).hasPrefix("VL") })
    }

    // MARK: Ranker

    @Test func rankerPutsNamedFirstThenAlternatesQueries() {
        let picked = DescribedMixRanker.pick(
            named: [Self.artist("N")],
            perQuery: [[Self.artist("A1"), Self.artist("A2")], [Self.artist("B1"), Self.artist("B2")]],
            familiarity: [:], limit: 4
        )
        #expect(picked.map(\.id) == ["N", "A1", "B1", "A2"])
    }

    @Test func rankerPrefersArtistsTheUserPlaysWithinAQuery() {
        let list = [Self.artist("A1"), Self.artist("A2"), Self.artist("A3")]
        let one = DescribedMixRanker.pick(named: [], perQuery: [list], familiarity: ["A2": 3])
        #expect(one.map(\.id) == ["A2", "A1", "A3"])
        let heavier = DescribedMixRanker.pick(named: [], perQuery: [list], familiarity: ["A2": 3, "A3": 9])
        #expect(heavier.map(\.id) == ["A3", "A2", "A1"])
    }

    @Test func rankerDedupesAcrossQueriesAndNamed() {
        let picked = DescribedMixRanker.pick(
            named: [Self.artist("N"), Self.artist("N")],
            perQuery: [[Self.artist("N"), Self.artist("A"), Self.artist("A")], [Self.artist("A"), Self.artist("B")]],
            familiarity: [:]
        )
        #expect(picked.map(\.id) == ["N", "A", "B"])
    }

    @Test func rankerReturnsEmptyWithoutCandidates() {
        #expect(DescribedMixRanker.pick(named: [], perQuery: [[], []], familiarity: [:]).isEmpty)
        #expect(DescribedMixRanker.pick(named: [], perQuery: [], familiarity: [:]).isEmpty)
    }

    @Test func rankerStopsAtTheLimit() {
        let list = (1 ... 20).map { Self.artist("A\($0)") }
        #expect(DescribedMixRanker.pick(named: [], perQuery: [list], familiarity: [:]).count == DescribedMixRanker.artistLimit)
    }

    // MARK: Language and availability

    @Test func languageGateRejectsHebrew() {
        let supported: Set<String> = ["en", "fr"]
        #expect(!DescribeMixLanguageGate.accepts("מוזיקה רגועה לנהיגה בלילה, בעברית ובצרפתית", supportedLanguageCodes: supported))
        #expect(DescribeMixLanguageGate.accepts("Calm music for night driving, Hebrew and French", supportedLanguageCodes: supported))
        #expect(DescribeMixLanguageGate.accepts("Musique calme pour conduire la nuit, en hébreu et en français", supportedLanguageCodes: supported))
        #expect(DescribeMixLanguageGate.accepts("lofi", supportedLanguageCodes: supported))
    }

    @Test func availabilityMapping() {
        #expect(DescribeMixAvailability(.available) == .ready)
        #expect(DescribeMixAvailability(.unavailable(.deviceNotEligible)) == .hidden)
        #expect(DescribeMixAvailability(.unavailable(.appleIntelligenceNotEnabled)) == .off)
        #expect(DescribeMixAvailability(.unavailable(.modelNotReady)) == .preparing)
    }

    // MARK: Model

    @Test func sanitizedSubmitsOnReturnAndCapsLength() {
        let typed = DescribeMixModel.sanitized("calm music\n")
        #expect(typed.text == "calm music")
        #expect(typed.submitted)
        let plain = DescribeMixModel.sanitized("calm")
        #expect(!plain.submitted)
        let long = DescribeMixModel.sanitized(String(repeating: "a", count: 500))
        #expect(long.text.count == DescribeMixModel.maxLength)
    }

    @Test func runBuildsTheMixAndTicksEveryRow() async {
        let sentence = Self.english + " like Stromae"
        let planner = FakePlanner(.success(Self.plan(sentence: sentence, named: ["Stromae"], name: "Drive")))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.model = model
        searcher.playlists = ["calm driving": .success([Self.artist("A"), Self.artist("B")]), "french night": .success([Self.artist("C")])]
        searcher.named = ["Stromae": Self.artist("S")]
        searcher.played = ["B": 5]
        await model.start(searcher: searcher).value
        let generated = model.generated
        #expect(generated?.mix.artists.map(\.id) == ["S", "B", "C", "A"])
        #expect(generated?.mix.name == "Drive")
        #expect(generated?.sentence == sentence)
        #expect(model.step == .describe(nil))
        #expect(searcher.rowsWhenRanking.count == 3)
        #expect(searcher.rowsWhenRanking.allSatisfy { $0.isDone })
        #expect(searcher.rowsWhenRanking[1].kind == .searching("calm driving"))
    }

    @Test func unsupportedLanguageStopsBeforeTheModel() async {
        let planner = FakePlanner(.success(Self.plan()))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.sentence = "מוזיקה רגועה לנהיגה בלילה, בעברית ובצרפתית"
        await model.start(searcher: FakeSearcher()).value
        #expect(planner.calls == 0)
        #expect(model.step == .describe(.unsupportedLanguage))
        #expect(model.generated == nil)
    }

    @Test func refusalShowsTheNotice() async {
        let model = DescribeMixModel(planner: FakePlanner(.failure(DescribeMixNotice.refused)), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.refused))
        #expect(model.generated == nil)
    }

    @Test func nothingResolvedShowsNothingFound() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(named: ["Stromae"], name: "x"))), minimumSearchDisplay: .zero)
        model.sentence = Self.english + " Stromae"
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.nothingFound))
        #expect(model.generated == nil)
    }

    @Test func allSearchesFailingShowsTheFailure() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .failure(SearchFailure()), "french night": .failure(SearchFailure())]
        await model.start(searcher: searcher).value
        guard case .failed = model.step else {
            Issue.record("expected failed, got \(model.step)")
            return
        }
        #expect(model.generated == nil)
    }

    @Test func namedArtistsStillMakeAMixWhenEverySearchFails() async {
        let sentence = Self.english + " like Stromae"
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(sentence: sentence, named: ["Stromae"]))), minimumSearchDisplay: .zero)
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .failure(SearchFailure()), "french night": .failure(SearchFailure())]
        searcher.named = ["Stromae": Self.artist("S")]
        await model.start(searcher: searcher).value
        #expect(model.generated?.mix.artists.map(\.id) == ["S"])
        #expect(model.step == .describe(nil))
    }

    @Test func onePartialFailureStillBuildsAMix() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .failure(SearchFailure()), "french night": .success([Self.artist("C")])]
        await model.start(searcher: searcher).value
        #expect(model.generated?.mix.artists.map(\.id) == ["C"])
        #expect(model.step == .describe(nil))
    }

    @Test func searchRowsStayVisibleForTheMinimum() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())), minimumSearchDisplay: .milliseconds(300))
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.artist("A")])]
        let task = model.start(searcher: searcher)
        // Wait for the search rows (the first run loads the language recognizer, which can be slow).
        while !model.rows.contains(where: { $0.kind == .searching("calm driving") }), model.step == .working {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let shown = ContinuousClock.now
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.step == .working)
        #expect(model.rows.contains { $0.kind == .searching("calm driving") })
        await task.value
        #expect(ContinuousClock.now - shown >= .milliseconds(200))
        #expect(model.generated != nil)
        #expect(model.rows.isEmpty)
    }

    @Test func stopIsNotAFailure() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan()), delay: .seconds(30)), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let task = model.start(searcher: FakeSearcher())
        #expect(model.step == .working)
        model.stop()
        await task.value
        #expect(model.step == .describe(nil))
        #expect(model.generated == nil)
        #expect(model.sentence == Self.english)
    }

    @Test func aNewRunDropsTheOldOne() async {
        let slow = FakePlanner(.success(Self.plan(name: "Old")), delay: .seconds(30))
        let model = DescribeMixModel(planner: slow, minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.artist("A")])]
        let first = model.start(searcher: searcher)
        slow.delay = nil
        slow.result = .success(Self.plan(name: "New"))
        let second = model.start(searcher: searcher)
        await first.value
        await second.value
        #expect(model.generated?.mix.name == "New")
        #expect(model.step == .describe(nil))
    }
}
