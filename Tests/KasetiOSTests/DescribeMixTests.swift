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
    /// Each query is one playlist with these tracks.
    var playlists: [String: Result<[Song], any Error>] = [:]
    var named: [String: DescribedMixNamedArtist] = [:]
    var played: [String: Double] = [:]
    var recentVideoIds: Set<String> = []
    private(set) var searched: [String] = []

    func loadListening() async {}

    func playlistTracks(for query: String, languageCode: String?) async throws -> [DescribedMixSource] {
        self.searched.append(query)
        let tracks = try (self.playlists[query] ?? .success([])).get()
        return [DescribedMixSource(playlistId: query, title: query, query: query, tracks: tracks)]
    }

    func artistSongs(named name: String) async throws -> DescribedMixNamedArtist? { self.named[name] }

    func familiarity(of artist: MixArtist) -> Double { self.played[artist.id] ?? 0 }
}

private struct SearchFailure: Error {}

// MARK: - Tests

@MainActor
struct DescribeMixTests {
    private static let english = "Calm music for night driving"
    private static let longEnglish = "A long mix of calm music for night driving"

    private static func artist(_ id: String) -> MixArtist {
        MixArtist(id: "UC" + id, name: id, thumbnailURL: nil)
    }

    /// A song by a real artist page. The title is digits only, which no language recognizer takes for another language.
    private static func track(_ id: String, by artist: String) -> Song {
        Song(
            id: id, title: id.unicodeScalars.map { String($0.value) }.joined(separator: " "),
            artists: [Self.real(artist)], videoId: id
        )
    }

    /// One song for each of `count` artists, ids "A1", "A2"...
    private static func tracks(_ prefix: String, _ count: Int) -> [Song] {
        (1 ... count).map { Self.track("\(prefix)\($0)", by: "\(prefix)\($0)") }
    }

    private static func namedArtist(_ id: String, songs: Int) -> DescribedMixNamedArtist {
        DescribedMixNamedArtist(
            artist: Self.artist(id), songs: (1 ... songs).map { Self.track("\(id)\($0)", by: id) }
        )
    }

