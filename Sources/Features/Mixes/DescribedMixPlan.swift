import Foundation
import NaturalLanguage

/// The queries for one requested language (nil = the sentence names none), searched and ranked together.
struct DescribedMixSearchGroup: Equatable, Sendable {
    let languageCode: String?
    let queries: [String]
}

/// What Apple Intelligence understood from a mix description, cleaned up: the playlist searches to run (grouped by language), the artists the sentence names, a name and the options.
struct DescribedMixPlan: Equatable, Sendable {
    static let maxSearches = 4
    static let maxFallbackSearches = 2
    static let maxNamedArtists = 5
    static let maxNameLength = 40
    /// Most words a named artist can have: longer values are descriptions, not names.
    private static let maxNamedArtistWords = 4
    /// Words that do not tell two playlist queries apart ("90s rock playlist" and "90s rock mix").
    private static let fillerWords: Set<String> = [
        "playlist", "playlists", "mix", "music", "songs", "song", "for", "a", "an", "the", "of", "vibes", "tunes",
    ]

    /// The queries by requested language, each group searched and ranked together.
    let groups: [DescribedMixSearchGroup]
    /// Queries that name no requested language, searched only when the groups find too few artists.
    let fallbackSearches: [String]
    let namedArtists: [String]
    let name: String
    let shortMix: Bool
    let similarArtists: Bool
    let skipRecentlyPlayed: Bool

    /// Every group query, one group after the other in turn (each group's first, then each second...): the order of the progress rows.
    var searchSlots: [(group: Int, query: String)] {
        var slots: [(group: Int, query: String)] = []
        var round = 0
        while self.groups.contains(where: { round < $0.queries.count }) {
            for (index, group) in self.groups.enumerated() where round < group.queries.count {
                slots.append((index, group.queries[round]))
            }
            round += 1
        }
        return slots
    }

    /// The group queries in progress-row order.
    var searches: [String] { self.searchSlots.map(\.query) }

    /// Groups the queries by song language (the language's mood query first, then the model's queries that name it, else its topic), and keeps a named artist only when `sentence` contains it and it is a real name, not a language or a mood.
    init(
        sentence: String, searches: [String], songLanguages: [String], mood: String, namedArtists: [String],
        name: String, shortMix: Bool, similarArtists: Bool, skipRecentlyPlayed: Bool
    ) {
        let normalizedSentence = ArtistListening.normalized(sentence)
        let trimmedMood = mood.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMood = !trimmedMood.isEmpty && ArtistListening.normalized(trimmedMood) != "none"
        let languages = DescribedMixLanguages.resolve(songLanguages, sentence: sentence)
        let modelSearches = searches.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if languages.isEmpty {
            self.groups = [DescribedMixSearchGroup(languageCode: nil, queries: Self.composed(modelSearches, limit: Self.maxSearches))]
            self.fallbackSearches = []
        } else {
            (self.groups, self.fallbackSearches) = Self.languageGroups(
                languages: languages, modelSearches: modelSearches, mood: hasMood ? trimmedMood : nil
            )
        }

        let notNames = Set(
            DescribedMixLanguages.allNames(of: songLanguages) + languages.flatMap(DescribedMixLanguages.normalizedNames(of:)) + [ArtistListening.normalized(trimmedMood), "none", "unknown"]
        )
        self.namedArtists = Array(
            Self.cleaned(namedArtists)
                .filter { name in
                    let normalized = ArtistListening.normalized(name)
                    return normalizedSentence.contains(normalized)
                        && !notNames.contains(normalized)
                        && name.split(separator: " ").count <= Self.maxNamedArtistWords
                }
                .prefix(Self.maxNamedArtists)
        )
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.shortMix = shortMix
        self.similarArtists = similarArtists
        self.skipRecentlyPlayed = skipRecentlyPlayed
    }

