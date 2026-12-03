import Foundation

/// From kaset `Services/API/InnerTubeSupport.swift` (the hash lives in `AuthCookies`), plus the
/// HTTP round trip shared by the YouTube Music and YouTube clients.
enum InnerTubeSupport {
    /// `client.utcOffsetMinutes`: minutes from UTC, UTC-behind zones negative (LA is `-420`),
    /// matching the web client's `-Date.getTimezoneOffset()`.
    static func utcOffsetMinutes(for timeZone: TimeZone) -> Int {
        timeZone.secondsFromGMT() / 60
    }

    enum NetworkResult {
        case success(Data)
        case authError(statusCode: Int)
        case httpError(statusCode: Int)
        case networkError(Error)
    }

    /// Sends one request and sorts the outcome: 401/403 are auth errors, other non-2xx are
    /// HTTP errors.
    nonisolated static func send(_ request: URLRequest, session: URLSession) async -> NetworkResult {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .networkError(URLError(.badServerResponse))
            }
            if http.statusCode == 401 || http.statusCode == 403 { return .authError(statusCode: http.statusCode) }
            guard (200 ... 299).contains(http.statusCode) else { return .httpError(statusCode: http.statusCode) }
            return .success(data)
        } catch {
            return .networkError(error)
        }
    }
}
