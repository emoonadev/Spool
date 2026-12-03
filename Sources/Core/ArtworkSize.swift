import Foundation

/// How large a cover is drawn: which variant is downloaded and how large it is decoded.
enum ArtworkSize: Int, CaseIterable, Sendable {
    /// List rows and mini players (up to about 64 pt).
    case row = 192
    /// Shelf and grid cards, video thumbnails.
    case card = 544
    /// Page headers and the full-screen player.
    case full = 1200

    /// Shortest side, in pixels. The shortest, because covers fill their frame: a 16:9
    /// thumbnail in a square is cropped, not shrunk.
    var pixels: Int { self.rawValue }

    /// The variant of `url` to download at this size. YouTube's image hosts serve several sizes
    /// of the same picture; any other URL is returned as is.
    func variant(of url: URL) -> URL {
        guard let host = url.host()?.lowercased() else { return url }
        if host == "i.ytimg.com" { return self.videoVariant(of: url) }
        if host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".ggpht.com") { return self.googleVariant(of: url) }
        return url
    }

    /// The standard names of a video's thumbnail. Anything else in that folder (the 9:16 frame
    /// of a short, a live frame) is another picture and is left alone.
    private static let videoNames: Set = [
        "default.jpg", "mqdefault.jpg", "hqdefault.jpg", "sddefault.jpg", "hq720.jpg", "maxresdefault.jpg",
    ]

    private func videoVariant(of url: URL) -> URL {
        let parts = url.pathComponents
        guard parts.count == 4, parts[1] == "vi", Self.videoNames.contains(parts[3]) else { return url }
        let name: String
        switch self {
        // 320×180, the largest small one without the black bars of the 4:3 sizes.
        case .row: name = "mqdefault.jpg"
        case .card: return url
        // Not made for every video: `ArtworkCache` falls back to the original URL.
        case .full: name = "maxresdefault.jpg"
        }
        return URL(string: "https://i.ytimg.com/vi/\(parts[2])/\(name)") ?? url
    }

    /// Google's image host takes the size as the first options after the last `=`
    /// (`=w544-h544-l90-rj`, `=s88-c-k`). Only squares are resized: a banner's width and height
    /// also choose its crop.
    private func googleVariant(of url: URL) -> URL {
        let string = url.absoluteString
        guard let equals = string.lastIndex(of: "=") else { return url }
        var options = string[string.index(after: equals)...].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if let size = Self.value(of: options.first, prefix: "s"), size > 0 {
            options[0] = "s\(self.pixels)"
        } else if options.count >= 2, let width = Self.value(of: options[0], prefix: "w"),
                  width > 0, width == Self.value(of: options[1], prefix: "h")
        {
            options[0] = "w\(self.pixels)"
            options[1] = "h\(self.pixels)"
        } else {
            return url
        }
        return URL(string: string[...equals] + options.joined(separator: "-")) ?? url
    }

    private static func value(of option: String?, prefix: String) -> Int? {
        guard let option, option.hasPrefix(prefix) else { return nil }
        return Int(option.dropFirst(prefix.count))
    }
}
