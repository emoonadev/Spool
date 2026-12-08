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
    static let fillerWords: Set<String> = [
        "playlist", "playlists", "mix", "music", "songs", "song", "for", "a", "an", "the", "of", "vibes", "tunes",
    ]

    /// The queries by requested language, each group searched and ranked together.
    let groups: [DescribedMixSearchGroup]
    /// Queries that name no requested language, searched only when the groups find too few songs.
    let fallbackSearches: [String]
    let namedArtists: [String]
    let name: String
    /// The sentence asks for a long mix: 50 songs instead of 25.
    let longMix: Bool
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
        name: String, skipRecentlyPlayed: Bool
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
        self.longMix = Self.asksForLongMix(sentence)
        self.skipRecentlyPlayed = skipRecentlyPlayed
    }

    /// Explicit asks for a long mix, in English or French, matched on the normalized sentence (lowercase, no accents).
    private static let longMixPatterns: [String] = {
        // A duration of 2 to 12 hours, or "several" hours; not "1.5", not a time of day.
        let numbers = "(?:[2-9]|1[0-2]|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|deux|trois|quatre|cinq|sept|huit|neuf|dix|douze)"
        let several = "(?:several|few|couple of|plusieurs|quelques)"
        let start = #"(?<![\p{L}\p{N}.,:])"#
        let end = #"(?![\p{L}\p{N}-])"#
        let notClockTime = #"(?!\s+(?:du matin|du soir|de l.apres|[ap]\.?m(?![\p{L}])))"#
        return [
            // "long mix", "a long playlist"; "an all night long mix" is about the night.
            #"(?<!all night )(?<!all day )long (?:mix|playlist)"#,
            "a (?:very |really )?long one",
            "longue (?:playlist|compilation|selection|liste)",
            "(?:playlist|compilation|selection|liste) (?:tres |bien |assez )?longue",
            // "un mix long", "mix long pour la route", but not "mix long drive songs".
            #"mix (?:tres |bien |assez )?long(?=\s*$|\s*[^\p{L}\p{N}\s-]|\s+(?:de|pour|avec|et|en|sur)(?![\p{L}]))"#,
            "\(numbers)[ -]?(?:hours?|hrs?)",
            // "a 3 heures" and "a 18h" are times, not durations.
            "(?<!(?<![a-z])a )(?<!vers )\(numbers) ?(?:heures?|h)\(notClockTime)",
            "\(several) (?:hours|heures)\(notClockTime)",
            "(?:50|fifty|cinquante) (?:songs|tracks|titres|chansons|morceaux)",
        ].map { start + "(?:" + $0 + ")" + end }
    }()

    /// Whether the sentence itself asks for a long mix (50 songs): "long mix", "playlist longue", "3 hours", "50 titres"... "A long drive" or "all night long" do not.
    static func asksForLongMix(_ sentence: String) -> Bool {
        let text = ArtistListening.normalized(sentence).lowercased()
        return Self.longMixPatterns.contains { text.range(of: $0, options: .regularExpression) != nil }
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
}

/// Turns the model's song languages into language codes, dropping unknown values and the sentence's own language unless the sentence names it.
enum DescribedMixLanguages {
    static let maxLanguages = 3
    /// Share of a playlist's song titles that must be in the language for the playlist to count.
    static let minimumShare = 0.4
    /// How sure the recognizer must be before a single song title counts as another language.
    static let otherLanguageConfidence = 0.8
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

    /// Whether a song title is, with confidence of at least `otherLanguageConfidence` (0.8), in a language other than `languageCode`; undetected or unsure titles are kept.
    static func isClearlyOtherLanguage(_ title: String, languageCode: String) -> Bool {
        guard let (code, confidence) = DescribeMixLanguageGate.topLanguage(of: title),
              confidence >= self.otherLanguageConfidence
        else { return false }
        return self.canonical(code) != self.canonical(languageCode)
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

    /// The recognizer's top hypothesis for a text: its language code and confidence, or nil when there is none.
    static func topLanguage(of sentence: String) -> (code: String, confidence: Double)? {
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
enum DescribeMixNotice: LocalizedError, Equatable {
    case nothingFound
    case refused
    case unsupportedLanguage

    /// The text shown under the field.
    var message: LocalizedStringResource {
        switch self {
        case .nothingFound: "Couldn't find songs for that. Try a mood, a genre or an artist you like."
        case .refused: "Apple Intelligence can't help with this request. Try describing the music differently."
        case .unsupportedLanguage: "Apple Intelligence doesn't understand this language yet. Try writing in English or French."
        }
    }

    var errorDescription: String? { String(localized: self.message) }
}
