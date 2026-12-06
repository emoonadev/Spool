import Foundation
import Testing

@testable import KasetiOS

struct SilentPageWatchdogTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func looksSuspended(isPlaying: Bool = true, isInCall: Bool = false, beatAgo: TimeInterval?) -> Bool {
        WebPlayer.pageLooksSuspended(
            isPlaying: isPlaying,
            isInCall: isInCall,
            lastBeat: beatAgo.map { self.now.addingTimeInterval(-$0) },
            now: self.now
        )
    }

    @Test func playingWithStaleBeatIsSuspended() {
        #expect(self.looksSuspended(beatAgo: 11))
    }

    @Test func recentBeatIsNotSuspended() {
        #expect(!self.looksSuspended(beatAgo: 9))
    }

    @Test func pausedIsNotSuspended() {
        #expect(!self.looksSuspended(isPlaying: false, beatAgo: 60))
    }

    @Test func inCallIsNotSuspended() {
        #expect(!self.looksSuspended(isInCall: true, beatAgo: 60))
    }

    @Test func noBeatYetIsNotSuspended() {
        #expect(!self.looksSuspended(beatAgo: nil))
    }
}