    private static func cleaned(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(ArtistListening.normalized($0)).inserted }
    }

    /// The words that tell a query apart: normalized, without filler words, sorted. Empty when nothing is left.
    private static func wordKey(_ query: String) -> String {
        ArtistListening.normalized(query).split(separator: " ")
            .map(String.init).filter { !Self.fillerWords.contains($0) }.sorted().joined(separator: " ")
    }

    /// Drops empty queries and those with the same words as an earlier one, and caps them.
    private static func composed(_ queries: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        let kept = queries.filter { query in
            let key = Self.wordKey(query)
            return !key.isEmpty && seen.insert(key).inserted
        }
        return Array(kept.prefix(limit))
    }

    /// One group per language, sharing `maxSearches` in turn; the model's queries that name no language are the fallback.
    private static func languageGroups(
        languages: [String], modelSearches: [String], mood: String?
    ) -> ([DescribedMixSearchGroup], [String]) {
        let names = languages.map(DescribedMixLanguages.normalizedNames(of:))
        let moodKey = mood.map(Self.wordKey) ?? ""
        var named = [[String]](repeating: [], count: languages.count)
        var unnamed: [String] = []
        for query in modelSearches {
            let normalized = ArtistListening.normalized(query)
            if let index = names.firstIndex(where: { $0.contains { normalized.contains($0) } }) {
                // A query that is only the language ("Hebrew") adds nothing to the mood query.
                var rest = normalized
                for name in names[index] { rest = rest.replacingOccurrences(of: name, with: " ") }
                if !Self.wordKey(rest).isEmpty { named[index].append(query) }
            } else {
                unnamed.append(query)
            }
        }
        // The topic ("night driving") is the first query that names no language and is not just the mood.
        let topic = unnamed.first { query in
            let key = Self.wordKey(query)
            return !key.isEmpty && key != moodKey
        }
        var queues = languages.enumerated().map { index, code -> [String] in
            let english = DescribedMixLanguages.englishName(of: code)
            var queue = ["\(english) \(mood ?? "music")"] + named[index]
            if named[index].isEmpty, let topic { queue.append("\(english) \(topic)") }
            return queue
        }
        var groups = languages.map { (code: $0, queries: [String]()) }
        var seen = Set<String>()
        var total = 0
        while total < Self.maxSearches, queues.contains(where: { !$0.isEmpty }) {
            for index in queues.indices where total < Self.maxSearches {
                while !queues[index].isEmpty {
                    let query = queues[index].removeFirst()
                    let key = Self.wordKey(query)
                    if !key.isEmpty, seen.insert(key).inserted {
                        groups[index].queries.append(query)
                        total += 1
                        break
                    }
                }
            }
        }
        return (
            groups.map { DescribedMixSearchGroup(languageCode: $0.code, queries: $0.queries) },
            Self.composed(unnamed, limit: Self.maxFallbackSearches)
        )
    }

    /// The unsaved mix for the editor: short or long, no discoveries (the editor's slider sets them), no playlist yet.
    func mix(with artists: [MixArtist]) -> ArtistMix {
        ArtistMix(
            playlistId: nil, name: self.name, artists: artists,
            length: self.shortMix ? .short : .long,
            includesSimilarArtists: self.similarArtists,
            skipsRecentlyPlayed: self.skipRecentlyPlayed,
            discoveryPercent: 0
        )
    }
}

/// Turns the model's song languages into language codes, dropping unknown values and the sentence's own language unless the sentence names it.
enum DescribedMixLanguages {
    static let maxLanguages = 3
    /// Share of a playlist's song titles that must be in the language for the playlist to count.
    static let minimumShare = 0.4
    /// Most song titles looked at to decide a playlist's language.
    private static let maxTitles = 60
    private static let english = Locale(identifier: "en")

