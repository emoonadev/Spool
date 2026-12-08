import Foundation

// MARK: - MixArtist

/// An artist picked for a mix. Library artist ids (`MPLAUC…`) are stored as the channel id.
struct MixArtist: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let thumbnailURL: URL?

    init(id: String, name: String, thumbnailURL: URL?) {
        self.id = id.hasPrefix("MPLAUC") ? String(id.dropFirst(4)) : id
        self.name = name
        self.thumbnailURL = thumbnailURL
    }

    init(_ artist: Artist) {
        self.init(id: artist.id, name: artist.name, thumbnailURL: artist.thumbnailURL)
    }
}

// MARK: - ArtistMix

/// A set of artists backed by a real (private) YouTube Music playlist. The settings live in
/// the playlist description (`ArtistMixMarker`), so the mix follows the account everywhere;
/// "Regenerate" replaces the playlist's songs with a new shuffled pick.
struct ArtistMix: Codable, Identifiable, Hashable {
    enum Length: String, Codable, CaseIterable, Identifiable {
        case short, long

        var id: String { self.rawValue }

        var trackCount: Int {
            switch self {
            case .short: 25
            case .long: 50
            }
        }

        init(trackCount: Int) {
            self = trackCount <= Length.short.trackCount ? .short : .long
        }
    }

    /// `nil` until the playlist exists.
    var playlistId: String?
    var name: String
    var artists: [MixArtist]
    var length: Length = .long
    var includesSimilarArtists = false
    var skipsRecentlyPlayed = true
    /// Percentage (0–100) of lesser-known songs (beyond each artist's most popular ones).
    var discoveryPercent = 0
    /// The playlist's cover, from the library listing.
    var thumbnailURL: URL?
    /// The sentence a described mix (Describe a Mix) was made from; nil for an artist mix.
    var sentence: String?

    /// Whether the mix was made by Describe a Mix: its songs come from its sentence, not from artists.
    var isDescribed: Bool { self.sentence != nil }

    init(
        playlistId: String? = nil, name: String, artists: [MixArtist], length: Length = .long,
        includesSimilarArtists: Bool = false, skipsRecentlyPlayed: Bool = true,
        discoveryPercent: Int = 0, thumbnailURL: URL? = nil, sentence: String? = nil
    ) {
        self.playlistId = playlistId
        self.name = name
        self.artists = artists
        self.length = length
        self.includesSimilarArtists = includesSimilarArtists
        self.skipsRecentlyPlayed = skipsRecentlyPlayed
        self.discoveryPercent = discoveryPercent
        self.thumbnailURL = thumbnailURL
        self.sentence = sentence
    }

    /// The discoveries option was a 30 % on/off toggle before it became a percentage.
    private enum LegacyKeys: String, CodingKey {
        case includesDiscoveries
    }

    /// Options added later default when reading an older saved copy.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.playlistId = try container.decodeIfPresent(String.self, forKey: .playlistId)
        self.name = try container.decode(String.self, forKey: .name)
        self.artists = try container.decode([MixArtist].self, forKey: .artists)
        self.length = try container.decodeIfPresent(Length.self, forKey: .length) ?? .long
        self.includesSimilarArtists = try container.decodeIfPresent(Bool.self, forKey: .includesSimilarArtists) ?? false
        self.skipsRecentlyPlayed = try container.decodeIfPresent(Bool.self, forKey: .skipsRecentlyPlayed) ?? true
        if let percent = try container.decodeIfPresent(Int.self, forKey: .discoveryPercent) {
            self.discoveryPercent = percent
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let included = try legacy.decodeIfPresent(Bool.self, forKey: .includesDiscoveries) ?? false
            self.discoveryPercent = included ? Self.legacyDiscoveryPercent : 0
        }
        self.thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        self.sentence = try container.decodeIfPresent(String.self, forKey: .sentence)
    }

    /// What the former "Include discoveries" toggle stood for.
    static let legacyDiscoveryPercent = 30

    var id: String { self.playlistId ?? "new" }

    /// The name, or, when none was given, the start of the sentence or the first artists.
    var displayName: String {
        let trimmed = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let sentence = self.sentence {
            return String(sentence.prefix(DescribedMixPlan.maxNameLength))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Self.defaultName(for: self.artists)
    }

    /// The card subtitle: the artists, or the sentence in quotes for a described mix.
    var summary: String {
        guard let sentence = self.sentence else { return self.artistSummary }
        return String(localized: "“\(sentence)”")
    }

    /// The line under a mix playlist's header: "Mix of …" or "From “…”".
    var detailSummary: LocalizedStringResource {
        guard let sentence = self.sentence else { return "Mix of \(self.artistSummary)" }
        return "From “\(sentence)”"
    }

    var artistSummary: String {
        let names = self.artists.map(\.name)
        guard names.count > 3 else { return names.joined(separator: ", ") }
        return names.prefix(2).joined(separator: ", ") + " +\(names.count - 2)"
    }

    static func defaultName(for artists: [MixArtist]) -> String {
        switch artists.count {
        case 0: ""
        case 1: artists[0].name
        default: artists.prefix(2).map(\.name).joined(separator: " & ")
        }
    }

    /// Settings that change which songs are picked (a rename alone does not regenerate).
    func hasSameSelection(as other: ArtistMix) -> Bool {
        self.artists.map(\.id) == other.artists.map(\.id) && self.length == other.length
            && self.includesSimilarArtists == other.includesSimilarArtists
            && self.skipsRecentlyPlayed == other.skipsRecentlyPlayed
            && self.discoveryPercent == other.discoveryPercent
            && self.sentence == other.sentence
    }
}

