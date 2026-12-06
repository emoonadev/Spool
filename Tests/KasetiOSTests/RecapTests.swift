import Foundation
import Testing

@testable import KasetiOS

struct PlayTrackerTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func state(_ videoId: String?, playing: Bool = true, at position: TimeInterval = 0, duration: TimeInterval = 200, ad: Bool = false) -> PlaybackState {
        var state = PlaybackState()
        state.videoId = videoId
        state.hasMedia = videoId != nil
        state.isPlaying = playing
        state.position = position
        state.duration = duration
        state.title = videoId.map { "Song \($0)" }
        state.artist = "Artist"
        state.isAd = ad
        return state
    }

    /// Feeds a heartbeat every 2 s for `seconds`, returns the last play reported.
    @discardableResult
    private static func play(_ tracker: inout PlayTracker, _ videoId: String, from: TimeInterval, for seconds: TimeInterval, duration: TimeInterval = 200, playing: Bool = true, ad: Bool = false) -> ListenedPlay? {
        var last: ListenedPlay?
        var t: TimeInterval = 0
        while t <= seconds {
            let state = self.state(videoId, playing: playing, at: t, duration: duration, ad: ad)
            if let play = tracker.update(with: state, at: self.start.addingTimeInterval(from + t)) { last = play }
            t += 2
        }
        return last
    }

    @Test func playCountsAfterThirtySeconds() {
        var tracker = PlayTracker()
        #expect(Self.play(&tracker, "a", from: 0, for: 28) == nil)
        let play = Self.play(&tracker, "a", from: 30, for: 10)
        #expect(play?.videoId == "a")
        #expect(play?.title == "Song a")
        #expect(play?.startedAt == Self.start)
    }

    @Test func pausedTimeAndAdsDoNotCount() {
        var tracker = PlayTracker()
        Self.play(&tracker, "a", from: 0, for: 10)
        #expect(Self.play(&tracker, "a", from: 12, for: 60, playing: false) == nil)
        #expect(Self.play(&tracker, "a", from: 74, for: 60, ad: true) == nil)
        #expect(tracker.current?.seconds ?? 0 < 30)
    }

    @Test func shortSongCountsAfterHalfItsLength() {
        var tracker = PlayTracker()
        #expect(Self.play(&tracker, "a", from: 0, for: 20, duration: 40) != nil)
    }

    @Test func gapsLongerThanTheLimitAreIgnored() {
        var tracker = PlayTracker()
        Self.play(&tracker, "a", from: 0, for: 4)
        _ = tracker.update(with: Self.state("a", at: 300), at: Self.start.addingTimeInterval(300))
        #expect(tracker.current?.seconds == 4)
    }

    @Test func newTrackStartsANewPlayAndRepeatToo() {
        var tracker = PlayTracker()
        let first = Self.play(&tracker, "a", from: 0, for: 190)
        let second = Self.play(&tracker, "a", from: 200, for: 40)
        #expect(first != nil && second != nil)
        #expect(first?.id != second?.id)
        let third = Self.play(&tracker, "b", from: 250, for: 40)
        #expect(third?.videoId == "b")
    }

    @Test func artistIdsArriveLateAndAreNotInheritedByTheNextVideo() {
        var tracker = PlayTracker()
        var state = Self.state("a", at: 0)
        _ = tracker.update(with: state, at: Self.start)
        state.artistIds = ["UCaaaaaaaaaaaaaaaaaaaaaa"]
        var last: ListenedPlay?
        for t in stride(from: 2.0, through: 40, by: 2) {
            state.position = t
            if let play = tracker.update(with: state, at: Self.start.addingTimeInterval(t)) { last = play }
        }
        #expect(last?.artistIds == ["UCaaaaaaaaaaaaaaaaaaaaaa"])

        // New video, ids not reported yet (PlaybackState resets them): the play has none.
        let next = Self.state("b", at: 0)
        #expect(next.artistIds == nil)
        _ = tracker.update(with: next, at: Self.start.addingTimeInterval(50))
        #expect(tracker.current?.artistIds == nil)
    }
}

