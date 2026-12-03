import Foundation

/// The recent YouTube searches of one account, in a form two devices can merge: each search has
/// the date it was last made, and removals leave a dated trace, so a search removed (or a list
/// cleared) on one device does not come back from another.
struct YouTubeSearchLog: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var query: String
        var date: Date
    }

    static let limit = 20

    /// Most recent first, at most `limit`.
    private(set) var entries: [Entry] = []
    /// When each query (lowercased) was last removed.
    private(set) var removals: [String: Date] = [:]
    /// Everything searched before this date was cleared.
    private(set) var clearedAt: Date?

    var queries: [String] { self.entries.map(\.query) }

    private static func key(_ query: String) -> String { query.lowercased() }

    mutating func record(_ query: String, at date: Date = Date()) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        self.entries.removeAll { Self.key($0.query) == Self.key(trimmed) }
        self.entries.insert(Entry(query: trimmed, date: date), at: 0)
        self.normalize()
    }

    mutating func remove(_ query: String, at date: Date = Date()) {
        self.entries.removeAll { Self.key($0.query) == Self.key(query) }
        self.removals[Self.key(query)] = date
    }

    mutating func clear(at date: Date = Date()) {
        self.entries = []
        self.removals = [:]
        self.clearedAt = date
    }

    /// The union of both logs: the latest date of each search, minus what was removed or
    /// cleared after it was made.
    func merged(with other: YouTubeSearchLog) -> YouTubeSearchLog {
        var result = YouTubeSearchLog()
        result.clearedAt = [self.clearedAt, other.clearedAt].compactMap(\.self).max()
        result.removals = self.removals.merging(other.removals) { max($0, $1) }
        var latest: [String: Entry] = [:]
        for entry in self.entries + other.entries {
            let key = Self.key(entry.query)
            if let known = latest[key], known.date >= entry.date { continue }
            latest[key] = entry
        }
        result.entries = Array(latest.values)
        result.normalize()
        return result
    }

    private mutating func normalize() {
        let clearedAt = self.clearedAt
        let removals = self.removals
        self.entries = self.entries
            .filter { entry in
                if let clearedAt, entry.date <= clearedAt { return false }
                if let removed = removals[Self.key(entry.query)], entry.date <= removed { return false }
                return true
            }
            .sorted { $0.date > $1.date }
        self.entries = Array(self.entries.prefix(Self.limit))
        // A removal older than the clear, or than a newer search of the same query, is spent.
        self.removals = removals.filter { key, date in
            if let clearedAt, date <= clearedAt { return false }
            return !self.entries.contains { Self.key($0.query) == key && $0.date > date }
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> YouTubeSearchLog {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(YouTubeSearchLog.self, from: data)
    }
}
