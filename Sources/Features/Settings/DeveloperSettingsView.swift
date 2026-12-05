import SwiftUI

/// Debug and diagnostics tools, kept apart from the everyday preferences in `SettingsView`.
struct DeveloperSettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    @AppStorage("nativeNowPlaying") private var nativeNowPlaying = true
    @AppStorage("settings.handlePhoneCalls") private var handlePhoneCalls = true

    var body: some View {
        Form {
            Section {
                Toggle("Native Now Playing card", isOn: self.$nativeNowPlaying)
                #if os(iOS)
                Toggle("Pause for phone calls (relaunch)", isOn: self.$handlePhoneCalls)
                #endif
            } header: {
                Text("Behavior")
            }

            Section("Diagnostics") {
                DiagnosticsLink {
                    PlayerHealthView(player: self.environment.player)
                } label: {
                    let failing = self.environment.player.healthReport?.failing.count ?? 0
                    LabeledContent("Player health") {
                        if failing > 0 {
                            Text("\(failing) failing").foregroundStyle(.red)
                        }
                    }
                }
                Button("Inspect queue (log)") { self.environment.player.inspectQueue() }
                Button("Inspect buffer (log)") { self.environment.player.inspectBuffer() }
                DiagnosticsLink {
                    PlaybackDebugView(player: self.environment.player)
                } label: {
                    Text("Playback debug")
                }
                DiagnosticsLink {
                    APIDebugView(client: self.environment.client, player: self.environment.player)
                } label: {
                    Text("API debug")
                }
            }

            Section {
                ShareLink(item: SpikeLog.shared.fileURL) {
                    Label("Share Log", systemImage: "square.and.arrow.up")
                }
                Button("Clear Log", systemImage: "trash", role: .destructive) {
                    SpikeLog.shared.clear()
                }
            } header: {
                Text("Log")
            } footer: {
                Text("Playback events, including what the player shows during YouTube ads. No account data. Share it right after an ad that was not skipped.")
            }
        }
        .navigationTitle("Developer")
        #if os(macOS)
        .formStyle(.grouped)
        #endif
    }
}

/// Opens a diagnostics page: pushed on iOS, in a sheet on macOS. In the Settings window, a pushed
/// page adds a back button before the tabs and moves the selection highlight to the wrong one.
private struct DiagnosticsLink<Destination: View, Title: View>: View {
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Title

    #if os(macOS)
    @State private var isPresented = false

    var body: some View {
        Button { self.isPresented = true } label: { self.label() }
            .sheet(isPresented: self.$isPresented) {
                NavigationStack {
                    self.destination()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { self.isPresented = false }
                            }
                        }
                }
                .frame(width: 560, height: 520)
            }
    }
    #else
    var body: some View {
        NavigationLink(destination: self.destination, label: self.label)
    }
    #endif
}