struct ListeningLogTests {
    private static func play(_ id: UUID = UUID(), seconds: TimeInterval, at time: TimeInterval = 0) -> ListenedPlay {
        ListenedPlay(id: id, videoId: "v", title: "T", artist: "A", startedAt: Date(timeIntervalSince1970: time), seconds: seconds)
    }

    @Test func mergeIsAUnionKeepingTheLongestPlay() throws {
        let shared = UUID()
        let mine = ListeningLog(plays: [Self.play(shared, seconds: 40, at: 10), Self.play(seconds: 60, at: 5)])
        let theirs = ListeningLog(plays: [Self.play(shared, seconds: 90, at: 10), Self.play(seconds: 30, at: 20)])
        let merged = mine.merged(with: theirs)
        #expect(merged.plays.count == 3)
        #expect(merged.plays.first { $0.id == shared }?.seconds == 90)
        #expect(merged.plays.map(\.startedAt) == merged.plays.map(\.startedAt).sorted())
        #expect(theirs.merged(with: mine) == merged)

        let roundTrip = try ListeningLog.decode(merged.encoded())
        #expect(roundTrip.plays.map(\.id) == merged.plays.map(\.id))
    }

    @Test func playsWithoutArtistIdsDecodeAndEncodeWithoutTheKey() throws {
        let json = """
        {"version":1,"plays":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","videoId":"v","title":"T","artist":"A",\
        "startedAt":"2026-01-01T00:00:00Z","seconds":40}]}
        """
        let log = try ListeningLog.decode(Data(json.utf8))
        #expect(log.plays.first?.artistIds == nil)
        #expect(try !String(decoding: log.encoded(), as: UTF8.self).contains("artistIds"))
    }

    @Test func artistIdsRoundTrip() throws {
        var play = Self.play(seconds: 40)
        play.artistIds = ["UCaaaaaaaaaaaaaaaaaaaaaa"]
        let log = try ListeningLog.decode(ListeningLog(plays: [play]).encoded())
        #expect(log.plays.first?.artistIds == ["UCaaaaaaaaaaaaaaaaaaaaaa"])
    }

    @Test func mergeKeepsTheArtistIdsOfEitherSide() {
        let id = UUID()
        var withIds = Self.play(id, seconds: 40)
        withIds.artistIds = ["UCaaaaaaaaaaaaaaaaaaaaaa"]
        let longer = Self.play(id, seconds: 90)
        // The longer play has no ids, the shorter has: ids survive, in both directions.
        for (mine, theirs) in [(withIds, longer), (longer, withIds)] {
            let merged = ListeningLog(plays: [mine]).merged(with: ListeningLog(plays: [theirs]))
            #expect(merged.plays.first?.seconds == 90)
            #expect(merged.plays.first?.artistIds == ["UCaaaaaaaaaaaaaaaaaaaaaa"])
        }
        // The kept play's own ids win.
        var other = Self.play(id, seconds: 10)
        other.artistIds = ["UCbbbbbbbbbbbbbbbbbbbbbb"]
        let merged = ListeningLog(plays: [withIds]).merged(with: ListeningLog(plays: [other]))
        #expect(merged.plays.first?.artistIds == ["UCaaaaaaaaaaaaaaaaaaaaaa"])
    }
}

