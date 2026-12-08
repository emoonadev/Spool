import SwiftUI

/// The described mix editor as a macOS sheet: name, sentence and length in one form, Delete Mix…, Cancel and Save.
struct MacDescribedMixEditorView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let model: MixEditorModel
    @State private var availability = DescribeMixAvailability.current

    var body: some View {
        VStack(spacing: 0) {
            Text("Edit Mix")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            Divider()
            Form {
                DescribedMixEditorSections(model: self.model, availability: self.availability)
            }
            .formStyle(.grouped)
            Divider()
            HStack(spacing: 12) {
                Button("Delete Mix…", role: .destructive) { self.model.isConfirmingDelete = true }
                    .disabled(self.model.isSaving)
                Spacer()
                if self.model.isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Cancel", role: .cancel) { self.dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    Task {
                        if await self.model.save(environment: self.environment) != nil { self.dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!self.model.canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 480, height: 460)
        .mixEditorDialogs(model: self.model) { self.dismiss() }
        .tracksDescribeAvailability(self.$availability)
    }
}
