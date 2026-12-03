import Foundation

// Request rules from kaset: Services/API/YouTubeClient.swift (origin, WEB context, which
// endpoints need a session). The plumbing mirrors `YTMusicClient`: same cache, retry policy and
// error mapping. Screens add their endpoints in later steps.

// MARK: - YouTubeClient

/// Client for regular YouTube's InnerTube API (`www.youtube.com/youtubei/v1`, `WEB` client).
///
/// It signs with the same Google cookies as the music client, but the origin differs: the
/// SAPISIDHASH and the `Origin` / `Referer` / `X-Origin` headers all use `https://www.youtube.com`.
/// No API key is sent: InnerTube no longer requires `key=` (checked November 2026).
@MainActor
final class YouTubeClient {
    enum AuthPolicy {
        case optional
        case required
    }

    static let origin = "https://www.youtube.com"
    private static let baseURL = "https://www.youtube.com/youtubei/v1"
    /// Live WEB version observed in June 2026; InnerTube accepts moderately stale versions.
    static let clientVersion = "2.20260611.01.00"
    /// Keeps YouTube entries apart from the music client's in the shared cache.
    private static let cachePrefix = "yt:"

    private let auth: AuthStore
    private let session: URLSession
    /// The same session, for the few calls that are not InnerTube requests (suggestions).
    var plainSession: URLSession { self.session }
    private let material: () async -> AuthMaterial?
    let cache: APICache
    let logger = DiagnosticsLogger.api

    /// Brand account ID for the selected account; `nil` for the primary account.
    var brandIdProvider: (() -> String?)?

    /// Bumped by `resetSessionState()`: a response fetched for the previous account is dropped.
    private(set) var sessionGeneration = 0

    /// - Parameter material: where the cookies come from; the active account's jar by default.
    init(
        auth: AuthStore,
        session: URLSession? = nil,
        cache: APICache = .shared,
        material: (() async -> AuthMaterial?)? = nil
    ) {
        self.auth = auth
        self.session = session ?? URLSession(configuration: APISessionConfiguration.make())
        self.cache = cache
        self.material = material ?? { await auth.material() }
    }

    /// Drops pagination state (sign-out, account switch). The shared cache is cleared by the
    /// music client's reset, which runs at the same time.
    func resetSessionState() {
        self.sessionGeneration &+= 1
    }

    // MARK: - Auth rules

    static let authRequiredActionEndpoints: Set<String> = [
        "like/like", "like/dislike", "like/removelike",
        "subscription/subscribe", "subscription/unsubscribe",
        "browse/edit_playlist", "playlist/create", "playlist/delete",
        "comment/create_comment", "comment/create_comment_reply", "comment/perform_comment_action",
        "comment/update_comment", "comment/update_comment_reply",
        "playlist/get_add_to_playlist", "feedback",
        "guide",
    ]

    /// Personal feeds: subscriptions, library, history, playlists, Watch Later and Liked videos.
    static let authRequiredBrowseIds: Set<String> = [
        "FEsubscriptions", "FElibrary", "FEhistory", "FEplaylist_aggregation", "FEchannels",
        "VLWL", "VLLL",
    ]

    static func authPolicy(endpoint: String, body: [String: Any]) -> AuthPolicy {
        if self.authRequiredActionEndpoints.contains(endpoint) { return .required }
        if endpoint == "browse", let browseId = body["browseId"] as? String,
           self.authRequiredBrowseIds.contains(browseId)
        {
            return .required
        }
        return .optional
    }

    // MARK: - Request building

    /// Headers for one request: signed with the YouTube origin when there is a session.
    static func headers(material: AuthMaterial?, timestamp: Int) -> [String: String] {
        guard let material else {
            return ["Origin": self.origin, "Referer": self.origin, "Content-Type": "application/json"]
        }
        let hash = AuthCookies.sapisidHash(sapisid: material.sapisid, origin: self.origin, timestamp: timestamp)
        return [
            "Cookie": material.cookieHeader,
            "Authorization": "SAPISIDHASH \(hash)",
            "Origin": self.origin,
            "Referer": self.origin,
            "Content-Type": "application/json",
            // Accounts are primary + brand: the brand goes in `context.user.onBehalfOfUser`.
            "X-Goog-AuthUser": "0",
            "X-Origin": self.origin,
        ]
    }