struct RecapTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        calendar.firstWeekday = 2
        return calendar
    }

    private static func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        self.calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private static func play(_ videoId: String, _ artist: String, _ date: Date, minutes: Double = 3) -> ListenedPlay {
        ListenedPlay(id: UUID(), videoId: videoId, title: "Song \(videoId)", artist: artist, startedAt: date, seconds: minutes * 60)
    }

    @Test func intervalsFollowTheCalendar() {
        let week = RecapInterval(period: .week, containing: Self.date(10, 28), calendar: Self.calendar)
        #expect(week.start == Self.calendar.startOfDay(for: Self.date(10, 26)))
        #expect(week.shifted(by: -1, calendar: Self.calendar).start == Self.calendar.startOfDay(for: Self.date(10, 19)))
        let month = RecapInterval(period: .month, containing: Self.date(10, 28), calendar: Self.calendar)
        #expect(month.contains(Self.date(10, 1, 0)))
        #expect(!month.contains(Self.date(11, 1, 0)))
    }

    @Test func statsForAMonth() {
        let log = [
            Self.play("old", "Before", Self.date(9, 10)),
            Self.play("a", "A", Self.date(10, 2, 8)),
            Self.play("a", "A", Self.date(10, 3, 8)),
            Self.play("b", "B", Self.date(10, 4, 22), minutes: 10),
            Self.play("c", "Before", Self.date(10, 5, 8)),
            Self.play("next", "A", Self.date(11, 2)),
        ]
        let interval = RecapInterval(period: .month, containing: Self.date(10, 15), calendar: Self.calendar)
        let recap = Recap(plays: log, interval: interval, calendar: Self.calendar)
        #expect(recap.plays == 4)
        #expect(recap.minutes == 19)
        #expect(recap.artistCount == 3)
        #expect(recap.topArtists.map(\.name) == ["B", "A", "Before"])
        #expect(recap.topTracks.first?.videoId == "a")
        #expect(recap.topTracks.first?.plays == 2)
        #expect(recap.minutesByHour[8] == 9)
        #expect(recap.peakHour == 22)
        #expect(recap.newArtists == ["A", "B"])
        #expect(recap.previousSeconds == 180)
        #expect(recap.change.map { abs($0 - (19 * 60 - 180) / 180.0) < 0.001 } == true)
    }

    @Test func rankedTracksOrderByPlaysThenSecondsAndAggregateRepeats() {
        let plays = [
            Self.play("long", "A", Self.date(10, 1), minutes: 10),
            Self.play("twice", "B", Self.date(10, 2), minutes: 1),
            Self.play("twice", "B", Self.date(10, 3), minutes: 1),
            Self.play("short", "C", Self.date(10, 4), minutes: 2),
        ]
        let ranked = Recap.rankedTracks(plays)
        #expect(ranked.map(\.videoId) == ["twice", "long", "short"])
        #expect(ranked[0].plays == 2)
        #expect(ranked[0].seconds == 120)
        #expect(ranked[1].plays == 1 && ranked[1].seconds == 600)
        #expect(Recap.rankedTracks([]).isEmpty)
    }

    @Test func noNewArtistsWhenTheLogStartedDuringThePeriod() {
        let log = [Self.play("a", "A", Self.date(10, 2))]
        let interval = RecapInterval(period: .month, containing: Self.date(10, 15), calendar: Self.calendar)
        let recap = Recap(plays: log, interval: interval, calendar: Self.calendar)
        #expect(recap.newArtists == nil)
        #expect(recap.change == nil)
    }
}

struct ArtistListeningTests {
    private static let a = "UCaaaaaaaaaaaaaaaaaaaaaa"
    private static let b = "UCbbbbbbbbbbbbbbbbbbbbbb"
    private static let c = "UCcccccccccccccccccccccc"
    private static let day: TimeInterval = 86_400
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func play(
        _ artist: String, ids: [String]? = nil, video: String = "v", day: Double = 0, seconds: TimeInterval = 180
    ) -> ListenedPlay {
        ListenedPlay(
            id: UUID(), videoId: video, title: "Song \(video)", artist: artist,
            startedAt: start.addingTimeInterval(day * Self.day), seconds: seconds, artistIds: ids
        )
    }

    private static func stats(_ log: [ListenedPlay], ids: Set<String> = [], name: String) -> ArtistListening? {
        ArtistListening(plays: log, artistIds: ids, name: name)
    }

