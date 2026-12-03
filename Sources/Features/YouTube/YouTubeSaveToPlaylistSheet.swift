import Observation
import SwiftUI

/// "Save to…": the account's playlists (Watch Later first), each checked when it holds the
/// video; a tap adds or removes it at once. A new playlist can be made with the video in it.
@MainActor
@Observable
final class YouTubeSaveToPlaylistModel {
    enum Phase: Equatable { case loading, loaded, failed(String) }

    let video: YouTubeVideo
    private(set) var phase: Phase = .loading
    private(set) var options: [YouTubePlaylistOption] = []
    private let client: YouTubeClient

    init(video: YouTubeVideo, client: YouTubeClient) {
        self.video = video
        self.client = client
    }

    func load() async {
        self.phase = .loading
        do {
            self.options = try await self.client.playlistOptions(for: self.video.videoId)
            self.phase = .loaded
        } catch {
            self.phase = .failed(error.localizedDescription)
        }
    }

    /// Adds the video to the playlist, or takes it out: shown at once, put back if refused.
    func toggle(_ option: YouTubePlaylistOption) async throws {
        guard let index = self.options.firstIndex(where: { $0.id == option.id }) else { return }
        let adding = !option.containsVideo
        self.options[index].containsVideo = adding
        do {
            if adding {
                try await self.client.add(videoId: self.video.videoId, toPlaylist: option.playlistId)
            } else {
                try await self.client.remove(videoId: self.video.videoId, fromPlaylist: option.playlistId)
            }
        } catch {
            self.options[index].containsVideo = !adding
            throw error
        }
    }

    func create(title: String, isPrivate: Bool) async throws {
        let id = try await self.client.createPlaylist(title: title, isPrivate: isPrivate, videoId: self.video.videoId)
        self.options.append(YouTubePlaylistOption(
            playlistId: id ?? "new-\(UUID().uuidString)", title: title, isPrivate: isPrivate, containsVideo: true
        ))
    }
}

struct YouTubeSaveToPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model: YouTubeSaveToPlaylistModel
    @State private var isCreating = false
    @State private var newTitle = ""
    @State private var newIsPrivate = true
    @State private var isSubmitting = false

    init(video: YouTubeVideo, client: YouTubeClient) {
        self._model = State(initialValue: YouTubeSaveToPlaylistModel(video: video, client: client))
    }

    var body: some View {
        NavigationStack {
            Form {
                switch self.model.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity)
                case let .failed(message):
                    LoadFailureView(message: message) { Task { await self.model.load() } }
                case .loaded:
                    Section {
                        ForEach(self.model.options) { option in
                            Button {
                                self.toggle(option)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: option.containsVideo ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(option.containsVideo ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                        .font(.title3)
                                    Text(option.title)
                                    Spacer(minLength: 0)
                                    Image(systemName: option.isPrivate ? "lock" : "globe")
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel(option.isPrivate ? Text("Private") : Text("Public"))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(option.containsVideo ? .isSelected : [])
                        }
                    }
                    Section {
                        if self.isCreating {
                            TextField("Playlist name", text: self.$newTitle)
                                .onSubmit(self.create)
                            Toggle("Private", isOn: self.$newIsPrivate)
                            Button("Create", action: self.create)
                                .disabled(self.trimmedTitle.isEmpty || self.isSubmitting)
                        } else {
                            Button("New Playlist", systemImage: "plus") { self.isCreating = true }
                        }
                    }
                }
            }
            .navigationTitle(Text("Save to…"))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { self.dismiss() }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
        }
        #if os(macOS)
        .frame(width: 380, height: 440)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .task { await self.model.load() }
    }

    private var trimmedTitle: String { self.newTitle.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func toggle(_ option: YouTubePlaylistOption) {
        Task {
            do {
                try await self.model.toggle(option)
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't update the playlist"))
            }
        }
    }

    private func create() {
        let title = self.trimmedTitle
        guard !title.isEmpty, !self.isSubmitting else { return }
        self.isSubmitting = true
        Task {
            defer { self.isSubmitting = false }
            do {
                try await self.model.create(title: title, isPrivate: self.newIsPrivate)
                self.newTitle = ""
                self.isCreating = false
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't create the playlist"))
            }
        }
    }
}

extension View {
    /// Presents "Save to…" when a video is waiting for it (`AppEnvironment.videoToSave`).
    /// `isActive`: only one presenter at a time (the shell, or the watch screen over it).
    func youtubeSaveSheet(isActive: Bool = true) -> some View {
        self.modifier(SaveSheetPresenter(isActive: isActive))
    }
}

private struct SaveSheetPresenter: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    let isActive: Bool

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { self.isActive ? self.environment.videoToSave : nil },
            set: { self.environment.videoToSave = $0 }
        )) { video in
            YouTubeSaveToPlaylistSheet(video: video, client: self.environment.youtube)
        }
    }
}
