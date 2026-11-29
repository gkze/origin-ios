import AppStoreConnectAPI
import Crypto
import Foundation
import HTTPTypes
import OpenAPIRuntime
import ReleaseKit
import SwiftASN1
import Synchronization
import Testing
import X509
import _CryptoExtras

struct RecordedRequest: Sendable {
    let method: HTTPRequest.Method
    let path: String
    let headers: HTTPFields
    let body: Data?

    var pathWithoutQuery: String { URLComponents(string: path)?.path ?? path }

    func json() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any])
    }
}

/// In-process App Store Connect: routes by method and path, records requests.
final class StubAppStoreConnect: ClientTransport {
    typealias Route = @Sendable (RecordedRequest) throws -> (Int, String)?
    private let routes: [Route]
    private let log = Mutex<[RecordedRequest]>([])

    init(_ routes: [Route]) {
        self.routes = routes
    }

    var requests: [RecordedRequest] { log.withLock { $0 } }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL _: URL,
        operationID _: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var data: Data?
        if let body { data = try await Data(collecting: body, upTo: 1024 * 1024) }
        let recorded = RecordedRequest(method: request.method, path: request.path ?? "", headers: request.headerFields, body: data)
        log.withLock { $0.append(recorded) }
        for route in routes {
            if let (status, json) = try route(recorded) {
                var response = HTTPResponse(status: .init(code: status))
                response.headerFields[.contentType] = "application/json"
                return (response, HTTPBody(json))
            }
        }
        Issue.record("Unrouted request \(request.method) \(request.path ?? "")")
        return (HTTPResponse(status: .notFound), HTTPBody(#"{"errors":[{"title":"unrouted"}]}"#))
    }

    func client(key: AppStoreConnectKey) throws -> any APIProtocol {
        Client(
            serverURL: try #require(URL(string: "https://asc.test")),
            transport: self,
            middlewares: [AppStoreConnectErrorMiddleware(), AppStoreConnectAuthMiddleware(key: key)]
        )
    }
}

func route(
    _ method: HTTPRequest.Method,
    _ path: String,
    status: Int = 200,
    _ json: @escaping @Sendable (RecordedRequest) throws -> String
) -> StubAppStoreConnect.Route {
    { request in
        request.method == method && request.pathWithoutQuery == path ? (status, try json(request)) : nil
    }
}

final class RecordingPartSender: PartSender {
    let received = Mutex<[(UploadPart, Data)]>([])

    func send(_ part: UploadPart, body: Data) async throws {
        received.withLock { $0.append((part, body)) }
    }
}

final class RecordingSigner: AppSigner {
    let signed = Mutex<[(URL, String, Data)]>([])

    func sign(app: URL, certificate: DistributionCertificate, key _: DistributionKey, entitlements: Data) async throws {
        signed.withLock { $0.append((app, certificate.id, entitlements)) }
    }
}

enum Fixtures {
    static let ascKeyPEM = P256.Signing.PrivateKey().pemRepresentation

    static func ascKey() throws -> AppStoreConnectKey {
        try AppStoreConnectKey(keyID: "KEY1234567", issuerID: "issuer-uuid", privateKeyPEM: ascKeyPEM)
    }

    /// A distribution key and a self-signed certificate for it, standing in
    /// for the certificate Apple issues.
    static func distributionIdentity() throws -> (DistributionKey, certificateBase64: String) {
        let rsa = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let key = try DistributionKey(pem: rsa.pemRepresentation)
        let name = try DistinguishedName { CommonName("Apple Distribution: Test") }
        let now = Date()
        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: Certificate.PublicKey(rsa.publicKey),
            notValidBefore: now.addingTimeInterval(-60),
            notValidAfter: now.addingTimeInterval(86_400),
            issuer: name,
            subject: name,
            signatureAlgorithm: .sha256WithRSAEncryption,
            extensions: Certificate.Extensions(),
            issuerPrivateKey: Certificate.PrivateKey(rsa)
        )
        return (key, Data(try certificate.serializeAsPEM().derBytes).base64EncodedString())
    }

    static let links = #""links":{"self":"https://asc.test"}"#

    static func certificates(_ entries: [(id: String, content: String, expires: String)]) -> String {
        let data = entries.map {
            #"{"type":"certificates","id":"\#($0.id)","attributes":{"certificateType":"DISTRIBUTION","certificateContent":"\#($0.content)","expirationDate":"\#($0.expires)"}}"#
        }
        return #"{"data":[\#(data.joined(separator: ","))],\#(links)}"#
    }

    static func bundleIDs(_ identifier: String, id: String = "BUNDLE1") -> String {
        #"{"data":[{"type":"bundleIds","id":"\#(id)","attributes":{"identifier":"\#(identifier)","platform":"IOS"}}],\#(links)}"#
    }

    static func apps(_ bundleID: String, id: String = "APP1") -> String {
        #"{"data":[{"type":"apps","id":"\#(id)","attributes":{"bundleId":"\#(bundleID)"}}],\#(links)}"#
    }

    static func profiles(_ entries: [(name: String, state: String, content: String)]) -> String {
        let data = entries.enumerated().map { index, entry in
            #"{"type":"profiles","id":"P\#(index)","attributes":{"name":"\#(entry.name)","profileType":"IOS_APP_STORE","profileState":"\#(entry.state)","profileContent":"\#(entry.content)"}}"#
        }
        return #"{"data":[\#(data.joined(separator: ","))],\#(links)}"#
    }

    static func profile(name: String, content: String) -> String {
        #"{"data":{"type":"profiles","id":"PNEW","attributes":{"name":"\#(name)","profileType":"IOS_APP_STORE","profileState":"ACTIVE","profileContent":"\#(content)"}},\#(links)}"#
    }
}
