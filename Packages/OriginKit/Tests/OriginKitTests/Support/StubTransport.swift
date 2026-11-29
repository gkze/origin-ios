import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

/// A request as the transport received it.
struct RecordedRequest: Sendable {
    let method: HTTPRequest.Method
    let path: String
    let headers: HTTPFields
    let body: Data?

    var authorization: String? { headers[.authorization] }

    var queryItems: [String: String] {
        let items = URLComponents(string: path)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    var pathWithoutQuery: String { URLComponents(string: path)?.path ?? path }

    func jsonBody() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: body ?? Data())
        return try #require(object as? [String: Any])
    }
}

struct StubResponse: Sendable {
    let status: Int
    let body: Data?

    static func json(_ data: Data, status: Int = 200) -> Self { Self(status: status, body: data) }
    static func json(_ text: String, status: Int = 200) -> Self { Self(status: status, body: Data(text.utf8)) }
    static func status(_ status: Int) -> Self { Self(status: status, body: nil) }
}

/// An in-process `ClientTransport`: no sockets, every request answered by
/// `respond` and recorded for assertions.
final class StubTransport: ClientTransport {
    private let respond: @Sendable (RecordedRequest) throws -> StubResponse
    private let log = Mutex<[RecordedRequest]>([])

    init(_ respond: @escaping @Sendable (RecordedRequest) throws -> StubResponse) {
        self.respond = respond
    }

    var requests: [RecordedRequest] { log.withLock { $0 } }

    func requests(to path: String) -> [RecordedRequest] {
        requests.filter { $0.pathWithoutQuery == path }
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL _: URL,
        operationID _: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var data: Data?
        if let body { data = try await Data(collecting: body, upTo: 10 * 1024 * 1024) }
        let recorded = RecordedRequest(
            method: request.method,
            path: request.path ?? "",
            headers: request.headerFields,
            body: data
        )
        log.withLock { $0.append(recorded) }
        let stub = try respond(recorded)
        var response = HTTPResponse(status: .init(code: stub.status))
        if stub.body != nil { response.headerFields[.contentType] = "application/json" }
        return (response, stub.body.map { HTTPBody($0) })
    }
}