// MARK: - ArtistMixMarker

/// Reads and writes a mix's settings in its playlist description: a readable sentence, then
/// one line the app parses back on any device, `#kaset-mix {json}` for an artist mix or
/// `#kaset-described {json}` for a described one (a separate tag, so that versions which only
/// know artist mixes show it as an ordinary playlist).
enum ArtistMixMarker {
    static let tag = "#kaset-mix "
    static let describedTag = "#kaset-described "

    private struct DescribedPayload: Codable {
        var v = 1
        /// The sentence the mix was made from.
        var q: String
        var n: Int
    }

    private struct Payload: Codable {
        var v = 1
        /// `[channelId, name]` pairs.
        var a: [[String]]
        var n: Int
        var s: Bool
        var r: Bool
        /// Discoveries on/off, as read by versions before the percentage; absent in older descriptions.
        var d: Bool?
        /// Discovery percentage; absent in descriptions written before it existed.
        var p: Int?
    }

    /// The sentence as stored: no angle brackets (YouTube refuses them) or line breaks, trimmed, at most `DescribeMixModel.maxLength`.
    static func storableSentence(_ sentence: String) -> String {
        let cleaned = sentence.filter { $0 != "<" && $0 != ">" }
            .split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(DescribeMixModel.maxLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func description(for mix: ArtistMix) -> String {
        if let sentence = mix.sentence.map(self.storableSentence) {
            let json = self.json(DescribedPayload(q: sentence, n: mix.length.trackCount))
            return "Described mix: “\(sentence)” · Made with Kaset\n\(self.describedTag)\(json)"
        }
        let payload = Payload(
            a: mix.artists.map { [$0.id, $0.name] }, n: mix.length.trackCount,
            s: mix.includesSimilarArtists, r: mix.skipsRecentlyPlayed,
            d: mix.discoveryPercent > 0, p: mix.discoveryPercent
        )
        let json = self.json(payload)
        let names = mix.artists.map(\.name).joined(separator: ", ")
        return "Mix: \(names) · Made with Kaset\n\(self.tag)\(json)"
    }

    /// The mix described by a playlist description, or `nil` for any other playlist.
    static func mix(from description: String?, playlistId: String, title: String, thumbnailURL: URL?) -> ArtistMix? {
        guard let description else { return nil }
        if let described: DescribedPayload = self.payload(in: description, tag: self.describedTag) {
            let sentence = described.q.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sentence.isEmpty else { return nil }
            return ArtistMix(
                playlistId: playlistId, name: title, artists: [], length: .init(trackCount: described.n),
                thumbnailURL: thumbnailURL, sentence: sentence
            )
        }
        guard let payload: Payload = self.payload(in: description, tag: self.tag) else { return nil }
        let artists = payload.a.compactMap { pair -> MixArtist? in
            guard pair.count >= 2 else { return nil }
            return MixArtist(id: pair[0], name: pair[1], thumbnailURL: nil)
        }
        guard !artists.isEmpty else { return nil }
        return ArtistMix(
            playlistId: playlistId, name: title, artists: artists, length: .init(trackCount: payload.n),
            includesSimilarArtists: payload.s, skipsRecentlyPlayed: payload.r,
            discoveryPercent: payload.p ?? (payload.d == true ? ArtistMix.legacyDiscoveryPercent : 0),
            thumbnailURL: thumbnailURL
        )
    }

    private static func json(_ payload: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? encoder.encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// What the last line starting with `tag` holds, or nil without a readable one.
    private static func payload<T: Decodable>(in description: String, tag: String) -> T? {
        guard let line = description.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(tag) }),
              let data = line.dropFirst(tag.count).data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
