import Foundation

/// The tracks of one playlist a query found.
struct DescribedMixSource: Sendable {
    let playlistId: String
    let title: String
    let query: String
    let tracks: [Song]
}

/// An artist the sentence names, with their most popular songs (most popular first).
struct DescribedMixNamedArtist: Sendable {
    let artist: MixArtist
    let songs: [Song]
}

/// A song found on one or more playlists of a language group, with what ranks it.
struct DescribedMixCandidate: Equatable, Sendable {
    let song: Song
    /// The primary credited artist.
    let artist: MixArtist
    /// The same song in another version has the same key.
    let key: String
    var playlistIds: Set<String>
    /// Sum of the playlists' weights (1, or `DescribedMixSongPicker.offTopicWeight`).
    var weight: Double
    /// 1 = first track of a playlist, towards 0 at its end.
    var bestPosition: Double
}

/// Picks a described mix's songs from the playlists its searches found: named artists' share first, an even share per language, most-covered songs likely first but different on every run, no repeats, few songs from artists the user already plays.
@MainActor
enum DescribedMixSongPicker {
    /// What a playlist whose title shares no word with its query counts for.
    static let offTopicWeight = 0.4
    /// A named artist's songs are taken from this many of their most popular ones.
    static let namedPool = 15
    /// Words in a title that mark an altered version of a song.
    private static let variantMarks = ["sped up", "speed up", "slowed", "nightcore", "8d audio", "karaoke", "reverb"]

    // MARK: - Candidates

    /// The songs of the playlists that a mix can take, each version once, in order of first appearance.
    static func candidates(_ sources: [DescribedMixSource], languageCode: String?) -> [DescribedMixCandidate] {
        var seenPlaylists = Set<String>()
        var byKey: [String: DescribedMixCandidate] = [:]
        var order: [String] = []
        for source in sources where seenPlaylists.insert(source.playlistId).inserted {
            let weight = Self.isRelevant(playlistTitle: source.title, query: source.query) ? 1 : Self.offTopicWeight
            for (index, song) in source.tracks.enumerated() {
                guard song.isPlayable, song.musicVideoType != .ugc, song.musicVideoType != .podcastEpisode,
                      let artist = song.artists.first(where: { $0.hasNavigableId && $0.profileKind == .artist }),
                      !Self.isVariant(song.title)
                else { continue }
                if let languageCode, DescribedMixLanguages.isClearlyOtherLanguage(song.title, languageCode: languageCode) {
                    continue
                }
                let primary = MixArtist(artist)
                let key = Self.songKey(title: song.title, artistId: primary.id)
                let position = 1 - Double(index) / Double(max(source.tracks.count, 1))
                if var existing = byKey[key] {
                    if existing.playlistIds.insert(source.playlistId).inserted { existing.weight += weight }
                    existing.bestPosition = max(existing.bestPosition, position)
                    byKey[key] = existing
                } else {
                    byKey[key] = DescribedMixCandidate(
                        song: song, artist: primary, key: key, playlistIds: [source.playlistId],
                        weight: weight, bestPosition: position
                    )
                    order.append(key)
                }
            }
        }
        return order.compactMap { byKey[$0] }
    }

    /// Whether a title marks an altered version (sped up, slowed, karaoke...).
    static func isVariant(_ title: String) -> Bool {
        let normalized = ArtistListening.normalized(title).lowercased()
        return Self.variantMarks.contains { normalized.contains($0) }
    }

    /// The same for "Voilà (Live)", "Voilà - Remastered 2011" and "Voilà [Official Video]" by one artist.
    static func songKey(title: String, artistId: String) -> String {
        var base = ArtistListening.normalized(title).lowercased()
        base = base.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        if let dash = base.range(of: " - ") { base = String(base[..<dash.lowerBound]) }
        var words = Self.words(base)
        // A title that is only a bracket ("(Intro)") would otherwise match every other one.
        if words.isEmpty { words = [ArtistListening.normalized(title).lowercased()] }
        return words.joined(separator: " ") + "|" + artistId
    }

