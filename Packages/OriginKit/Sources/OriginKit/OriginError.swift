public import Foundation

/// Every failure an Origin API call can surface to features.
public enum OriginError: Error, Equatable, Sendable {
    /// No usable credentials, or Origin rejected them after a refresh attempt.
    case unauthenticated
    case forbidden(message: String?)
    case notFound(message: String?)
    case rateLimited(message: String?)
    /// Origin rejected the request as invalid (HTTP 400), for example a file
    /// larger than the 1 MiB contents limit.
    case invalidRequest(message: String?)
    case server(status: Int, message: String?)
    /// A response decoded but lacked data the client requires.
    case malformedResponse(String)
    /// The request did not complete: connectivity, TLS, cancellation, or a
    /// response that failed to decode.
    case transport(String)
}

extension OriginError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unauthenticated: "Your Origin session has ended. Sign in again."
        case let .forbidden(message): message ?? "You don't have access to this."
        case let .notFound(message): message ?? "This no longer exists, or you can't see it."
        case let .rateLimited(message): message ?? "Origin is rate limiting requests. Try again shortly."
        case let .invalidRequest(message): message ?? "Origin rejected the request."
        case let .server(status, message): message ?? "Origin returned an error (HTTP \(status))."
        case let .malformedResponse(detail): "Origin sent an unexpected response: \(detail)"
        case let .transport(detail): detail
        }
    }
}
