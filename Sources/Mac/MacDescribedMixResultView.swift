import SwiftUI

/// The Describe a Mix result as the New Mix sheet's content on macOS: header, name and song list in one column, and Back, Try Again, Cancel, Save and Create and Play.
struct MacDescribedMixResultView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let draft: DescribedMixDraft
    let back: () -> Void
    let tryAgain: () -> Void
    let close: () -> Void
    @State private var isConfirmingTryAgain = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("New Mix")
                    .font(.headline)
                Text("Picked by Apple Intelligence for “\(self.draft.sentence)”")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            Form {
                Section("Name") {
                    TextField(
                        "Name", text: Binding(get: { self.draft.name }, set: { self.draft.setName($0) }),
                        prompt: Text(self.draft.suggestedName.isEmpty ? String(localized: "My mix") : self.draft.suggestedName)
                    )
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                }
                DescribedMixSongsSection(draft: self.draft)
            }
            .formStyle(.grouped)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            self.footer
        }
        // The mix editor's size, so the sheet does not jump.
        .frame(minWidth: 780, idealWidth: 840, minHeight: 560, idealHeight: 640)
        .confirmsTryAgain(isPresented: self.$isConfirmingTryAgain, action: self.tryAgain)
        .describedMixResultFeedback(self.draft)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            // Escape goes back to the sentence, so it never drops a composed mix.
            Button("Back", action: self.back)
                .keyboardShortcut(.cancelAction)
                .disabled(self.draft.isSaving)
            Button("Try Again", systemImage: "arrow.clockwise") {
                if self.draft.hasEdits { self.isConfirmingTryAgain = true } else { self.tryAgain() }
            }
            .disabled(self.draft.isSaving)
            Spacer()
            if self.draft.isSaving {
                ProgressView()
                    .controlSize(.small)
            }
            Button("Cancel", role: .cancel) { self.dismiss() }
                .disabled(self.draft.isSaving)
            Button("Save") { Task { await self.save(thenPlay: false) } }
                .disabled(!self.draft.canSave)
            Button("Create and Play") { Task { await self.save(thenPlay: true) } }
                .keyboardShortcut(.defaultAction)
                .disabled(!self.draft.canSave)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func save(thenPlay: Bool) async {
        guard let saved = await self.draft.save(environment: self.environment) else { return }
        self.close()
        if thenPlay { self.environment.mixes.play(saved, environment: self.environment) }
    }
}
