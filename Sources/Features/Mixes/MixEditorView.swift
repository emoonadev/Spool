import SwiftUI

/// Creates or edits an artist mix: picked artists, suggestions (followed artists and the
/// history), artist search, and the options. Saving creates (or updates) the mix's private
/// YouTube Music playlist; "Play" saves and starts it.
///
/// iOS shows a navigation form with a bottom "Play" button; macOS shows a two-pane sheet
/// (`MacMixEditorView`) with the actions at the bottom trailing edge.
struct MixEditorView: View {
    @State private var model: MixEditorModel
    private let described: DescribedMixActions?

    /// Edits a saved mix; a new one starts in `NewMixView`.
    init(mix: ArtistMix) {
        self._model = State(initialValue: MixEditorModel(mix: mix))
        self.described = nil
    }

    /// Shows a mix made by Describe a Mix, with its sentence note, Back and Try Again.
    init(newMix: ArtistMix, described: DescribedMixActions) {
        self._model = State(initialValue: MixEditorModel(newMix: newMix))
        self.described = described
    }

    var body: some View {
        #if os(macOS)
        MacMixEditorView(model: self.model, described: self.described)
            .interactiveDismissDisabled(self.model.isSaving || self.described != nil)
        #else
        if let described {
            // Pushed by the New Mix sheet's navigation stack: no stack of its own.
            IOSMixEditorForm(model: self.model, described: described, close: described.close)
                .interactiveDismissDisabled()
        } else {
            IOSMixEditorView(model: self.model)
        }
        #endif
    }
}

/// What the editor adds when it shows a mix made by Describe a Mix: the sentence note, Back and Try Again.
struct DescribedMixActions {
    let sentence: String
    /// macOS Back button (iOS uses the navigation bar's back button).
    let back: () -> Void
    let tryAgain: () -> Void
    /// Closes the whole sheet after saving (iOS: the editor is pushed, so `dismiss` would only pop).
    let close: () -> Void
}

#if os(iOS)
/// The standalone iOS editor sheet: the form inside its own navigation stack.
private struct IOSMixEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: MixEditorModel

    var body: some View {
        NavigationStack {
            IOSMixEditorForm(model: self.model, described: nil, close: { self.dismiss() })
                .interactiveDismissDisabled(self.model.isSaving)
        }
    }
}

/// The iOS mix editor without its navigation stack, so it can be the root of a sheet or be pushed by another flow; its owner decides when the sheet can be swiped away.
struct IOSMixEditorForm: View {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var model: MixEditorModel
    /// Set when the editor shows a mix made by Describe a Mix: adds the sentence note and Try Again.
    let described: DescribedMixActions?
    /// Leaves the editor: closes the sheet, or, when pushed by Describe a Mix, the whole describe sheet.
    let close: () -> Void
    /// `false` while the New Mix sheet shows its other segment over the form: no Save button, no focus.
    var isActive = true
    /// `false` when the owner attaches the artist search field itself, to remove it with a segment.
    var ownsSearchField = true
    @State private var isConfirmingTryAgain = false

    var body: some View {
        List {
            if self.model.query.isEmpty {
                self.nameSection
                self.optionsSection
                self.artistsSection
                self.suggestionsSection
                if !self.model.isNew {
                    Section {
                        Button("Delete Mix", role: .destructive) { self.model.isConfirmingDelete = true }
                    }
                }
            } else {
                self.resultsSection
            }
        }
        .disabled(!self.isActive)
        .modifier(OwnedMixArtistSearch(isOwned: self.ownsSearchField, text: self.$model.query))
        .navigationTitle(self.model.isNew ? "New Mix" : "Edit Mix")
        .inlineNavigationTitle()
        .toolbar {
            // A described mix has the back button instead; swiping down is disabled so the result is not lost.
            if let described = self.described {
                ToolbarItem(placement: .primaryAction) {
                    Button("Try Again", systemImage: "arrow.clockwise") {
                        if self.model.hasEditsSinceGenerated { self.isConfirmingTryAgain = true } else { described.tryAgain() }
                    }
                    .disabled(self.model.isSaving)
                }
            } else {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.close() } }
            }
            if self.isActive {
                ToolbarItem(placement: .confirmationAction) {
                    if self.model.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await self.save(thenPlay: false) } }
                            .disabled(self.model.mix.artists.isEmpty)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if self.model.query.isEmpty {
                Button {
                    Task { await self.save(thenPlay: true) }
                } label: {
                    if self.model.isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Label(self.model.isNew ? "Create and Play" : "Save and Play", systemImage: "play.fill")
                    }
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(!self.model.canSave)
                .opacity(self.model.mix.artists.isEmpty ? 0.5 : 1)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .mixEditorDialogs(model: self.model) { self.close() }
        .confirmsTryAgain(isPresented: self.$isConfirmingTryAgain) { self.described?.tryAgain() }
        .task {
            await self.model.loadArtistPhotos(environment: self.environment)
            await self.model.loadSuggestions(environment: self.environment)
        }
        .task(id: self.model.query) { await self.model.search(environment: self.environment) }
        .onAppear {
            if self.described != nil { AccessibilityNotification.Announcement(String(localized: "Artists found")).post() }
        }
    }