    /// Codes ("he") of the languages the model listed, then those the sentence names itself (the model sometimes forgets them), deduped.
    static func resolve(_ names: [String], sentence: String) -> [String] {
        let own = DescribeMixLanguageGate.dominantLanguageCode(of: sentence).map(Self.canonical)
        let normalizedSentence = ArtistListening.normalized(sentence)
        var result: [String] = []
        for code in self.codes(names) {
            guard self.english.localizedString(forLanguageCode: code) != nil else { continue }
            // The sentence's own language counts only when the sentence names it.
            if Self.canonical(code) == own, !self.normalizedNames(of: code).contains(where: { normalizedSentence.contains($0) }) { continue }
            // Folded codes, so "nb" from the model and "Norwegian" in the sentence make one group.
            if !result.contains(Self.canonical(code)) { result.append(Self.canonical(code)) }
        }
        for code in self.named(in: sentence).map(Self.canonical) where !result.contains(code) { result.append(code) }
        return Array(result.prefix(self.maxLanguages))
    }

    /// Words that name a language in English or French, from the system's language names; shorter names and Latin (too ambiguous) are left out.
    private static let languageWords: [(code: String, names: [String])] = {
        let french = Locale(identifier: "fr")
        return Locale.LanguageCode.isoLanguageCodes.map(\.identifier)
            .filter { $0.count == 2 && $0 != "la" }
            .map { code in
                let names = [
                    english.localizedString(forLanguageCode: code), french.localizedString(forLanguageCode: code),
                    Locale(identifier: code).localizedString(forLanguageCode: code),
                ]
                .compactMap { $0.map(ArtistListening.normalized) }
                .filter { $0.count >= 4 && !$0.contains(" ") }
                return (code, Array(Set(names)))
            }
    }()

    /// Demonyms that point to a language, beyond the language names themselves.
    private static let demonyms: [String: String] = [
        "israeli": "he", "israelien": "he", "brazilian": "pt", "bresilien": "pt",
        "mexican": "es", "mexicain": "es", "quebecois": "fr",
    ]

    /// Endings a language word can take in a sentence ("francaises", "italienne").
    private static let wordEndings: Set<String> = ["", "s", "e", "es", "ne", "nes"]

    /// Whether a sentence's word is the language name, possibly inflected ("francaises", "grecques", "turque").
    private static func isForm(_ token: String, of name: String) -> Bool {
        if token.hasPrefix(name), Self.wordEndings.contains(String(token.dropFirst(name.count))) { return true }
        // French "-c" adjectives turn into "-que" in the feminine: grec gives grecque, turc gives turque.
        guard name.hasSuffix("c") else { return false }
        return [name, String(name.dropLast())].contains { token == $0 + "que" || token == $0 + "ques" }
    }

    /// Codes of the languages a sentence names (Spanish, espagnol, française, Israeli...), in order of appearance.
    static func named(in sentence: String) -> [String] {
        let tokens = ArtistListening.normalized(sentence).split { !$0.isLetter }.map(String.init)
        var result: [String] = []
        for token in tokens {
            var code = Self.demonyms[token]
            if code == nil {
                code = Self.languageWords.first { entry in
                    entry.names.contains { Self.isForm(token, of: $0) }
                }?.code
            }
            if let code, !result.contains(code) { result.append(code) }
        }
        return result
    }

    /// The code with Norwegian Bokmål and Nynorsk folded into "no", so the recognizer and the language list agree.
    static func canonical(_ code: String) -> String {
        ["nb", "nn"].contains(code) ? "no" : code
    }

    /// The English name of a language code ("Hebrew" for "he"), capitalized.
    static func englishName(of code: String) -> String {
        (self.english.localizedString(forLanguageCode: code) ?? code).localizedCapitalized
    }

    /// Normalized English and native names of a language code, to find it in a query or a sentence.
    static func normalizedNames(of code: String) -> [String] {
        [self.english.localizedString(forLanguageCode: code), Locale(identifier: code).localizedString(forLanguageCode: code)]
            .compactMap { $0.map(ArtistListening.normalized) }
    }

