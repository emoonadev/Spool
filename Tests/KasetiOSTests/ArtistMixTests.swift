import Foundation
import Testing

@testable import KasetiOS

@MainActor
struct ArtistMixTests {
    private static func songs(_ artist: String, _ count: Int) -> [Song] {
        (0 ..< count).map { index in
            Song(
                id: "\(artist)-\(index)", title: "\(artist) \(index)",
                artists: [Artist(id: "UC\(artist)", name: artist)],
                album: nil, duration: 200, thumbnailURL: nil, videoId: "\(artist)-\(index)"
            )
        }
    }

    @Test func historyArtistCountsRanksByAppearancesAndSkipsUnnavigableArtists() {
        let a = Artist(id: "UCa", name: "A")
        let b = Artist(id: "UCb", name: "B")
        let generated = Artist(id: "9F2C-hyphenated", name: "Generated")
        func song(_ id: String, _ artists: [Artist]) -> Song {
            Song(id: id, title: id, artists: artists, album: nil, duration: 200, thumbnailURL: nil, videoId: id)
        }
        let counts = ArtistMixBuilder.historyArtistCounts([
            song("1", [b]), song("2", [a, b]), song("3", [b, generated]), song("4", []), song("5", [a, b]),
        ])
        #expect(counts.map(\.artist.id) == ["UCb", "UCa"])
        #expect(counts.map(\.count) == [4, 2])
        #expect(ArtistMixBuilder.historyArtistCounts([]).isEmpty)
    }

    @Test func picksTheRequestedCountWithoutDuplicatesOrBackToBackArtists() {
        var generator = SeededGenerator(state: 1)
        let picked = ArtistMixBuilder.pickSongs(
            main: [Self.songs("A", 30), Self.songs("B", 30), Self.songs("C", 30)],
            similar: [], excluding: [], count: 25, using: &generator
        )
        #expect(picked.count == 25)
        #expect(Set(picked.map(\.videoId)).count == 25)
        for index in 1 ..< picked.count {
            #expect(picked[index].artists.first?.name != picked[index - 1].artists.first?.name)
        }
        // Every artist gets a fair share.
        let perArtist = Dictionary(grouping: picked) { $0.artists.first?.name ?? "" }.mapValues(\.count)
        #expect(perArtist.values.allSatisfy { (8 ... 9).contains($0) })
    }

    @Test func artistsWithFewSongsLeaveRoomToTheOthers() {
        var generator = SeededGenerator(state: 2)
        let picked = ArtistMixBuilder.pickSongs(
            main: [Self.songs("A", 3), Self.songs("B", 40)], similar: [], excluding: [], count: 20, using: &generator
        )
        #expect(picked.count == 20)
        #expect(picked.filter { $0.artists.first?.name == "A" }.count == 3)
    }

    @Test func recentlyPlayedSongsComeLastAndSimilarArtistsGetLess() {
        var generator = SeededGenerator(state: 3)
        let main = Self.songs("A", 10)
        let recent = Set(main.prefix(5).map(\.videoId))
        let picked = ArtistMixBuilder.pickSongs(
            main: [main], similar: [], excluding: recent, count: 5, using: &generator
        )
        #expect(picked.allSatisfy { !recent.contains($0.videoId) })

        var other = SeededGenerator(state: 4)
        let mixed = ArtistMixBuilder.pickSongs(
            main: [Self.songs("A", 40), Self.songs("B", 40)], similar: [Self.songs("S", 40)],
            excluding: [], count: 50, using: &other
        )
        let similarCount = mixed.filter { $0.artists.first?.name == "S" }.count
        #expect(similarCount > 0 && similarCount < mixed.count / 3)
    }

