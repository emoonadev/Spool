import Foundation
import Testing

@testable import KasetiOS

@MainActor
struct MixEditorModelTests {
    private static func artist(_ id: String, photo: String? = nil) -> MixArtist {
        MixArtist(id: id, name: id.uppercased(), thumbnailURL: photo.flatMap(URL.init(string:)))
    }

    @Test func togglesArtistsInAndOut() {
        let model = MixEditorModel()
        let artist = Self.artist("UCa")
        #expect(!model.canSave)
        model.toggle(artist)
        #expect(model.isSelected(artist))
        #expect(model.canSave)
        model.toggle(artist)
        #expect(model.mix.artists.isEmpty)
    }

    @Test func discoveryShareRoundsToWholePercents() {
        let model = MixEditorModel()
        model.discoveryShare = 0.30000000000000004
        #expect(model.mix.discoveryPercent == 30)
        #expect(model.discoveryShare == 0.3)
    }

    @Test func mergesSuggestionsHistoryFirstWithFollowedPhotos() {
        let merged = MixEditorModel.mergeSuggestions(
            history: [Self.artist("UCb"), Self.artist("UCa")],
            followed: [Self.artist("UCa", photo: "https://example.com/a.jpg"), Self.artist("UCc")],
            limit: 2
        )
        #expect(merged.map(\.id) == ["UCb", "UCa"])
        #expect(merged[1].thumbnailURL?.absoluteString == "https://example.com/a.jpg")
    }

    @Test func newMixDraftIsNewAndSavable() {
        let draft = ArtistMix(playlistId: "PLx", name: "Night", artists: [Self.artist("UCa")], discoveryPercent: 30)
        let model = MixEditorModel(newMix: draft)
        #expect(model.isNew)
        #expect(model.mix.playlistId == nil)
        #expect(model.mix.artists.map(\.id) == ["UCa"])
        #expect(model.mix.discoveryPercent == 30)
        #expect(model.canSave)
    }

    @Test func loadedPhotosAreNotEditsButUntickingAnArtistIs() {
        let model = MixEditorModel(newMix: ArtistMix(name: "Night", artists: [Self.artist("UCa"), Self.artist("UCb")]))
        // What `loadArtistPhotos` does once the editor is open.
        let first = model.mix.artists[0]
        model.mix.artists[0] = MixArtist(id: first.id, name: first.name, thumbnailURL: URL(string: "https://example.com/a.jpg"))
        #expect(!model.hasEditsSinceGenerated)
        model.toggle(model.mix.artists[1])
        #expect(model.hasEditsSinceGenerated)
    }

    @Test func editsToAGeneratedMixAreDetected() {
        let model = MixEditorModel(newMix: ArtistMix(name: "Night", artists: [Self.artist("UCa")]))
        #expect(!model.hasEditsSinceGenerated)
        model.mix.name = "Other"
        #expect(model.hasEditsSinceGenerated)
        model.mix.name = "Night"
        #expect(!model.hasEditsSinceGenerated)
        model.mix.discoveryPercent = 20
        #expect(model.hasEditsSinceGenerated)
        #expect(!MixEditorModel(mix: nil).hasEditsSinceGenerated)
    }
}
