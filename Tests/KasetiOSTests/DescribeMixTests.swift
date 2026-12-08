import Foundation
import FoundationModels
import SwiftUI
import Testing

@testable import KasetiOS

// MARK: - Fakes

@MainActor
private final class FakePlanner: DescribedMixPlanning {
    var result: Result<DescribedMixPlan, any Error>
    var delay: Duration?
    private(set) var calls = 0
    private(set) var prewarms = 0
    var supportedLanguageCodes: Set<String> { ["en", "fr"] }

    init(_ result: Result<DescribedMixPlan, any Error>, delay: Duration? = nil) {
        self.result = result
        self.delay = delay
    }

    func prewarm() { self.prewarms += 1 }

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
    private(set) var searched: [String] = []

    func loadListening() async {}

    func playlistCredits(for query: String, languageCode: String?) async throws -> [DescribedMixCredit] {
        self.searched.append(query)
        // Each query is one playlist, its artists in the order given.
        let artists = try (self.playlists[query] ?? .success([])).get()
        return artists.enumerated().map {
            DescribedMixCredit(artist: $1, playlistIds: [query], songs: 1, bestPosition: $0)
        }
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
    private static let english = "Calm music for night driving"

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

    @Test func groupsAnchorEveryQueryToALanguage() {
        let plan = Self.plan(
            sentence: "Calm music for night driving, Hebrew and French",
            searches: ["night driving", "calm music", "Hebrew", "French"], languages: ["he", "fr"], mood: "calm"
        )
        #expect(plan.groups == [
            DescribedMixSearchGroup(languageCode: "he", queries: ["Hebrew calm", "Hebrew night driving"]),
            DescribedMixSearchGroup(languageCode: "fr", queries: ["French calm", "French night driving"]),
        ])
        #expect(plan.searches == ["Hebrew calm", "French calm", "Hebrew night driving", "French night driving"])
        #expect(plan.fallbackSearches == ["night driving", "calm music"])
    }

    @Test func modelQueriesNamingALanguageJoinItsGroup() {
        let plan = Self.plan(
            sentence: "Calm dinner music with French songs",
            searches: ["French soft songs for dinner", "dinner jazz"], languages: ["fr"], mood: "calm"
        )
        #expect(plan.groups.map(\.queries) == [["French calm", "French soft songs for dinner"]])
        #expect(plan.fallbackSearches == ["dinner jazz"])
    }

    @Test func threeLanguagesShareFourQueries() {
        let plan = Self.plan(
            sentence: "Calm music in Hebrew, French and Spanish",
            searches: ["night driving"], languages: ["Hebrew", "French", "Spanish"], mood: "calm"
        )
        #expect(plan.groups.map(\.languageCode) == ["he", "fr", "es"])
        #expect(plan.groups.map(\.queries) == [["Hebrew calm", "Hebrew night driving"], ["French calm"], ["Spanish calm"]])
        #expect(plan.searches.count == DescribedMixPlan.maxSearches)
    }

    @Test func noLanguageMakesOneGroupWithoutFallback() {
        let plan = Self.plan(searches: ["upbeat gym", "workout hip hop"])
        #expect(plan.groups == [DescribedMixSearchGroup(languageCode: nil, queries: ["upbeat gym", "workout hip hop"])])
        #expect(plan.fallbackSearches.isEmpty)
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
        #expect(resolved == ["fr", "he"])
    }

    @Test func languagesDropTheSentenceLanguageUnlessNamed() {
        let dropped = DescribedMixLanguages.resolve(
            ["French", "Portuguese"], sentence: "musique douce pour le dîner, jazz et bossa nova"
        )
        #expect(dropped == ["pt"])
        let kept = DescribedMixLanguages.resolve(["French"], sentence: "des chansons françaises pour un dimanche matin")
        #expect(kept == ["fr"])
    }

    @Test func languageMatchNeedsFortyPercentOfTitles() {
        let french = ["Je ne regrette rien du tout", "La vie en rose est belle", "Ne me quitte pas mon amour"]
        let english = ["I will always love you my dear", "Somewhere over the rainbow way up high"]
        let titles = { (names: [String]) in names.map { Self.song($0, []) } }
        #expect(DescribedMixLanguages.matches(titles(french + english), languageCode: "fr"))
        #expect(!DescribedMixLanguages.matches(titles(Array(french.prefix(1)) + english + english + english), languageCode: "fr"))
        #expect(!DescribedMixLanguages.matches([], languageCode: "fr"))
    }

    @Test func aLanguageTheSentenceNamesIsAGroupEvenIfTheModelForgotIt() {
        let plan = Self.plan(sentence: "sad Spanish songs for a rainy day", searches: ["rainy day"], languages: [], mood: "sad")
        #expect(plan.groups.map(\.languageCode) == ["es"])
        #expect(plan.groups.first?.queries.first == "Spanish sad")
        let french = DescribedMixLanguages.resolve([], sentence: "des chansons françaises pour un dimanche matin")
        #expect(french == ["fr"])
        let demonym = DescribedMixLanguages.resolve([], sentence: "calm Israeli music and italienne")
        #expect(demonym == ["he", "it"])
    }

    @Test func aFrenchSentenceThatNamesNoLanguageHasNoLanguageGroup() {
        let sentence = "musique douce pour le dîner, jazz et bossa nova"
        #expect(DescribedMixLanguages.resolve([], sentence: sentence).isEmpty)
        #expect(Self.plan(sentence: sentence, searches: ["dinner jazz"], languages: ["French"]).groups.map(\.languageCode) == [nil])
    }

    @Test func norwegianCodesAreTheSameLanguage() {
        #expect(DescribedMixLanguages.canonical("nb") == DescribedMixLanguages.canonical("no"))
        #expect(DescribedMixLanguages.matches([Self.song("Jeg har aldri sett noe så vakkert som deg", [])], languageCode: "nb"))
    }

    @Test func norwegianFromTheModelAndTheSentenceMakeOneGroup() {
        #expect(DescribedMixLanguages.resolve(["nb"], sentence: "calm Norwegian songs") == ["no"])
        let plan = Self.plan(sentence: "calm Norwegian songs", searches: ["night"], languages: ["nb"], mood: "calm")
        #expect(plan.groups.map(\.languageCode) == ["no"])
    }

    @Test func frenchQueFormsNameALanguage() {
        #expect(DescribedMixLanguages.named(in: "de la musique grecque et des chansons turques") == ["el", "tr"])
        #expect(DescribedMixLanguages.named(in: "un air grec, un rythme turc") == ["el", "tr"])
        #expect(DescribedMixLanguages.named(in: "une musique pour la nuit, des classiques et du rock").isEmpty)
    }

    @Test func languagesKeepEnglishWhenTheSentenceNamesIt() {
        let named = DescribedMixLanguages.resolve(["Hebrew", "English"], sentence: "calm Hebrew and English songs")
        #expect(named == ["he", "en"])
        let own = DescribedMixLanguages.resolve(["Hebrew", "English"], sentence: "calm music for night driving in Hebrew")
        #expect(own == ["he"])
    }

    // MARK: Playlist artists

    private nonisolated static func song(_ id: String, _ artists: [Artist], type: MusicVideoType? = nil) -> Song {
        Song(id: id, title: id, artists: artists, videoId: id, musicVideoType: type)
    }

    private nonisolated static func real(_ id: String) -> Artist {
        Artist(id: "UC" + id, name: id, profileKind: .artist)
    }

    @Test func creditsCapEachPlaylistAndCountPlaylists() {
        let x = Self.real("X"), y = Self.real("Y")
        let first = (1 ... 5).map { Self.song("x\($0)", [x]) } + [Self.song("y1", [y])]
        let second = [Self.song("y2", [y])]
        let credits = DescribedMixRanker.credits([("P", first), ("Q", second)])
        #expect(credits.map(\.artist.name) == ["X", "Y"])
        #expect(credits[0].songs == DescribedMixRanker.perPlaylistCap)
        #expect(credits[0].playlistIds == ["P"])
        #expect(credits[1].playlistIds == ["P", "Q"])
        #expect(credits[1].bestPosition == 0)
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
        #expect(DescribedMixRanker.credits([("P", tracks)]).map(\.artist.name) == ["Plain", "Audio"])
    }

    private nonisolated static func playlist(_ id: String) -> Playlist {
        Playlist(id: id, title: id, description: nil, thumbnailURL: nil, trackCount: nil, author: nil)
    }

    @Test func playlistPagesFailingInPartStillGiveArtists() async throws {
        let tracks = [Self.song("a", [Self.real("A")])]
        let artists = try await LiveDescribedMixSearch.playlistCredits(
            for: "q", languageCode: nil,
            searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1"), Self.playlist("P2")] : [] },
            loadTracks: { id in
                if id == "P1" { throw SearchFailure() }
                return tracks
            }
        )
        #expect(artists.map(\.artist.name) == ["A"])
    }

    @Test func playlistPagesAllFailingThrows() async {
        do {
            _ = try await LiveDescribedMixSearch.playlistCredits(
                for: "q", languageCode: nil,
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
            _ = try await LiveDescribedMixSearch.playlistCredits(
                for: "q", languageCode: nil,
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
        let artists = try await LiveDescribedMixSearch.playlistCredits(
            for: "q", languageCode: nil, searchPlaylists: { _, _ in [] }, loadTracks: { _ in throw SearchFailure() }
        )
        #expect(artists.isEmpty)
    }

    @Test func playlistsInAnotherLanguageAreDropped() async throws {
        let english = [Self.song("I will always love you my dear", [Self.real("A")])]
        let credits = try await LiveDescribedMixSearch.playlistCredits(
            for: "q", languageCode: "fr", searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1")] : [] },
            loadTracks: { _ in english }
        )
        #expect(credits.isEmpty)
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

    private static func credit(_ id: String, playlists: Set<String>, songs: Int = 1, position: Int = 0) -> DescribedMixCredit {
        DescribedMixCredit(artist: Self.artist(id), playlistIds: playlists, songs: songs, bestPosition: position)
    }

    private static func artists(_ prefix: String, _ count: Int) -> [MixArtist] {
        (1 ... count).map { Self.artist("\(prefix)\($0)") }
    }

    @Test func mergedRanksCoverageAboveSongCount() {
        let merged = DescribedMixRanker.merged([[
            Self.credit("B", playlists: ["P"], songs: 3),
            Self.credit("A", playlists: ["P", "Q"], songs: 2),
        ]])
        #expect(merged.map(\.artist.id) == ["A", "B"])
    }

    @Test func mergedCountsAPlaylistFoundTwiceOnce() {
        let merged = DescribedMixRanker.merged([
            [Self.credit("A", playlists: ["P"]), Self.credit("B", playlists: ["P", "Q"])],
            [Self.credit("A", playlists: ["P"], position: 3)],
        ])
        #expect(merged.first { $0.artist.id == "A" }?.playlistIds == ["P"])
        #expect(merged.map(\.artist.id) == ["B", "A"])
    }

    @Test func mergedTiesInterleavePlaylists() {
        let merged = DescribedMixRanker.merged([[
            Self.credit("P0", playlists: ["P"], position: 0), Self.credit("P1", playlists: ["P"], position: 1),
            Self.credit("Q0", playlists: ["Q"], position: 0), Self.credit("Q1", playlists: ["Q"], position: 1),
        ]])
        #expect(merged.map(\.artist.id) == ["P0", "Q0", "P1", "Q1"])
    }

    @Test func pickSplitsSlotsEvenly() {
        let groups = [Self.artists("A", 10), Self.artists("B", 10)]
        let even = DescribedMixRanker.pick(named: [], groups: groups, familiarity: [:])
        #expect(even.filter { $0.id.hasPrefix("A") }.count == 4)
        #expect(even.filter { $0.id.hasPrefix("B") }.count == 4)
        let withNamed = DescribedMixRanker.pick(named: [Self.artist("N1"), Self.artist("N2")], groups: groups, familiarity: [:])
        #expect(withNamed.prefix(2).map(\.id) == ["N1", "N2"])
        #expect(withNamed.filter { $0.id.hasPrefix("A") }.count == 3)
        #expect(withNamed.filter { $0.id.hasPrefix("B") }.count == 3)
    }

    @Test func pickCapsPlayedBeforeArtistsAtAThird() {
        let familiar = Self.artists("F", 6)
        let group = familiar + Self.artists("U", 8)
        let played = Dictionary(uniqueKeysWithValues: familiar.enumerated().map { ($1.id, Double($0 + 1)) })
        let picked = DescribedMixRanker.pick(named: [], groups: [group], familiarity: played)
        #expect(picked.count == DescribedMixRanker.artistLimit)
        #expect(picked.filter { played[$0.id] != nil }.map(\.id) == ["F6", "F5", "F4"])
    }

    @Test func pickIgnoresPlayedBeforeArtistsOutsideTheWindow() {
        let late = Self.artists("A", 12) + [Self.artist("LATE")] + Self.artists("C", 3)
        let picked = DescribedMixRanker.pick(
            named: [], groups: [late, Self.artists("B", 13)], familiarity: ["LATE": 9]
        )
        #expect(!picked.contains { $0.id == "LATE" })
        #expect(picked.filter { $0.id.hasPrefix("A") }.count == 4)
    }

    @Test func pickMovesUnusedSlotsThenUsesFallback() {
        let fallback = Self.artists("Z", 5)
        let rich = DescribedMixRanker.pick(named: [], groups: [Self.artists("H", 2), Self.artists("F", 10)], fallback: fallback, familiarity: [:])
        #expect(rich.filter { $0.id.hasPrefix("H") }.count == 2)
        #expect(rich.filter { $0.id.hasPrefix("F") }.count == 6)
        #expect(!rich.contains { $0.id.hasPrefix("Z") })
        let poor = DescribedMixRanker.pick(named: [], groups: [Self.artists("H", 2), Self.artists("F", 3)], fallback: fallback, familiarity: [:])
        #expect(poor.filter { $0.id.hasPrefix("Z") }.map(\.id) == ["Z1", "Z2", "Z3"])
        #expect(poor.count == 8)
    }

    @Test func pickNeverExceedsThePlayedBeforeBudget() {
        let group = Self.artists("F", 9)
        let played = Dictionary(uniqueKeysWithValues: group.map { ($0.id, 5.0) })
        let alone = DescribedMixRanker.pick(named: [], groups: [group], familiarity: played)
        #expect(alone.count == 3)
        let withFallback = DescribedMixRanker.pick(named: [], groups: [group], fallback: Self.artists("Z", 9), familiarity: played)
        #expect(withFallback.filter { played[$0.id] != nil }.count == 3)
        #expect(withFallback.count == DescribedMixRanker.artistLimit)
        #expect(DescribedMixRanker.pickableCount(group, familiarity: played) == 3)
    }

    @Test func pickDedupesAcrossGroupsAndNamed() {
        let picked = DescribedMixRanker.pick(
            named: [Self.artist("N"), Self.artist("N")],
            groups: [[Self.artist("N"), Self.artist("A")], [Self.artist("A"), Self.artist("B")]], familiarity: [:]
        )
        #expect(picked.map(\.id) == ["N", "A", "B"])
        #expect(DescribedMixRanker.pick(named: [], groups: [[], []], familiarity: [:]).isEmpty)
        #expect(DescribedMixRanker.pick(named: [], groups: [], familiarity: [:]).isEmpty)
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

    @Test func describeIsOfferedUnlessHidden() {
        #expect(!DescribeMixAvailability.hidden.offersDescribe)
        for availability in [DescribeMixAvailability.ready, .off, .preparing] {
            #expect(availability.offersDescribe)
        }
    }

    @Test func newMixCardSaysWhatTheSheetOffers() {
        func subtitle(_ availability: DescribeMixAvailability, creating: Bool = false, hasMixes: Bool = false) -> LocalizedStringKey {
            MixesShelf.newMixSubtitle(availability: availability, isCreating: creating, hasMixes: hasMixes)
        }
        #expect(subtitle(.ready) == "Pick or describe")
        #expect(subtitle(.off, hasMixes: true) == "Pick or describe")
        #expect(subtitle(.preparing) == "Pick or describe")
        #expect(subtitle(.hidden) == "Pick your artists")
        #expect(subtitle(.hidden, hasMixes: true) == "Another set of artists")
        #expect(subtitle(.ready, creating: true) == "Creating…")
        #expect(MixesShelf.newMixHint(availability: .hidden) == "Creates a playlist from artists you pick")
        #expect(MixesShelf.newMixHint(availability: .off) == "Creates a playlist from artists you pick or from a sentence")
    }

    @Test func unavailableMessageNeverHidesARunningSearch() {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan()), delay: .seconds(30)), minimumSearchDisplay: .zero)
        #expect(!model.isBlocked(by: .ready))
        #expect(model.isBlocked(by: .off))
        #expect(model.isBlocked(by: .preparing))
        model.sentence = "calm music"
        model.start(searcher: FakeSearcher())
        #expect(!model.isBlocked(by: .off))
        model.stop()
        #expect(model.isBlocked(by: .off))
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
        #expect(generated?.mix.artists.map(\.id) == ["S", "B", "A", "C"])
        #expect(generated?.mix.name == "Drive")
        #expect(generated?.sentence == sentence)
        #expect(model.step == .describe(nil))
        #expect(searcher.rowsWhenRanking.count == 4)
        #expect(searcher.rowsWhenRanking.allSatisfy { $0.isDone })
        #expect(searcher.rowsWhenRanking[1].kind == .understandingRequest)
        #expect(searcher.rowsWhenRanking[2].kind == .searching("calm driving"))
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

    @Test func searchRowsStayVisibleForTheMinimum() async throws {
        // The fake wait reports what it was asked for, then holds the run until the test releases it.
        // Both are streams, which also end when their task is cancelled, so nothing can stay suspended.
        let (requests, requested) = AsyncStream.makeStream(of: Duration.self)
        let (gate, release) = AsyncStream.makeStream(of: Void.self)
        let minimum = Duration.seconds(60)
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())), minimumSearchDisplay: minimum) { duration in
            requested.yield(duration)
            for await _ in gate { break }
            try Task.checkCancellation()
        }
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.artist("A")])]
        let task = model.start(searcher: searcher)
        defer {
            release.finish()
            task.cancel()
        }
        // A run that ends without waiting closes the stream instead of leaving the test waiting.
        Task {
            await task.value
            requested.finish()
        }
        var iterator = requests.makeAsyncIterator()
        let waited = try #require(await iterator.next())
        #expect(waited > .zero && waited <= minimum)
        #expect(model.step == .working)
        #expect(model.rows.contains { $0.kind == .searching("calm driving") })
        #expect(model.generated == nil)
        release.yield()
        await task.value
        #expect(model.generated != nil)
        #expect(model.rows.isEmpty)
    }

    @Test func fallbackSearchesRunOnlyWhenGroupsAreShort() async {
        let plan = Self.plan(
            sentence: "Calm music with French songs", searches: ["night driving"], languages: ["French"], mood: "calm"
        )
        #expect(plan.fallbackSearches == ["night driving"])
        let rich = FakeSearcher()
        rich.playlists = ["French calm": .success(Self.artists("A", 9))]
        let model = DescribeMixModel(planner: FakePlanner(.success(plan)), minimumSearchDisplay: .zero)
        model.sentence = "Calm music with French songs"
        await model.start(searcher: rich).value
        #expect(!rich.searched.contains("night driving"))

        let poor = FakeSearcher()
        poor.playlists = ["French calm": .success(Self.artists("A", 2)), "night driving": .success(Self.artists("Z", 5))]
        await model.start(searcher: poor).value
        #expect(poor.searched.contains("night driving"))
        #expect(model.generated?.mix.artists.count == 7)
    }

    @Test func fallbackRunsWhenTheLanguageCandidatesAreAllPlayedBefore() async {
        let sentence = "Calm music with French songs"
        let plan = Self.plan(sentence: sentence, searches: ["night driving"], languages: ["French"], mood: "calm")
        let model = DescribeMixModel(planner: FakePlanner(.success(plan)), minimumSearchDisplay: .zero)
        model.sentence = sentence
        let searcher = FakeSearcher()
        let french = Self.artists("A", 9)
        searcher.playlists = ["French calm": .success(french), "night driving": .success(Self.artists("Z", 5))]
        searcher.played = Dictionary(uniqueKeysWithValues: french.map { ($0.id, 4.0) })
        await model.start(searcher: searcher).value
        #expect(searcher.searched.contains("night driving"))
        let picked = model.generated?.mix.artists.map(\.id) ?? []
        #expect(picked.filter { $0.hasPrefix("A") }.count == 3)
        #expect(picked.filter { $0.hasPrefix("Z") }.count == 5)
    }

    @Test func prewarmOnOpenAndAfterARun() async {
        let planner = FakePlanner(.success(Self.plan()))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.prewarm()
        #expect(planner.prewarms == 1)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.artist("A")])]
        await model.start(searcher: searcher).value
        #expect(planner.prewarms == 2)
    }

    @Test func theRequestRowSpinsUntilThePlanArrives() async {
        let planner = FakePlanner(.success(Self.plan()), delay: .milliseconds(150))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let task = model.start(searcher: FakeSearcher())
        // The first run loads the language recognizer, which can take a while: wait for the listening row.
        while !(model.rows.first?.isDone ?? false), model.step == .working { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.rows.map(\.kind) == [.readingListening, .understandingRequest])
        #expect(!model.rows[1].isDone)
        await task.value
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
