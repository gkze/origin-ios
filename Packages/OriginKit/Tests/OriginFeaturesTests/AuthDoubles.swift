import Foundation
import HTTPTypes
import OpenAPIRuntime
import OriginKit
import Synchronization

final class MemoryStore: CredentialStore {
    private let stored = Mutex<Credentials?>(nil)

    func load() throws(AuthError) -> Credentials? { stored.withLock { $0 } }
    func save(_ credentials: Credentials) throws(AuthError) { stored.withLock { $0 = credentials } }
    func delete() throws(AuthError) { stored.withLock { $0 = nil } }
}

/// Answers auth-host requests by path with a status and optional JSON body.
final class ScriptedAuthTransport: ClientTransport {
    private let respond: @Sendable (String) -> (Int, String?)

    init(_ respond: @escaping @Sendable (String) -> (Int, String?)) {
        self.respond = respond
    }

    func send(
        _ request: HTTPRequest,
        body _: HTTPBody?,
        baseURL _: URL,
        operationID _: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (status, json) = respond(request.path ?? "")
        return (HTTPResponse(status: .init(code: status)), json.map { HTTPBody($0) })
    }
}
