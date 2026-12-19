import Testing

@testable import KasetiOS

/// Two pagers can exist at once (the Shorts section's and a channel's): the one that appeared last owns playback.
@MainActor
struct ShortsPagerOwnershipTests {
    private final class Token {}

    @Test func leavingPagerKeepsTheNewOnesFlag() {
        let environment = AppEnvironment()
        let channelToken = Token()
        let sectionToken = Token()
        let channel = ObjectIdentifier(channelToken)
        let section = ObjectIdentifier(sectionToken)

        environment.activateShortsPager(channel)
        // The section's pager appears before the channel's disappears.
        environment.activateShortsPager(section)
        #expect(environment.deactivateShortsPager(channel) == false)
        #expect(environment.isShortsPagerActive)
        #expect(environment.activeShortsPager == section)
        withExtendedLifetime((channelToken, sectionToken)) {}
    }

    @Test func leavingTheActivePagerClearsTheFlag() {
        let environment = AppEnvironment()
        let token = Token()
        let pager = ObjectIdentifier(token)
        environment.activateShortsPager(pager)
        #expect(environment.deactivateShortsPager(pager))
        #expect(!environment.isShortsPagerActive)
        withExtendedLifetime(token) {}
    }
}
