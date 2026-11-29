import Foundation
import OriginKit
import Synchronization

final class InMemoryCredentialStore: CredentialStore {
    private let stored: Mutex<Credentials?>
    private let failSaves: Bool

    init(_ initial: Credentials? = nil, failSaves: Bool = false) {
        stored = Mutex(initial)
        self.failSaves = failSaves
    }

    var current: Credentials? { stored.withLock { $0 } }

    func load() throws(AuthError) -> Credentials? { current }

    func save(_ credentials: Credentials) throws(AuthError) {
        if failSaves { throw .credentialStorage("save failed") }
        stored.withLock { $0 = credentials }
    }

    func delete() throws(AuthError) {
        stored.withLock { $0 = nil }
    }
}

/// An unsigned JWT whose payload carries `exp`, enough for expiry scheduling.
func makeJWT(expiresAt: Date, subject: String = "user") -> String {
    func segment(_ json: String) -> String {
        Data(json.utf8).base64EncodedString()
            .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
    let payload = #"{"sub":"\#(subject)","exp":\#(Int(expiresAt.timeIntervalSince1970))}"#
    return "\(segment(#"{"alg":"none"}"#)).\(segment(payload)).signature"
}

func tokensJSON(access: String, refresh: String) -> String {
    #"{"accessToken":"\#(access)","refreshToken":"\#(refresh)"}"#
}
