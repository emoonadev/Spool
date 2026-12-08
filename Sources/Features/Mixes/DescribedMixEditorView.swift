import SwiftUI

/// A described mix's settings, shared by the iOS and macOS editors: name, sentence and length; without a ready Apple Intelligence only the name can change.
struct DescribedMixEditorSections: View {
    @Bindable var model: MixEditorModel
    let availability: DescribeMixAvailability

    var body: some View {
        Section("Name") {
            TextField("Name", text: self.$model.mix.name, prompt: Text(self.model.namePlaceholder))
                .labelsHidden()
                .multilineTextAlignment(.leading)
        }
        Section {
            TextField("Description", text: self.$model.sentence, axis: .vertical)
                .lineLimit(2 ... 5)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .accessibilityLabel("Description")
                .disabled(self.availability != .ready)
            Picker("Length", selection: self.$model.mix.length) {
                ForEach(ArtistMix.Length.allCases) { length in
                    Text("\(length.trackCount) songs").tag(length)
                }
            }
            .disabled(self.availability != .ready)
        } header: {
            Text("Description")
        } footer: {
            if self.availability == .ready {
                Text("Changing the description or the length picks new songs.")
            } else {
                Text("Regenerating this mix needs Apple Intelligence")
            }
        }
    }
}

#if os(iOS)
/// The described mix editor as an iOS sheet: Cancel, Save and Delete Mix.
struct IOSDescribedMixEditorView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let model: MixEditorModel
    @State private var availability = DescribeMixAvailability.current

    var body: some View {
        NavigationStack {
            Form {
                DescribedMixEditorSections(model: self.model, availability: self.availability)
                Section {
                    Button("Delete Mix", role: .destructive) { self.model.isConfirmingDelete = true }
                        .disabled(self.model.isSaving)
                }
            }
            .navigationTitle("Edit Mix")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if self.model.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task {
                                if await self.model.save(environment: self.environment) != nil { self.dismiss() }
                            }
                        }
                        .disabled(!self.model.canSave)
                    }
                }
            }
            .mixEditorDialogs(model: self.model) { self.dismiss() }
            .interactiveDismissDisabled(self.model.isSaving)
        }
        .tracksDescribeAvailability(self.$availability)
    }
}
#endif
