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
        let recorded = RecordedRequest(
            method: request.method, path: request.path ?? "", headers: request.headerFields, body: data)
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

    func send(_ part: UploadPart, body: Data) async {
        received.withLock { $0.append((part, body)) }
    }
}

final class RecordingSigner: AppSigner {
    let signed = Mutex<[(URL, String, Data)]>([])

    func sign(app: URL, certificate: DistributionCertificate, key _: DistributionKey, entitlements: Data) async {
        signed.withLock { $0.append((app, certificate.id, entitlements)) }
    }
}

/// Discards progress output.
let quiet: @Sendable (String) -> Void = { _ in }

/// Skips polling delays.
let noDelay: @Sendable (Duration) async -> Void = { _ in }

enum Fixtures {
    static let ascKeyPEM = P256.Signing.PrivateKey().pemRepresentation

    static let target = ReleaseTarget(
        teamID: "ABCDE12345",
        bundleID: "com.gkze.origin",
        bundleIDResourceID: "BUNDLE1",
        appID: "1234567890",
        apiKeyID: "KEY1234567",
        apiIssuerID: "issuer-uuid"
    )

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

    /// A JSON:API document with `data` and the required `links`.
    static func document(_ data: Any) -> String {
        let object: [String: Any] = ["data": data, "links": ["self": "https://asc.test"]]
        guard let json = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
            let text = String(bytes: json, encoding: .utf8)
        else { preconditionFailure("fixture is not JSON-serializable") }
        return text
    }

    static func resource(_ type: String, _ id: String, _ attributes: [String: Any] = [:]) -> [String: Any] {
        ["type": type, "id": id, "attributes": attributes]
    }

    static func certificates(_ entries: [(id: String, content: String, expires: String)]) -> String {
        document(
            entries.map { entry in
                resource(
                    "certificates",
                    entry.id,
                    [
                        "certificateType": "DISTRIBUTION",
                        "certificateContent": entry.content,
                        "expirationDate": entry.expires,
                    ]
                )
            }
        )
    }

    static func bundleIDs(_ identifier: String, id: String = "BUNDLE1") -> String {
        document([resource("bundleIds", id, ["identifier": identifier, "platform": "IOS"])])
    }

    static func apps(_ bundleID: String, id: String = "1234567890") -> String {
        document([resource("apps", id, ["bundleId": bundleID])])
    }

    static func profiles(_ entries: [(name: String, state: String, content: String)]) -> String {
        document(
            entries.enumerated().map { index, entry in
                resource(
                    "profiles",
                    "P\(index)",
                    [
                        "name": entry.name,
                        "profileType": "IOS_APP_STORE",
                        "profileState": entry.state,
                        "profileContent": entry.content,
                    ]
                )
            }
        )
    }

    static func profile(name: String, content: String) -> String {
        document(
            resource(
                "profiles",
                "PNEW",
                ["name": name, "profileType": "IOS_APP_STORE", "profileState": "ACTIVE", "profileContent": content]
            )
        )
    }

    static func buildUpload(state: String, errors: [[String: String]] = []) -> String {
        document(resource("buildUploads", "UP1", ["state": ["state": state, "errors": errors]]))
    }
}
