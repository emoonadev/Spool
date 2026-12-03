import SwiftUI

/// Remote artwork, or `placeholder` until it is loaded. `size` says how large it is drawn.
struct ArtworkView<Placeholder: View>: View {
    let url: URL?
    var size: ArtworkSize = .card
    @ViewBuilder var placeholder: Placeholder

    @State private var loaded: (request: Request, image: CGImage)?

    private struct Request: Hashable {
        let url: URL?
        let size: ArtworkSize
    }

    var body: some View {
        let request = Request(url: self.url, size: self.size)
        ZStack {
            if let image = self.image(for: request) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                self.placeholder
            }
        }
        .task(id: request) {
            guard let url = request.url else { return }
            let image = await ArtworkCache.shared.image(for: url, size: request.size)
            guard !Task.isCancelled, let image else { return }
            self.loaded = (request, image)
        }
    }

    /// The loaded image only while it is for this URL: a reused view never shows another cover.
    private func image(for request: Request) -> CGImage? {
        if let loaded, loaded.request == request { return loaded.image }
        return request.url.flatMap { ArtworkCache.shared.cached($0, size: request.size) }
    }
}

extension ArtworkView where Placeholder == MusicPlaceholder {
    init(url: URL?, size: ArtworkSize = .card) {
        self.init(url: url, size: size) { MusicPlaceholder() }
    }
}

/// The neutral placeholder of covers.
struct MusicPlaceholder: View {
    var body: some View {
        Rectangle().fill(.quaternary).overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
    }
}
