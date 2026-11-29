import Crypto
public import Foundation

/// One attempt at Cursor's browser sign-in, as the Origin CLI performs it.
///
/// The app opens `loginURL`, the user signs in on cursor.com, and the app
/// polls the auth host with `uuid` and the PKCE `verifier` until it returns
/// tokens. The verifier never leaves the device until that poll; the page
/// only sees the S256 `challenge`.
public struct BrowserLoginRequest: Sendable, Equatable {
    public let uuid: String
    public let verifier: String
    public let challenge: String

    public init(uuid: UUID, verifierBytes: [UInt8]) {
        self.uuid = uuid.uuidString.lowercased()
        verifier = Data(verifierBytes).base64URLEncoded
        challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }

    public static func random() -> Self {
        var generator = SystemRandomNumberGenerator()
        return Self(
            uuid: UUID(), verifierBytes: (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    public func loginURL(website: URL) -> URL {
        website.appending(path: "loginDeepControl").appending(queryItems: [
            URLQueryItem(name: "challenge", value: challenge),
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "mode", value: "login"),
            URLQueryItem(name: "redirectTarget", value: "origin"),
        ])
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
    }
}
