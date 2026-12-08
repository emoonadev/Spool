import SwiftUI

/// The New Mix sheet: a segmented control switches between picking artists (the mix editor) and describing the mix; without Apple Intelligence support it is the plain editor.
struct NewMixView: View {
    private enum Segment {
        case artists
        case describe
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif
    // Both sides' input lives here, so switching segments (or showing a result) keeps it.
    @State private var editor = MixEditorModel()
    @State private var describe = DescribeMixModel(planner: AppleIntelligenceMixPlanner())
    @State private var segment: Segment = .artists
    @State private var availability = DescribeMixAvailability.current

    var body: some View {
        // The lifecycle sits on a container that stays mounted when the content swaps, so its
        // `onDisappear` (which stops the run) fires only when the sheet closes.
        self.layout
            .modifier(NewMixLifecycle(
                scope: self.environment.contentScope, rows: self.describe.rows,
                disappear: { self.describe.stop() },
                scopeChanged: {
                    self.describe.stop()
                    self.dismiss()
                }
            ))
            // A running search, a generated mix or a save cannot be swiped away.
            .interactiveDismissDisabled(
                self.describe.step == .working || self.describe.generated != nil || self.editor.isSaving
            )
            .onAppear { self.availability = .current }
            .onChange(of: self.scenePhase) { _, phase in
                if phase == .active { self.availability = .current }
            }
            .task(id: self.availability) {
                // The model can finish downloading, or Apple Intelligence be turned on, without
                // the app changing scene phase: poll while the Describe side waits for it.
                while self.availability == .preparing || self.availability == .off {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    self.availability = .current
                }
            }
    }

    private var shownSegment: Segment {
        self.availability.offersDescribe ? self.segment : .artists
    }

    private var segmentPicker: some View {
        Picker("How to make the mix", selection: self.$segment) {
            Text("Artists").tag(Segment.artists)
            Text("Describe").tag(Segment.describe)
        }
        .pickerStyle(.segmented)
        .disabled(self.describe.step == .working)
    }

    private var describeView: some View {
        DescribeMixView(model: self.describe, availability: self.availability, isActive: self.shownSegment == .describe)
    }

    private func actions(for generated: DescribeMixModel.GeneratedMix) -> DescribedMixActions {
        DescribedMixActions(
            sentence: generated.sentence,
            back: { self.describe.generated = nil },
            tryAgain: { self.describe.find(environment: self.environment) },
            close: { self.dismiss() }
        )
    }

    // MARK: - Layout

    #if os(macOS)
    private var layout: some View {
        ZStack {
            if let generated = self.describe.generated {
                MixEditorView(newMix: generated.mix, described: self.actions(for: generated))
                    .id(generated.id)
            } else {
                MacMixEditorView(model: self.editor, segments: self.macSegments)
            }
        }
    }

    private var macSegments: MacMixEditorSegments? {
        guard self.availability.offersDescribe else { return nil }
        return MacMixEditorSegments(
            picker: AnyView(self.segmentPicker.labelsHidden().fixedSize()),
            showsDescribe: self.shownSegment == .describe,
            describe: AnyView(self.describeView),
            describeFooter: AnyView(DescribeMixMacFooter(model: self.describe, availability: self.availability))
        )
    }
    #else
    private var layout: some View {
        @Bindable var describe = self.describe
        let shown = self.shownSegment
        let offersDescribe = self.availability.offersDescribe
        let isLargeText = self.dynamicTypeSize.isAccessibilitySize
        return NavigationStack {
            ZStack {
                IOSMixEditorForm(
                    model: self.editor, described: nil, close: { self.dismiss() },
                    isActive: shown == .artists, ownsSearchField: false
                )
                .opacity(shown == .artists ? 1 : 0)
                .allowsHitTesting(shown == .artists)
                .accessibilityHidden(shown != .artists)
                if offersDescribe {
                    self.describeView
                        .opacity(shown == .describe ? 1 : 0)
                        .allowsHitTesting(shown == .describe)
                        .accessibilityHidden(shown != .describe)
                        .disabled(shown != .describe)
                }
                // The search field hangs on its own view: adding and removing it with the segment
                // leaves the form's identity, and so its scroll position, alone.
                if shown == .artists {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                        .mixArtistSearch(text: Bindable(self.editor).query)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: shown)
            // At accessibility text sizes the segments do not fit in the navigation bar.
            .safeAreaInset(edge: .top, spacing: 0) {
                if offersDescribe, isLargeText {
                    self.segmentPicker
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                        .background(.bar)
                }
            }
            .toolbar {
                if offersDescribe, !isLargeText {
                    ToolbarItem(placement: .principal) {
                        // A new control for each enabled state: Try Again disables it while the
                        // result is still popping, which leaves labels drawn over one another.
                        self.segmentPicker
                            .fixedSize()
                            .id(self.describe.step == .working)
                    }
                }
            }
            .navigationDestination(item: $describe.generated) { generated in
                MixEditorView(newMix: generated.mix, described: self.actions(for: generated))
                    .id(generated.id)
            }
        }
    }
    #endif
}

/// Stops the run when the sheet goes away, closes it with the account, and announces new progress rows.
private struct NewMixLifecycle: ViewModifier {
    let scope: String
    let rows: [DescribeMixModel.ProgressRow]
    let disappear: () -> Void
    let scopeChanged: () -> Void

    func body(content: Content) -> some View {
        content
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
