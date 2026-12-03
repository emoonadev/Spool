import SwiftUI

extension AppSource {
    var title: LocalizedStringKey {
        switch self {
        case .music: "Music"
        case .youtube: "YouTube"
        }
    }
}

/// Music ⇄ YouTube switch. Only the screens change: playback keeps going.
struct SourcePicker: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Picker("Source", selection: self.selection) {
            ForEach(AppSource.allCases) { source in
                Text(source.title).tag(source)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// Each tab's bar has its own picker, so the tap feedback lives in the setter, not in an
    /// `onChange` that every picker would run.
    private var selection: Binding<AppSource> {
        Binding(
            get: { self.environment.source },
            set: { source in
                guard source != self.environment.source else { return }
                Haptics.tap()
                self.environment.source = source
            }
        )
    }
}

/// The switch in the leading side of each tab's navigation bar (iOS). On macOS it sits at the
/// top of the sidebar.
struct SourceToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        if !Platform.isMac {
            ToolbarItem(placement: .leadingBar) {
                SourcePicker()
            }
            // The segmented control draws its own track: no glass capsule around it.
            .sharedBackgroundVisibility(.hidden)
        }
    }
}
