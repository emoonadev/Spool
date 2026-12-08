import SwiftUI

/// The Describe side of the New Mix sheet: the sentence field and the working step, or why Apple Intelligence cannot be used yet.
struct DescribeMixView: View {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var model: DescribeMixModel
    let availability: DescribeMixAvailability
    /// Whether this side of the sheet is the one on screen.
    let isActive: Bool
    @FocusState private var isFieldFocused: Bool
    @AccessibilityFocusState private var isFieldAccessibilityFocused: Bool

    var body: some View {
        self.layout
            // Switching here focuses the field; switching away dismisses its keyboard.
            .onChange(of: self.takesInput) { _, takesInput in
                self.isFieldFocused = takesInput
                self.isFieldAccessibilityFocused = takesInput
                // The model loads while the user types.
                if takesInput { self.model.prewarm() }
            }
            #if os(macOS)
            // Back from a result rebuilds this side with nothing to change: focus the field again.
            // (iOS keeps the view under the pushed result.)
            .onAppear {
                if self.takesInput { self.isFieldFocused = true }
            }
            #endif
    }

    private var takesInput: Bool { self.isActive && self.availability == .ready }

    private var layout: some View {
        #if os(macOS)
        self.content
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #else
        self.content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                if !self.model.isBlocked(by: self.availability) { self.bottomButton }
            }
        #endif
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if self.model.isBlocked(by: self.availability) {
            self.unavailableMessage
        } else if case let .failed(message) = self.model.step {
            LoadFailureView(message: message) { self.model.find(environment: self.environment) }
                .transition(.opacity)
        } else {
            Form {
                Section {
                    TextField(
                        "Describe the music", text: self.sentenceBinding,
                        prompt: Text("Calm music for night driving, Hebrew and French"), axis: .vertical
                    )
                    .lineLimit(2 ... 5)
                    // A grouped form on the Mac would show the label and right-align the text.
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .focused(self.$isFieldFocused)
                    .accessibilityFocused(self.$isFieldAccessibilityFocused)
                    .disabled(self.model.step == .working)
                    .submitLabel(.go)
                    .accessibilityLabel("Describe the music")
                } footer: {
                    self.fieldFooter
                }
                if self.model.step == .working {
                    Section {
                        ForEach(self.model.rows) { row in
                            DescribeMixProgressRow(row: row)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .formStyle(.grouped)
            .animation(.easeInOut(duration: 0.2), value: self.model.step)
        }
    }

    private var unavailableMessage: some View {
        ContentUnavailableView(
            self.availability == .preparing ? "Apple Intelligence is getting ready" : "Apple Intelligence is off",
            systemImage: "wand.and.sparkles",
            description: Text(self.unavailableDescription)
        )
    }

    private var unavailableDescription: LocalizedStringKey {
        if self.availability == .preparing { return "You can describe a mix once it's ready." }
        #if os(macOS)
        return "Turn on Apple Intelligence in System Settings"
        #else
        return "Turn on Apple Intelligence in Settings"
        #endif
    }

    @ViewBuilder
    private var fieldFooter: some View {
        if case let .describe(notice?) = self.model.step {
            Text(notice.message)
                .font(.footnote)
                .foregroundStyle(.red)
        } else if self.model.step != .working {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mood, moment, languages, artists you like…")
                Text("Apple Intelligence picks songs from what you listen to and from YouTube Music. Nothing leaves your device except the searches.")
            }
        }
    }

    private var sentenceBinding: Binding<String> {
        Binding(
            get: { self.model.sentence },
            set: { text in
                let edit = DescribeMixModel.sanitized(text)
                self.model.sentence = edit.text
                if edit.submitted, self.model.canSubmit { self.model.find(environment: self.environment) }
            }
        )
    }

    // MARK: - Buttons

    #if os(iOS)
    private var bottomButton: some View {
        Button {
            self.model.primaryAction(environment: self.environment)
        } label: {
            if self.model.step == .working {
                Label("Stop", systemImage: "stop.fill")
            } else {
                Text("Find Songs")
            }
        }
        .buttonStyle(PrimaryActionButtonStyle())
        .disabled(self.model.step != .working && !self.model.canSubmit)
        .opacity(self.model.step != .working && !self.model.canSubmit ? 0.5 : 1)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }
    #endif
}

#if os(macOS)
/// The New Mix sheet's buttons on its Describe side: Cancel, and Find Songs or Stop.
struct DescribeMixMacFooter: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let model: DescribeMixModel
    let availability: DescribeMixAvailability

    var body: some View {
        HStack(spacing: 12) {
            Spacer()
            // Escape stops a running search instead of closing the sheet, and Return never stops it.
            let isWorking = self.model.step == .working
            Button("Cancel", role: .cancel) { self.dismiss() }
                .keyboardShortcut(isWorking ? nil : KeyboardShortcut.cancelAction)
            if !self.model.isBlocked(by: self.availability) {
                Button(isWorking ? "Stop" : "Find Songs") { self.model.primaryAction(environment: self.environment) }
                    .keyboardShortcut(isWorking ? KeyboardShortcut.cancelAction : KeyboardShortcut.defaultAction)
                    .disabled(!isWorking && !self.model.canSubmit)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
#endif

extension DescribeMixModel {
    /// Whether the Describe side shows why Apple Intelligence cannot be used instead of the field; a running search stays on screen.
    func isBlocked(by availability: DescribeMixAvailability) -> Bool {
        availability != .ready && self.step != .working
    }

    /// Starts a run from the sentence, unless one is already going.
    func find(environment: AppEnvironment) {
        // Return in the field and the default button can both ask: one run at a time.
        guard self.step != .working else { return }
        self.start(searcher: LiveDescribedMixSearch(environment: environment))
    }

    /// The main button: stops a running search, or starts one.
    func primaryAction(environment: AppEnvironment) {
        if self.step == .working { self.stop() } else { self.find(environment: environment) }
    }
}

/// One line of the working step: a spinner or a checkmark, and what is happening.
private struct DescribeMixProgressRow: View {
    let row: DescribeMixModel.ProgressRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // A blank line of text gives the icon column the height of the first line (on both
            // platforms and at every text size), so the icon centers on it; one width for both icons.
            Text(verbatim: " ")
                .frame(width: 20)
                .accessibilityHidden(true)
                .overlay {
                    if self.row.isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.brand)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            switch self.row.kind {
            case .readingListening:
                Text("Reading your listening")
            case .understandingRequest:
                Text("Understanding your request")
            case let .searching(query):
                Text("Searching YouTube Music for “\(query)”")
            case .choosingSongs:
                Text("Choosing the songs")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