    @Test func settingsRoundTripThroughThePlaylistDescription() throws {
        let mix = ArtistMix(
            name: "Route",
            artists: [
                MixArtist(id: "MPLAUCabc", name: "עומר אדם", thumbnailURL: nil),
                MixArtist(id: "UCdef", name: "Eyal Golan, Jr.", thumbnailURL: nil),
            ],
            length: .short, includesSimilarArtists: true, skipsRecentlyPlayed: false
        )
        #expect(mix.artists[0].id == "UCabc")
        let description = ArtistMixMarker.description(for: mix)
        #expect(description.hasPrefix("Mix: עומר אדם, Eyal Golan, Jr. · Made with Kaset\n#kaset-mix "))

        let read = try #require(ArtistMixMarker.mix(from: description, playlistId: "PL1", title: "Route", thumbnailURL: nil))
        #expect(read.playlistId == "PL1")
        #expect(read.artists.map(\.id) == ["UCabc", "UCdef"])
        #expect(read.artists.map(\.name) == ["עומר אדם", "Eyal Golan, Jr."])
        #expect(read.length == .short && read.includesSimilarArtists && !read.skipsRecentlyPlayed)
        #expect(read.hasSameSelection(as: mix))
    }

    @Test func describedMixRoundTripsThroughTheDescription() throws {
        let sentence = "Calm \"night\" drive, très doux 🌙 / עברית"
        let mix = ArtistMix(name: "Night", artists: [], length: .long, sentence: sentence)
        let description = ArtistMixMarker.description(for: mix)
        #expect(description.hasPrefix("Described mix: “\(sentence)” · Made with Kaset\n#kaset-described {\"n\":50,\"q\":"))

        let read = try #require(ArtistMixMarker.mix(from: description, playlistId: "PL1", title: "Night", thumbnailURL: nil))
        #expect(read.sentence == sentence && read.isDescribed)
        #expect(read.length == .long && read.artists.isEmpty)
        #expect(read.playlistId == "PL1" && read.name == "Night")
        #expect(read.hasSameSelection(as: ArtistMix(name: "Other", artists: [], length: .long, skipsRecentlyPlayed: true, sentence: sentence)))
        #expect(ArtistMixMarker.mix(from: "#kaset-described {\"n\":25,\"q\":\"  \",\"v\":1}", playlistId: "PL1", title: "x", thumbnailURL: nil) == nil)
    }

    /// What 1.8 reads: only lines starting with the artist tag.
    @Test func describedDescriptionHasNoArtistMixLine() {
        let mix = ArtistMix(name: "N", artists: [], sentence: "songs about #kaset-mix\n#kaset-mix {}")
        let lines = ArtistMixMarker.description(for: mix).split(whereSeparator: \.isNewline)
        #expect(lines.count == 2)
        #expect(!lines.contains { $0.hasPrefix(ArtistMixMarker.tag) })
    }

    @Test func storedSentenceDropsAngleBrackets() {
        #expect(ArtistMixMarker.storableSentence("  <b>sad</b> songs\n ") == "bsad/b songs")
        let long = ArtistMixMarker.storableSentence(String(repeating: "a", count: 500))
        #expect(long.count == DescribeMixModel.maxLength)
        let description = ArtistMixMarker.description(for: ArtistMix(name: "N", artists: [], sentence: "<sad>"))
        #expect(!description.contains("<") && !description.contains(">"))
    }

    @Test func oldCacheWithoutSentenceDecodesAsAnArtistMix() throws {
        let cached = #"[{"name":"D","artists":[{"id":"UC1","name":"One"}],"length":"long"}]"#
        let decoded = try #require(JSONDecoder().decode([ArtistMix].self, from: Data(cached.utf8)).first)
        #expect(decoded.sentence == nil && !decoded.isDescribed)
        let saved = try JSONEncoder().encode(ArtistMix(name: "N", artists: [], sentence: "calm"))
        #expect(try JSONDecoder().decode(ArtistMix.self, from: saved).sentence == "calm")
    }

    @Test func aNewSentenceOrLengthChangesTheSelectionButARenameDoesNot() {
        let base = ArtistMix(name: "A", artists: [], length: .short, sentence: "calm")
        var renamed = base
        renamed.name = "B"
        #expect(renamed.hasSameSelection(as: base))
        var longer = base
        longer.length = .long
        #expect(!longer.hasSameSelection(as: base))
        var other = base
        other.sentence = "sad"
        #expect(!other.hasSameSelection(as: base))
    }

    @Test func aDescribedMixWithoutANameUsesTheStartOfItsSentence() {
        let sentence = String(repeating: "calm ", count: 20)
        let mix = ArtistMix(name: " ", artists: [], sentence: sentence)
        #expect(mix.displayName == String(repeating: "calm ", count: 8).trimmingCharacters(in: .whitespaces))
        #expect(mix.summary.contains(sentence))
    }