    private func save(thenPlay: Bool) async {
        guard let saved = await self.model.save(environment: self.environment) else { return }
        self.close()
        if thenPlay { self.environment.mixes.play(saved, environment: self.environment) }
    }

    // MARK: - Sections

    private var nameSection: some View {
        Section("Name") {
            TextField(self.model.namePlaceholder, text: self.$model.mix.name)
        }
    }

    @ViewBuilder
    private var artistsSection: some View {
        Section {
            if self.model.mix.artists.isEmpty {
                Text("Add artists from the suggestions or search for them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(self.model.mix.artists) { artist in
                MixArtistRow(artist: artist, isSelected: true) { self.model.toggle(artist) }
            }
            .onDelete { self.model.removeArtists(atOffsets: $0) }
        } header: {
            Text("Artists (\(self.model.mix.artists.count))")
        } footer: {
            if let described = self.described {
                Text("Picked by Apple Intelligence for “\(described.sentence)”")
            }
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        // Picked artists stay in place with a checkmark (the selection is the section above).
        if !self.model.suggestions.isEmpty {
            Section {
                ForEach(self.model.suggestions) { artist in
                    MixArtistRow(artist: artist, isSelected: self.model.isSelected(artist)) {
                        self.model.toggle(artist)
                    }
                }
            } header: {
                Text("Suggestions")
            } footer: {
                Text("From the artists you follow and your recent history.")
            }
        }
    }

    private var optionsSection: some View {
        Section {
            Picker("Length", selection: self.$model.mix.length) {
                ForEach(ArtistMix.Length.allCases) { length in
                    Text("\(length.trackCount) songs").tag(length)
                }
            }
            Toggle("Include similar artists", isOn: self.$model.mix.includesSimilarArtists)
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Discoveries") {
                    Text(self.model.mix.discoveryPercent, format: .percent)
                        .monospacedDigit()
                }
                Slider(value: self.$model.discoveryShare, in: 0 ... 1, step: 0.1) {
                    Text("Discoveries")
                } minimumValueLabel: {
                    Text(0, format: .percent)
                } maximumValueLabel: {
                    Text(100, format: .percent)
                }
                .tint(Color.brand)
                .accessibilityValue(Text(self.model.mix.discoveryPercent, format: .percent))
            }
            Toggle("Skip recently played", isOn: self.$model.mix.skipsRecentlyPlayed)
        } header: {
            Text("Options")
        } footer: {
            Text("Discoveries are lesser-known songs by these artists; the slider sets how much of the mix they make up. The mix is a private playlist in your YouTube Music account; regenerate it any time for a new pick.")
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        if self.model.isSearching, self.model.results.isEmpty {
            ProgressView().frame(maxWidth: .infinity)
        } else if self.model.results.isEmpty {
            ContentUnavailableView.search(text: self.model.query)
        } else {
            Section("Artists") {
                ForEach(self.model.results) { artist in
                    let mixArtist = MixArtist(artist)
                    MixArtistRow(artist: mixArtist, isSelected: self.model.isSelected(mixArtist)) {
                        self.model.toggle(mixArtist)
                    }
                }
            }
        }
    }
}

extension View {
    /// The mix editor's artist search field, pinned under the navigation bar.
    func mixArtistSearch(text: Binding<String>) -> some View {
        self.searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search artists")
    }
}

/// Adds the artist search field when the form owns it; `isOwned` never changes for a given form.
private struct OwnedMixArtistSearch: ViewModifier {
    let isOwned: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if self.isOwned {
            content.mixArtistSearch(text: self.$text)
        } else {
            content
        }
    }
}

/// Circular photo, name and a select / deselect control.
private struct MixArtistRow: View {
    let artist: MixArtist
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: self.toggle) {
            HStack(spacing: 12) {
                ArtworkView(url: self.artist.thumbnailURL, size: .row)
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
                Text(self.artist.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: self.isSelected ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundStyle(self.isSelected ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.secondary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(self.isSelected ? .isSelected : [])
        .accessibilityHint(self.isSelected ? "Removes the artist from the mix" : "Adds the artist to the mix")
    }
}
#endif

extension View {
    /// The delete confirmation and the failure alert, shared by both editor layouts.
    func mixEditorDialogs(model: MixEditorModel, onDeleted: @escaping () -> Void) -> some View {
        self.modifier(MixEditorDialogs(model: model, onDeleted: onDeleted))
    }
}

extension View {
    /// Asks before Try Again throws away the edits made to a described mix.
    func confirmsTryAgain(isPresented: Binding<Bool>, action: @escaping () -> Void) -> some View {
        self.confirmationDialog("Discard your changes and try again?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Try Again", role: .destructive, action: action)
        }
    }
}

private struct MixEditorDialogs: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var model: MixEditorModel
    let onDeleted: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete this mix?", isPresented: self.$model.isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Mix", role: .destructive) {
                    Task {
                        if await self.model.delete(environment: self.environment) { self.onDeleted() }
                    }
                }
            } message: {
                Text("The playlist is deleted from your YouTube Music account.")
            }
            .alert("Mix", isPresented: Binding(
                get: { self.model.failureMessage != nil },
                set: { if !$0 { self.model.failureMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.model.failureMessage ?? "")
            }
    }
}
