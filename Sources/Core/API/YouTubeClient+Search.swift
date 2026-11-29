import Foundation

extension YouTubeClient {
    func search(query: String, filter: YouTubeSearchFilter = .all) async throws -> YouTubeSearchResults {
        var body: [String: Any] = ["query": query]
        if let params = filter.params { body["params"] = params }
        let data = try await self.request("search", body: body, ttl: APICache.TTL.search)
        return YouTubeSearchParser.parse(data)
    }

    func searchContinuation(_ token: String) async throws -> YouTubeSearchResults {
        let data = try await self.request("search", body: ["continuation": token], ttl: APICache.TTL.search)
        return YouTubeSearchParser.parseContinuation(data)
    }

    /// Completions for what is being typed (YouTube's own suggestion service, no session sent).
    func searchSuggestions(for query: String) async throws -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://suggestqueries-clients6.youtube.com/complete/search")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "youtube"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "hl", value: ContentLanguage.current.apiCode),
            URLQueryItem(name: "q", value: trimmed),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let (data, _) = try await self.plainSession.data(for: request)
        return YouTubeSearchSuggestionsParser.parse(String(decoding: data, as: UTF8.self))
    }
}
