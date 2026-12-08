import Foundation
import NaturalLanguage

/// What Apple Intelligence understood from a mix description, cleaned up: the playlist searches to run, the artists the sentence names, a name and the options.
struct DescribedMixPlan: Equatable, Sendable {
    static let maxSearches = 4
    static let maxNamedArtists = 5
    static let maxNameLength = 40
    /// Most words a named artist can have: longer values are descriptions, not names.
    private static let maxNamedArtistWords = 4
    /// Words that do not tell two playlist queries apart ("90s rock playlist" and "90s rock mix").
    private static let fillerWords: Set<String> = [
        "playlist", "playlists", "mix", "music", "songs", "song", "for", "a", "an", "the", "of", "vibes", "tunes",
    ]

    /// The composed queries: one per song language with the mood first, then the model's own.
    let searches: [String]
    let namedArtists: [String]
    let name: String
    let shortMix: Bool
    let similarArtists: Bool
    let skipRecentlyPlayed: Bool

    /// Composes the queries (language and mood first, then the model's, deduped by their words), and keeps a named artist only when `sentence` contains it and it is a real name, not a language or a mood.
    init(
        sentence: String, searches: [String], songLanguages: [String], mood: String, namedArtists: [String],
        name: String, shortMix: Bool, similarArtists: Bool, skipRecentlyPlayed: Bool
    ) {
        let normalizedSentence = ArtistListening.normalized(sentence)
        let trimmedMood = mood.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMood = !trimmedMood.isEmpty && ArtistListening.normalized(trimmedMood) != "none"
        let languages = DescribedMixLanguages.resolve(songLanguages, sentence: sentence)
        let languageQueries = languages.map { "\($0) \(hasMood ? trimmedMood : "music")" }
        self.searches = Self.composed(languageQueries + searches)

        let notNames = Set(
            DescribedMixLanguages.allNames(of: songLanguages) + [ArtistListening.normalized(trimmedMood), "none", "unknown"]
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

    /// Trims the queries, drops empty ones and those with the same words as an earlier one, and caps them.
    private static func composed(_ queries: [String]) -> [String] {
        var seen = Set<String>()
        let kept = queries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { query in
                let key = ArtistListening.normalized(query).split(separator: " ")
                    .map(String.init).filter { !Self.fillerWords.contains($0) }.sorted().joined(separator: " ")
                return !key.isEmpty && seen.insert(key).inserted
            }
        return Array(kept.prefix(Self.maxSearches))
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

/// Turns the model's song languages into English language names, dropping unknown values, English, and the sentence's own language unless the sentence names it.
enum DescribedMixLanguages {
    static let maxLanguages = 3
    private static let english = Locale(identifier: "en")

    /// English names of the languages the model listed, in order, deduped.
    static func resolve(_ names: [String], sentence: String) -> [String] {
        let own = DescribeMixLanguageGate.dominantLanguageCode(of: sentence)
        let normalizedSentence = ArtistListening.normalized(sentence)
        var result: [String] = []
        for code in self.codes(names) {
            guard let englishName = self.english.localizedString(forLanguageCode: code) else { continue }
            if code == own {
                // The sentence's own language counts only when the sentence names it.
                let native = Locale(identifier: code).localizedString(forLanguageCode: code) ?? englishName
                guard normalizedSentence.contains(ArtistListening.normalized(native))
                    || normalizedSentence.contains(ArtistListening.normalized(englishName))
                else { continue }
            }
            let display = englishName.localizedCapitalized
            if !result.contains(display) { result.append(display) }
        }
        return Array(result.prefix(self.maxLanguages))
    }

    /// Normalized English and native names of the languages in `names`, to tell a language from an artist name.
    static func allNames(of names: [String]) -> [String] {
        self.codes(names).flatMap { code in
            [self.english.localizedString(forLanguageCode: code), Locale(identifier: code).localizedString(forLanguageCode: code)]
                .compactMap { $0.map(ArtistListening.normalized) }
        }
    }

    /// Language codes for names ("Hebrew") or codes ("he") the model wrote; unknown values and English are dropped.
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
            if let code, code != "en", !result.contains(code) { result.append(code) }
        }
        return result
    }
}

/// Picks a mix's artists from search results: the artists the sentence names first, then the queries' artists in turn, the ones the user plays first within each query.
enum DescribedMixRanker {
    static let artistLimit = 8
    /// Times one playlist can count the same artist, so a single big playlist does not decide the picks.
    static let perPlaylistCap = 3

    /// Most-credited playable artists across a query's playlists, each playlist counting an artist at most `perPlaylistCap` times.
    static func playlistArtists(_ playlists: [[Song]]) -> [MixArtist] {
        var scores: [String: Int] = [:]
        var order: [Artist] = []
        for tracks in playlists {
            var counts: [String: Int] = [:]
            for song in tracks where song.musicVideoType != .ugc && song.musicVideoType != .podcastEpisode {
                for artist in song.artists where artist.hasNavigableId && artist.profileKind == .artist {
                    let count = counts[artist.id, default: 0] + 1
                    counts[artist.id] = count
                    if scores[artist.id] == nil { order.append(artist) }
                    if count <= Self.perPlaylistCap { scores[artist.id, default: 0] += 1 }
                }
            }
        }
        // Score descending; `sorted` is not stable, so the first appearance breaks ties.
        return order.enumerated()
            .sorted { lhs, rhs in
                let left = scores[lhs.element.id] ?? 0
                let right = scores[rhs.element.id] ?? 0
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .map { MixArtist($0.element) }
    }

    /// - Parameters:
    ///   - named: artists the sentence names, already resolved.
    ///   - perQuery: each query's artists in YouTube Music's order.
    ///   - familiarity: listening weight by artist id (0 or missing = never played).
    static func pick(
        named: [MixArtist], perQuery: [[MixArtist]], familiarity: [String: Double], limit: Int = artistLimit
    ) -> [MixArtist] {
        // 1. The named artists come first, deduped by id.
        var seen = Set<String>()
        var picked = named.filter { seen.insert($0.id).inserted }
        // 2. Within each query: dedupe by id (first position wins), then a stable sort that puts
        //    the artists the user plays first, the most played among them first.
        var lists = perQuery.map { artists -> [MixArtist] in
            var ids = Set<String>()
            let unique = artists.filter { ids.insert($0.id).inserted }
            return unique.enumerated().sorted { lhs, rhs in
                let left = familiarity[lhs.element.id] ?? 0
                let right = familiarity[rhs.element.id] ?? 0
                if (left > 0) != (right > 0) { return left > 0 }
                if left != right { return left > right }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
        // 3. Round-robin across the queries so every language or mood of the sentence stays
        //    represented, until the limit or until every list is exhausted.
        while picked.count < limit, lists.contains(where: { !$0.isEmpty }) {
            for index in lists.indices where picked.count < limit {
                while let next = lists[index].first {
                    lists[index].removeFirst()
                    if seen.insert(next.id).inserted {
                        picked.append(next)
                        break
                    }
                }
            }
        }
        return Array(picked.prefix(limit))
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

/// How the Describe a Mix card shows, from the on-device model's availability.
enum DescribeMixAvailability: Equatable {
    /// The device is not eligible, or the reason is unknown: no card.
    case hidden
    /// The model can run.
    case ready
    /// Apple Intelligence is turned off.
    case off
    /// The model is still downloading.
    case preparing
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