    /// The `WEB` client context.
    static func context(brandId: String?) -> [String: Any] {
        var user: [String: Any] = ["lockedSafetyMode": false]
        if let brandId { user["onBehalfOfUser"] = brandId }
        return [
            "client": [
                "clientName": "WEB",
                "clientVersion": self.clientVersion,
                "hl": ContentLanguage.current.apiCode,
                "gl": "US",
                "browserName": "Safari",
                "browserVersion": "17.0",
                "osName": "Macintosh",
                "osVersion": "10_15_7",
                "platform": "DESKTOP",
                "userAgent": APISessionConfiguration.userAgent,
                "utcOffsetMinutes": InnerTubeSupport.utcOffsetMinutes(for: .current),
            ],
            "user": user,
        ]
    }

    /// Drops the cached YouTube pages after an account action (likes, subscriptions, Watch
    /// Later), so the next visit shows the change.
    func dropPersonalCache() {
        self.cache.invalidate(matching: Self.cachePrefix)
    }

    // MARK: - Request plumbing

    func request(
        _ endpoint: String,
        body: [String: Any],
        ttl: TimeInterval? = nil,
        bypassCache: Bool = false,
        authPolicy explicitPolicy: AuthPolicy? = nil
    ) async throws -> [String: Any] {
        let policy = explicitPolicy ?? Self.authPolicy(endpoint: endpoint, body: body)
        let generation = self.sessionGeneration
        let material = await self.material()
        if material == nil, policy == .required { throw YTMusicError.notAuthenticated }
        let authenticated = material != nil
        let headers = Self.headers(material: material, timestamp: Int(Date().timeIntervalSince1970))

        let brandId = authenticated ? self.brandIdProvider?() : nil
        var fullBody = body
        fullBody["context"] = Self.context(brandId: brandId)

        let scope = authenticated ? (brandId ?? "primary") : "guest"
        let cacheKey = APICache.stableCacheKey(endpoint: Self.cachePrefix + endpoint, body: fullBody, brandId: scope)
        if ttl != nil, !bypassCache, let cached = self.cache.get(key: cacheKey) {
            return cached
        }

        let json = try await RetryPolicy.default.execute { [self] in
            try await self.perform(endpoint, body: fullBody, headers: headers, authenticated: authenticated)
        }
        // The account changed while this was in flight: its answer belongs to the old one.
        guard generation == self.sessionGeneration else { throw CancellationError() }
        if let ttl { self.cache.set(key: cacheKey, data: json, ttl: ttl) }
        return json
    }

    private func perform(
        _ endpoint: String,
        body: [String: Any],
        headers: [String: String],
        authenticated: Bool
    ) async throws -> [String: Any] {
        var components = URLComponents(string: "\(Self.baseURL)/\(endpoint)")
        components?.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")]
        guard let url = components?.url else {
            throw YTMusicError.unknown(message: "Invalid API URL for endpoint: \(endpoint)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = authenticated
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        switch await InnerTubeSupport.send(request, session: self.session) {
        case let .success(data):
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw YTMusicError.parseError(message: "Response is not a JSON object")
            }
            return json
        case let .authError(statusCode):
            self.logger.error("YouTube auth error: HTTP \(statusCode)")
            guard authenticated else { throw YTMusicError.notAuthenticated }
            self.auth.sessionExpired()
            throw YTMusicError.authExpired
        case let .httpError(statusCode):
            throw YTMusicError.apiError(message: "HTTP \(statusCode)", code: statusCode)
        case let .networkError(error):
            if let urlError = error as? URLError, urlError.code == .cancelled { throw CancellationError() }
            throw YTMusicError.networkError(underlying: error)
        }
    }
}
