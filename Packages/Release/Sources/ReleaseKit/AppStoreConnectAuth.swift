import Crypto
public import Foundation
public import HTTPTypes
public import OpenAPIRuntime

extension AppStoreConnectKey {
    /// An ES256 JWT for the App Store Connect API. Apple rejects lifetimes
    /// over 20 minutes.
    public func token(issuedAt now: Date, lifetime: TimeInterval = 15 * 60) throws -> String {
        let header = Header(alg: "ES256", kid: keyID, typ: "JWT")
        let claims = Claims(
            iss: issuerID,
            iat: Int(now.timeIntervalSince1970),
            exp: Int(now.addingTimeInterval(min(lifetime, 20 * 60)).timeIntervalSince1970),
            aud: "appstoreconnect-v1"
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let signingInput = try "\(encoder.encode(header).base64URL).\(encoder.encode(claims).base64URL)"
        let signature = try privateKey.signature(for: Data(signingInput.utf8))
        return "\(signingInput).\(signature.rawRepresentation.base64URL)"
    }

    private struct Header: Encodable {
        let alg: String
        let kid: String
        let typ: String
    }

    private struct Claims: Encodable {
        let iss: String
        let iat: Int
        let exp: Int
        let aud: String
    }
}

/// Signs every App Store Connect request with a freshly minted JWT, so long
/// uploads never outlive their token.
public struct AppStoreConnectAuthMiddleware: ClientMiddleware {
    private let key: AppStoreConnectKey
    private let now: @Sendable () -> Date

    public init(key: AppStoreConnectKey, now: @escaping @Sendable () -> Date = { Date() }) {
        self.key = key
        self.now = now
    }

    @concurrent public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @concurrent @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        request.headerFields[.authorization] = "Bearer \(try key.token(issuedAt: now()))"
        return try await next(request, body, baseURL)
    }
}

/// Turns App Store Connect error responses into readable errors carrying
/// Apple's `errors[].detail` text.
public struct AppStoreConnectErrorMiddleware: ClientMiddleware {
    public init() {}

    @concurrent public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @concurrent @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, responseBody) = try await next(request, body, baseURL)
        guard response.status.kind != .successful else { return (response, responseBody) }
        var details: [String] = []
        if let responseBody, let data = try? await Data(collecting: responseBody, upTo: 256 * 1024),
            let decoded = try? JSONDecoder().decode(ErrorDocument.self, from: data)
        {
            details = decoded.errors.map { [$0.title, $0.detail].compactMap(\.self).joined(separator: ": ") }
        }
        throw ReleaseError.appStoreConnect(operation: operationID, status: response.status.code, details: details)
    }

    private struct ErrorDocument: Decodable {
        struct Entry: Decodable {
            let title: String?
            let detail: String?
        }

        let errors: [Entry]
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
