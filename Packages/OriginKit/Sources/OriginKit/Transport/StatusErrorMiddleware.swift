public import Foundation
public import HTTPTypes
public import OpenAPIRuntime
import OriginAPI

/// Converts every non-2xx Origin response into an `OriginError`, carrying the
/// `google.rpc.Status` message Origin puts in error bodies.
public struct StatusErrorMiddleware: ClientMiddleware {
    /// Error bodies are short status objects; anything larger is not one.
    static let maxErrorBodyBytes = 1 << 16

    public init() {}

    @concurrent public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID _: String,
        next: @concurrent @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, responseBody) = try await next(request, body, baseURL)
        guard response.status.kind != .successful else { return (response, responseBody) }

        var message: String?
        if let responseBody, let data = try? await Data(collecting: responseBody, upTo: Self.maxErrorBodyBytes) {
            message = (try? JSONDecoder().decode(Components.Schemas.Status.self, from: data))?.message
        }
        throw OriginError(status: response.status.code, message: message)
    }
}

extension OriginError {
    init(status: Int, message: String?) {
        let detail = message.flatMap { $0.isEmpty ? nil : $0 }
        switch HTTPResponse.Status(code: status) {
        case .badRequest: self = .invalidRequest(message: detail)
        case .unauthorized: self = .unauthenticated
        case .forbidden: self = .forbidden(message: detail)
        case .notFound: self = .notFound(message: detail)
        case .tooManyRequests: self = .rateLimited(message: detail)
        default: self = .server(status: status, message: detail)
        }
    }

    /// Classifies anything thrown while performing an operation.
    ///
    /// OpenAPIRuntime wraps middleware, transport, and decoding errors in `ClientError`.
    init(_ error: any Error) {
        switch error {
        case let error as Self:
            self = error
        case let error as ClientError:
            self = Self(error.underlyingError)
        case let error as AuthError:
            self =
                switch error {
                case .signedOut, .sessionExpired: .unauthenticated
                case .invalidAPIKey: .unauthenticated
                case .refreshUnavailable(let status): .server(status: status, message: "Couldn't refresh your session.")
                case .credentialStorage: .transport(error.localizedDescription)
                }
        case is DecodingError:
            self = .malformedResponse(String(describing: error))
        case is CancellationError:
            self = .transport("The request was cancelled.")
        default:
            self = .transport(error.localizedDescription)
        }
    }
}
