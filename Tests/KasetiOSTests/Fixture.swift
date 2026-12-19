import Foundation
import Testing

/// The JSON fixtures of the test bundle (`Tests/KasetiOSTests/Fixtures`).
enum Fixture {
    /// The top-level object of `<name>.json`; records an issue and throws when the file is missing or not an object.
    static func json(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: Any] {
        let url = try #require(
            Bundle(for: FixtureBundleToken.self).url(forResource: name, withExtension: "json"), sourceLocation: sourceLocation
        )
        return try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], sourceLocation: sourceLocation
        )
    }
}
