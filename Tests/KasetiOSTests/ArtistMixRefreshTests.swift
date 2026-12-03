import Foundation
import Testing

@testable import KasetiOS

@MainActor
struct ArtistMixRefreshTests {
    private let library: ArtistMixLibrary
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        self.library = try ArtistMixLibrary(defaults: #require(UserDefaults(suiteName: UUID().uuidString)))
    }

    @Test func readsTheAccountOncePerInterval() async {
        var reads = 0
        let read: @MainActor () async -> Bool = { reads += 1; return true }
        await self.library.refreshIfNeeded(scope: "a", now: self.start, read: read)
        await self.library.refreshIfNeeded(scope: "a", now: self.start + 599, read: read)
        #expect(reads == 1)
        await self.library.refreshIfNeeded(scope: "a", now: self.start + 600, read: read)
        #expect(reads == 2)
    }

    @Test func anotherAccountOrAnExplicitRefreshReadsAtOnce() async {
        var reads = 0
        let read: @MainActor () async -> Bool = { reads += 1; return true }
        await self.library.refreshIfNeeded(scope: "a", now: self.start, read: read)
        await self.library.refreshIfNeeded(scope: "b", now: self.start, read: read)
        #expect(reads == 2)
        self.library.expireRefresh()
        await self.library.refreshIfNeeded(scope: "b", now: self.start, read: read)
        #expect(reads == 3)
    }

    @Test func aFailedReadIsRetried() async {
        var reads = 0
        await self.library.refreshIfNeeded(scope: "a", now: self.start) { reads += 1; return false }
        await self.library.refreshIfNeeded(scope: "a", now: self.start) { reads += 1; return true }
        #expect(reads == 2)
    }

    @Test func switchingAccountCancelsTheReadInProgress() async {
        var wasCancelled = false
        let (started, startedSignal) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            await self.library.refreshIfNeeded(scope: "a", now: self.start) {
                startedSignal.finish()
                try? await Task.sleep(for: .seconds(30))
                wasCancelled = Task.isCancelled
                return false
            }
        }
        for await _ in started {}
        var reads = 0
        await self.library.refreshIfNeeded(scope: "b", now: self.start) { reads += 1; return true }
        await first.value
        #expect(wasCancelled)
        // The cancelled read does not undo the new account's.
        await self.library.refreshIfNeeded(scope: "b", now: self.start) { reads += 1; return true }
        #expect(reads == 1)
    }
}
