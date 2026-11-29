public import Foundation

/// The hosts the app talks to.
///
/// `apiServer` serves the public Origin REST API (`/v1/origin/...`).
/// `authServer` is Cursor's auth host, which issues and refreshes the access
/// tokens Origin accepts. `website` hosts the browser sign-in page.
public struct OriginEndpoints: Sendable, Equatable {
    public let apiServer: URL
    public let authServer: URL
    public let website: URL

    public init(apiServer: URL, authServer: URL, website: URL) {
        self.apiServer = apiServer
        self.authServer = authServer
        self.website = website
    }

    public static let production = Self(
        apiServer: URL(literal: "https://api.cursor.com"),
        authServer: URL(literal: "https://api2.cursor.sh"),
        website: URL(literal: "https://cursor.com")
    )
}

extension URL {
    /// A URL from a literal in source.
    ///
    /// An invalid literal is a programming error, so it stops the process rather than surfacing as
    /// a runtime state.
    init(literal: StaticString) {
        guard let url = URL(string: "\(literal)") else { preconditionFailure("Invalid URL literal: \(literal)") }
        self = url
    }
}
