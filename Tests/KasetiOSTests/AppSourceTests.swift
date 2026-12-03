import Foundation
import Testing

@testable import KasetiOS

struct AppSourceTests {
    private let defaults: UserDefaults

    init() {
        let suite = "AppSourceTests.\(UUID().uuidString)"
        self.defaults = UserDefaults(suiteName: suite)!
        self.defaults.removePersistentDomain(forName: suite)
    }

    @Test func defaultsToMusic() {
        #expect(AppSource.stored(in: self.defaults) == .music)
    }

    @Test func persistsTheChosenSource() {
        AppSource.youtube.save(to: self.defaults)
        #expect(AppSource.stored(in: self.defaults) == .youtube)

        AppSource.music.save(to: self.defaults)
        #expect(AppSource.stored(in: self.defaults) == .music)
    }

    @Test func unknownStoredValueFallsBackToMusic() {
        self.defaults.set("podcasts", forKey: AppSource.storageKey)
        #expect(AppSource.stored(in: self.defaults) == .music)
    }
}
