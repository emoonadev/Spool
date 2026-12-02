import Foundation

/// A YouTube link Spool can open: from the search field, a `spool://` URL, or the clipboard.
enum YouTubeLink: Equatable, Sendable {
    /// `watch?v=`, `youtu.be/`, `embed/`, `live/`, `music.youtube.com/watch`; `t` in seconds.
    case video(id: String, startAt: TimeInterval?)
    case short(id: String)
    /// `channel/UC…`.
    case channel(id: String)
    /// `@handle`: resolved through `navigation/resolve_url`.
    case handle(String)
    case playlist(id: String)

    /// Reads any YouTube URL, also wrapped as `spool://open?url=…` or written
    /// `spool://www.youtube.com/watch?v=…`. Text without a scheme ("youtu.be/…") is accepted.
    init?(string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text) else { return nil }
        self.init(url: url)
    }

    init?(url: URL) {
        var url = url
        if url.scheme?.lowercased() == "spool" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if url.host == "open", let wrapped = components?.queryItems?.first(where: { $0.name == "url" })?.value,
               let inner = URL(string: wrapped)
            {
                url = inner
            } else if var rewritten = components {
                rewritten.scheme = "https"
                guard let inner = rewritten.url else { return nil }
                url = inner
            }
        }
        guard let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let query = components.queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        let startAt = (value("t") ?? value("start")).flatMap(Self.seconds(in:))

        if host == "youtu.be" || host == "www.youtu.be" {
            guard let id = parts.first, Self.isVideoId(id) else { return nil }
            self = .video(id: id, startAt: startAt)
            return
        }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }

        switch parts.first {
        case "watch":
            guard let id = value("v"), Self.isVideoId(id) else { return nil }
            self = .video(id: id, startAt: startAt)
        case "shorts":
            guard parts.count > 1, Self.isVideoId(parts[1]) else { return nil }
            self = .short(id: parts[1])
        case "embed", "live", "v":
            guard parts.count > 1, Self.isVideoId(parts[1]) else { return nil }
            self = .video(id: parts[1], startAt: startAt)
        case "playlist":
            guard let id = value("list") else { return nil }
            self = .playlist(id: id)
        case "channel":
            guard parts.count > 1, parts[1].hasPrefix("UC") else { return nil }
            self = .channel(id: parts[1])
        case let first? where first.hasPrefix("@") && first.count > 1:
            self = .handle(first)
        default:
            return nil
        }
    }

    /// Video ids are 11 characters of the URL-safe base64 alphabet.
    private static func isVideoId(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// "90", "90s", "1m30s", "1h2m3s".
    private static func seconds(in text: String) -> TimeInterval? {
        if let plain = Double(text) { return plain }
        var total = 0.0
        var number = ""
        for character in text.lowercased() {
            if character.isNumber {
                number.append(character)
                continue
            }
            guard let value = Double(number) else { return nil }
            switch character {
            case "h": total += value * 3600
            case "m": total += value * 60
            case "s": total += value
            default: return nil
            }
            number = ""
        }
        return number.isEmpty ? total : nil
    }
}

extension YouTubeVideo {
    /// A video known only by its id (a link): the page fills in the rest, the thumbnail has a
    /// fixed address.
    init(linkedId id: String, isShort: Bool = false) {
        self.init(
            videoId: id, title: "",
            thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), isShort: isShort
        )
    }
}