    @Test func regenerationIsBlockedForDescribedMixesWithoutAppleIntelligence() {
        let described = ArtistMix(playlistId: "PL1", name: "N", artists: [], sentence: "calm")
        let artists = ArtistMix(playlistId: "PL2", name: "A", artists: [MixArtist(id: "UC1", name: "One", thumbnailURL: nil)])
        for availability in [DescribeMixAvailability.ready, .off, .preparing, .hidden] {
            let blocked = ArtistMixLibrary.regenerationBlocker(for: described, availability: availability) != nil
            #expect(blocked == (availability != .ready))
            #expect(ArtistMixLibrary.regenerationBlocker(for: artists, availability: availability) == nil)
        }
    }

    @Test func describedCardShowsTheSentenceAndNoAuthors() {
        let entity = MixesShelf.entity(for: ArtistMix(playlistId: "PL1", name: "N", artists: [], sentence: "calm night"))
        #expect(entity.subtitle == ArtistMix(name: "N", artists: [], sentence: "calm night").summary)
        #expect(entity.subtitle?.contains("calm night") == true)
        #expect(entity.authorEntities.isEmpty)
    }

    // MARK: Changing a mix

    /// What the fake account holds and what was asked of it.
    @MainActor
    private final class Account {
        var description: String?
        var songIds: [String] = []
        var failing: Set<String> = []
        private(set) var writes: [String] = []

        func write(_ name: String) throws {
            if self.failing.contains(name) { throw Failure() }
            self.writes.append(name)
        }

        var access: MixPlaylistAccess {
            MixPlaylistAccess(
                description: { _ in self.description },
                songIds: { _ in self.songIds },
                replaceSongs: { _, ids in
                    try self.write("songs")
                    self.songIds = ids
                },
                rename: { _, _ in try self.write("name") },
                setDescription: { _, text in
                    try self.write("description")
                    self.description = text
                }
            )
        }
    }

    private struct Failure: Error {}

    private static let calm = ArtistMix(playlistId: "PL1", name: "N", artists: [], length: .short, sentence: "calm")

    private func library(
        _ account: Account, availability: DescribeMixAvailability = .ready,
        compose: @escaping ArtistMixLibrary.DescribedSongs = { _, _, _, _ in Self.songs("A", 3) }
    ) throws -> (ArtistMixLibrary, AppEnvironment) {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(try JSONEncoder().encode([Self.calm]), forKey: "mixes.cache")
        let library = ArtistMixLibrary(
            defaults: defaults, availability: { availability }, describedSongs: compose, playlists: { _ in account.access }
        )
        return (library, AppEnvironment(defaults: defaults))
    }

