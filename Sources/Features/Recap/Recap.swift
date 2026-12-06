import Foundation

/// The span a recap covers: a calendar week, month or year.
enum RecapPeriod: String, CaseIterable, Identifiable, Sendable {
    case week, month, year

    var id: String { self.rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

struct RecapInterval: Equatable, Sendable {
    let period: RecapPeriod
    let start: Date
    let end: Date

    /// The period containing `date`.
    init(period: RecapPeriod, containing date: Date, calendar: Calendar = .current) {
        let interval = calendar.dateInterval(of: period.component, for: date)!
        self.period = period
        self.start = interval.start
        self.end = interval.end
    }

    /// The period `offset` steps before (negative) or after this one.
    func shifted(by offset: Int, calendar: Calendar = .current) -> RecapInterval {
        let date = calendar.date(byAdding: self.period.component, value: offset, to: self.start)!
        return RecapInterval(period: self.period, containing: date, calendar: calendar)
    }

    func contains(_ date: Date) -> Bool { date >= self.start && date < self.end }

    /// "27 Oct – 2 Nov", "October 2026", "2026".
    func title(calendar: Calendar = .current) -> String {
        switch self.period {
        case .week:
            let last = calendar.date(byAdding: .day, value: -1, to: self.end)!
            let style = Date.FormatStyle(date: .omitted, time: .omitted).day().month(.abbreviated)
            return "\(self.start.formatted(style)) – \(last.formatted(style))"
        case .month:
            return self.start.formatted(.dateTime.month(.wide).year())
        case .year:
            return self.start.formatted(.dateTime.year())
        }
    }
}

/// What a recap shows, computed from the play log.
struct Recap: Equatable, Sendable {
    struct ArtistStat: Equatable, Identifiable, Sendable {
        let name: String
        let seconds: TimeInterval
        let plays: Int
        /// Cover of the artist's most played song in the period, as their picture.
        let artworkURL: URL?
        var id: String { self.name }
        var minutes: Int { Int(self.seconds / 60) }
    }

    struct TrackStat: Equatable, Identifiable, Sendable {
        let videoId: String
        let title: String
        let artist: String
        let artworkURL: URL?
        let plays: Int
        let seconds: TimeInterval
        var id: String { self.videoId }
    }

    let interval: RecapInterval
    let seconds: TimeInterval
    let plays: Int
    /// Listening time of the period before, for the comparison.
    let previousSeconds: TimeInterval
    let topArtists: [ArtistStat]
    let topTracks: [TrackStat]
    /// Minutes listened in each hour of the day (index 0 = midnight).
    let minutesByHour: [Int]
    /// Artists played for the first time in this period; `nil` when the log started during
    /// the period (everything would look new).
    let newArtists: [String]?

    /// Distinct artists played in the period.
    let artistCount: Int

    var minutes: Int { Int(self.seconds / 60) }

    /// Change from the previous period, as a fraction (`0.12` = +12 %); `nil` without data.
    var change: Double? {
        guard self.previousSeconds >= 60 else { return nil }
        return (self.seconds - self.previousSeconds) / self.previousSeconds
    }

    /// The busiest hour of the day, when there is any listening.
    var peakHour: Int? {
        guard let max = self.minutesByHour.max(), max > 0 else { return nil }
        return self.minutesByHour.firstIndex(of: max)
    }

    /// Every track of `plays` with its play count and time, ranked like the recap's top songs (plays, then time, then most recent play, then video id so the order never varies).
    static func rankedTracks(_ plays: [ListenedPlay]) -> [TrackStat] {
        var tracks: [String: (play: ListenedPlay, count: Int, seconds: TimeInterval, latest: Date)] = [:]
        for play in plays {
            let entry = tracks[play.videoId]
            // Keep the latest metadata (titles get fixed, artwork changes size).
            tracks[play.videoId] = (
                play, (entry?.count ?? 0) + 1, (entry?.seconds ?? 0) + play.seconds,
                max(entry?.latest ?? .distantPast, play.startedAt)
            )
        }
        return tracks.values.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
            if $0.latest != $1.latest { return $0.latest > $1.latest }
            return $0.play.videoId < $1.play.videoId
        }.map {
            TrackStat(
                videoId: $0.play.videoId, title: $0.play.title, artist: $0.play.artist,
                artworkURL: $0.play.artworkURL, plays: $0.count, seconds: $0.seconds
            )
        }
    }

    init(
        plays log: [ListenedPlay], interval: RecapInterval, calendar: Calendar = .current,
        artistLimit: Int = 5, trackLimit: Int = 10
    ) {
        self.interval = interval
        let plays = log.filter { interval.contains($0.startedAt) }
        let previous = interval.shifted(by: -1, calendar: calendar)
        self.previousSeconds = log.filter { previous.contains($0.startedAt) }.reduce(0) { $0 + $1.seconds }
        self.seconds = plays.reduce(0) { $0 + $1.seconds }
        self.plays = plays.count

        let ranked = Self.rankedTracks(plays)
        self.topTracks = Array(ranked.prefix(trackLimit))

        var artists: [String: (seconds: TimeInterval, plays: Int)] = [:]
        for play in plays where !play.artist.isEmpty {
            let entry = artists[play.artist]
            artists[play.artist] = ((entry?.seconds ?? 0) + play.seconds, (entry?.plays ?? 0) + 1)
        }
        self.artistCount = artists.count
        let artworkByArtist = Dictionary(
            ranked.map { ($0.artist, $0.artworkURL) }, uniquingKeysWith: { first, _ in first }
        )
        self.topArtists = artists
            .sorted { $0.value.seconds != $1.value.seconds ? $0.value.seconds > $1.value.seconds : $0.key < $1.key }
            .prefix(artistLimit)
            .map { ArtistStat(name: $0.key, seconds: $0.value.seconds, plays: $0.value.plays, artworkURL: artworkByArtist[$0.key] ?? nil) }

        var hours = Array(repeating: 0.0, count: 24)
        for play in plays {
            hours[calendar.component(.hour, from: play.startedAt)] += play.seconds
        }
        self.minutesByHour = hours.map { Int($0 / 60) }

        if let first = log.map(\.startedAt).min(), first < interval.start {
            let before = Set(log.filter { $0.startedAt < interval.start }.map(\.artist))
            // In order of first play in the period.
            var seen = Set<String>()
            self.newArtists = plays.sorted { $0.startedAt < $1.startedAt }.compactMap { play in
                guard !play.artist.isEmpty, !before.contains(play.artist), seen.insert(play.artist).inserted else { return nil }
                return play.artist
            }
        } else {
            self.newArtists = nil
        }
    }
}

/// One artist's all-time listening from the play log, for the "Your listening" section of their page.
struct ArtistListening: Equatable, Sendable {
    /// The first play counts as "since" when it falls within this many days of the log's start.
    private static let countedSinceDays = 7

