public import Foundation
public import HTTPTypes
public import OpenAPIRuntime

/// Sends the session's access token and, when Origin answers 401, renews it and retries the request
/// once.
///
/// Requests with single-use bodies are not retried, because their body cannot be sent twice.
public struct BearerAuthMiddleware: ClientMiddleware {
    private let session: AuthSession

    public init(session: AuthSession) {
        self.session = session
    }

    @concurrent public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID _: String,
        next: @concurrent @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let token = try await session.accessToken()
        var authorized = request
        authorized.headerFields[.authorization] = "Bearer \(token)"
        let (response, responseBody) = try await next(authorized, body, baseURL)

        guard response.status == .unauthorized, body?.iterationBehavior != .single else {
            return (response, responseBody)
        }
        let renewed = try await session.renewAccessToken(rejected: token)
        authorized.headerFields[.authorization] = "Bearer \(renewed)"
        return try await next(authorized, body, baseURL)
    }
}
