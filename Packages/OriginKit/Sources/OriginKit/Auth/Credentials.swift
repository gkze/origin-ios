public import Foundation

/// A short-lived bearer token for Origin. Cursor issues JWTs; the `exp` claim,
/// when readable, lets the session refresh before a request fails.
public struct AccessToken: Sendable, Equatable, Codable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Expiry from the JWT `exp` claim. The signature is not checked: the
    /// server is the authority, and this only schedules a refresh.
    public var expiresAt: Date? {
        let segments = rawValue.split(separator: ".")
        guard segments.count == 3 else { return nil }
        var payload = segments[1].replacing("-", with: "+").replacing("_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: String(payload)),
            let claims = try? JSONDecoder().decode(Claims.self, from: data),
            let exp = claims.exp
        else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    public func needsRefresh(at now: Date, leeway: TimeInterval = 60) -> Bool {
        guard let expiresAt else { return false }
        return now.addingTimeInterval(leeway) >= expiresAt
    }

    private struct Claims: Decodable {
        let exp: TimeInterval?
    }
}

/// How the session renews its access token.
public enum Grant: Sendable, Equatable, Codable {
    /// Browser sign-in; renewed through `POST /oauth/token`.
    case browserLogin(refreshToken: String)
    /// A personal Cursor user API key; renewed by exchanging the key again.
    case apiKey(String)
}

public struct Credentials: Sendable, Equatable, Codable {
    public var accessToken: AccessToken
    public var grant: Grant

    public init(accessToken: AccessToken, grant: Grant) {
        self.accessToken = accessToken
        self.grant = grant
    }
}

public enum AuthError: Error, Equatable, Sendable {
    case signedOut
    /// The refresh token or API key no longer works; the user must sign in again.
    case sessionExpired
    case invalidAPIKey
    /// The auth host failed transiently while refreshing; credentials are kept.
    case refreshUnavailable(status: Int)
    case credentialStorage(String)
}

extension AuthError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .signedOut: "You're signed out."
        case .sessionExpired: "Your session expired. Sign in again."
        case .invalidAPIKey: "Cursor didn't accept that API key. Check that it's a personal user key."
        case let .refreshUnavailable(status): "Cursor couldn't refresh your session (HTTP \(status)). Try again."
        case let .credentialStorage(detail): "Couldn't access the Keychain: \(detail)"
        }
    }
}