    let plays: Int
    let seconds: TimeInterval
    /// Start of the artist's first recorded play.
    let firstPlayed: Date
    /// The first play falls in the log's first week: listening may predate recording ("Counted since").
    let isCountedSince: Bool
    /// Most played track (ranked like `Recap.topTracks`); nil unless it has at least 2 plays and a title.
    let favourite: Recap.TrackStat?

    var minutes: Int { Int(self.seconds / 60) }

    /// Some listening, but less than a minute in total: shown as "< 1" rather than 0.
    var minutesBelowOne: Bool { self.seconds > 0 && self.seconds < 60 }

    /// The artist's plays among `log`: a play with ids counts when one is in `artistIds`, a play
    /// without ids when its credit line names `name`. nil when no play credits the artist.
    init?(plays log: [ListenedPlay], artistIds: Set<String>, name: String) {
        let matched = Self.matching(log, artistIds: artistIds, name: name)
        guard let logStart = log.map(\.startedAt).min() else { return nil }
        self.init(matched: matched, logStart: logStart)
    }

    /// From plays already known to credit the artist; `logStart` is the start of the whole log.
    init?(matched: [ListenedPlay], logStart: Date) {
        guard let firstPlayed = matched.map(\.startedAt).min() else { return nil }
        self.plays = matched.count
        self.seconds = matched.reduce(0) { $0 + $1.seconds }
        self.firstPlayed = firstPlayed
        self.isCountedSince = firstPlayed < logStart.addingTimeInterval(TimeInterval(Self.countedSinceDays) * 86_400)
        // A play without a title cannot be shown as a row.
        self.favourite = Recap.rankedTracks(matched).first.flatMap {
            $0.plays >= 2 && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? $0 : nil
        }
    }

    /// The plays of `log` that credit the artist, leaving out the play `excluding` when set.
    static func matching(_ log: [ListenedPlay], artistIds: Set<String>, name: String, excluding: UUID? = nil) -> [ListenedPlay] {
        let normalizedName = Self.normalized(name)
        var creditCache: [String: Bool] = [:]
        return log.filter { play in
            if play.id == excluding { return false }
            return Self.matches(play, artistIds: artistIds, normalizedName: normalizedName, creditCache: &creditCache)
        }
    }

    /// Whether one play credits the artist; `creditCache` memoizes name checks per credit line.
    static func matches(
        _ play: ListenedPlay, artistIds: Set<String>, normalizedName: String, creditCache: inout [String: Bool]
    ) -> Bool {
        if let ids = play.artistIds { return !artistIds.isDisjoint(with: ids) }
        if let cached = creditCache[play.artist] { return cached }
        let credited = Self.credits(play.artist, normalizedName: normalizedName)
        creditCache[play.artist] = credited
        return credited
    }

    /// Whether a credit line names the artist (fallback for plays without ids).
    static func credits(_ artist: String, normalizedName: String) -> Bool {
        guard !normalizedName.isEmpty else { return false }
        let line = self.normalized(artist)
        if line == normalizedName { return true }
        var delimited = line
        for separator in [", ", " & ", " feat. ", " ft. "] {
            delimited = delimited.replacingOccurrences(of: separator, with: "\u{1F}")
        }
        return delimited.split(separator: "\u{1F}").contains { $0.trimmingCharacters(in: .whitespaces) == normalizedName }
    }

    /// Case-, accent- and width-insensitive, trimmed form of a name.
    static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