    @Test func idsMatchEveryCreditedArtistAndIgnoreNames() {
        let log = [Self.play("A & B", ids: [Self.a, Self.b]), Self.play("A", ids: [Self.c])]
        #expect(Self.stats(log, ids: [Self.a], name: "A")?.plays == 1)
        #expect(Self.stats(log, ids: [Self.b], name: "B")?.plays == 1)
        #expect(Self.stats(log, ids: [Self.c], name: "Other")?.plays == 1)
        // A play with ids never matches by name alone.
        #expect(Self.stats([Self.play("A", ids: [Self.c])], ids: [Self.a], name: "A") == nil)
    }

    @Test func libraryPageIdMatchesTheChannelId() {
        let ids = Set(["MPLA\(Self.a)"].compactMap(Artist.publicChannelId(for:)))
        #expect(Self.stats([Self.play("A", ids: [Self.a])], ids: ids, name: "A")?.plays == 1)
    }

    @Test func playsWithoutIdsMatchByName() {
        #expect(Self.stats([Self.play("  BJÖRK ")], name: "Bjork")?.plays == 1)
        for credit in ["A & B", "B, A & C", "A feat. B", "B ft. A", "a"] {
            #expect(Self.stats([Self.play(credit)], name: "A")?.plays == 1, "\(credit)")
        }
        #expect(Self.stats([Self.play("Simon & Garfunkel")], name: "Simon & Garfunkel")?.plays == 1)
        #expect(Self.stats([Self.play("Simon & Garfunkel")], name: "Simon")?.plays == 1)
        #expect(Self.stats([Self.play("Alpha")], name: "A") == nil)
        #expect(Self.stats([Self.play("A")], name: "  ") == nil)
    }

    @Test func totalsAndFirstPlayIgnoreLogOrder() throws {
        let log = [
            Self.play("A", day: 12, seconds: 120), Self.play("Z", day: 0), Self.play("A", day: 3, seconds: 90),
            Self.play("A", day: 20, seconds: 60),
        ]
        let stats = try #require(Self.stats(log, name: "A"))
        #expect(stats.plays == 3)
        #expect(stats.seconds == 270)
        #expect(stats.minutes == 4)
        #expect(stats.firstPlayed == Self.start.addingTimeInterval(3 * Self.day))
    }

    @Test func favouriteNeedsTwoPlaysAndTiesGoToTheLongerListening() throws {
        #expect(try #require(Self.stats([Self.play("A", video: "x"), Self.play("A", video: "y")], name: "A")).favourite == nil)
        let log = [
            Self.play("A", video: "x", seconds: 100), Self.play("A", video: "x", seconds: 100),
            Self.play("A", video: "y", seconds: 150), Self.play("A", video: "y", seconds: 150),
        ]
        let favourite = try #require(Self.stats(log, name: "A")?.favourite)
        #expect(favourite.videoId == "y" && favourite.plays == 2)
    }

    @Test func exactTiesRankByMostRecentPlayThenVideoId() throws {
        let log = [
            Self.play("A", video: "x", day: 1, seconds: 100), Self.play("A", video: "x", day: 2, seconds: 100),
            Self.play("A", video: "y", day: 1, seconds: 100), Self.play("A", video: "y", day: 5, seconds: 100),
            Self.play("A", video: "w", day: 5, seconds: 100), Self.play("A", video: "w", day: 3, seconds: 100),
        ]
        for _ in 0..<5 {
            #expect(Recap.rankedTracks(log.shuffled()).map(\.videoId) == ["w", "y", "x"])
        }
        #expect(try #require(Self.stats(log, name: "A")).favourite?.videoId == "w")
    }

