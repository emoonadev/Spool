import Foundation
import Testing

@testable import KasetiOS

struct MenuBarPlayerContentTests {
    private func entry(_ index: Int, current: Bool = false, title: String = "T", artist: String = "A") -> PlaybackState.QueueEntry {
        PlaybackState.QueueEntry(index: index, videoId: "id\(index)", title: title, artist: artist, isCurrent: current)
    }

    private func video(_ id: String, channel: String? = nil) -> YouTubeVideo {
        YouTubeVideo(videoId: id, title: "Title \(id)", channelName: channel)
    }

    private func playing() -> PlaybackState {
        var state = PlaybackState()
        state.videoId = "v1"
        state.title = "Song"
        state.artist = "Artist"
        state.artworkURL = URL(string: "https://example.com/a.jpg")
        state.duration = 200
        return state
    }

    // MARK: Now playing

    @Test func idleWhenNoVideo() {
        let now = MenuBarNowPlaying(state: PlaybackState())
        #expect(now.isIdle)
        #expect(now.title == nil)
        #expect(now.subtitle == .idleHint)
        #expect(now.artworkURL == nil)
        #expect(!now.isTimelineActive)
    }

    @Test func playingTrackShowsItsDetails() {
        let now = MenuBarNowPlaying(state: playing())
        #expect(!now.isIdle)
        #expect(now.title == "Song")
        #expect(now.subtitle == .text("Artist"))
        #expect(now.artworkURL == URL(string: "https://example.com/a.jpg"))
        #expect(now.isTimelineActive)
    }

    @Test func missingArtistIsEmptyText() {
        var state = playing()
        state.artist = nil
        #expect(MenuBarNowPlaying(state: state).subtitle == .text(""))
    }

    @Test func adShowsAdvertisement() {
        var state = playing()
        state.isAd = true
        #expect(MenuBarNowPlaying(state: state).subtitle == .advertisement)
    }

    @Test func changingTrackKeepsTitleHidesArtwork() {
        var state = playing()
        state.isChangingTrack = true
        let now = MenuBarNowPlaying(state: state)
        #expect(now.title == "Song")
        #expect(now.artworkURL == nil)
    }

    @Test func staleMetadataHidesArtwork() {
        var state = playing()
        state.isMetadataCurrent = false
        #expect(MenuBarNowPlaying(state: state).artworkURL == nil)
    }

    @Test func unknownDurationDimsTimelineButKeepsArtwork() {
        var state = playing()
        state.duration = 0
        let now = MenuBarNowPlaying(state: state)
        #expect(!now.isTimelineActive)
        #expect(now.artworkURL != nil)
    }

    // MARK: Up next, music

    @Test func musicListsEntriesAfterCurrent() {
        let queue = (0 ..< 8).map { entry($0, current: $0 == 1) }
        #expect(MenuBarUpNext.music(queue: queue).items.map(\.id) == (2 ... 6).map { "track-\($0)" })
    }

    @Test func musicWithoutCurrentStartsAtTop() {
        let queue = (0 ..< 8).map { entry($0) }
        #expect(MenuBarUpNext.music(queue: queue).items.map(\.id) == (0 ... 4).map { "track-\($0)" })
    }

    @Test func musicEmptyQueueIsEmptyNotLoading() {
        let list = MenuBarUpNext.music(queue: [])
        #expect(list.items.isEmpty)
        #expect(!list.isLoading)
    }

    @Test func musicEntryWithoutTitleShowsVideoId() {
        let list = MenuBarUpNext.music(queue: [entry(0, title: "")])
        #expect(list.items.first?.title == "id0")
    }

    // MARK: Up next, video

    @Test func videoListsPlaylistAheadFirstThenSuggestions() {
        let list = MenuBarUpNext.video(
            currentVideoId: "cur", queueAhead: [video("q1"), video("q2")],
            suggestions: (1 ... 7).map { video("s\($0)") }, isLoading: false
        )
        #expect(list.items.map(\.id) == ["video-q1", "video-q2", "video-s1", "video-s2", "video-s3"])
    }

    @Test func videoTopUpSkipsCurrentAndDuplicates() {
        let list = MenuBarUpNext.video(
            currentVideoId: "cur", queueAhead: [video("q1")],
            suggestions: [video("cur"), video("q1"), video("s1"), video("s1"), video("s2")], isLoading: false
        )
        #expect(list.items.map(\.id) == ["video-q1", "video-s1", "video-s2"])
    }

    @Test func videoFallsBackToSuggestions() {
        let list = MenuBarUpNext.video(
            currentVideoId: nil, queueAhead: [],
            suggestions: (1 ... 7).map { video("s\($0)", channel: $0 == 1 ? "Chan" : nil) }, isLoading: false
        )
        #expect(list.items.count == 5)
        #expect(list.items[0].subtitle == "Chan")
        #expect(list.items[1].subtitle == "")
    }

    @Test func videoLoadingOnlyWhenNothingToShow() {
        #expect(MenuBarUpNext.video(currentVideoId: nil, queueAhead: [], suggestions: [], isLoading: true).isLoading)
        #expect(!MenuBarUpNext.video(currentVideoId: nil, queueAhead: [], suggestions: [video("a")], isLoading: true).isLoading)
    }

    @Test func itemIdsAreUnique() {
        #expect(MenuBarUpNext.Item.track(entry(1)).id != MenuBarUpNext.Item.video(video("id1")).id)
    }
}
