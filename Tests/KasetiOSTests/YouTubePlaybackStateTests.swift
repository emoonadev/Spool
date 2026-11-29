import Foundation
import Testing

@testable import KasetiOS

struct YouTubePlaybackStateTests {
    private let video = YouTubeVideo(
        videoId: "vidSample00", title: "Requested", channelName: "Channel",
        thumbnailURL: URL(string: "https://i.ytimg.com/vi/vidSample00/hqdefault.jpg")
    )

    @Test func loadingShowsTheRequestedVideo() {
        let state = YouTubePlaybackState.loading(self.video)
        #expect(state.videoId == "vidSample00")
        #expect(state.title == "Requested")
        #expect(state.channelName == "Channel")
        #expect(!state.isPlaying)
        #expect(!state.hasMedia)
    }

    @Test func pageReportFillsPlaybackAndDetails() {
        let state = YouTubePlaybackState.loading(self.video).applying([
            "videoId": "vidSample00", "paused": false, "ended": false,
            "currentTime": 12.0, "duration": 600.0, "title": "From the page", "author": "Page channel",
        ])
        #expect(state.isPlaying)
        #expect(state.hasMedia)
        #expect(state.position == 12)
        #expect(state.duration == 600)
        #expect(state.title == "From the page")
        #expect(state.channelName == "Page channel")
    }

    @Test func anAdKeepsTheVideosClockAndDetails() {
        let playing = YouTubePlaybackState.loading(self.video).applying([
            "videoId": "vidSample00", "paused": false, "currentTime": 30.0, "duration": 600.0,
        ])
        let ad = playing.applying([
            "videoId": "vidSample00", "paused": false, "currentTime": 2.0, "duration": 15.0, "ad": true,
        ])
        #expect(ad.isAd)
        #expect(ad.position == 30)
        #expect(ad.duration == 600)
        #expect(ad.title == "Requested")
    }

    @Test func autoplayToAnotherVideoDropsTheRequestedDetails() {
        let next = YouTubePlaybackState.loading(self.video).applying([
            "videoId": "vidSample01", "paused": false, "currentTime": 0.0,
        ])
        #expect(next.videoId == "vidSample01")
        #expect(next.video == nil)
        #expect(next.title == nil)
        #expect(next.thumbnailURL?.absoluteString.contains("vidSample01") == true)
    }

    @Test func endedIsNotPlaying() {
        let state = YouTubePlaybackState.loading(self.video).applying(["paused": false, "ended": true])
        #expect(!state.isPlaying)
        #expect(state.hasEnded)
    }

    @Test func positionRunsOnWhilePlaying() {
        let start = Date()
        let state = YouTubePlaybackState.loading(self.video)
            .applying(["paused": false, "currentTime": 10.0, "duration": 100.0], at: start)
        #expect(state.position(at: start.addingTimeInterval(5)) == 15)
        #expect(state.position(at: start.addingTimeInterval(500)) == 100)
    }

    @Test func liveStreamsPublishNoDuration() {
        var state = YouTubePlaybackState.loading(self.video)
            .applying(["paused": false, "currentTime": 10.0, "duration": 100.0, "live": true])
        #expect(state.isLive)
        #expect(state.nowPlaying.duration == 0)
        state.isLive = false
        #expect(state.nowPlaying.duration == 100)
        #expect(state.nowPlaying.artist == "Channel")
    }
}
