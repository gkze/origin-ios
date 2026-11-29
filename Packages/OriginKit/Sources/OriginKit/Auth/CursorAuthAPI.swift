public import Foundation
import HTTPTypes
public import OpenAPIRuntime

public struct TokenPair: Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String

    public init(accessToken: String, refreshToken: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

/// Cursor's auth host: issues and renews the access tokens Origin accepts.
///
/// These endpoints are not in the Origin OpenAPI document. Their shapes mirror
/// what the Origin CLI sends (`origin auth login`, `--api-key`, and token
/// refresh), so this small client is hand-written and covered by contract
/// tests against those shapes.
public struct CursorAuthAPI: Sendable {
    public enum PollResult: Sendable, Equatable {
        case pending
        case complete(TokenPair)
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The credential presented was refused (4xx) or the host asked the
        /// client to log out.
        case rejected(status: Int)
        case unexpectedStatus(Int)
        case malformedResponse
    }

    static let maxBodyBytes = 1 << 20

    private static let connectProtocolVersion: HTTPField.Name = {
        guard let name = HTTPField.Name("Connect-Protocol-Version") else { preconditionFailure("Invalid header name") }
        return name
    }()

    private let transport: any ClientTransport
    private let baseURL: URL

    public init(transport: any ClientTransport, baseURL: URL = OriginEndpoints.production.authServer) {
        self.transport = transport
        self.baseURL = baseURL
    }

    /// `POST /auth/exchange_user_api_key` with the API key as bearer.
    public func exchangeAPIKey(_ apiKey: String) async throws -> TokenPair {
        let (status, data) = try await send(
            .post,
            "/auth/exchange_user_api_key",
            operationID: "exchangeUserApiKey",
            bearer: apiKey,
            json: Data("{}".utf8)
        )
        guard status == 200 else { throw Self.classify(status) }
        return try Self.decode(TokenResponse.self, data).pair
    }

    /// `POST /oauth/token` with `grant_type=refresh_token`.
    public func refresh(refreshToken: String) async throws -> TokenPair {
        let request = try JSONEncoder().encode(RefreshRequest(refreshToken: refreshToken))
        let (status, data) = try await send(.post, "/oauth/token", operationID: "refreshToken", json: request)
        guard status == 200 else { throw Self.classify(status) }
        let response = try Self.decode(RefreshResponse.self, data)
        if response.shouldLogout { throw Failure.rejected(status: status) }
        return TokenPair(accessToken: response.accessToken, refreshToken: response.refreshToken ?? refreshToken)
    }

    /// `GET /auth/poll`: 404 until the user finishes signing in.
    public func poll(_ login: BrowserLoginRequest) async throws -> PollResult {
        var components = URLComponents()
        components.path = "/auth/poll"
        components.queryItems = [
            URLQueryItem(name: "uuid", value: login.uuid),
            URLQueryItem(name: "verifier", value: login.verifier),
        ]
        let (status, data) = try await send(
            .get,
            components.string ?? "/auth/poll",
            operationID: "pollLogin"
        )
        if status == 404 { return .pending }
        guard status == 200 else { throw Failure.unexpectedStatus(status) }
        return .complete(try Self.decode(TokenResponse.self, data).pair)
    }

    /// The signed-in account's email, from the Connect endpoint the CLI uses.
    public func accountEmail(accessToken: String) async throws -> String? {
        let (status, data) = try await send(
            .post,
            "/aiserver.v1.DashboardService/GetMe",
            operationID: "getMe",
            bearer: accessToken,
            json: Data("{}".utf8),
            extraHeaders: [Self.connectProtocolVersion: "1"]
        )
        guard status == 200 else { throw Self.classify(status) }
        return try Self.decode(AccountResponse.self, data).email
    }

    private func send(
        _ method: HTTPRequest.Method,
        _ pathAndQuery: String,
        operationID: String,
        bearer: String? = nil,
        json: Data? = nil,
        extraHeaders: HTTPFields = [:]
    ) async throws -> (Int, Data) {
        var request = HTTPRequest(method: method, scheme: nil, authority: nil, path: pathAndQuery)
        request.headerFields = extraHeaders
        request.headerFields[.accept] = "application/json"
        if let bearer { request.headerFields[.authorization] = "Bearer \(bearer)" }
        if json != nil { request.headerFields[.contentType] = "application/json" }
        let (response, body) = try await transport.send(
            request,
            body: json.map { HTTPBody($0) },
            baseURL: baseURL,
            operationID: operationID
        )
        guard let body else { return (response.status.code, Data()) }
        return (response.status.code, try await Data(collecting: body, upTo: Self.maxBodyBytes))
    }

    private static func classify(_ status: Int) -> Failure {
        (400..<500).contains(status) && status != 429 ? .rejected(status: status) : .unexpectedStatus(status)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws(Failure) -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw .malformedResponse
        }
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    var pair: TokenPair { TokenPair(accessToken: accessToken, refreshToken: refreshToken) }
}

private struct RefreshRequest: Encodable {
    let grantType = "refresh_token"
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case grantType = "grant_type"
        case refreshToken = "refresh_token"
    }
}

private struct RefreshResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let shouldLogout: Bool

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case shouldLogout
    }

    /// The CLI treats any truthy `shouldLogout` as a forced logout; its
    /// type is not documented, so accept booleans, numbers, and strings.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        if let flag = try? container.decodeIfPresent(Bool.self, forKey: .shouldLogout) {
            shouldLogout = flag
        } else if let number = try? container.decodeIfPresent(Double.self, forKey: .shouldLogout) {
            shouldLogout = number != 0
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .shouldLogout) {
            shouldLogout = !text.isEmpty
        } else {
            shouldLogout = false
        }
    }
}

private struct AccountResponse: Decodable {
    let email: String?
}
