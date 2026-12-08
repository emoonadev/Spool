import SwiftUI

/// The songs Describe a Mix picked, before saving: name, the list (tap plays, remove), Try Again, Save and Create and Play.
struct DescribedMixResultView: View {
    let draft: DescribedMixDraft
    /// macOS Back button (iOS uses the navigation bar's back button).
    let back: () -> Void
    let tryAgain: () -> Void
    /// Closes the whole New Mix sheet after saving.
    let close: () -> Void

    var body: some View {
        #if os(macOS)
        MacDescribedMixResultView(draft: self.draft, back: self.back, tryAgain: self.tryAgain, close: self.close)
        #else
        IOSDescribedMixResultView(draft: self.draft, tryAgain: self.tryAgain, close: self.close)
        #endif
    }
}

#if os(iOS)
/// The result pushed by the New Mix sheet's navigation stack.
private struct IOSDescribedMixResultView: View {
    @Environment(AppEnvironment.self) private var environment
    let draft: DescribedMixDraft
    let tryAgain: () -> Void
    let close: () -> Void
    @State private var isConfirmingTryAgain = false

    var body: some View {
        List {
            Section {
                TextField(
                    self.draft.suggestedName.isEmpty ? String(localized: "My mix") : self.draft.suggestedName,
                    text: Binding(get: { self.draft.name }, set: { self.draft.setName($0) })
                )
            } header: {
                Text("Name")
            } footer: {
                Text("Picked by Apple Intelligence for “\(self.draft.sentence)”")
            }
            DescribedMixSongsSection(draft: self.draft)
        }
        .navigationTitle("New Mix")
        .inlineNavigationTitle()
        .navigationBarBackButtonHidden(self.draft.isSaving)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Try Again", systemImage: "arrow.clockwise") {
                    if self.draft.hasEdits { self.isConfirmingTryAgain = true } else { self.tryAgain() }
                }
                .disabled(self.draft.isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if self.draft.isSaving {
                    ProgressView()
                } else {
                    Button("Save") { Task { await self.save(thenPlay: false) } }
                        .disabled(!self.draft.canSave)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await self.save(thenPlay: true) }
            } label: {
                if self.draft.isSaving {
                    ProgressView().tint(.white)
                } else {
                    Label("Create and Play", systemImage: "play.fill")
                }
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(!self.draft.canSave)
            .opacity(self.draft.canSave ? 1 : 0.5)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .confirmsTryAgain(isPresented: self.$isConfirmingTryAgain, action: self.tryAgain)
        .describedMixResultFeedback(self.draft)
    }

    private func save(thenPlay: Bool) async {
        guard let saved = await self.draft.save(environment: self.environment) else { return }
        self.close()
        if thenPlay { self.environment.mixes.play(saved, environment: self.environment) }
    }
}
#endif

/// The picked songs of an unsaved mix: tap plays (the sheet stays open), swipe or the menu removes.
struct DescribedMixSongsSection: View {
    @Environment(AppEnvironment.self) private var environment
    let draft: DescribedMixDraft

    var body: some View {
        Section {
            ForEach(Array(self.draft.songs.enumerated()), id: \.element.videoId) { index, song in
                TrackRow(
                    song: song, index: index + 1, onRemove: { self.draft.remove(song) },
                    // Nothing is saved yet: there is no playlist to remove from.
                    removeLabel: "Remove"
                ) {
                    // The unsaved list has no playlist to queue: the song starts its radio.
                    self.environment.player.play(videoId: song.videoId, playlistId: "RDAMVM\(song.videoId)")
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) { self.draft.remove(song) }
                }
            }
        } header: {
            Text("Songs (\(self.draft.songs.count))")
        } footer: {
            if self.draft.songs.isEmpty {
                Text("No songs left. Try again for a new pick.")
            } else if self.draft.isShort {
                Text("Only \(self.draft.pickedCount) songs matched this description.")
            }
        }
    }
}

extension View {
    /// Asks before Try Again throws away the edits made to a described mix.
    func confirmsTryAgain(isPresented: Binding<Bool>, action: @escaping () -> Void) -> some View {
        self.confirmationDialog("Discard your changes and try again?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Try Again", role: .destructive, action: action)
        }
    }

    /// What both result layouts say: how many songs were found (VoiceOver) and why saving failed.
    func describedMixResultFeedback(_ draft: DescribedMixDraft) -> some View {
        self
            .onAppear {
                AccessibilityNotification.Announcement(String(localized: "\(draft.songs.count) songs found")).post()
            }
            .alert("Mix", isPresented: Binding(
                get: { draft.failureMessage != nil },
                set: { if !$0 { draft.failureMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(draft.failureMessage ?? "")
            }
    }
}
