import Foundation
import Testing

@testable import KasetiOS

struct ShuffledStartTests {
    @Test func routesAWholeListOnALoadedPageToTheEndpoint() {
        #expect(ShuffledStart.route(videoId: nil, playlistId: "PLabc", hasLoadedPage: true) == .shuffleEndpoint)
        #expect(ShuffledStart.route(videoId: nil, playlistId: "RDAMVMabc", hasLoadedPage: true) == .shuffleEndpoint)
    }

    @Test func playsThenShufflesWhenTheEndpointCannotHelp() {
        #expect(ShuffledStart.route(videoId: "abc", playlistId: "PLabc", hasLoadedPage: true) == .playThenShuffle)
        #expect(ShuffledStart.route(videoId: nil, playlistId: "PLabc", hasLoadedPage: false) == .playThenShuffle)
        #expect(ShuffledStart.route(videoId: nil, playlistId: "RDTMAK5uy_x", hasLoadedPage: true) == .playThenShuffle)
    }

    @Test func aTapOnTheRunningStartIsAbsorbedOnlyBriefly() {
        let start = Date()
        let running = ShuffledStart.InFlight(playlistId: "PLabc", request: 4, startedAt: start)
        let soon = start.addingTimeInterval(1)
        #expect(running.absorbs(playlistId: "PLabc", currentRequest: 4, now: soon))
        #expect(!running.absorbs(playlistId: "PLother", currentRequest: 4, now: soon))
        #expect(!running.absorbs(playlistId: "PLabc", currentRequest: 5, now: soon))
        #expect(!running.absorbs(playlistId: "PLabc", currentRequest: 4, now: start.addingTimeInterval(5)))
    }
}
