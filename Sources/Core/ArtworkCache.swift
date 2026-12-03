import CoreGraphics
import Foundation
import ImageIO

/// Covers shared by every screen: decoded images in memory, downloads on disk. `AsyncImage`
/// keeps no decoded image, so each cell scrolled back into view decoded its cover again.
@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()

    private struct Key: Hashable {
        let url: URL
        let size: ArtworkSize

        var name: NSString { "\(self.size.rawValue) \(self.url.absoluteString)" as NSString }
    }

    private let images = NSCache<NSString, CGImage>()
    /// Loads in progress, shared by every view asking for the same cover.
    private var loads: [Key: Task<CGImage?, Never>] = [:]
    private let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? URLSession(configuration: Self.configuration())
        // About 80 cards.
        self.images.totalCostLimit = 96 * 1024 * 1024
    }

    /// Covers are public: no cookies, and a disk cache of their own so they do not push the API
    /// responses out of the shared one.
    private static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 200 * 1024 * 1024,
            directory: URL.cachesDirectory.appending(path: "Artwork", directoryHint: .isDirectory)
        )
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        return configuration
    }

    /// The cover if it is in memory, without waiting. A smaller size stands in for one that is
    /// not loaded yet: opening a page starts from the card's cover instead of a placeholder.
    func cached(_ url: URL, size: ArtworkSize) -> CGImage? {
        for candidate in ArtworkSize.allCases.reversed() where candidate.rawValue <= size.rawValue {
            if let image = self.images.object(forKey: Key(url: url, size: candidate).name) { return image }
        }
        return nil
    }

    func image(for url: URL, size: ArtworkSize) async -> CGImage? {
        let key = Key(url: url, size: size)
        if let image = self.images.object(forKey: key.name) { return image }
        if let load = self.loads[key] { return await load.value }
        let session = self.session
        let load = Task.detached(priority: .userInitiated) { await Self.load(url, size: size, session: session) }
        self.loads[key] = load
        let image = await load.value
        // `removeAll` may have dropped this load: do not bring its cover back.
        guard self.loads[key] == load else { return image }
        self.loads[key] = nil
        if let image { self.images.setObject(image, forKey: key.name, cost: image.bytesPerRow * image.height) }
        return image
    }

    /// Loads covers about to scroll into view.
    func prefetch(_ urls: [URL?], size: ArtworkSize) {
        for case let url? in urls {
            Task { _ = await self.image(for: url, size: size) }
        }
    }

    /// Forgets every cover, in memory and on disk.
    func removeAll() {
        self.loads = [:]
        self.images.removeAllObjects()
        self.session.configuration.urlCache?.removeAllCachedResponses()
    }

    // MARK: - Loading (off the main actor)

    private nonisolated static func load(_ url: URL, size: ArtworkSize, session: URLSession) async -> CGImage? {
        let variant = size.variant(of: url)
        if let image = await self.fetch(variant, size: size, session: session) { return image }
        return variant == url ? nil : await self.fetch(url, size: size, session: session)
    }

    private nonisolated static func fetch(_ url: URL, size: ArtworkSize, session: URLSession) async -> CGImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true
        else { return nil }
        return self.decode(data, shortestSide: size.pixels)
    }

    /// Decodes now, at the size it is drawn (never larger than the source) and with its own
    /// proportions. A full decode left to the first draw happens on the main thread, mid-scroll.
    nonisolated static func decode(_ data: Data, shortestSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        let scale = min(1, Double(shortestSide) / Double(min(width, height)))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(width, height)) * scale).rounded(.up)),
        ] as CFDictionary)
    }
}
