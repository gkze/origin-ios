import Crypto
public import Foundation
import _CryptoExtras

/// An App Store Connect API key: the `.p8` file's EC P-256 private key with
/// its key ID and issuer ID.
public struct AppStoreConnectKey: Sendable {
    public let keyID: String
    public let issuerID: String
    let privateKey: P256.Signing.PrivateKey

    public init(keyID: String, issuerID: String, privateKeyPEM: String) throws(ReleaseConfigurationError) {
        self.keyID = keyID
        self.issuerID = issuerID
        do {
            privateKey = try P256.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
        } catch {
            throw .invalid(name: "ASC_PRIVATE_KEY", reason: "not a PEM-encoded EC P-256 private key (.p8)")
        }
    }
}

/// The private key of the Apple Distribution certificate that signs builds.
///
/// Apple only ever returns the certificate; the key is created once by `origin-release
/// create-certificate` and kept in a secret store.
public struct DistributionKey: Sendable {
    let privateKey: _RSA.Signing.PrivateKey

    public init(pem: String) throws(ReleaseConfigurationError) {
        do {
            privateKey = try _RSA.Signing.PrivateKey(pemRepresentation: pem)
        } catch {
            throw .invalid(name: "ORIGIN_DISTRIBUTION_KEY", reason: "not a PEM-encoded RSA private key")
        }
    }

    init(privateKey: _RSA.Signing.PrivateKey) {
        self.privateKey = privateKey
    }

    /// A new 2048-bit key, the size Apple requires for distribution CSRs.
    public static func generate() throws -> Self {
        Self(privateKey: try _RSA.Signing.PrivateKey(keySize: .bits2048))
    }

    public var pemRepresentation: String { privateKey.pemRepresentation }
}

public enum ReleaseConfigurationError: Error, Equatable, CustomStringConvertible {
    /// Names of required variables that are unset. Values are never echoed.
    case missing([String])
    case invalid(name: String, reason: String)

    public var description: String {
        switch self {
        case .missing(let names):
            "Missing required environment variables: \(names.joined(separator: ", ")). See README › TestFlight."
        case .invalid(let name, let reason):
            "\(name) is invalid: \(reason)."
        }
    }
}

/// Everything identifying the release target, read from the environment so
/// no secret or account-specific value is committed.
///
/// | Variable | Meaning |
/// | --- | --- |
/// | `ASC_KEY_ID` | App Store Connect API key ID |
/// | `ASC_ISSUER_ID` | App Store Connect issuer ID |
/// | `ASC_PRIVATE_KEY` or `ASC_PRIVATE_KEY_PATH` | The `.p8` key, inline or as a path |
/// | `APPLE_TEAM_ID` | The 10-character Apple Developer team ID |
/// | `ORIGIN_BUNDLE_ID` | Bundle ID registered for the app |
/// | `ORIGIN_DISTRIBUTION_KEY` or `ORIGIN_DISTRIBUTION_KEY_PATH` | Distribution certificate's RSA key |
public struct ReleaseConfiguration: Sendable {
    public let apiKey: AppStoreConnectKey
    public let teamID: String
    public let bundleID: String

    public init(apiKey: AppStoreConnectKey, teamID: String, bundleID: String) {
        self.apiKey = apiKey
        self.teamID = teamID
        self.bundleID = bundleID
    }

    public static func load(
        from environment: [String: String],
        readFile: (String) throws -> String = { try String(contentsOfFile: $0, encoding: .utf8) }
    ) throws(ReleaseConfigurationError) -> Self {
        var reader = EnvironmentReader(environment: environment)
        let keyID = reader.required("ASC_KEY_ID")
        let issuerID = reader.required("ASC_ISSUER_ID")
        let privateKey = try reader.inlineOrFile("ASC_PRIVATE_KEY", readFile: readFile)
        let team = reader.required("APPLE_TEAM_ID")
        let bundle = reader.required("ORIGIN_BUNDLE_ID")
        try reader.finish()

        guard team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else {
            throw .invalid(name: "APPLE_TEAM_ID", reason: "expected 10 uppercase letters or digits")
        }
        guard bundle.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/) != nil else {
            throw .invalid(
                name: "ORIGIN_BUNDLE_ID", reason: "expected a reverse-DNS identifier such as com.example.app")
        }
        return Self(
            apiKey: try AppStoreConnectKey(keyID: keyID, issuerID: issuerID, privateKeyPEM: privateKey),
            teamID: team,
            bundleID: bundle
        )
    }

    public static func distributionKey(
        from environment: [String: String],
        readFile: (String) throws -> String = { try String(contentsOfFile: $0, encoding: .utf8) }
    ) throws(ReleaseConfigurationError) -> DistributionKey {
        var reader = EnvironmentReader(environment: environment)
        let pem = try reader.inlineOrFile("ORIGIN_DISTRIBUTION_KEY", readFile: readFile)
        try reader.finish()
        return try DistributionKey(pem: pem)
    }
}

private struct EnvironmentReader {
    let environment: [String: String]
    var missing: [String] = []

    mutating func required(_ name: String) -> String {
        guard let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            missing.append(name)
            return ""
        }
        return value
    }

    /// `NAME` holds the value itself; `NAME_PATH` names a file holding it.
    mutating func inlineOrFile(
        _ name: String,
        readFile: (String) throws -> String
    ) throws(ReleaseConfigurationError) -> String {
        if let inline = environment[name], !inline.isEmpty { return inline }
        guard let path = environment["\(name)_PATH"], !path.isEmpty else {
            missing.append("\(name) or \(name)_PATH")
            return ""
        }
        do {
            return try readFile(path)
        } catch {
            throw .invalid(name: "\(name)_PATH", reason: "could not read the file")
        }
    }

    func finish() throws(ReleaseConfigurationError) {
        if !missing.isEmpty { throw .missing(missing) }
    }
}
