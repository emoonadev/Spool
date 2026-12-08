import SwiftUI

/// "My Mixes" on Home. Mixes are playlists, so their cards behave like any playlist cover:
/// tap opens the playlist, the play badge plays it. The last card creates a mix.
struct MixesShelf: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var editing: EditorTarget?
    @State private var failureMessage: String?
    @State private var describeAvailability = DescribeMixAvailability.current

    private struct EditorTarget: Identifiable {
        let mix: ArtistMix?
        var id: String { self.mix?.id ?? "new" }
    }

    var body: some View {
        let library = self.environment.mixes
        VStack(alignment: .leading, spacing: 10) {
            Text("My Mixes")
                .font(.title2.weight(.bold))
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AdaptiveLayout.cardSpacing) {
                    Button { self.startNewMix() } label: {
                        MixShelfActionCard(
                            symbol: "plus",
                            title: "New Mix",
                            subtitle: Self.newMixSubtitle(
                                availability: self.describeAvailability,
                                isCreating: library.isCreating, hasMixes: !library.mixes.isEmpty
                            ),
                            accessibilityHint: Self.newMixHint(availability: self.describeAvailability),
                            isBusy: library.isCreating
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isCreating)
                    ForEach(library.mixes) { mix in
                        let entity = Self.entity(for: mix)
                        NavigationLink(value: entity) {
                            MediaCard(entity: entity)
                                .overlay(alignment: .top) {
                                    if library.isBusy(mix) {
                                        ProgressView()
                                            .frame(width: AdaptiveLayout.cardWidth, height: AdaptiveLayout.cardWidth)
                                            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .neutralMenuTint()
                        .contextMenu { self.menu(for: mix) }
                    }
                }
                .padding(.horizontal, AdaptiveLayout.horizontalPadding)
                .padding(.vertical, 4)
            }
        }
        .sheet(item: self.$editing) { target in
            if let mix = target.mix {
                MixEditorView(mix: mix)
            } else {
                NewMixView()
            }
        }
        .alert("Mix", isPresented: Binding(
            get: { self.failureMessage != nil },
            set: { if !$0 { self.failureMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(self.failureMessage ?? "")
        }
        .tracksDescribeAvailability(self.$describeAvailability)
        .task(id: self.environment.contentScope) {
            guard self.environment.auth.state == .signedIn else { return }
            await library.refreshIfNeeded(client: self.environment.client, scope: self.environment.libraryScope)
        }
    }

    @ViewBuilder
    private func menu(for mix: ArtistMix) -> some View {
        let library = self.environment.mixes
        Button("Play", systemImage: "play.fill") { library.play(mix, environment: self.environment) }
        let blocker = ArtistMixLibrary.regenerationBlocker(for: mix, availability: self.describeAvailability)
        Button {
            Task {
                do { try await library.regenerate(mix, environment: self.environment) } catch {
                    self.failureMessage = error.localizedDescription
                }
            }
        } label: {
            Text("Regenerate")
            // A menu item's second line: why it is off.
            if let blocker { Text(blocker) }
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .disabled(blocker != nil || library.isBusy(mix))
        Button("Edit Mix…", systemImage: "slider.horizontal.3") { self.editing = EditorTarget(mix: mix) }
    }

    /// The New Mix card's second line.
    static func newMixSubtitle(availability: DescribeMixAvailability, isCreating: Bool, hasMixes: Bool) -> LocalizedStringKey {
        if isCreating { return "Creating…" }
        if availability.offersDescribe { return "Pick or describe" }
        return hasMixes ? "Another set of artists" : "Pick your artists"
    }

    /// What VoiceOver says after the New Mix card's title.
    static func newMixHint(availability: DescribeMixAvailability) -> LocalizedStringKey {
        availability.offersDescribe
            ? "Creates a playlist from artists you pick or from a sentence"
            : "Creates a playlist from artists you pick"
    }

    private func startNewMix() {
        guard self.environment.auth.state == .signedIn else {
            self.environment.isLoginPresented = true
            return
        }
        self.editing = EditorTarget(mix: nil)
    }

    static func entity(for mix: ArtistMix) -> MediaEntity {
        // The subtitle names the mix's artists (it offers each one's page), or quotes the sentence
        // of a described mix, which has none.
        let authors = mix.artists
            .filter { Artist.isNavigableId($0.id) }
            .map { MediaEntity.Author(name: $0.name, target: .artist(id: $0.id)) }
        return MediaEntity(
            id: "mix-\(mix.id)", title: mix.displayName, subtitle: mix.summary,
            thumbnailURL: mix.thumbnailURL, target: .playlist(id: mix.playlistId ?? ""), isCircular: false,
            author: authors.first, otherAuthors: Array(authors.dropFirst())
        )
    }
}

/// Dashed square with a symbol; doubles as the explanation when there are no mixes yet.
private struct MixShelfActionCard: View {
    let symbol: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let accessibilityHint: LocalizedStringKey
    /// Shows a progress indicator instead of the symbol.
    var isBusy = false
    private let width: CGFloat = AdaptiveLayout.cardWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .frame(width: self.width, height: self.width)
                .overlay {
                    if self.isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: self.symbol)
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(Color.brand)
                    }
                }
            Text(self.title)
                .font(.subheadline.weight(.semibold))
                .padding(.top, 2)
            Text(self.subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: self.width, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint(self.accessibilityHint)
    }
}