    /// Normalized English and native names of the languages in `names`, to tell a language from an artist name.
    static func allNames(of names: [String]) -> [String] {
        self.codes(names).flatMap { self.normalizedNames(of: $0) }
    }

    /// Whether at least `minimumShare` of a playlist's song titles (the first 60 with a detected language) are in the language; false when no title has one.
    static func matches(_ tracks: [Song], languageCode: String) -> Bool {
        var detected = 0
        var matching = 0
        for song in tracks {
            guard detected < self.maxTitles else { break }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(song.title)
            guard let language = recognizer.dominantLanguage else { continue }
            detected += 1
            if language.rawValue.split(separator: "-").first.map({ Self.canonical(String($0)) }) == Self.canonical(languageCode) {
                matching += 1
            }
        }
        return detected > 0 && Double(matching) / Double(detected) >= self.minimumShare
    }

    /// Language codes for names ("Hebrew") or codes ("he") the model wrote; unknown values are dropped.
    private static func codes(_ names: [String]) -> [String] {
        let known = Locale.LanguageCode.isoLanguageCodes.map(\.identifier)
        var result: [String] = []
        for raw in names {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            var code: String?
            if (2 ... 3).contains(value.count), self.english.localizedString(forLanguageCode: value.lowercased()) != nil {
                code = value.lowercased()
            } else {
                let wanted = ArtistListening.normalized(value)
                code = known.first { ArtistListening.normalized(self.english.localizedString(forLanguageCode: $0) ?? "") == wanted }
            }
            if let code, !result.contains(code) { result.append(code) }
        }
        return result
    }
}

/// One artist's credits on the playlists a query (or group) found.
struct DescribedMixCredit: Equatable, Sendable {
    let artist: MixArtist
    var playlistIds: Set<String>
    /// Songs credited, at most `perPlaylistCap` per playlist.
    var songs: Int
    /// Best position of the artist's first song within one playlist (0 = first track).
    var bestPosition: Int
}

/// Picks a mix's artists from playlist credits: the artists the sentence names first, then an even share of slots per language, the artists in most playlists first, with few played-before ones.
enum DescribedMixRanker {
    static let artistLimit = 8
    /// Times one playlist can count the same artist, so a single big playlist does not decide the picks.
    static let perPlaylistCap = 3

    /// The playable artists credited on each playlist, in order of first appearance; songs and uploads of other kinds are skipped, as are user channels and unresolved credits.
    static func credits(_ playlists: [(id: String, tracks: [Song])]) -> [DescribedMixCredit] {
        var byId: [String: DescribedMixCredit] = [:]
        var order: [String] = []
        for playlist in playlists {
            var counts: [String: Int] = [:]
            for (position, song) in playlist.tracks.enumerated()
                where song.musicVideoType != .ugc && song.musicVideoType != .podcastEpisode
            {
                for artist in song.artists where artist.hasNavigableId && artist.profileKind == .artist {
                    let count = counts[artist.id, default: 0] + 1
                    counts[artist.id] = count
                    var credit = byId[artist.id] ?? DescribedMixCredit(
                        artist: MixArtist(artist), playlistIds: [], songs: 0, bestPosition: position
                    )
                    if byId[artist.id] == nil { order.append(artist.id) }
                    credit.playlistIds.insert(playlist.id)
                    if count <= Self.perPlaylistCap { credit.songs += 1 }
                    credit.bestPosition = min(credit.bestPosition, position)
                    byId[artist.id] = credit
                }
            }
        }
        return order.compactMap { byId[$0] }
    }

