import Observation
import SwiftUI

/// An unsaved mix Describe a Mix composed: the songs the user keeps, its name, and the sentence and length it came from.
@MainActor
@Observable
final class DescribedMixDraft: Identifiable, Hashable {
    let id = UUID()
    let sentence: String
    let length: ArtistMix.Length
    /// The name the model gave; also the placeholder when the field is emptied.
    let suggestedName: String
    /// Bound through `setName(_:)`, which applies the 40-character cap.
    private(set) var name: String
    private(set) var songs: [Song]
    /// How many songs the pick returned (a short pick shows a footnote; removals do not).
    let pickedCount: Int
    private(set) var isSaving = false
    var failureMessage: String?

    init(sentence: String, name: String, length: ArtistMix.Length, songs: [Song]) {
        self.sentence = sentence
        self.suggestedName = name
        self.name = name
        self.length = length
        self.songs = songs
        self.pickedCount = songs.count
    }

    /// Sets the name, cut to `DescribedMixPlan.maxNameLength` characters.
    func setName(_ text: String) {
        self.name = String(text.prefix(DescribedMixPlan.maxNameLength))
    }

    func remove(atOffsets offsets: IndexSet) {
        self.songs.remove(atOffsets: offsets)
    }

    func remove(_ song: Song) {
        self.songs.removeAll { $0.videoId == song.videoId }
    }

    /// Whether the user renamed the mix or removed songs (Try Again then asks first).
    var hasEdits: Bool {
        self.name != self.suggestedName || self.songs.count != self.pickedCount
    }

    var canSave: Bool { !self.songs.isEmpty && !self.isSaving }

    var isShort: Bool { self.pickedCount < self.length.trackCount }

    /// The mix to create: the name (or the suggested one), the stored sentence, the length.
    var mix: ArtistMix {
        let typed = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ArtistMix(
            name: typed.isEmpty ? self.suggestedName : typed, artists: [], length: self.length,
            sentence: ArtistMixMarker.storableSentence(self.sentence)
        )
    }

    /// Creates the private playlist with exactly these songs; nil (with `failureMessage`) on failure.
    func save(environment: AppEnvironment) async -> ArtistMix? {
        guard self.canSave else { return nil }
        self.isSaving = true
        defer { self.isSaving = false }
        do {
            return try await environment.mixes.create(self.mix, songs: self.songs, environment: environment)
        } catch {
            self.failureMessage = error.localizedDescription
            return nil
        }
    }

    nonisolated static func == (lhs: DescribedMixDraft, rhs: DescribedMixDraft) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(self.id)
    }
}
