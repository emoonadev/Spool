import SwiftUI

/// Quality, captions and speed: submenus for the video's "…" menus (the player overlay, the Mac
/// player bar). The page is asked what it offers as the video loads and after each choice.
struct YouTubePlaybackOptionsMenu: View {
    @Environment(AppEnvironment.self) private var environment

    private var player: YouTubePlayer { self.environment.youtubePlayer }

    var body: some View {
        let options = self.player.options

        Menu {
            Picker("Quality", selection: Binding(
                get: { YouTubePlaybackPreferences.quality == nil ? "auto" : (options.quality ?? "auto") },
                set: { self.player.setQuality($0 == "auto" ? nil : $0) }
            )) {
                Text(self.autoLabel(options)).tag("auto")
                ForEach(options.qualities, id: \.self) { level in
                    Text(verbatim: YouTubePlaybackOptions.label(forQuality: level)).tag(level)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label {
                Text("Quality")
            } icon: {
                Image(systemName: "slider.horizontal.3")
            }
        }
        .disabled(options.qualities.isEmpty)

        Menu {
            Picker("Captions", selection: Binding(
                get: { options.captionLanguage ?? "" },
                set: { self.player.setCaptions($0.isEmpty ? nil : $0) }
            )) {
                Text("Off").tag("")
                ForEach(options.captionTracks) { track in
                    Text(verbatim: track.name).tag(track.languageCode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Captions", systemImage: options.captionLanguage == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .disabled(options.captionTracks.isEmpty)

        Menu {
            Picker("Speed", selection: Binding(
                get: { options.rate },
                set: { self.player.setRate($0) }
            )) {
                ForEach(YouTubePlaybackOptions.rates, id: \.self) { rate in
                    Text(verbatim: YouTubePlaybackOptions.label(forRate: rate)).tag(rate)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Speed", systemImage: "gauge.with.dots.needle.50percent")
        }
    }

    /// "Auto (720p)" while YouTube picks.
    private func autoLabel(_ options: YouTubePlaybackOptions) -> String {
        let auto = String(localized: "Auto")
        guard YouTubePlaybackPreferences.quality == nil, let level = options.quality else { return auto }
        return "\(auto) (\(YouTubePlaybackOptions.label(forQuality: level)))"
    }
}
