import SwiftUI

/// Describe a Mix: the sentence field and the working step; a generated mix opens in the mix editor (pushed on iOS, in place on macOS).
struct DescribeMixView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model = DescribeMixModel(planner: AppleIntelligenceMixPlanner())
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        #if os(macOS)
        // The ZStack stays mounted when the form and the editor swap, so the lifecycle's
        // `onDisappear` (which stops the run) fires only when the sheet closes.
        ZStack {
            if let generated = self.model.generated {
                MixEditorView(newMix: generated.mix, described: self.actions(for: generated))
                    .id(generated.id)
            } else {
                VStack(spacing: 0) {
                    self.content
                    Divider()
                    self.macFooter
                }
                .macSheetFrame(width: 520, height: 380)
            }
        }
        .modifier(self.lifecycle)
        .interactiveDismissDisabled(self.isBusyOrShowingResult)
        #else
        NavigationStack {
            self.content
                .navigationTitle("Describe a Mix")
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                }
                .safeAreaInset(edge: .bottom) { self.bottomButton }
                .navigationDestination(item: self.$model.generated) { generated in
                    MixEditorView(newMix: generated.mix, described: self.actions(for: generated))
                        .id(generated.id)
                }
        }
        .modifier(self.lifecycle)
        // A running search or a generated mix cannot be swiped away: Stop, Back, Cancel or Save leave.
        .interactiveDismissDisabled(self.isBusyOrShowingResult)
        #endif
    }

    private var isBusyOrShowingResult: Bool {
        self.model.step == .working || self.model.generated != nil
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if case let .failed(message) = self.model.step {
            LoadFailureView(message: message) { self.find() }
                .transition(.opacity)
        } else {
            Form {
                Section {
                    TextField(
                        "Describe the music", text: self.sentenceBinding,
                        prompt: Text("Calm music for night driving, Hebrew and French"), axis: .vertical
                    )
                    .lineLimit(2 ... 5)
                    .focused(self.$isFieldFocused)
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

    @ViewBuilder
    private var fieldFooter: some View {
        if case let .describe(notice?) = self.model.step {
            Text(notice.message)
                .font(.footnote)
                .foregroundStyle(.red)
        } else if self.model.step != .working {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mood, moment, languages, artists you like…")
                Text("Apple Intelligence picks artists from what you listen to and from YouTube Music. Nothing leaves your device except the searches.")
            }
        }
    }

    private var sentenceBinding: Binding<String> {
        Binding(
            get: { self.model.sentence },
            set: { text in
                let edit = DescribeMixModel.sanitized(text)
                self.model.sentence = edit.text
                if edit.submitted, self.model.canSubmit { self.find() }
            }
        )
    }

    // MARK: - Buttons

    #if os(iOS)
    private var bottomButton: some View {
        Button {
            self.primaryAction()
        } label: {
            if self.model.step == .working {
                Label("Stop", systemImage: "stop.fill")
            } else {
                Text("Find Artists")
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

    #if os(macOS)
    private var macFooter: some View {
        HStack(spacing: 12) {
            Spacer()
            // Escape stops a running search instead of closing the sheet, and Return never stops it.
            let isWorking = self.model.step == .working
            Button("Cancel", role: .cancel) { self.dismiss() }
                .keyboardShortcut(isWorking ? nil : KeyboardShortcut.cancelAction)
            Button(isWorking ? "Stop" : "Find Artists") { self.primaryAction() }
                .keyboardShortcut(isWorking ? KeyboardShortcut.cancelAction : KeyboardShortcut.defaultAction)
                .disabled(!isWorking && !self.model.canSubmit)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
    #endif

    // MARK: - Actions

    private func primaryAction() {
        if self.model.step == .working { self.model.stop() } else { self.find() }
    }

    private func find() {
        // Return in the field and the default button can both ask: one run at a time.
        guard self.model.step != .working else { return }
        self.model.start(searcher: LiveDescribedMixSearch(environment: self.environment))
    }

    private func actions(for generated: DescribeMixModel.GeneratedMix) -> DescribedMixActions {
        DescribedMixActions(
            sentence: generated.sentence,
            back: { self.model.generated = nil },
            tryAgain: { self.find() },
            close: { self.dismiss() }
        )
    }

    /// Focus on open, stop the run when the sheet goes away, announce new rows, and close with the account.
    private var lifecycle: some ViewModifier {
        DescribeMixLifecycle(
            scope: self.environment.contentScope, rows: self.model.rows,
            appear: {
                self.isFieldFocused = true
                // The model loads while the user types.
                self.model.prewarm()
            },
            disappear: { self.model.stop() },
            scopeChanged: {
                self.model.stop()
                self.dismiss()
            }
        )
    }
}

private struct DescribeMixLifecycle: ViewModifier {
    let scope: String
    let rows: [DescribeMixModel.ProgressRow]
    let appear: () -> Void
    let disappear: () -> Void
    let scopeChanged: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: self.appear)
            .onDisappear(perform: self.disappear)
            .onChange(of: self.scope, self.scopeChanged)
            .onChange(of: self.rows.count) { old, new in
                // VoiceOver hears each step as it starts; steps that start together share one
                // announcement, since a second one would cut off the first.
                guard new > old else { return }
                let steps = self.rows.dropFirst(old).map { self.announcement(for: $0.kind) }
                AccessibilityNotification.Announcement(steps.joined(separator: ", ")).post()
            }
    }

    private func announcement(for kind: DescribeMixModel.ProgressRow.Kind) -> String {
        switch kind {
        case .readingListening: String(localized: "Reading your listening")
        case .understandingRequest: String(localized: "Understanding your request")
        case let .searching(query): String(localized: "Searching YouTube Music for “\(query)”")
        }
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
            }
        }
        .accessibilityElement(children: .combine)
    }
}
