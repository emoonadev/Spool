import Foundation
#if os(iOS)
@testable import KasetiOS
#else
@testable import Spool
#endif

/// Outcome of one live check. Only `broken` and `reconnect` raise an alert.
enum LiveStatus: String, Codable {
    case ok
    /// YouTube answered, but not with what the app needs.
    case broken
    /// Nothing can be concluded: network trouble, rate limit, bot check.
    case unknown
    /// The test account's session is over: sign in again (`.github/scripts/live-login.sh`).
    case reconnect
}

struct LiveResult: Codable {
    let id: String
    let status: LiveStatus
    /// Public (workflow log and issue): counts and technical states, never account content.
    let detail: String
}

/// The session belongs to someone else than the test account: nothing may be done with it.
struct LiveWrongAccount: Error {}

/// Collects the results and rewrites the report after each one, so a crash keeps what was found.
@MainActor
final class LiveReport {
    private struct File: Codable {
        let platform: String
        var finished: Bool
        var results: [LiveResult]
    }

    private let url: URL
    private var file: File

    init(url: URL) {
        self.url = url
        #if os(iOS)
        self.file = File(platform: "iOS", finished: false, results: [])
        #else
        self.file = File(platform: "macOS", finished: false, results: [])
        #endif
    }

    var results: [LiveResult] { self.file.results }

    func add(_ result: LiveResult) throws {
        self.file.results.append(result)
        try self.write()
    }

    func finish() throws {
        self.file.finished = true
        try self.write()
    }

    private func write() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self.file).write(to: self.url, options: .atomic)
    }

    /// Sorts a thrown error: what says nothing about the app's code is `unknown`.
    static func result(_ id: String, for error: Error, signedIn: Bool) -> LiveResult {
        if error is LiveWrongAccount {
            return LiveResult(id: id, status: .reconnect, detail: "not the test account")
        }
        if error is CancellationError || error is URLError {
            return LiveResult(id: id, status: .unknown, detail: "network error")
        }
        guard let error = error as? YTMusicError else {
            return LiveResult(id: id, status: .broken, detail: "\(type(of: error))")
        }
        switch error {
        case .networkError:
            return LiveResult(id: id, status: .unknown, detail: "network error")
        case .authExpired, .notAuthenticated:
            return signedIn
                ? LiveResult(id: id, status: .reconnect, detail: "session refused")
                : LiveResult(id: id, status: .unknown, detail: "refused as a guest (401/403)")
        case let .apiError(_, code):
            let transient = code.map { $0 == 429 || $0 >= 500 } ?? false
            return LiveResult(id: id, status: transient ? .unknown : .broken, detail: "HTTP \(code.map(String.init) ?? "?")")
        case let .parseError(message):
            return LiveResult(id: id, status: .broken, detail: "parse error: \(message)")
        default:
            return LiveResult(id: id, status: .broken, detail: "unexpected error")
        }
    }
}
