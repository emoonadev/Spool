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
    var songs: [String: Result<[MixArtist], any Error>] = [:]
    var named: [String: MixArtist] = [:]
    var played: [String: Double] = [:]
    weak var model: DescribeMixModel?
    private(set) var rowsWhenRanking: [DescribeMixModel.ProgressRow] = []

    func loadListening() async {}

    func songArtists(for query: String) async throws -> [MixArtist] {
        try (self.songs[query] ?? .success([])).get()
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
        name: String = "Night Drive", discoveries: Bool = false, shortMix: Bool = false,
        similar: Bool = false, skip: Bool = true
    ) -> DescribedMixPlan {
        DescribedMixPlan(
            sentence: sentence, searches: searches, namedArtists: named, name: name,
            discoveries: discoveries, shortMix: shortMix, similarArtists: similar, skipRecentlyPlayed: skip
        )
    }

    // MARK: Plan

    @Test func planCleansSearchesAndNames() {
        let plan = Self.plan(
            searches: ["Chill French", "chill french ", "", "  ", "a", "b", "c", "d", "e", "f"],
            name: "  " + String(repeating: "x", count: 60) + "  "
        )
        #expect(plan.searches == ["Chill French", "a", "b", "c", "d", "e"])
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
        let tuned = Self.plan(discoveries: true, shortMix: true, similar: true, skip: false).mix(with: artists)
        #expect(tuned.discoveryPercent == ArtistMix.legacyDiscoveryPercent)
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
        let model = DescribeMixModel(planner: planner)
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.model = model
        searcher.songs = ["calm driving": .success([Self.artist("A"), Self.artist("B")]), "french night": .success([Self.artist("C")])]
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
        let model = DescribeMixModel(planner: planner)
        model.sentence = "מוזיקה רגועה לנהיגה בלילה, בעברית ובצרפתית"
        await model.start(searcher: FakeSearcher()).value
        #expect(planner.calls == 0)
        #expect(model.step == .describe(.unsupportedLanguage))
        #expect(model.generated == nil)
    }

    @Test func refusalShowsTheNotice() async {
        let model = DescribeMixModel(planner: FakePlanner(.failure(DescribeMixNotice.refused)))
        model.sentence = Self.english
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.refused))
        #expect(model.generated == nil)
    }

    @Test func nothingResolvedShowsNothingFound() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(named: ["Stromae"], name: "x"))))
        model.sentence = Self.english + " Stromae"
        await model.start(searcher: FakeSearcher()).value
        #expect(model.step == .describe(.nothingFound))
        #expect(model.generated == nil)
    }

    @Test func allSearchesFailingShowsTheFailure() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())))
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.songs = ["calm driving": .failure(SearchFailure()), "french night": .failure(SearchFailure())]
        await model.start(searcher: searcher).value
        guard case .failed = model.step else {
            Issue.record("expected failed, got \(model.step)")
            return
        }
        #expect(model.generated == nil)
    }

    @Test func namedArtistsStillMakeAMixWhenEverySearchFails() async {
        let sentence = Self.english + " like Stromae"
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan(sentence: sentence, named: ["Stromae"]))))
        model.sentence = sentence
        let searcher = FakeSearcher()
        searcher.songs = ["calm driving": .failure(SearchFailure()), "french night": .failure(SearchFailure())]
        searcher.named = ["Stromae": Self.artist("S")]
        await model.start(searcher: searcher).value
        #expect(model.generated?.mix.artists.map(\.id) == ["S"])
        #expect(model.step == .describe(nil))
    }

    @Test func onePartialFailureStillBuildsAMix() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan())))
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.songs = ["calm driving": .failure(SearchFailure()), "french night": .success([Self.artist("C")])]
        await model.start(searcher: searcher).value
        #expect(model.generated?.mix.artists.map(\.id) == ["C"])
        #expect(model.step == .describe(nil))
    }

    @Test func stopIsNotAFailure() async {
        let model = DescribeMixModel(planner: FakePlanner(.success(Self.plan()), delay: .seconds(30)))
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
        let model = DescribeMixModel(planner: slow)
        model.sentence = Self.english
        let searcher = FakeSearcher()
        searcher.songs = ["calm driving": .success([Self.artist("A")])]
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
