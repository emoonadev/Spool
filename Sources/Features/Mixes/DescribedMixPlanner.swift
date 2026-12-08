import FoundationModels

/// Turns a mix description into a plan; behind a protocol so tests run without Apple Intelligence.
@MainActor
protocol DescribedMixPlanning: Sendable {
    func plan(for sentence: String) async throws -> DescribedMixPlan
    /// Language codes the model understands (e.g. "en", "fr").
    var supportedLanguageCodes: Set<String> { get }
}

extension DescribeMixAvailability {
    /// Maps the model's availability: not eligible or unknown is hidden, Apple Intelligence off is off, not ready is preparing.
    init(_ availability: SystemLanguageModel.Availability) {
        switch availability {
        case .available:
            self = .ready
        case let .unavailable(reason):
            switch reason {
            case .appleIntelligenceNotEnabled: self = .off
            case .modelNotReady: self = .preparing
            default: self = .hidden
            }
        }
    }

    /// The current availability of the system language model.
    static var current: DescribeMixAvailability { .init(SystemLanguageModel.default.availability) }
}

/// What the model writes for a description: the guided-generation schema.
@Generable
struct GeneratedMixPlan {
    @Guide(description: "Short YouTube Music search queries that find songs matching the request: mood, moment, activity, genre, and the language or country of the music when the request gives one. One query per language when it gives several.", .count(3...6))
    var searches: [String]
    @Guide(description: "Artists the request names, written as in the request; empty when it names none. Never add other artists.", .maximumCount(5))
    var namedArtists: [String]
    @Guide(description: "A short mix name of two to four words, in the language of the request")
    var name: String
    @Guide(description: "True when the request asks for new, unknown or lesser-known music")
    var discoveries: Bool
    @Guide(description: "True only when the request asks for a short mix")
    var shortMix: Bool
    @Guide(description: "True only when the request asks for similar artists")
    var similarArtists: Bool
    @Guide(description: "False only when the request asks to hear recently played songs again")
    var skipRecentlyPlayed: Bool
}

/// Plans a described mix with the on-device Apple Intelligence model (one guided-generation call, fresh session each time).
struct AppleIntelligenceMixPlanner: DescribedMixPlanning {
    static let instructions = """
    You plan a music mix on YouTube Music from the user's description.
    Write short search queries that find songs matching the description: mood, moment, activity, \
    genre, era, and the language or country of the music when the description gives one. \
    When it gives several languages, write at least one query for each language.
    Never invent artist names. List an artist only when the description names it.
    Set an option only when the description asks for it.
    """

    var supportedLanguageCodes: Set<String> {
        Set(SystemLanguageModel.default.supportedLanguages.compactMap { $0.languageCode?.identifier })
    }

    func plan(for sentence: String) async throws -> DescribedMixPlan {
        // A fresh session each time: no transcript growth across Try Again.
        let session = LanguageModelSession(instructions: Self.instructions)
        do {
            let response = try await session.respond(
                to: sentence, generating: GeneratedMixPlan.self,
                options: GenerationOptions(maximumResponseTokens: 300)
            )
            let plan = response.content
            return DescribedMixPlan(
                sentence: sentence, searches: plan.searches, namedArtists: plan.namedArtists, name: plan.name,
                discoveries: plan.discoveries, shortMix: plan.shortMix, similarArtists: plan.similarArtists,
                skipRecentlyPlayed: plan.skipRecentlyPlayed
            )
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: throw DescribeMixNotice.refused
            case .unsupportedLanguageOrLocale: throw DescribeMixNotice.unsupportedLanguage
            case .exceededContextWindowSize, .decodingFailure: throw DescribeMixNotice.nothingFound
            default: throw error
            }
        }
    }
}
