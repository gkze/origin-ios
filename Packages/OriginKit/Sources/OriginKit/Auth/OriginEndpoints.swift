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
        apiServer: URL(string: "https://api.cursor.com")!,  // swiftlint:disable:this force_unwrapping
        authServer: URL(string: "https://api2.cursor.sh")!,  // swiftlint:disable:this force_unwrapping
        website: URL(string: "https://cursor.com")!  // swiftlint:disable:this force_unwrapping
    )
}
