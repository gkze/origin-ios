public import Foundation

/// Every failure an Origin API call can surface to features.
public enum OriginError: LocalizedError, Equatable, Sendable {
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

    public var errorDescription: String? {
        switch self {
        case .unauthenticated: "Your Cursor Origin session has ended. Sign in again."
        case .forbidden(let message): message ?? "You don't have access to this."
        case .notFound(let message): message ?? "This no longer exists, or you can't see it."
        case .rateLimited(let message): message ?? "Cursor Origin is rate limiting requests. Try again shortly."
        case .invalidRequest(let message): message ?? "Cursor Origin rejected the request."
        case .server(let status, let message): message ?? "Cursor Origin returned an error (HTTP \(status))."
        case .malformedResponse(let detail): "Cursor Origin sent an unexpected response: \(detail)"
        case .transport(let detail): detail
        }
    }
}
