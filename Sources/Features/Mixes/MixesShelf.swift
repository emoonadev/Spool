import SwiftUI

/// "My Mixes" on Home. Mixes are playlists, so their cards behave like any playlist cover:
/// tap opens the playlist, the play badge plays it. The last card creates a mix.
struct MixesShelf: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var editing: EditorTarget?
    @State private var failureMessage: String?
    @State private var describeAvailability = DescribeMixAvailability.current
    @State private var isDescribing = false
    @Environment(\.scenePhase) private var scenePhase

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
                            subtitle: library.isCreating ? "Creating…" : (library.mixes.isEmpty ? "Pick your artists" : "Another set of artists"),
                            accessibilityHint: "Creates a playlist from artists you pick",
                            isBusy: library.isCreating
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isCreating)
                    if self.describeAvailability != .hidden {
                        let isEnabled = self.describeAvailability == .ready
                        Button { self.startDescribing() } label: {
                            MixShelfActionCard(
                                symbol: "wand.and.sparkles",
                                title: "Describe a Mix",
                                subtitle: self.describeSubtitle,
                                accessibilityHint: self.describeHint,
                                isEnabled: isEnabled
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!isEnabled || library.isCreating)
                    }
                    ForEach(library.mixes) { mix in
                        let entity = Self.entity(for: mix)
                        NavigationLink(value: entity) {
                            MediaCard(entity: entity)
                                .overlay(alignment: .top) {
                                    if library.busyPlaylistId == mix.playlistId {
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
            MixEditorView(mix: target.mix)
        }
        .sheet(isPresented: self.$isDescribing) { DescribeMixView() }
        .alert("Mix", isPresented: Binding(
            get: { self.failureMessage != nil },
            set: { if !$0 { self.failureMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(self.failureMessage ?? "")
        }
        .onAppear { self.describeAvailability = .current }
        .onChange(of: self.scenePhase) { _, phase in
            if phase == .active { self.describeAvailability = .current }
        }
        .task(id: self.describeAvailability) {
            // The model can finish downloading, or Apple Intelligence be turned on, without
            // the app changing scene phase: poll while the card waits for it.
            while self.describeAvailability == .preparing || self.describeAvailability == .off {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self.describeAvailability = .current
            }
        }
        .task(id: self.environment.contentScope) {
            guard self.environment.auth.state == .signedIn else { return }
            await library.refreshIfNeeded(client: self.environment.client, scope: self.environment.libraryScope)
        }
    }

    @ViewBuilder
    private func menu(for mix: ArtistMix) -> some View {
        let library = self.environment.mixes
        Button("Play", systemImage: "play.fill") { library.play(mix, environment: self.environment) }
        Button("Regenerate", systemImage: "arrow.triangle.2.circlepath") {
            Task {
                do { try await library.regenerate(mix, environment: self.environment) } catch {
                    self.failureMessage = error.localizedDescription
                }
            }
        }
        Button("Edit Mix…", systemImage: "slider.horizontal.3") { self.editing = EditorTarget(mix: mix) }
    }

    /// The card's second line, short enough for one line: what it does, or why it is disabled.
    private var describeSubtitle: LocalizedStringKey {
        switch self.describeAvailability {
        case .off: "Turn on in Settings"
        case .preparing: "Getting ready…"
        case .ready, .hidden: "From a sentence"
        }
    }

    /// What VoiceOver says after the title: what the card does, or the full reason it is disabled.
    private var describeHint: LocalizedStringKey {
        switch self.describeAvailability {
        case .off:
            #if os(macOS)
            "Turn on Apple Intelligence in System Settings"
            #else
            "Turn on Apple Intelligence in Settings"
            #endif
        case .preparing: "Apple Intelligence is getting ready"
        case .ready, .hidden: "Creates a mix from a sentence with Apple Intelligence"
        }
    }

    private func startDescribing() {
        self.describeAvailability = .current
        guard self.describeAvailability == .ready else { return }
        guard self.environment.auth.state == .signedIn else {
            self.environment.isLoginPresented = true
            return
        }
        self.isDescribing = true
    }

    private func startNewMix() {
        guard self.environment.auth.state == .signedIn else {
            self.environment.isLoginPresented = true
            return
        }
        self.editing = EditorTarget(mix: nil)
    }

    static func entity(for mix: ArtistMix) -> MediaEntity {
        // The subtitle names the mix's artists: it offers each one's page.
        let authors = mix.artists
            .filter { Artist.isNavigableId($0.id) }
            .map { MediaEntity.Author(name: $0.name, target: .artist(id: $0.id)) }
        return MediaEntity(
            id: "mix-\(mix.id)", title: mix.displayName, subtitle: mix.artistSummary,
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
    /// `false` draws the symbol and the title in secondary color (the caller also disables the card).
    var isEnabled = true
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
                            .foregroundStyle(self.isEnabled ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.secondary))
                    }
                }
            Text(self.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(self.isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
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
