import Foundation
import Observation

/// State and actions of the mix editor, shared by the iOS form and the macOS sheet: the mix
/// being edited, artist search, suggestions, saving and deleting.
@MainActor
@Observable
final class MixEditorModel {
    let isNew: Bool
    private let original: ArtistMix?
    /// The mix as Describe a Mix made it, to tell whether the user changed it since.
    private let generatedDraft: ArtistMix?

    var mix: ArtistMix
    var query = ""
    private(set) var results: [Artist] = []
    private(set) var isSearching = false
    private(set) var suggestions: [MixArtist] = []
    private(set) var isLoadingSuggestions = false
    private(set) var isSaving = false
    var failureMessage: String?
    var isConfirmingDelete = false

    init(mix: ArtistMix? = nil) {
        self.isNew = mix == nil
        self.original = mix
        self.generatedDraft = nil
        self.mix = mix ?? ArtistMix(name: "", artists: [])
    }

    /// Opens the editor on an unsaved mix filled in elsewhere (Describe a Mix): saving creates it.
    init(newMix draft: ArtistMix) {
        self.isNew = true
        self.original = nil
        var mix = draft
        mix.playlistId = nil
        self.mix = mix
        self.generatedDraft = mix
    }

    /// Whether the name, the artists or the options differ from the mix Describe a Mix generated; artist photos, which load after the editor opens, do not count.
    var hasEditsSinceGenerated: Bool {
        guard let draft = self.generatedDraft else { return false }
        return Self.withoutPhotos(draft) != Self.withoutPhotos(self.mix)
    }

    private static func withoutPhotos(_ mix: ArtistMix) -> ArtistMix {
        var mix = mix
        mix.artists = mix.artists.map { MixArtist(id: $0.id, name: $0.name, thumbnailURL: nil) }
        return mix
    }

    var canSave: Bool { !self.mix.artists.isEmpty && !self.isSaving }

    var isSearchActive: Bool {
        !self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Shown in the empty name field: the name the mix gets if the field stays empty.
    var namePlaceholder: String {
        let name = ArtistMix.defaultName(for: self.mix.artists)
        return name.isEmpty ? String(localized: "My mix") : name
    }

    /// The slider works in 0–1; the mix stores whole percents.
    var discoveryShare: Double {
        get { Double(self.mix.discoveryPercent) / 100 }
        set { self.mix.discoveryPercent = Int((newValue * 100).rounded()) }
    }

    func isSelected(_ artist: MixArtist) -> Bool {
        self.mix.artists.contains { $0.id == artist.id }
    }

    // MARK: - Actions

    func toggle(_ artist: MixArtist) {
        Haptics.tap()
        if let index = self.mix.artists.firstIndex(where: { $0.id == artist.id }) {
            self.mix.artists.remove(at: index)
        } else {
            self.mix.artists.append(artist)
        }
    }

    func removeArtists(atOffsets offsets: IndexSet) {
        self.mix.artists.remove(atOffsets: offsets)
    }

    /// Creates the playlist (new mix) or applies the changes. Returns the saved mix, or `nil`
    /// (with `failureMessage` set) when it failed.
    func save(environment: AppEnvironment) async -> ArtistMix? {
        self.isSaving = true
        defer { self.isSaving = false }
        let library = environment.mixes
        do {
            if let original = self.original {
                try await library.update(self.mix, from: original, environment: environment)
                return self.mix
            }
            return try await library.create(self.mix, environment: environment)
        } catch {
            self.failureMessage = error.localizedDescription
            return nil
        }
    }

    /// Deletes the mix and its playlist. Returns `true` on success.
    func delete(environment: AppEnvironment) async -> Bool {
        do {
            try await environment.mixes.delete(self.mix, environment: environment)
            return true
        } catch {
            self.failureMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Loading

    /// Mixes read back from a playlist description have names but no photos.
    func loadArtistPhotos(environment: AppEnvironment) async {
        for (index, artist) in self.mix.artists.enumerated() where artist.thumbnailURL == nil {
            guard let detail = try? await environment.client.getArtist(id: artist.id),
                  let url = detail.thumbnailURL ?? detail.artist.thumbnailURL,
                  self.mix.artists.indices.contains(index), self.mix.artists[index].id == artist.id
            else { continue }
            self.mix.artists[index] = MixArtist(id: artist.id, name: artist.name, thumbnailURL: url)
        }
    }

    func search(environment: AppEnvironment) async {
        let text = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            self.results = []
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        self.isSearching = true
        defer { self.isSearching = false }
        let response = try? await environment.client.search(query: text, filter: .artists)
        guard !Task.isCancelled else { return }
        self.results = (response?.artists ?? []).filter(\.hasNavigableId)
    }

    /// Most frequent artists of the recent history first, then followed artists.
    func loadSuggestions(environment: AppEnvironment) async {
        // The New Mix sheet can show the editor again (back from a described mix): load once.
        guard environment.auth.state == .signedIn, self.suggestions.isEmpty else { return }
        self.isLoadingSuggestions = true
        defer { self.isLoadingSuggestions = false }
        let history = await ArtistMixBuilder(client: environment.client).recentHistorySongs()
        let fromHistory = ArtistMixBuilder.historyArtistCounts(history).map(\.artist)
        let followed = ((try? await environment.client.getLibraryContent())?.artists ?? [])
            .filter(\.hasNavigableId).map(MixArtist.init)
        // A load cut short must not be kept as the list.
        guard !Task.isCancelled else { return }
        self.suggestions = Self.mergeSuggestions(history: fromHistory, followed: followed)
    }

    /// Deduplicates history and followed artists (history first), preferring the followed
    /// artist's photo since history entries often lack one. Keeps the first 30.
    static func mergeSuggestions(history: [MixArtist], followed: [MixArtist], limit: Int = 30) -> [MixArtist] {
        var seen = Set<String>()
        var merged: [MixArtist] = []
        for artist in history + followed where seen.insert(artist.id).inserted {
            let photo = artist.thumbnailURL ?? followed.first { $0.id == artist.id }?.thumbnailURL
            merged.append(MixArtist(id: artist.id, name: artist.name, thumbnailURL: photo))
        }
        return Array(merged.prefix(limit))
    }
}
