import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import KasetiOS

struct ArtworkTests {
    private func variant(_ string: String, _ size: ArtworkSize) throws -> String {
        try size.variant(of: #require(URL(string: string))).absoluteString
    }

    // MARK: - Variants

    @Test func videoThumbnailsPickTheSizeByName() throws {
        let url = "https://i.ytimg.com/vi/sample/hq720.jpg?sqp=abc&rs=def"
        #expect(try self.variant(url, .row) == "https://i.ytimg.com/vi/sample/mqdefault.jpg")
        #expect(try self.variant(url, .card) == url)
        #expect(try self.variant(url, .full) == "https://i.ytimg.com/vi/sample/maxresdefault.jpg")
    }

    @Test(arguments: [
        "https://i.ytimg.com/vi/sample/oar2.jpg",
        "https://i.ytimg.com/vi/sample/hqdefault_live.jpg",
        "https://i.ytimg.com/large.jpg",
        "https://yt3.googleusercontent.com/banner=w2120",
        "https://yt3.googleusercontent.com/banner=w2880-h1200-p-l90-rj",
        "https://yt3.googleusercontent.com/plain",
        "https://www.gstatic.com/youtube/media/liked-music-@576.png",
        "https://example.com/cover=s88",
    ])
    func otherPicturesAreLeftAlone(url: String) throws {
        for size in ArtworkSize.allCases {
            #expect(try self.variant(url, size) == url)
        }
    }

    @Test func squareGoogleImagesAreResizedAndKeepTheirOptions() throws {
        #expect(try self.variant("https://lh3.googleusercontent.com/cover=w544-h544-l90-rj", .row)
            == "https://lh3.googleusercontent.com/cover=w192-h192-l90-rj")
        #expect(try self.variant("https://lh3.googleusercontent.com/cover=w120-h120-l90-rj", .full)
            == "https://lh3.googleusercontent.com/cover=w1200-h1200-l90-rj")
        #expect(try self.variant("https://yt3.ggpht.com/avatar=s88-c-k-c0x00ffffff-no-rj", .card)
            == "https://yt3.ggpht.com/avatar=s544-c-k-c0x00ffffff-no-rj")
    }

    // MARK: - Decoding

    private func png(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func decodingShrinksTheShortestSideAndKeepsProportions() throws {
        let image = try #require(ArtworkCache.decode(self.png(width: 1280, height: 720), shortestSide: 180))
        #expect(image.width == 320)
        #expect(image.height == 180)
    }

    @Test func decodingNeverEnlarges() throws {
        let image = try #require(ArtworkCache.decode(self.png(width: 100, height: 100), shortestSide: 544))
        #expect(image.width == 100)
        #expect(image.height == 100)
    }

    @Test func decodingRejectsWhatIsNotAnImage() {
        #expect(ArtworkCache.decode(Data("not found".utf8), shortestSide: 180) == nil)
    }

    // MARK: - Cache

    @MainActor
    @Test func keepsCoversInMemoryAndFallsBackToTheOriginalURL() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkURLProtocol.self]
        ArtworkURLProtocol.image = try self.png(width: 640, height: 360)
        ArtworkURLProtocol.requested = []
        let cache = ArtworkCache(session: URLSession(configuration: configuration))
        let url = try #require(URL(string: "https://i.ytimg.com/vi/sample/hqdefault.jpg"))

        #expect(cache.cached(url, size: .full) == nil)
        #expect(await cache.image(for: url, size: .full) != nil)
        #expect(await cache.image(for: url, size: .full) != nil)
        #expect(ArtworkURLProtocol.requested == ["maxresdefault.jpg", "hqdefault.jpg"])

        // A larger cover does not stand in for a smaller one; the reverse does.
        #expect(cache.cached(url, size: .row) == nil)
        #expect(await cache.image(for: url, size: .card) != nil)
        #expect(cache.cached(url, size: .card) != nil)

        cache.removeAll()
        #expect(cache.cached(url, size: .full) == nil)
    }
}

/// Serves `image` for every thumbnail but `maxresdefault.jpg`, which does not exist.
private final class ArtworkURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var image = Data()
    nonisolated(unsafe) static var requested: [String] = []

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = self.request.url else { return }
        Self.requested.append(url.lastPathComponent)
        let found = url.lastPathComponent != "maxresdefault.jpg"
        let response = HTTPURLResponse(url: url, statusCode: found ? 200 : 404, httpVersion: nil, headerFields: nil)!
        self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        self.client?.urlProtocol(self, didLoad: Self.image)
        self.client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
