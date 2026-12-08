import Foundation
import NaturalLanguage

/// What Apple Intelligence understood from a mix description, cleaned up: the searches to run, the artists the sentence names, a name and the options.
struct DescribedMixPlan: Equatable, Sendable {
    static let maxSearches = 6
    static let maxNamedArtists = 5
    static let maxNameLength = 40

    let searches: [String]
    let namedArtists: [String]
    let name: String
    let discoveries: Bool
    let shortMix: Bool
    let similarArtists: Bool
    let skipRecentlyPlayed: Bool

    /// Trims and dedupes (case- and accent-insensitive), drops empty entries, caps the counts, and keeps a named artist only when `sentence` contains its normalized name.
    init(
        sentence: String, searches: [String], namedArtists: [String], name: String,
        discoveries: Bool, shortMix: Bool, similarArtists: Bool, skipRecentlyPlayed: Bool
    ) {
        let normalizedSentence = ArtistListening.normalized(sentence)
        self.searches = Array(Self.cleaned(searches).prefix(Self.maxSearches))
        self.namedArtists = Array(
            Self.cleaned(namedArtists)
                .filter { normalizedSentence.contains(ArtistListening.normalized($0)) }
                .prefix(Self.maxNamedArtists)
        )
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.discoveries = discoveries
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

    /// The unsaved mix for the editor: short or long, discoveries at the legacy share or off, no playlist yet.
    func mix(with artists: [MixArtist]) -> ArtistMix {
        ArtistMix(
            playlistId: nil, name: self.name, artists: artists,
            length: self.shortMix ? .short : .long,
            includesSimilarArtists: self.similarArtists,
            skipsRecentlyPlayed: self.skipRecentlyPlayed,
            discoveryPercent: self.discoveries ? ArtistMix.legacyDiscoveryPercent : 0
        )
    }
}

/// Picks a mix's artists from search results: the artists the sentence names first, then the queries' artists in turn, the ones the user plays first within each query.
enum DescribedMixRanker {
    static let artistLimit = 8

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
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sentence)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= Self.minimumConfidence
        else { return true }
        let code = language.rawValue.split(separator: "-").first.map(String.init) ?? language.rawValue
        return supportedLanguageCodes.contains(code)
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
