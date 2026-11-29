import Foundation
import Testing

@testable import KasetiOS

struct YouTubeSearchLogTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { self.start.addingTimeInterval(seconds) }

    @Test func recordsMostRecentFirstWithoutDuplicates() {
        var log = YouTubeSearchLog()
        log.record("cats", at: self.at(1))
        log.record("dogs", at: self.at(2))
        log.record("Cats ", at: self.at(3))
        #expect(log.queries == ["Cats", "dogs"])
    }

    @Test func keepsTheLastTwenty() {
        var log = YouTubeSearchLog()
        for index in 0 ..< 25 { log.record("query \(index)", at: self.at(Double(index))) }
        #expect(log.queries.count == YouTubeSearchLog.limit)
        #expect(log.queries.first == "query 24")
    }

    @Test func mergeKeepsSearchesFromBothDevices() {
        var phone = YouTubeSearchLog()
        phone.record("cats", at: self.at(1))
        var mac = YouTubeSearchLog()
        mac.record("dogs", at: self.at(2))
        #expect(phone.merged(with: mac).queries == ["dogs", "cats"])
    }

    @Test func aRemovalOnOneDeviceWinsOverTheOlderSearch() {
        var phone = YouTubeSearchLog()
        phone.record("cats", at: self.at(1))
        var mac = phone
        mac.remove("cats", at: self.at(5))
        #expect(phone.merged(with: mac).queries.isEmpty)
        #expect(mac.merged(with: phone).queries.isEmpty)
    }

    @Test func searchingAgainAfterARemovalBringsItBack() {
        var phone = YouTubeSearchLog()
        phone.record("cats", at: self.at(1))
        var mac = phone
        mac.remove("cats", at: self.at(5))
        phone.record("cats", at: self.at(9))
        #expect(phone.merged(with: mac).queries == ["cats"])
    }

    @Test func clearingRemovesEverythingSearchedBefore() {
        var phone = YouTubeSearchLog()
        phone.record("cats", at: self.at(1))
        phone.record("dogs", at: self.at(2))
        var mac = phone
        mac.clear(at: self.at(5))
        phone.record("birds", at: self.at(6))
        #expect(phone.merged(with: mac).queries == ["birds"])
    }

    @Test func roundTripsThroughJSON() throws {
        var log = YouTubeSearchLog()
        log.record("cats", at: self.at(1))
        log.remove("dogs", at: self.at(2))
        #expect(try YouTubeSearchLog.decode(log.encoded()) == log)
    }
}