    /// Whether a playlist's title shares a word with the query that found it; filler words and language names do not count, and a query with nothing else is always relevant.
    static func isRelevant(playlistTitle: String, query: String) -> Bool {
        let wanted = Self.words(ArtistListening.normalized(query).lowercased()).filter {
            !DescribedMixPlan.fillerWords.contains($0) && DescribedMixLanguages.named(in: $0).isEmpty
        }
        guard !wanted.isEmpty else { return true }
        let title = Self.words(ArtistListening.normalized(playlistTitle).lowercased())
        return wanted.contains { word in
            title.contains { ($0.hasPrefix(word) && word.count >= 3) || (word.hasPrefix($0) && $0.count >= 4) }
        }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    // MARK: - Pick

    /// Most songs one artist can have in a mix of `count`.
    static func maxPerArtist(count: Int) -> Int {
        count <= ArtistMix.Length.short.trackCount ? 2 : 3
    }

    /// Songs each named artist gets: 40 % of the mix shared between them, from 2 to 6 each.
    static func namedShare(count: Int, namedCount: Int) -> Int {
        min(max(Int(0.4 * Double(count)) / max(namedCount, 1), 2), 6)
    }

    /// Most songs that can be by artists the user played before: a third of the mix.
    static func playedBudget(count: Int) -> Int {
        Int((Double(count) / 3).rounded())
    }

    /// Songs the groups can still give within the caps (decides whether the fallback runs).
    static func pickableCount(_ groups: [[DescribedMixCandidate]], familiarity: [String: Double], count: Int) -> Int {
        var keys = Set<String>()
        var perArtist: [String: Int] = [:]
        for candidate in groups.joined() where keys.insert(candidate.key).inserted {
            perArtist[candidate.artist.id, default: 0] += 1
        }
        var fresh = 0
        var played = 0
        for (id, songs) in perArtist {
            let usable = min(songs, Self.maxPerArtist(count: count))
            if (familiarity[id] ?? 0) > 0 { played += usable } else { fresh += usable }
        }
        return fresh + min(played, Self.playedBudget(count: count))
    }

    /// - Parameters:
    ///   - named: artists the sentence names, with their songs.
    ///   - groups: each language group's candidates.
    ///   - fallback: candidates of the language-less queries, used only for slots the groups cannot fill.
    ///   - familiarity: listening weight by artist id (0 or missing = never played).
    ///   - recent: video ids played recently, taken only when nothing else is left.
    ///   - avoiding: video ids picked last, taken before the recent ones when songs run out.
    static func pick(
        named: [DescribedMixNamedArtist], groups: [[DescribedMixCandidate]], fallback: [DescribedMixCandidate],
        familiarity: [String: Double], recent: Set<String>, avoiding: Set<String>, count: Int,
        using generator: inout some RandomNumberGenerator
    ) -> [Song] {
        let groups = groups.map { Self.sampled($0, using: &generator) }
        let fallback = Self.sampled(fallback, using: &generator)
        // What may not be taken yet, pass after pass.
        let passes = [recent.union(avoiding), recent, []]

        var seen = Set<String>()
        let named = named.filter { seen.insert($0.artist.id).inserted }
        var state = PickState(
            namedIds: seen, namedShare: Self.namedShare(count: count, namedCount: named.count),
            maxPerArtist: Self.maxPerArtist(count: count), familiarity: familiarity,
            budget: Self.playedBudget(count: count)
        )

        // 1. The named artists first, one song each in turn; new songs before recent ones.
        let pools = named.map { entry in
            let pool = entry.songs.prefix(Self.namedPool).filter(\.isPlayable).shuffled(using: &generator)
            var ordered: [Song] = []
            for excluded in passes {
                ordered += pool.filter { song in !excluded.contains(song.videoId) && !ordered.contains { $0.videoId == song.videoId } }
            }
            return (id: entry.artist.id, songs: ordered)
        }
        var namedSongs: [Song] = []
        var progress = true
        while progress {
            progress = false
            for pool in pools where namedSongs.count < count {
                if let song = pool.songs.first(where: {
                    state.take(key: Self.songKey(title: $0.title, artistId: pool.id), videoId: $0.videoId, artistId: pool.id)
                }) {
                    namedSongs.append(song)
                    progress = true
                }
            }
        }

        // 2. The other slots are split evenly over the groups, the remainder to the first ones.
        let slots = count - namedSongs.count
        var quotas = groups.indices.map { slots / groups.count + ($0 < slots % groups.count ? 1 : 0) }
        var picked: [Song] = []
        for excluded in passes {
            func next(_ list: [DescribedMixCandidate]) -> Bool {
                guard let candidate = list.first(where: {
                    !excluded.contains($0.song.videoId)
                        && state.take(key: $0.key, videoId: $0.song.videoId, artistId: $0.artist.id)
                }) else { return false }
                picked.append(candidate.song)
                return true
            }
            // In rounds, one song per group while its share lasts.
            var progress = true
            while progress {
                progress = false
                for index in groups.indices where quotas[index] > 0 && picked.count < slots {
                    if next(groups[index]) {
                        quotas[index] -= 1
                        progress = true
                    }
                }
            }
            // 3. Slots a group could not fill go to the other groups in turn, then to the fallback.
            progress = true
            while progress, picked.count < slots {
                progress = false
                for list in groups where picked.count < slots {
                    if next(list) { progress = true }
                }
            }
            while picked.count < slots, next(fallback) {}
        }

        // 4. Listening order: the named songs spread through the others.
        return ArtistMixBuilder.separatingRepeats(ArtistMixBuilder.spreading(namedSongs, into: picked))
    }

    /// Weighted random order (Efraimidis-Spirakis): songs in more relevant playlists, and higher in them, usually come first, and every run differs.
    private static func sampled(
        _ candidates: [DescribedMixCandidate], using generator: inout some RandomNumberGenerator
    ) -> [DescribedMixCandidate] {
        candidates
            .map { candidate in
                let weight = candidate.weight * candidate.weight * (1 + 0.5 * candidate.bestPosition)
                let uniform = 1 - Double.random(in: 0 ..< 1, using: &generator)
                return (candidate: candidate, rank: log(uniform) / weight)
            }
            .sorted { $0.rank > $1.rank }
            .map(\.candidate)
    }

    /// What one pick has taken so far, and the caps that apply to the next song.
    private struct PickState {
        let namedIds: Set<String>
        let namedShare: Int
        let maxPerArtist: Int
        let familiarity: [String: Double]
        /// Songs by played-before artists still allowed.
        var budget: Int
        private var keys = Set<String>()
        private var videoIds = Set<String>()
        private var perArtist: [String: Int] = [:]

        init(namedIds: Set<String>, namedShare: Int, maxPerArtist: Int, familiarity: [String: Double], budget: Int) {
            self.namedIds = namedIds
            self.namedShare = namedShare
            self.maxPerArtist = maxPerArtist
            self.familiarity = familiarity
            self.budget = budget
        }

        /// Records the song and returns true, unless it repeats one or its artist is at a limit. Named artists have their own cap and do not use the budget.
        mutating func take(key: String, videoId: String, artistId: String) -> Bool {
            let isNamed = self.namedIds.contains(artistId)
            let usesBudget = !isNamed && (self.familiarity[artistId] ?? 0) > 0
            guard !self.keys.contains(key), !self.videoIds.contains(videoId),
                  self.perArtist[artistId, default: 0] < (isNamed ? self.namedShare : self.maxPerArtist),
                  !usesBudget || self.budget > 0
            else { return false }
            self.keys.insert(key)
            self.videoIds.insert(videoId)
            self.perArtist[artistId, default: 0] += 1
            if usesBudget { self.budget -= 1 }
            return true
        }
    }
}