    /// Unites several lists of credits by artist (a playlist found by two queries counts once), best first: most playlists, then most songs, then earliest position, then first seen.
    static func merged(_ lists: [[DescribedMixCredit]]) -> [DescribedMixCredit] {
        var byId: [String: DescribedMixCredit] = [:]
        var order: [String] = []
        for credit in lists.joined() {
            if var existing = byId[credit.artist.id] {
                existing.playlistIds.formUnion(credit.playlistIds)
                existing.songs += credit.songs
                existing.bestPosition = min(existing.bestPosition, credit.bestPosition)
                byId[credit.artist.id] = existing
            } else {
                byId[credit.artist.id] = credit
                order.append(credit.artist.id)
            }
        }
        return order.enumerated()
            .compactMap { offset, id in byId[id].map { (offset, $0) } }
            .sorted { lhs, rhs in
                let (left, right) = (lhs.1, rhs.1)
                if left.playlistIds.count != right.playlistIds.count { return left.playlistIds.count > right.playlistIds.count }
                if left.songs != right.songs { return left.songs > right.songs }
                if left.bestPosition != right.bestPosition { return left.bestPosition < right.bestPosition }
                return lhs.0 < rhs.0
            }
            .map(\.1)
    }

    /// - Parameters:
    ///   - named: artists the sentence names, already resolved.
    ///   - groups: each language group's candidates, best first.
    ///   - fallback: candidates of the language-less queries, used only for slots the groups cannot fill.
    ///   - familiarity: listening weight by artist id (0 or missing = never played).
    static func pick(
        named: [MixArtist], groups: [[MixArtist]], fallback: [MixArtist] = [], familiarity: [String: Double],
        limit: Int = artistLimit
    ) -> [MixArtist] {
        // 1. The named artists come first, deduped by id; they do not use the played-before budget.
        var seen = Set<String>()
        var picked = Array(named.filter { seen.insert($0.id).inserted }.prefix(limit))
        guard !groups.isEmpty else {
            return Self.fill(
                &picked, from: fallback, seen: &seen, familiarity: familiarity, budget: Self.playedBudget(limit: limit), limit: limit
            )
        }
        // 2. The other slots are split evenly over the groups, the remainder to the first ones.
        let slots = limit - picked.count
        var quotas = groups.indices.map { slots / groups.count + ($0 < slots % groups.count ? 1 : 0) }
        // 3. At most a third of the mix can be artists the user played before.
        var budget = Self.playedBudget(limit: limit)
        // 4. In turns, each group takes one artist from its window (its first 2 x quota candidates): the
        //    most played one while the budget lasts, otherwise the best one that is not played before.
        var progress = true
        while progress {
            progress = false
            for index in groups.indices where quotas[index] > 0 && picked.count < limit {
                let rest = groups[index].filter { !seen.contains($0.id) }
                let window = Array(rest.prefix(2 * quotas[index]))
                guard let choice = Self.choose(window, from: rest, familiarity: familiarity, budget: budget, mostPlayed: true) else {
                    quotas[index] = 0
                    continue
                }
                if (familiarity[choice.id] ?? 0) > 0 { budget -= 1 }
                seen.insert(choice.id)
                picked.append(choice)
                quotas[index] -= 1
                progress = true
            }
        }
        // 5. Slots a group could not fill go to the other groups' remaining candidates in turn, then to the fallback.
        progress = true
        while progress, picked.count < limit {
            progress = false
            for list in groups where picked.count < limit {
                let rest = list.filter { !seen.contains($0.id) }
                if let choice = Self.choose(rest, from: rest, familiarity: familiarity, budget: budget, mostPlayed: false) {
                    if (familiarity[choice.id] ?? 0) > 0 { budget -= 1 }
                    seen.insert(choice.id)
                    picked.append(choice)
                    progress = true
                }
            }
        }
        return Self.fill(&picked, from: fallback, seen: &seen, familiarity: familiarity, budget: budget, limit: limit)
    }

    /// Most picks that can be artists the user played before: a third of the mix.
    static func playedBudget(limit: Int = artistLimit) -> Int {
        Int((Double(limit) / 3).rounded())
    }

