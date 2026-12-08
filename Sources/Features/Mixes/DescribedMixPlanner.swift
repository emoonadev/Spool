import FoundationModels
import SwiftUI

/// Turns a mix description into a plan; behind a protocol so tests run without Apple Intelligence.
@MainActor
protocol DescribedMixPlanning: Sendable {
    func plan(for sentence: String) async throws -> DescribedMixPlan
    /// Loads the model ahead of a run (no-op when unavailable or already warm).
    func prewarm()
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

extension View {
    /// Keeps `availability` current: read again on appear and when the scene becomes active, and, with `pollsWhileWaiting`, every few seconds while Apple Intelligence is off or preparing.
    func tracksDescribeAvailability(_ availability: Binding<DescribeMixAvailability>, pollsWhileWaiting: Bool = false) -> some View {
        self.modifier(DescribeAvailabilityTracking(availability: availability, pollsWhileWaiting: pollsWhileWaiting))
    }
}

private struct DescribeAvailabilityTracking: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Binding var availability: DescribeMixAvailability
    let pollsWhileWaiting: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { self.availability = .current }
            .onChange(of: self.scenePhase) { _, phase in
                if phase == .active { self.availability = .current }
            }
            .task(id: self.availability) {
                // The model can finish downloading, or Apple Intelligence be turned on, without
                // the app changing scene phase.
                while self.pollsWhileWaiting, self.availability == .preparing || self.availability == .off {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    self.availability = .current
                }
            }
    }
}

/// What the model writes for a description: the guided-generation schema.
@Generable
struct GeneratedMixPlan {
    @Guide(description: "Two to four English words each, like the title of a playlist that fits the request. Each query combines the mood or activity with a genre, a decade or a language of the songs. When the request names several languages, write one query per language, each with the mood.", .count(2 ... 4))
    var searches: [String]
    @Guide(description: "Languages of the songs, only when the request names them (for example Hebrew, French, Spanish). The language the request is written in does not count. Empty when it names none.", .maximumCount(3))
    var songLanguages: [String]
    @Guide(description: "The mood the request asks for, or none", .anyOf(["none", "calm", "chill", "happy", "sad", "romantic", "upbeat", "energetic", "dark", "dreamy"]))
    var mood: String
    @Guide(description: "Names of musicians or bands written word for word in the request; usually empty. Never a language, a genre, a mood or a description.", .maximumCount(5))
    var namedArtists: [String]
    @Guide(description: "A short mix name of two to four words, in the language of the request")
    var name: String
    @Guide(description: "True only when the request asks for a short mix")
    var shortMix: Bool
    @Guide(description: "True only when the request asks for similar artists")
    var similarArtists: Bool
    @Guide(description: "False only when the request asks to hear recently played songs again")
    var skipRecentlyPlayed: Bool
}

/// Plans a described mix with the on-device Apple Intelligence model (one guided-generation call and one session per run, loaded ahead when the sheet opens).
@MainActor
final class AppleIntelligenceMixPlanner: DescribedMixPlanning {
    static let instructions = """
    You plan a music mix on YouTube Music from the user's request.
    Write search queries in English that find playlists of songs matching it.
    Never invent artist names. Set an option only when the request asks for it.
    """

    /// A session loaded ahead of the next run; used once, so a run never carries an earlier transcript.
    private var warmed: LanguageModelSession?

    func prewarm() {
        guard self.warmed == nil, SystemLanguageModel.default.availability == .available else { return }
        let session = LanguageModelSession(instructions: Self.instructions)
        session.prewarm()
        self.warmed = session
    }

    var supportedLanguageCodes: Set<String> {
        Set(SystemLanguageModel.default.supportedLanguages.compactMap { $0.languageCode?.identifier })
    }

    func plan(for sentence: String) async throws -> DescribedMixPlan {
        // One session per run: no transcript growth across Try Again.
        let session = self.warmed ?? LanguageModelSession(instructions: Self.instructions)
        self.warmed = nil
        do {
            let response = try await session.respond(
                to: sentence, generating: GeneratedMixPlan.self,
                options: GenerationOptions(maximumResponseTokens: 300)
            )
            let plan = response.content
            return DescribedMixPlan(
                sentence: sentence, searches: plan.searches, songLanguages: plan.songLanguages, mood: plan.mood,
                namedArtists: plan.namedArtists, name: plan.name, shortMix: plan.shortMix,
                similarArtists: plan.similarArtists, skipRecentlyPlayed: plan.skipRecentlyPlayed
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
