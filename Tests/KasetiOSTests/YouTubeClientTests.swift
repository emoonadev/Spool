import Foundation
import Testing
import WebKit

@testable import KasetiOS

/// Request building of the YouTube client, against a stubbed network: no real request is sent.
@MainActor
@Suite(.serialized)
struct YouTubeClientTests {
    private static let material = AuthMaterial(cookieHeader: "SAPISID=placeholder", sapisid: "placeholder")

    private func makeClient(
        signedIn: Bool,
        brandId: String? = nil,
        cache: APICache = APICache()
    ) -> YouTubeClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let auth = AuthStore(vault: InMemoryCookieVault(), dataStore: .nonPersistent())
        let material = signedIn ? Self.material : nil
        let client = YouTubeClient(
            auth: auth,
            session: URLSession(configuration: configuration),
            cache: cache,
            material: { material }
        )
        client.brandIdProvider = { brandId }
        return client
    }

    // MARK: - Auth rules

    @Test func personalFeedsAndActionsNeedASession() {
        for browseId in ["FEsubscriptions", "FElibrary", "FEhistory", "FEplaylist_aggregation", "VLWL", "VLLL"] {
            #expect(YouTubeClient.authPolicy(endpoint: "browse", body: ["browseId": browseId]) == .required)
        }
        for endpoint in ["like/like", "subscription/subscribe", "browse/edit_playlist", "guide"] {
            #expect(YouTubeClient.authPolicy(endpoint: endpoint, body: [:]) == .required)
        }
    }

    @Test func publicPagesWorkAsGuest() {
        #expect(YouTubeClient.authPolicy(endpoint: "browse", body: ["browseId": "FEwhat_to_watch"]) == .optional)
        #expect(YouTubeClient.authPolicy(endpoint: "browse", body: ["browseId": "UCplaceholder"]) == .optional)
        #expect(YouTubeClient.authPolicy(endpoint: "search", body: ["query": "x"]) == .optional)
        #expect(YouTubeClient.authPolicy(endpoint: "next", body: ["videoId": "x"]) == .optional)
    }

    // MARK: - Headers and context

    @Test func signsWithTheYouTubeOrigin() {
        let headers = YouTubeClient.headers(material: Self.material, timestamp: 1_700_000_000)
        let expected = AuthCookies.sapisidHash(sapisid: "placeholder", origin: "https://www.youtube.com", timestamp: 1_700_000_000)
        #expect(headers["Authorization"] == "SAPISIDHASH \(expected)")
        #expect(headers["Origin"] == "https://www.youtube.com")
        #expect(headers["X-Origin"] == "https://www.youtube.com")
        #expect(headers["Cookie"] == "SAPISID=placeholder")
        // The music origin gives another hash, which www.youtube.com rejects.
        #expect(expected != AuthCookies.sapisidHash(sapisid: "placeholder", timestamp: 1_700_000_000))
    }

    @Test func guestHeadersCarryNoCredentials() {
        let headers = YouTubeClient.headers(material: nil, timestamp: 0)
        #expect(headers["Authorization"] == nil)
        #expect(headers["Cookie"] == nil)
        #expect(headers["Origin"] == "https://www.youtube.com")
    }

    @Test func contextIsTheWebClient() {
        let context = YouTubeClient.context(brandId: "UCbrand")
        let client = context["client"] as? [String: Any]
        let user = context["user"] as? [String: Any]
        #expect(client?["clientName"] as? String == "WEB")
        #expect(client?["clientVersion"] as? String == YouTubeClient.clientVersion)
        #expect(user?["onBehalfOfUser"] as? String == "UCbrand")
        #expect((YouTubeClient.context(brandId: nil)["user"] as? [String: Any])?["onBehalfOfUser"] == nil)
    }

    // MARK: - Requests

    @Test func guestRequestGoesToYouTubeWithoutKey() async throws {
        StubURLProtocol.respond(status: 200, json: ["contents": [:]])
        let client = self.makeClient(signedIn: false)

        _ = try await client.request("browse", body: ["browseId": "FEwhat_to_watch"])

        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.url?.host == "www.youtube.com")
        #expect(request.url?.path == "/youtubei/v1/browse")
        #expect(request.url?.query == "prettyPrint=false")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(StubURLProtocol.lastBody)
        #expect(body["browseId"] as? String == "FEwhat_to_watch")
        #expect(((body["context"] as? [String: Any])?["client"] as? [String: Any])?["clientName"] as? String == "WEB")
    }

    @Test func signedInRequestIsSignedForTheBrandAccount() async throws {
        StubURLProtocol.respond(status: 200, json: [:])
        let client = self.makeClient(signedIn: true, brandId: "UCbrand")

        _ = try await client.request("browse", body: ["browseId": "FEsubscriptions"])

        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH ") == true)
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://www.youtube.com")
        let user = (StubURLProtocol.lastBody?["context"] as? [String: Any])?["user"] as? [String: Any]
        #expect(user?["onBehalfOfUser"] as? String == "UCbrand")
    }

    @Test func personalFeedAsGuestFailsWithoutCallingTheNetwork() async {
        StubURLProtocol.respond(status: 200, json: [:])
        let client = self.makeClient(signedIn: false)

        await #expect(throws: YTMusicError.self) {
            _ = try await client.request("browse", body: ["browseId": "FEhistory"])
        }
        #expect(StubURLProtocol.lastRequest == nil)
    }

    @Test func rejectedSessionReportsExpiry() async {
        StubURLProtocol.respond(status: 401, json: [:])
        let client = self.makeClient(signedIn: true)

        do {
            _ = try await client.request("browse", body: ["browseId": "FEwhat_to_watch"])
            Issue.record("Expected authExpired")
        } catch YTMusicError.authExpired {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func cachedResponsesAreScopedPerAccount() async throws {
        let cache = APICache()
        StubURLProtocol.respond(status: 200, json: ["who": "guest"])
        _ = try await self.makeClient(signedIn: false, cache: cache)
            .request("browse", body: ["browseId": "FEwhat_to_watch"], ttl: 60)

        StubURLProtocol.respond(status: 200, json: ["who": "account"])
        let signedIn = try await self.makeClient(signedIn: true, cache: cache)
            .request("browse", body: ["browseId": "FEwhat_to_watch"], ttl: 60)

        #expect(signedIn["who"] as? String == "account")
        #expect(StubURLProtocol.lastRequest != nil)
    }

    @Test func accountSwitchDropsInFlightResponses() async {
        StubURLProtocol.respond(status: 200, json: [:])
        let client = self.makeClient(signedIn: true)
        StubURLProtocol.onRequest = { Task { @MainActor in client.resetSessionState() } }

        await #expect(throws: CancellationError.self) {
            _ = try await client.request("browse", body: ["browseId": "FEwhat_to_watch"])
        }
    }

    // MARK: - Channel tabs

    @Test func channelPlaylistsFailureCanBeRetried() async throws {
        StubURLProtocol.respond(status: 404, json: [:])
        let model = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: self.makeClient(signedIn: false))

        await model.select(.playlists)
        guard case .failed? = model.playlists.phase else {
            Issue.record("Expected a failed phase, got \(String(describing: model.playlists.phase))")
            return
        }

        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_playlists"))
        await model.loadPlaylists()
        #expect(model.playlists.phase == .loaded)
        #expect(!model.playlists.items.isEmpty)
    }

    @Test func channelPlaylistsLoadOnce() async throws {
        let cache = APICache()
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_playlists"))
        let model = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: self.makeClient(signedIn: false, cache: cache))
        await model.select(.playlists)
        #expect(model.playlists.phase == .loaded)

        // The cache would answer a second request: empty it so any request shows up.
        cache.invalidateAll()
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_playlists"))
        await model.select(.videos)
        await model.select(.playlists)
        #expect(StubURLProtocol.lastRequest == nil)
    }

    // MARK: - Channel Shorts

    private func shortIds(_ shorts: [YouTubeVideo]) -> [String] { shorts.map(\.videoId) }

    @Test func channelShortsAsksForTheShortsTab() async throws {
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts"))
        let result = try await self.makeClient(signedIn: false).channelShorts(id: "UCsampleChannel000000009")

        #expect(StubURLProtocol.lastBody?["params"] as? String == YouTubeChannelTab.shorts.defaultParams)
        #expect(StubURLProtocol.lastBody?["browseId"] as? String == "UCsampleChannel000000009")
        #expect(self.shortIds(result.shorts) == ["vidChanShort1", "vidChanShort2", "vidChanShort3"])
        #expect(result.continuation == "fixture-channel-shorts-next")
    }

    @Test func channelShortsFailureCanBeRetried() async throws {
        StubURLProtocol.respond(status: 404, json: [:])
        let model = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: self.makeClient(signedIn: false))

        await model.select(.shorts)
        #expect(model.tab == .shorts)
        guard case .failed? = model.shorts.phase else {
            Issue.record("Expected a failed phase, got \(String(describing: model.shorts.phase))")
            return
        }

        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts"))
        await model.loadShorts()
        #expect(model.shorts.phase == .loaded)
        #expect(self.shortIds(model.shorts.items) == ["vidChanShort1", "vidChanShort2", "vidChanShort3"])
    }

    @Test func channelShortsNextPageKeepsTheListOnFailure() async throws {
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts"))
        let model = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: self.makeClient(signedIn: false))
        await model.select(.shorts)
        let last = try #require(model.shorts.items.last)

        StubURLProtocol.respond(status: 404, json: [:])
        await model.loadMoreShorts(after: last)
        #expect(self.shortIds(model.shorts.items) == ["vidChanShort1", "vidChanShort2", "vidChanShort3"])
        #expect(model.shorts.continuation == "fixture-channel-shorts-next")

        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts_continuation"))
        await model.loadMoreShorts(after: last)
        #expect(self.shortIds(model.shorts.items) == ["vidChanShort1", "vidChanShort2", "vidChanShort3", "vidChanShort4"])
        #expect(model.shorts.continuation == "fixture-channel-shorts-next-2")
    }

    private func shortsList() -> [YouTubeVideo] {
        ["a", "b", "c"].map { YouTubeVideo(videoId: $0, title: "Short \($0)") }
    }

    @Test func givenShortsListNeverLoadsTheFeed() async {
        StubURLProtocol.respond(status: 200, json: [:])
        let shorts = self.shortsList()
        let model = YouTubeShortsModel(client: self.makeClient(signedIn: false), shorts: shorts, startId: "b", continuation: "tok")

        #expect(model.phase == .loaded)
        #expect(model.startId == "b")
        #expect(model.isGivenList)
        await model.load(scope: "any", force: true)
        #expect(StubURLProtocol.lastRequest == nil)
        #expect(model.shorts == shorts)
    }

    @Test func givenShortsListPagesWithABrowseContinuation() async throws {
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts_continuation"))
        let shorts = self.shortsList()
        let model = YouTubeShortsModel(client: self.makeClient(signedIn: false), shorts: shorts, startId: "a", continuation: "tok")

        await model.loadMoreIfNeeded(after: try #require(shorts.last))

        #expect(StubURLProtocol.lastRequest?.url?.path.hasSuffix("/browse") == true)
        #expect(StubURLProtocol.lastBody?["continuation"] as? String == "tok")
        #expect(self.shortIds(model.shorts) == ["a", "b", "c", "vidChanShort4", "vidChanShort3"])
    }

    @Test func feedShortsModelIsNotAGivenList() {
        let model = YouTubeShortsModel(client: self.makeClient(signedIn: false))
        #expect(!model.isGivenList)
        #expect(model.startId == nil)
    }

    // MARK: - Page models kept across a reappearing view

    @Test func channelModelKeepsItsPageWhenLoadedAgain() async throws {
        let cache = APICache()
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts"))
        let model = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: self.makeClient(signedIn: false, cache: cache))
        await model.load()
        #expect(model.phase == .loaded)
        #expect(!model.hasFailed)

        // The cache would answer a second request: empty it so any request shows up.
        cache.invalidateAll()
        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_channel_shorts"))
        await model.load()
        #expect(StubURLProtocol.lastRequest == nil)
        #expect(model.page != nil)
    }

    @Test func failedPageModelsReportItSoRetryStartsOver() async {
        StubURLProtocol.respond(status: 404, json: [:])
        let client = self.makeClient(signedIn: false)
        let channel = YouTubeChannelModel(channelId: "UCsampleChannel000000009", client: client)
        let playlist = YouTubePlaylistModel(playlistId: "PLsampleList01", client: client)
        await channel.load()
        await playlist.load()
        #expect(channel.hasFailed)
        #expect(playlist.hasFailed)
    }

    @Test func playlistModelLoadsAgainAfterACancelledLoad() async throws {
        StubURLProtocol.respond(status: 200, json: [:])
        let client = self.makeClient(signedIn: true)
        StubURLProtocol.onRequest = { Task { @MainActor in client.resetSessionState() } }
        let model = YouTubePlaylistModel(playlistId: "PLsampleList01", client: client)

        await model.load()
        #expect(!model.hasFailed)
        #expect(model.page == nil)

        StubURLProtocol.respond(status: 200, json: try Fixture.json("youtube_playlist"))
        await model.load()
        #expect(model.page != nil)
        #expect(model.phase == .loaded)
    }
}

// MARK: - Network stub

/// Answers every request with the configured response and records it.
private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private nonisolated(unsafe) static var status = 200
    private nonisolated(unsafe) static var data = Data()
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: [String: Any]?
    nonisolated(unsafe) static var onRequest: (@Sendable () -> Void)?

    static func respond(status: Int, json: [String: Any]) {
        self.status = status
        self.data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        self.lastRequest = nil
        self.lastBody = nil
        self.onRequest = nil
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = self.request
        if let body = Self.body(of: self.request) {
            Self.lastBody = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        }
        if let onRequest = Self.onRequest {
            onRequest()
            // Let the main actor run what the hook scheduled before the response lands.
            Thread.sleep(forTimeInterval: 0.1)
        }
        let response = HTTPURLResponse(url: self.request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        self.client?.urlProtocol(self, didLoad: Self.data)
        self.client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to protocols as a stream.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
