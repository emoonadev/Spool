import Foundation
import Testing
@testable import KasetiOS

/// The guest response follows the live `account/accounts_list` one (checked 2026-12).
@Suite(.tags(.parser))
struct AccountsListParserTests {
    private static func response(loggedIn: String) -> [String: Any] {
        ["responseContext": ["serviceTrackingParams": [
            ["service": "GFEEDBACK", "params": [["key": "logged_in", "value": loggedIn]]],
        ]]]
    }

    @Test("A guest's answer reads as signed out")
    func guestIsSignedOut() {
        let list = AccountsListParser.parse(Self.response(loggedIn: "0"))
        #expect(list.isSignedOut)
        #expect(list.accounts.isEmpty)
    }

    @Test("An unreadable signed-in answer is not mistaken for an ended session")
    func unreadableAnswerIsNotSignedOut() {
        #expect(!AccountsListParser.parse(Self.response(loggedIn: "1")).isSignedOut)
        #expect(!AccountsListParser.parse([:]).isSignedOut)
    }
}