    /// How many of the candidates a mix can still take: the ones never played, plus as many played ones as the budget allows.
    static func pickableCount(_ candidates: [MixArtist], familiarity: [String: Double], limit: Int = artistLimit) -> Int {
        let played = candidates.filter { (familiarity[$0.id] ?? 0) > 0 }.count
        return candidates.count - played + min(played, Self.playedBudget(limit: limit))
    }

    /// The candidate to take: while the budget lasts the most played one of the window (or its first with `mostPlayed` false); once it is spent, the first of all `rest` that is not played before, or nil when only played ones remain.
    private static func choose(
        _ candidates: [MixArtist], from rest: [MixArtist], familiarity: [String: Double], budget: Int, mostPlayed: Bool
    ) -> MixArtist? {
        guard let first = candidates.first else { return nil }
        let played = candidates.filter { (familiarity[$0.id] ?? 0) > 0 }
        if budget > 0 {
            if mostPlayed, let best = played.max(by: { (familiarity[$0.id] ?? 0) < (familiarity[$1.id] ?? 0) }) { return best }
            return first
        }
        return rest.first { (familiarity[$0.id] ?? 0) == 0 }
    }

    /// Adds fallback candidates in order until the limit or until only played-before ones are left and the budget is spent.
    private static func fill(
        _ picked: inout [MixArtist], from fallback: [MixArtist], seen: inout Set<String>,
        familiarity: [String: Double], budget: Int, limit: Int
    ) -> [MixArtist] {
        var budget = budget
        while picked.count < limit {
            let rest = fallback.filter { !seen.contains($0.id) }
            guard let choice = Self.choose(rest, from: rest, familiarity: familiarity, budget: budget, mostPlayed: false) else { break }
            if (familiarity[choice.id] ?? 0) > 0 { budget -= 1 }
            seen.insert(choice.id)
            picked.append(choice)
        }
        return picked
    }
}

/// Whether the on-device model understands a sentence's language, checked before calling it.
enum DescribeMixLanguageGate {
    /// Below this confidence the language is not trusted and the model gets the sentence (short texts like "lofi" are ambiguous).
    static let minimumConfidence = 0.7

    /// `false` only when the recognizer's top hypothesis reaches `minimumConfidence` and its language code is not among `supportedLanguageCodes`.
    static func accepts(_ sentence: String, supportedLanguageCodes: Set<String>) -> Bool {
        guard let (code, confidence) = Self.topLanguage(of: sentence), confidence >= Self.minimumConfidence
        else { return true }
        return supportedLanguageCodes.contains(code)
    }

    /// The language code ("fr") of the recognizer's top hypothesis whatever its confidence, or nil when there is none.
    static func dominantLanguageCode(of sentence: String) -> String? {
        Self.topLanguage(of: sentence)?.code
    }

    private static func topLanguage(of sentence: String) -> (code: String, confidence: Double)? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sentence)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first else { return nil }
        let code = language.rawValue.split(separator: "-").first.map(String.init) ?? language.rawValue
        return (code, confidence)
    }
}

/// What the New Mix sheet offers for describing a mix, from the on-device model's availability.
enum DescribeMixAvailability: Equatable {
    /// The device is not eligible, or the reason is unknown: no Describe segment.
    case hidden
    /// The model can run.
    case ready
    /// Apple Intelligence is turned off.
    case off
    /// The model is still downloading.
    case preparing

    /// Whether the New Mix sheet shows the Artists / Describe control (even while Describe cannot run yet).
    var offersDescribe: Bool { self != .hidden }
}

/// A problem with the description the user can fix by rewording it: shown under the field.
enum DescribeMixNotice: Error, Equatable {
    case nothingFound
    case refused
    case unsupportedLanguage

    /// The text shown under the field.
    var message: LocalizedStringResource {
        switch self {
        case .nothingFound: "Couldn't find artists for that. Try a mood, a genre or an artist you like."
        case .refused: "Apple Intelligence can't help with this request. Try describing the music differently."
        case .unsupportedLanguage: "Apple Intelligence doesn't understand this language yet. Try writing in English or French."
        }
    }
}