    @Test func minutesBelowOneOnlyForSomeListeningUnderAMinute() throws {
        #expect(try #require(Self.stats([Self.play("A", seconds: 40)], name: "A")).minutesBelowOne)
        #expect(try !#require(Self.stats([Self.play("A", seconds: 60)], name: "A")).minutesBelowOne)
        #expect(try !#require(Self.stats([Self.play("A", seconds: 0)], name: "A")).minutesBelowOne)
    }

    @Test func favouriteWithoutATitleIsNotOffered() throws {
        var untitled = Self.play("A", video: "x")
        untitled.title = " "
        #expect(try #require(Self.stats([untitled, untitled], name: "A")).favourite == nil)
    }

    @Test func countedSinceDependsOnTheLogsFirstWeek() throws {
        // The log starts with another artist on day 0.
        let early = try #require(Self.stats([Self.play("Z"), Self.play("A", day: 3)], name: "A"))
        #expect(early.isCountedSince)
        let late = try #require(Self.stats([Self.play("Z"), Self.play("A", day: 10)], name: "A"))
        #expect(!late.isCountedSince)
    }

    @Test func noPlayMeansNoStats() {
        #expect(Self.stats([], ids: [Self.a], name: "A") == nil)
        #expect(Self.stats([Self.play("B")], ids: [Self.a], name: "A") == nil)
    }
}

@MainActor
struct ListeningHistoryTests {
    private static let ids: Set<String> = ["UCaaaaaaaaaaaaaaaaaaaaaa"]

    private func history() -> ListeningHistory {
        ListeningHistory(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("listening-\(UUID().uuidString).json"))
    }

    private func state(_ videoId: String, at position: TimeInterval) -> PlaybackState {
        var state = PlaybackState()
        state.videoId = videoId
        state.hasMedia = true
        state.isPlaying = true
        state.position = position
        state.duration = 300
        state.title = "Song"
        state.artist = "A"
        state.artistIds = Array(Self.ids)
        return state
    }

    @Test func minutesIncludeThePlayInProgressWithoutWaitingForItsOwnMinute() throws {
        let history = self.history()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func feed(_ video: String, duration: TimeInterval, from: TimeInterval, to end: TimeInterval) {
            var t = from
            while t <= end {
                var state = self.state(video, at: t - from)
                state.duration = duration
                history.playbackChanged(state, at: start.addingTimeInterval(t))
                t += 2
            }
        }
        feed("one", duration: 300, from: 0, to: 48)
        // A short song counts after 10 s: 48 + 10 s is still under a minute.
        feed("two", duration: 20, from: 50, to: 60)
        #expect(try #require(history.artistListening(ids: Self.ids, name: "A")).plays == 2)
        #expect(try #require(history.artistListening(ids: Self.ids, name: "A")).minutes == 0)
        // The second play grows past the minute of the total; its own minute did not change.
        feed("two", duration: 20, from: 50, to: 64)
        #expect(try #require(history.artistListening(ids: Self.ids, name: "A")).minutes == 1)
    }

    @Test func reflectsANewPlayAndACrossedMinuteAndCachesBetween() throws {
        let history = self.history()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(history.artistListening(ids: Self.ids, name: "A") == nil)

        var t: TimeInterval = 0
        func feed(until end: TimeInterval) {
            while t <= end {
                history.playbackChanged(self.state("v", at: t), at: start.addingTimeInterval(t))
                t += 2
            }
        }
        feed(until: 40)
        let first = try #require(history.artistListening(ids: Self.ids, name: "A"))
        #expect(first.plays == 1 && first.minutes == 0)

        // Nothing changed: same value. The play in progress is counted as it grows.
        #expect(history.artistListening(ids: Self.ids, name: "A") == first)
        feed(until: 50)
        let grown = try #require(history.artistListening(ids: Self.ids, name: "A"))
        #expect(grown.plays == 1 && grown.seconds > first.seconds && grown.minutes == 0)

        feed(until: 70)
        #expect(try #require(history.artistListening(ids: Self.ids, name: "A")).minutes == 1)
    }
}