    private static func plan(
        sentence: String = english, searches: [String] = ["calm driving", "french night"], named: [String] = [],
        languages: [String] = [], mood: String = "none", name: String = "Night Drive",
        skip: Bool = true
    ) -> DescribedMixPlan {
        DescribedMixPlan(
            sentence: sentence, searches: searches, songLanguages: languages, mood: mood, namedArtists: named,
            name: name, skipRecentlyPlayed: skip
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

    @Test func planReadsLongMix() async {
        for (sentence, count) in [(Self.english, 25), (Self.longEnglish, 50)] {
            let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(sentence: sentence))), minimumSearchDisplay: .zero)
            model.sentence = sentence
            let searcher = FakeSearcher()
            searcher.playlists = ["calm driving": .success(Self.tracks("A", 80))]
            await model.start(searcher: searcher).value
            #expect(model.draft?.length.trackCount == count)
            #expect(model.draft?.songs.count == count)
        }
    }

    @Test(arguments: [
        "a long mix of Daft Punk and Justice style french touch", "Long playlist for the road",
        "A LONG PLAYLIST", "make it a long one", "a really long one please", "an extra-long mix",
        "une longue playlist pour la route", "une playlist longue et calme", "une playlist très longue",
        "un mix long", "mix long pour le trajet", "un mix long, calme",
        "2 hours of jazz", "a 3-hour set", "two hours of rock", "4hrs of lofi", "several hours of focus music",
        "a few hours of house", "a couple of hours of soul", "2 heures de jazz", "de la musique pour 3h de route",
        "plusieurs heures de piano", "quelques heures de chansons douces", "deux heures de rap",
        "50 songs for the gym", "50 titres pour courir", "50 chansons françaises", "fifty tracks",
    ])
    func sentencesThatAskForALongMix(sentence: String) {
        #expect(DescribedMixPlan.asksForLongMix(sentence))
    }

    @Test(arguments: [
        "calm music for night driving, Hebrew and French", "sad Spanish songs for a rainy day",
        "something upbeat for the gym", "music for a long drive", "after a long day", "long-haired rock bands",
        "ça fait longtemps, des classiques", "dance all night long", "an all night long mix", "a mix, long drive",
        "chill mix long drive songs", "Long Live by Taylor Swift", "songs like The Long One by Nobody",
        "a long mixtape-free evening", "des chansons à écouter le long de la route", "1 hour of jazz", "1.5 hours of jazz",
        "half an hour of pop", "24 hour party people", "golden hour music", "une heure de piano",
        "musique pour 5 heures du matin", "something for 3h du matin", "pour s'endormir à 2 heures", "vers 11h",
        "150 songs", "songs from the 50s", "top 50", "50 Cent songs",
    ])
    func sentencesThatDoNotAskForALongMix(sentence: String) {
        #expect(!DescribedMixPlan.asksForLongMix(sentence))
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

    private nonisolated static func song(
        _ id: String, _ artists: [Artist], title: String? = nil, type: MusicVideoType? = nil, playable: Bool = true
    ) -> Song {
        Song(id: id, title: title ?? id, artists: artists, videoId: id, isPlayable: playable, musicVideoType: type)
    }

    private nonisolated static func real(_ id: String) -> Artist {
        Artist(id: "UC" + id, name: id, profileKind: .artist)
    }

    private nonisolated static func playlist(_ id: String) -> Playlist {
        Playlist(id: id, title: id, description: nil, thumbnailURL: nil, trackCount: nil, author: nil)
    }

    @Test func playlistPagesFailingInPartStillGiveTracks() async throws {
        let tracks = [Self.song("a", [Self.real("A")])]
        let sources = try await LiveDescribedMixSearch.playlistTracks(
            for: "q", languageCode: nil,
            searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1"), Self.playlist("P2")] : [] },
            loadTracks: { id in
                if id == "P1" { throw SearchFailure() }
                return tracks
            }
        )
        #expect(sources.map(\.playlistId) == ["P2"])
        #expect(sources.first?.title == "P2" && sources.first?.query == "q")
        #expect(sources.first?.tracks.map(\.videoId) == ["a"])
    }

    @Test func playlistPagesAllFailingThrows() async {
        do {
            _ = try await LiveDescribedMixSearch.playlistTracks(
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
            _ = try await LiveDescribedMixSearch.playlistTracks(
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
        let sources = try await LiveDescribedMixSearch.playlistTracks(
            for: "q", languageCode: nil, searchPlaylists: { _, _ in [] }, loadTracks: { _ in throw SearchFailure() }
        )
        #expect(sources.isEmpty)
    }

    @Test func playlistsInAnotherLanguageAreDropped() async throws {
        let english = [Self.song("I will always love you my dear", [Self.real("A")])]
        let sources = try await LiveDescribedMixSearch.playlistTracks(
            for: "q", languageCode: "fr", searchPlaylists: { _, scope in scope == .featured ? [Self.playlist("P1")] : [] },
            loadTracks: { _ in english }
        )
        #expect(sources.isEmpty)
    }

    @Test func featuredPlaylistSearchParses() throws {
        let url = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "search_featured_playlists", withExtension: "json"))
        let data = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let playlists = SearchResponseParser.parse(data).playlists
        #expect(playlists.count == 3)
        #expect(playlists.allSatisfy { !$0.id.isEmpty })
        #expect(playlists.allSatisfy { YTMusicClient.playlistBrowseId(for: $0.id).hasPrefix("VL") })
    }

    // MARK: Candidates

    private static func source(_ id: String, _ tracks: [Song], title: String = "calm", query: String = "calm") -> DescribedMixSource {
        DescribedMixSource(playlistId: id, title: title, query: query, tracks: tracks)
    }

    @Test func candidatesSkipUploadsPodcastsUnplayableAndArtistlessTracks() {
        let channel = Artist(id: "UCchannel", name: "Channel", profileKind: .profile)
        let unresolved = Artist(id: "generated-1", name: "Nobody", profileKind: .artist)
        let tracks = [
            Self.song("upload", [Self.real("A")], type: .ugc),
            Self.song("podcast", [Self.real("B")], type: .podcastEpisode),
            Self.song("gone", [Self.real("C")], playable: false),
            Self.song("channel", [channel, unresolved]),
            Self.song("plain", [channel, Self.real("D")]),
            Self.song("audio", [Self.real("E")], type: .atv),
        ]
        let candidates = DescribedMixSongPicker.candidates([Self.source("P", tracks)], languageCode: nil)
        #expect(candidates.map(\.song.videoId) == ["plain", "audio"])
        #expect(candidates.map(\.artist.id) == ["UCD", "UCE"])
    }

    @Test func candidatesSkipSpedUpAndSlowedVersions() {
        let titles = ["Night (Sped Up)", "Night slowed + reverb", "Nightcore Night", "Night 8D Audio", "Night Karaoke", "Night speed up", "Night"]
        let tracks = titles.map { Self.song($0, [Self.real("A")]) }
        let candidates = DescribedMixSongPicker.candidates([Self.source("P", tracks)], languageCode: nil)
        #expect(candidates.map(\.song.title) == ["Night"])
    }

    @Test func candidatesDropTitlesClearlyInAnotherLanguage() {
        let tracks = [
            Self.song("fr", [Self.real("A")], title: "Je ne veux plus jamais vivre sans toi mon amour"),
            Self.song("he", [Self.real("B")], title: "אני אוהב אותך כל כך"),
            Self.song("ok", [Self.real("C")], title: "OK"),
        ]
        let candidates = DescribedMixSongPicker.candidates([Self.source("P", tracks)], languageCode: "he")
        #expect(candidates.map(\.song.videoId) == ["he", "ok"])
        #expect(DescribedMixSongPicker.candidates([Self.source("P", tracks)], languageCode: nil).count == 3)
    }

    @Test func alternateVersionsShareAKey() {
        let key = DescribedMixSongPicker.songKey(title: "Voilà", artistId: "UCa")
        for title in ["Voila (Live)", "Voilà - Remastered 2011", "VOILÀ [Official Video]", "Voilà!"] {
            #expect(DescribedMixSongPicker.songKey(title: title, artistId: "UCa") == key)
        }
        #expect(DescribedMixSongPicker.songKey(title: "Voilà", artistId: "UCb") != key)
        #expect(DescribedMixSongPicker.songKey(title: "(Intro)", artistId: "UCa") != DescribedMixSongPicker.songKey(title: "(Outro)", artistId: "UCa"))
    }

    @Test func offTopicPlaylistsWeighLess() {
        #expect(!DescribedMixSongPicker.isRelevant(playlistTitle: "Regional Mexican classic hits", query: "Spanish sad"))
        #expect(DescribedMixSongPicker.isRelevant(playlistTitle: "sad Spanish songs", query: "Spanish sad"))
        #expect(DescribedMixSongPicker.isRelevant(playlistTitle: "Nothing in common", query: "Hebrew music"))
        #expect(DescribedMixSongPicker.isRelevant(playlistTitle: "Night Drives", query: "night driving songs"))
        let song = Self.track("x", by: "A")
        let off = DescribedMixSongPicker.candidates(
            [Self.source("P", [song], title: "Hits del verano", query: "Spanish sad")], languageCode: nil
        )
        #expect(off.first?.weight == DescribedMixSongPicker.offTopicWeight)
    }

    @Test func aSongInTwoPlaylistsAddsBothWeightsOnce() {
        let song = Self.track("x", by: "A")
        let other = Self.track("y", by: "B")
        let candidates = DescribedMixSongPicker.candidates(
            [Self.source("P", [other, song]), Self.source("Q", [song]), Self.source("P", [other, song])], languageCode: nil
        )
        let found = candidates.first { $0.song.videoId == "x" }
        #expect(found?.playlistIds == ["P", "Q"])
        #expect(found?.weight == 2)
        #expect(found?.bestPosition == 1)
    }

    // MARK: Pick

    private static func candidates(_ tracks: [Song]) -> [DescribedMixCandidate] {
        DescribedMixSongPicker.candidates([Self.source("P", tracks)], languageCode: nil)
    }

    /// `songs` songs for each of `artists` artists.
    private static func catalogue(_ prefix: String, artists: Int, songs: Int) -> [DescribedMixCandidate] {
        Self.candidates((1 ... artists).flatMap { artist in
            (1 ... songs).map { Self.track("\(prefix)\(artist)-\($0)", by: "\(prefix)\(artist)") }
        })
    }

    private static func pick(
        named: [DescribedMixNamedArtist] = [], groups: [[DescribedMixCandidate]], fallback: [DescribedMixCandidate] = [],
        familiarity: [String: Double] = [:], recent: Set<String> = [], avoiding: Set<String> = [], count: Int = 25,
        seed: UInt64 = 1
    ) -> [Song] {
        var generator = SeededGenerator(state: seed)
        return DescribedMixSongPicker.pick(
            named: named, groups: groups, fallback: fallback, familiarity: familiarity,
            recent: recent, avoiding: avoiding, count: count, using: &generator
        )
    }

    private static func count(_ songs: [Song], from prefix: String) -> Int {
        songs.filter { $0.videoId.hasPrefix(prefix) }.count
    }

    @Test func pickFillsTheCountWithoutRepeats() {
        let first = Self.catalogue("A", artists: 20, songs: 2)
        // The second group repeats songs of the first, and holds one under another video id.
        let again = Self.candidates([
            Self.song("copy", [Self.real("A1")], title: first[0].song.title + " (Live)"),
        ])
        let picked = Self.pick(groups: [first, Array(first.prefix(10)) + again])
        #expect(picked.count == 25)
        #expect(Set(picked.map(\.videoId)).count == 25)
        let keys = picked.map { DescribedMixSongPicker.songKey(title: $0.title, artistId: $0.artists[0].id) }
        #expect(Set(keys).count == 25)
    }

    @Test func pickCapsSongsPerArtist() {
        let group = Self.catalogue("A", artists: 5, songs: 20)
        for (count, cap) in [(25, 2), (50, 3)] {
            let picked = Self.pick(groups: [group], count: count)
            #expect(picked.count == 5 * cap)
            #expect(Dictionary(grouping: picked) { $0.artists[0].id }.values.allSatisfy { $0.count == cap })
        }
    }

    @Test func pickSplitsSlotsAcrossLanguages() {
        let picked = Self.pick(groups: [Self.catalogue("H", artists: 40, songs: 1), Self.catalogue("F", artists: 40, songs: 1)])
        #expect(Self.count(picked, from: "H") == 13)
        #expect(Self.count(picked, from: "F") == 12)
        let short = Self.pick(groups: [Self.catalogue("H", artists: 4, songs: 1), Self.catalogue("F", artists: 40, songs: 1)])
        #expect(Self.count(short, from: "H") == 4)
        #expect(Self.count(short, from: "F") == 21)
    }

    @Test func namedArtistsGetTheirShare() {
        let others = Self.catalogue("A", artists: 40, songs: 1)
        // More songs of the named artist are on the playlists: they count toward the same cap.
        let ownGroup = Self.catalogue("N", artists: 1, songs: 10)
        let one = Self.namedArtist("N1", songs: 30)
        let picked = Self.pick(named: [one], groups: [ownGroup + others], familiarity: ["UCN1": 9])
        #expect(picked.count == 25)
        #expect(picked.filter { $0.artists[0].id == "UCN1" }.count == 6)
        // Only the first 15 of their songs.
        let top = Set(one.songs.prefix(DescribedMixSongPicker.namedPool).map(\.videoId))
        #expect(picked.filter { $0.artists[0].id == "UCN1" }.allSatisfy { top.contains($0.videoId) })

        let five = (1 ... 5).map { Self.namedArtist("M\($0)", songs: 10) }
        let shared = Self.pick(named: five, groups: [others])
        for index in 1 ... 5 {
            #expect(shared.filter { $0.artists[0].id == "UCM\(index)" }.count == 2)
        }
        // A named artist keeps their share even when all of it was played recently.
        let recent = Set(one.songs.map(\.videoId))
        #expect(Self.count(Self.pick(named: [one], groups: [others], recent: recent), from: "N1") == 6)
    }

    @Test func playedBeforeArtistsStayUnderAThird() {
        let played = Self.catalogue("P", artists: 40, songs: 1)
        let familiarity = Dictionary(uniqueKeysWithValues: played.map { ($0.artist.id, 5.0) })
        let mixed = Self.pick(groups: [played + Self.catalogue("U", artists: 40, songs: 1)], familiarity: familiarity)
        #expect(mixed.count == 25)
        #expect(Self.count(mixed, from: "P") <= DescribedMixSongPicker.playedBudget(count: 25))
        let alone = Self.pick(groups: [played], familiarity: familiarity)
        #expect(alone.count == 8)
        #expect(DescribedMixSongPicker.pickableCount([played], familiarity: familiarity, count: 25) == 8)
        #expect(DescribedMixSongPicker.pickableCount([Self.catalogue("A", artists: 3, songs: 9)], familiarity: [:], count: 25) == 6)
    }

    @Test func recentAndAvoidedSongsComeOnlyWhenNeeded() {
        let group = Self.catalogue("A", artists: 30, songs: 1)
        let recent = Set((1 ... 5).map { "A\($0)-1" })
        let avoiding = Set((6 ... 10).map { "A\($0)-1" })
        func picked(_ count: Int) -> Set<String> {
            Set(Self.pick(groups: [group], recent: recent, avoiding: avoiding, count: count).map(\.videoId))
        }
        #expect(picked(20).isDisjoint(with: recent.union(avoiding)))
        let some = picked(23)
        #expect(some.count == 23 && some.isDisjoint(with: recent))
        #expect(some.intersection(avoiding).count == 3)
        let all = picked(28)
        #expect(all.count == 28 && all.isSuperset(of: avoiding))
        #expect(all.intersection(recent).count == 3)
    }

    @Test func fallbackFillsOnlyWhatTheGroupsCannot() {
        let fallback = Self.catalogue("Z", artists: 40, songs: 1)
        let rich = Self.pick(groups: [Self.catalogue("A", artists: 40, songs: 1)], fallback: fallback)
        #expect(Self.count(rich, from: "Z") == 0)
        let poor = Self.pick(groups: [Self.catalogue("A", artists: 20, songs: 1)], fallback: fallback)
        #expect(Self.count(poor, from: "A") == 20)
        #expect(Self.count(poor, from: "Z") == 5)
    }

    @Test func sameSeedSamePickOtherSeedDifferentPick() {
        let group = Self.catalogue("A", artists: 100, songs: 1)
        let first = Self.pick(groups: [group], seed: 4).map(\.videoId)
        #expect(first == Self.pick(groups: [group], seed: 4).map(\.videoId))
        #expect(Set(first) != Set(Self.pick(groups: [group], seed: 5).map(\.videoId)))
    }

    @Test func noBackToBackArtists() {
        let picked = Self.pick(named: [Self.namedArtist("N", songs: 10)], groups: [Self.catalogue("A", artists: 12, songs: 2)])
        #expect(picked.count == 25)
        for index in 1 ..< picked.count {
            #expect(picked[index].artists[0].name != picked[index - 1].artists[0].name)
        }
    }

    // MARK: Draft

    private static func draft(name: String = "Night", length: ArtistMix.Length = .short, songs: Int = 25) -> DescribedMixDraft {
        DescribedMixDraft(sentence: "calm <songs>", name: name, length: length, songs: songs == 0 ? [] : Self.tracks("A", songs))
    }

    @Test func nameIsCutAtFortyCharacters() {
        let draft = Self.draft()
        draft.setName(String(repeating: "x", count: 60))
        #expect(draft.name.count == DescribedMixPlan.maxNameLength)
        draft.setName("  ")
        #expect(draft.mix.name == "Night")
        #expect(draft.mix.sentence == "calm songs")
        #expect(draft.mix.length == .short && draft.mix.artists.isEmpty && draft.mix.playlistId == nil)
    }

    @Test func renamingOrRemovingCountsAsEdits() {
        let renamed = Self.draft()
        #expect(!renamed.hasEdits)
        renamed.setName("Other")
        #expect(renamed.hasEdits)
        let removed = Self.draft()
        removed.remove(removed.songs[3])
        #expect(removed.hasEdits && removed.songs.count == 24)
        #expect(!removed.songs.contains { $0.videoId == "A4" })
        removed.remove(atOffsets: IndexSet(integer: 0))
        #expect(removed.songs.first?.videoId == "A2")
    }

    @Test func removingEverySongDisablesSave() {
        let draft = Self.draft(songs: 2)
        #expect(draft.canSave)
        draft.remove(atOffsets: IndexSet(0 ..< 2))
        #expect(!draft.canSave)
    }

    @Test func aShortPickIsShortButRemovalsAreNot() {
        #expect(Self.draft(songs: 12).isShort)
        let full = Self.draft()
        full.remove(full.songs[0])
        #expect(!full.isShort)
        #expect(full.pickedCount == 25)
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

    @Test func runComposesSongsAndEndsWithTheChoosingRow() async {
        let sentence = Self.english + " like Stromae"
        let planner = FakePlanner(.success(Self.plan(sentence: sentence, named: ["Stromae"], name: "Drive")))
        // The minimum display time is where the finished rows can be looked at.
        let (seen, record) = AsyncStream.makeStream(of: Void.self)
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .seconds(60)) { _ in
            for await _ in seen { break }
        }
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success(Self.tracks("A", 3)), "french night": .success(Self.tracks("C", 2))]
        searcher.named = ["Stromae": Self.namedArtist("S", songs: 2)]
        let task = model.start(searcher: searcher)
        while model.rows.last?.kind != .choosingSongs, model.step == .working { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.rows.map(\.kind) == [
            .readingListening, .understandingRequest, .searching("calm driving"), .searching("french night"), .choosingSongs,
        ])
        #expect(model.rows.map(\.isDone) == [true, true, true, true, false])
        #expect(model.draft == nil)
        record.finish()
        await task.value
        #expect(Set(model.draft?.songs.map(\.videoId) ?? []) == ["A1", "A2", "A3", "C1", "C2", "S1", "S2"])
        #expect(model.draft?.suggestedName == "Drive")
        #expect(model.draft?.sentence == sentence)
        #expect(model.draft?.length == .short)
        #expect(model.step == .describe(nil))
        #expect(model.rows.isEmpty)
    }

    private static func composer(_ plan: DescribedMixPlan, _ searcher: FakeSearcher) -> DescribedMixComposer {
        DescribedMixComposer(planner: FakePlanner(.success(plan)), searcher: searcher)
    }

    @Test func lengthArgumentOverridesThePlan() async throws {
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success(Self.tracks("A", 80))]
        let long = try await Self.composer(Self.plan(), searcher).compose(sentence: Self.english, length: .long)
        #expect(long.songs.count == 50)
        // The 25 / 50 choice made in Edit Mix wins over what the sentence says.
        let short = try await Self.composer(Self.plan(sentence: Self.longEnglish), searcher)
            .compose(sentence: Self.longEnglish, length: .short)
        #expect(short.plan.longMix)
        #expect(short.songs.count == 25)
    }

    @Test func avoidingIsPassedThrough() async throws {
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success(Self.tracks("A", 30))]
        let avoided = Set((1 ... 5).map { "A\($0)" })
        let composition = try await Self.composer(Self.plan(), searcher).compose(sentence: Self.english, avoiding: avoided)
        #expect(composition.songs.count == 25)
        #expect(avoided.isDisjoint(with: composition.songs.map(\.videoId)))
    }

    @Test func recentSongsAreSkippedUnlessThePlanAsksForThem() async throws {
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success(Self.tracks("A", 30))]
        searcher.recentVideoIds = Set((1 ... 5).map { "A\($0)" })
        let skipped = try await Self.composer(Self.plan(), searcher).compose(sentence: Self.english)
        #expect(searcher.recentVideoIds.isDisjoint(with: skipped.songs.map(\.videoId)))
        let kept = try await Self.composer(Self.plan(skip: false), searcher).compose(sentence: Self.english, length: .long)
        #expect(kept.songs.count == 30)
    }

    @Test func unsupportedLanguageStopsBeforeTheModel() async {
        let planner = FakePlanner(.success(Self.plan()))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.sentence = "מוזיקה רגועה לנהיגה בלילה, בעברית ובצרפתית"
        await model.start(searcher: FakeSearcher()).value
        #expect(planner.calls == 0)
        #expect(model.step == .describe(.unsupportedLanguage))
        #expect(model.draft == nil)
    }

    @Test func refusalShowsTheNotice() async {
        let model = DescribeMixModel(planner: FakePlanner(.failure(DescribeMixNotice.refused)), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.refused))
        #expect(model.draft == nil)
    }

    @Test func noSongsShowsTheSongsNotice() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(named: ["Stromae"], name: "x"))), minimumSearchDisplay: .zero)
        model.sentence = Self.english + " Stromae"
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.nothingFound))
        #expect(DescribeMixNotice.nothingFound.errorDescription == String(localized: DescribeMixNotice.nothingFound.message))
        #expect(model.draft == nil)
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
        #expect(model.draft == nil)
    }

    @Test func namedArtistsStillMakeAMixWhenEverySearchFails() async {
        let sentence = Self.english + " like Stromae"
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(sentence: sentence, named: ["Stromae"]))), minimumSearchDisplay: .zero)
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .failure(SearchFailure()), "french night": .failure(SearchFailure())]
        searcher.named = ["Stromae": Self.namedArtist("S", songs: 3)]
        await model.start(searcher: searcher).value
        #expect(Set(model.draft?.songs.map(\.videoId) ?? []) == ["S1", "S2", "S3"])
        #expect(model.step == .describe(nil))
    }

    @Test func onePartialFailureStillBuildsAMix() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())), minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .failure(SearchFailure()), "french night": .success([Self.track("C", by: "C")])]
        await model.start(searcher: searcher).value
        #expect(model.draft?.songs.map(\.videoId) == ["C"])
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
        searcher.playlists = ["calm driving": .success([Self.track("A", by: "A")])]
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
        #expect(model.draft == nil)
        release.yield()
        await task.value
        #expect(model.draft != nil)
        #expect(model.rows.isEmpty)
    }

    @Test func fallbackSearchesRunOnlyWhenGroupsAreShort() async {
        let plan = Self.plan(
            sentence: "Calm music with French songs", searches: ["night driving"], languages: ["French"], mood: "calm"
        )
        #expect(plan.fallbackSearches == ["night driving"])
        let rich = FakeSearcher()
        rich.playlists = ["French calm": .success(Self.tracks("A", 30))]
        let model = DescribeMixModel(planner: FakePlanner(.success(plan)), minimumSearchDisplay: .zero)
        model.sentence = "Calm music with French songs"
        await model.start(searcher: rich).value
        #expect(!rich.searched.contains("night driving"))

        let poor = FakeSearcher()
        poor.playlists = ["French calm": .success(Self.tracks("A", 2)), "night driving": .success(Self.tracks("Z", 5))]
        await model.start(searcher: poor).value
        #expect(poor.searched.contains("night driving"))
        #expect(model.draft?.songs.count == 7)
    }

    @Test func fallbackRunsWhenTheLanguageCandidatesAreAllPlayedBefore() async {
        let sentence = "Calm music with French songs"
        let plan = Self.plan(sentence: sentence, searches: ["night driving"], languages: ["French"], mood: "calm")
        let model = DescribeMixModel(planner: FakePlanner(.success(plan)), minimumSearchDisplay: .zero)
        model.sentence = sentence
        let searcher = FakeSearcher()
        let french = Self.tracks("A", 30)
        searcher.playlists = ["French calm": .success(french), "night driving": .success(Self.tracks("Z", 30))]
        searcher.played = Dictionary(uniqueKeysWithValues: french.map { ($0.artists[0].id, 4.0) })
        await model.start(searcher: searcher).value
        #expect(searcher.searched.contains("night driving"))
        let picked = model.draft?.songs.map(\.videoId) ?? []
        #expect(picked.filter { $0.hasPrefix("A") }.count == 8)
        #expect(picked.filter { $0.hasPrefix("Z") }.count == 17)
    }

    @Test func prewarmOnOpenAndAfterARun() async {
        let planner = FakePlanner(.success(Self.plan()))
        let model = DescribeMixModel(planner: planner, minimumSearchDisplay: .zero)
        model.prewarm()
        #expect(planner.prewarms == 1)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.track("A", by: "A")])]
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
        #expect(model.draft == nil)
        #expect(model.sentence == Self.english)
    }

    @Test func aNewRunDropsTheOldOne() async {
        let slow = FakePlanner(.success(Self.plan(name: "Old")), delay: .seconds(30))
        let model = DescribeMixModel(planner: slow, minimumSearchDisplay: .zero)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.playlists = ["calm driving": .success([Self.track("A", by: "A")])]
        let first = model.start(searcher: searcher)
        slow.delay = nil
        slow.result = .success(Self.plan(name: "New"))
        let second = model.start(searcher: searcher)
        await first.value
        await second.value
        #expect(model.draft?.suggestedName == "New")
        #expect(model.step == .describe(nil))
    }
}