    @Test func regenerateNeedsAppleIntelligence() async throws {
        let account = Account()
        let (library, environment) = try self.library(account, availability: .off) { _, _, _, _ in
            Issue.record("composed without Apple Intelligence")
            return []
        }
        await #expect(throws: ArtistMixLibrary.MixError.needsAppleIntelligence) {
            try await library.regenerate(Self.calm, environment: environment)
        }
        #expect(account.writes.isEmpty)
    }

    @Test func aNewSentenceIsComposedBeforeAnythingIsWritten() async throws {
        var edited = Self.calm
        edited.sentence = "sad"
        edited.length = .long
        var asked: [String] = []
        let account = Account()
        let (library, environment) = try self.library(account) { sentence, length, avoiding, _ in
            asked.append("\(sentence) \(length.trackCount) \(avoiding.count)")
            throw DescribeMixNotice.nothingFound
        }
        await #expect(throws: ArtistMixLibrary.MixError.noSongs) {
            try await library.update(edited, from: Self.calm, environment: environment)
        }
        #expect(asked == ["sad 50 0"])
        #expect(account.writes.isEmpty)
        #expect(environment.libraryRevision == 0)
    }

    @Test func songsAreWrittenBeforeTheNameAndTheDescription() async throws {
        var edited = Self.calm
        edited.name = "Other"
        edited.sentence = "sad"
        let account = Account()
        let (library, environment) = try self.library(account)
        try await library.update(edited, from: Self.calm, environment: environment)
        #expect(account.writes == ["songs", "name", "description"])
        #expect(library.mix(forPlaylistId: "PL1")?.sentence == "sad")
        #expect(environment.libraryRevision == 1)
    }

    @Test func aFailedSongReplaceLeavesTheDescriptionAlone() async throws {
        var edited = Self.calm
        edited.name = "Other"
        edited.sentence = "sad"
        let account = Account()
        account.failing = ["songs"]
        let (library, environment) = try self.library(account)
        await #expect(throws: Failure.self) {
            try await library.update(edited, from: Self.calm, environment: environment)
        }
        #expect(account.writes.isEmpty)
        let cached = library.mix(forPlaylistId: "PL1")
        #expect(cached?.sentence == "calm" && cached?.name == "N")
        #expect(!library.isBusy(Self.calm))
    }

    @Test func aFailedDescriptionKeepsTheCacheOnWhatWasWritten() async throws {
        var edited = Self.calm
        edited.name = "Other"
        edited.sentence = "sad"
        let account = Account()
        account.failing = ["description"]
        let (library, environment) = try self.library(account)
        await #expect(throws: Failure.self) {
            try await library.update(edited, from: Self.calm, environment: environment)
        }
        #expect(account.writes == ["songs", "name"])
        let cached = library.mix(forPlaylistId: "PL1")
        #expect(cached?.name == "Other" && cached?.sentence == "calm")
        #expect(environment.libraryRevision == 1)
    }

    /// Another device changed the sentence: this one's cache must not write the old one back.
    @Test func renameAndRegenerateUseTheSettingsTheAccountHolds() async throws {
        var elsewhere = Self.calm
        elsewhere.sentence = "jazz"
        elsewhere.length = .long
        let account = Account()
        account.description = ArtistMixMarker.description(for: elsewhere)
        var asked: [String] = []
        let (library, environment) = try self.library(account) { sentence, length, _, _ in
            asked.append("\(sentence) \(length.trackCount)")
            return Self.songs("A", 3)
        }
        var renamed = Self.calm
        renamed.name = "Other"
        try await library.update(renamed, from: Self.calm, environment: environment)
        #expect(account.writes == ["name", "description"])
        let written = ArtistMixMarker.mix(from: account.description, playlistId: "PL1", title: "", thumbnailURL: nil)
        #expect(written?.sentence == "jazz" && written?.length == .long)
        try await library.regenerate(Self.calm, environment: environment)
        #expect(asked == ["jazz 50"])
        #expect(library.mix(forPlaylistId: "PL1")?.sentence == "jazz")
    }

    @Test func aSecondRunOnTheSameMixIsIgnored() async throws {
        let account = Account()
        let (gate, release) = AsyncStream.makeStream(of: Void.self)
        var composed = 0
        let (library, environment) = try self.library(account) { _, _, _, _ in
            composed += 1
            for await _ in gate { break }
            return Self.songs("A", 3)
        }
        let first = Task { try await library.regenerate(Self.calm, environment: environment) }
        while composed == 0 { await Task.yield() }
        #expect(library.isBusy(Self.calm))
        try await library.regenerate(Self.calm, environment: environment)
        await #expect(throws: ArtistMixLibrary.MixError.busy) {
            try await library.update(Self.calm, from: Self.calm, environment: environment)
        }
        release.finish()
        try await first.value
        #expect(composed == 1)
        #expect(account.writes == ["songs"])
        #expect(!library.isBusy(Self.calm))
    }

    private static func entries(_ ids: [String]) -> [Song] {
        ids.map { Song(id: $0, title: $0, artists: [], videoId: $0, playlistSetVideoId: "set-" + $0) }
    }

    @Test func newSongsAreAddedBeforeTheOldEntriesAreRemoved() async throws {
        var sent: [[[String: String]]] = []
        // "b" stays in the playlist: it is added again, and only its old entry removed.
        try await YTMusicClient.swapSongs(Self.entries(["a", "b"]), for: ["c", "b"]) { actions in
            sent.append(actions)
            return ["status": "STATUS_SUCCEEDED"]
        }
        #expect(sent.count == 2)
        #expect(sent.first == ["c", "b"].map {
            ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0, "dedupeOption": "DEDUPE_OPTION_SKIP"]
        })
        #expect(sent.last == ["a", "b"].map {
            ["action": "ACTION_REMOVE_VIDEO", "removedVideoId": $0, "setVideoId": "set-" + $0]
        })
    }

    @Test(arguments: [true, false])
    func aFailedAddRemovesNothing(throwing: Bool) async {
        var requests = 0
        await #expect(throws: (any Error).self) {
            try await YTMusicClient.swapSongs(Self.entries(["a"]), for: ["c"]) { _ in
                requests += 1
                if throwing { throw Failure() }
                // A refusal that answers HTTP 200.
                return ["status": "STATUS_FAILED"]
            }
        }
        #expect(requests == 1)
    }

    @Test func anEmptyListNeverEmptiesThePlaylist() async throws {
        try await YTMusicClient.swapSongs(Self.entries(["a"]), for: []) { _ in
            Issue.record("sent an edit")
            return [:]
        }
    }

    @Test func ordinaryPlaylistsAreNotMixes() {
        #expect(ArtistMixMarker.mix(from: nil, playlistId: "PL1", title: "x", thumbnailURL: nil) == nil)
        #expect(ArtistMixMarker.mix(from: "My road trip songs", playlistId: "PL1", title: "x", thumbnailURL: nil) == nil)
        #expect(ArtistMixMarker.mix(from: "#kaset-mix {broken", playlistId: "PL1", title: "x", thumbnailURL: nil) == nil)
        #expect(ArtistMixMarker.mix(from: "#kaset-mix {\"v\":1,\"a\":[],\"n\":50,\"s\":false,\"r\":true}", playlistId: "PL1", title: "x", thumbnailURL: nil) == nil)
    }

    @Test func renamingKeepsTheSelectionButNewArtistsChangeIt() {
        let base = ArtistMix(name: "A", artists: [MixArtist(id: "UC1", name: "One", thumbnailURL: nil)])
        var renamed = base
        renamed.name = "B"
        #expect(renamed.hasSameSelection(as: base))
        var more = base
        more.artists.append(MixArtist(id: "UC2", name: "Two", thumbnailURL: nil))
        #expect(!more.hasSameSelection(as: base))
        #expect(more.displayName == "B" || more.displayName == "A")
        #expect(ArtistMix(name: " ", artists: more.artists).displayName == "One & Two")
    }

    /// Owned playlists wrap the header in `musicEditablePlaylistDetailHeaderRenderer`, and
    /// YouTube turns `#kaset-mix` into a separate (hashtag) run.
    @Test(.tags(.parser), arguments: [
        (ArtistMix(name: "Route", artists: [MixArtist(id: "UC1", name: "One", thumbnailURL: nil)]), ArtistMixMarker.tag),
        (ArtistMix(name: "Route", artists: [], sentence: "calm night drive"), ArtistMixMarker.describedTag),
    ]) func theMixIsReadBackFromAnOwnedPlaylistPage(mix: ArtistMix, tag: String) throws {
        let description = ArtistMixMarker.description(for: mix)
        let parts = description.components(separatedBy: tag)
        let runs: [[String: Any]] = [
            ["text": parts[0]],
            ["text": tag.trimmingCharacters(in: .whitespaces), "navigationEndpoint": ["browseEndpoint": ["browseId": "FEhashtag"]]],
            ["text": " " + parts[1]],
        ]
        let header: [String: Any] = [
            "musicEditablePlaylistDetailHeaderRenderer": [
                "header": [
                    "musicResponsiveHeaderRenderer": [
                        "title": ["runs": [["text": "Route"]]],
                        "description": ["musicDescriptionShelfRenderer": ["description": ["runs": runs]]],
                    ],
                ],
            ],
        ]
        let data: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [["tabRenderer": ["content": ["sectionListRenderer": ["contents": [header]]]]]],
                ],
            ],
        ]
        let detail = PlaylistParser.parsePlaylistWithContinuation(data, playlistId: "PL1").detail
        let read = try #require(ArtistMixMarker.mix(from: detail.description, playlistId: "PL1", title: detail.title, thumbnailURL: nil))
        #expect(read.artists.map(\.id) == mix.artists.map(\.id))
        #expect(read.sentence == mix.sentence)
    }

    @Test func discoveriesAreThirtyPercentFromBeyondThePopularSongs() {
        var generator = SeededGenerator(state: 5)
        // Songs come ranked by popularity: index 40 and later are the lesser-known ones.
        let artists = [Self.songs("A", 70), Self.songs("B", 70)]
        let deep = Set(artists.flatMap { $0.dropFirst(ArtistMixBuilder.poolSize) }.map(\.videoId))
        let picked = ArtistMixBuilder.pickSongs(
            main: artists, similar: [], excluding: [], count: 50, discoveryShare: 0.3, using: &generator
        )
        #expect(picked.count == 50)
        #expect(Set(picked.map(\.videoId)).count == 50)
        #expect(picked.filter { deep.contains($0.videoId) }.count == 15)
        // Spread out, not bunched at one end.
        let firstHalf = picked.prefix(25).filter { deep.contains($0.videoId) }.count
        #expect((5 ... 10).contains(firstHalf))

        var other = SeededGenerator(state: 6)
        let off = ArtistMixBuilder.pickSongs(main: artists, similar: [], excluding: [], count: 50, using: &other)
        #expect(off.allSatisfy { !deep.contains($0.videoId) })
    }

    @Test func withoutDeepCutsTheMixIsFilledWithPopularSongs() {
        var generator = SeededGenerator(state: 7)
        let picked = ArtistMixBuilder.pickSongs(
            main: [Self.songs("A", 30), Self.songs("B", 30)], similar: [], excluding: [], count: 25,
            discoveryShare: 1, using: &generator
        )
        #expect(picked.count == 25)
    }

    @Test func discoveryPercentSurvivesTheDescriptionAndOldDescriptionsStillRead() throws {
        let mix = ArtistMix(name: "D", artists: [MixArtist(id: "UC1", name: "One", thumbnailURL: nil)], discoveryPercent: 70)
        let read = try #require(ArtistMixMarker.mix(from: ArtistMixMarker.description(for: mix), playlistId: "PL1", title: "D", thumbnailURL: nil))
        #expect(read.discoveryPercent == 70)
        let old = "#kaset-mix {\"a\":[[\"UC1\",\"One\"]],\"n\":50,\"r\":true,\"s\":false,\"v\":1}"
        let legacy = try #require(ArtistMixMarker.mix(from: old, playlistId: "PL1", title: "D", thumbnailURL: nil))
        #expect(legacy.discoveryPercent == 0)
        // The former on/off toggle reads as 30 %.
        let toggled = "#kaset-mix {\"a\":[[\"UC1\",\"One\"]],\"d\":true,\"n\":50,\"r\":true,\"s\":false,\"v\":1}"
        #expect(ArtistMixMarker.mix(from: toggled, playlistId: "PL1", title: "D", thumbnailURL: nil)?.discoveryPercent == 30)
        // Copies saved before the option existed, or with the toggle, still load.
        let cached = #"[{"name":"D","artists":[{"id":"UC1","name":"One"}],"length":"long","includesSimilarArtists":false,"skipsRecentlyPlayed":true}]"#
        let decoded = try JSONDecoder().decode([ArtistMix].self, from: Data(cached.utf8))
        #expect(decoded.first?.discoveryPercent == 0)
        let cachedToggle = #"[{"name":"D","artists":[{"id":"UC1","name":"One"}],"includesDiscoveries":true}]"#
        #expect(try JSONDecoder().decode([ArtistMix].self, from: Data(cachedToggle.utf8)).first?.discoveryPercent == 30)
    }

    @Test func fullDiscoveriesTakeOnlyLesserKnownSongs() {
        var generator = SeededGenerator(state: 8)
        let artists = [Self.songs("A", 70), Self.songs("B", 70)]
        let deep = Set(artists.flatMap { $0.dropFirst(ArtistMixBuilder.poolSize) }.map(\.videoId))
        let picked = ArtistMixBuilder.pickSongs(
            main: artists, similar: [], excluding: [], count: 50, discoveryShare: 1, using: &generator
        )
        #expect(picked.count == 50)
        #expect(picked.filter { deep.contains($0.videoId) }.count == 50)
    }
}
