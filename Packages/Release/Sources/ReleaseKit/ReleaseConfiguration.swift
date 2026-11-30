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
            throw .invalid(name: "ASC_KEY_PATH", reason: "not a PEM-encoded EC P-256 private key (.p8)")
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

/// The non-secret identity of the release, committed as `release.json`.
///
/// Every App Store Connect identifier the release depends on is pinned here, and `origin-release`
/// confirms each one against App Store Connect before it signs anything.
public struct ReleaseTarget: Sendable, Equatable, Codable {
    /// The 10-character Apple Developer team ID.
    public let teamID: String
    /// The registered bundle ID; must equal `bundleID` in `xtool.yml`.
    public let bundleID: String
    /// The App Store Connect resource ID of that bundle ID.
    public let bundleIDResourceID: String
    /// The App Store Connect app's Apple ID, which uploads attach to.
    public let appID: String
    public let apiKeyID: String
    public let apiIssuerID: String

    public init(
        teamID: String,
        bundleID: String,
        bundleIDResourceID: String,
        appID: String,
        apiKeyID: String,
        apiIssuerID: String
    ) {
        self.teamID = teamID
        self.bundleID = bundleID
        self.bundleIDResourceID = bundleIDResourceID
        self.appID = appID
        self.apiKeyID = apiKeyID
        self.apiIssuerID = apiIssuerID
    }

    /// Decodes and validates `release.json`.
    public static func decode(_ data: Data) throws(ReleaseConfigurationError) -> Self {
        let target: Self
        do {
            target = try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw .invalid(name: "release.json", reason: "not a valid release target (\(error))")
        }
        guard target.teamID.wholeMatch(of: /[A-Z0-9]{10}/) != nil else {
            throw .invalid(name: "teamID", reason: "expected 10 uppercase letters or digits")
        }
        guard target.bundleID.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/) != nil else {
            throw .invalid(name: "bundleID", reason: "expected a reverse-DNS identifier such as com.example.app")
        }
        if target.appID.hasPrefix("TODO") {
            throw .invalid(
                name: "appID",
                reason: "release.json still has the placeholder '\(target.appID)'; set it to the new app's "
                    + "numeric Apple ID from App Store Connect › App Information")
        }
        guard target.appID.wholeMatch(of: /[0-9]+/) != nil else {
            throw .invalid(
                name: "appID", reason: "expected the numeric Apple ID from App Store Connect › App Information")
        }
        for (name, value) in [
            ("bundleIDResourceID", target.bundleIDResourceID), ("apiKeyID", target.apiKeyID),
            ("apiIssuerID", target.apiIssuerID),
        ] where value.isEmpty {
            throw .invalid(name: name, reason: "must not be empty")
        }
        return target
    }
}

/// The release target plus the App Store Connect API key's private half.
///
/// The private keys are the only secrets, and they come only from the environment:
///
/// | Variable | Meaning |
/// | --- | --- |
/// | `ASC_KEY_PATH` or `ASC_KEY` | The `.p8` key, as a file path or inline (for CI secret stores) |
/// | `ORIGIN_DISTRIBUTION_KEY_PATH` or `ORIGIN_DISTRIBUTION_KEY` | Distribution certificate's RSA key |
public struct ReleaseConfiguration: Sendable {
    public let target: ReleaseTarget
    public let apiKey: AppStoreConnectKey

    public init(target: ReleaseTarget, apiKey: AppStoreConnectKey) {
        self.target = target
        self.apiKey = apiKey
    }

    public var teamID: String { target.teamID }
    public var bundleID: String { target.bundleID }

    public static func load(
        target: ReleaseTarget,
        environment: [String: String],
        readFile: (String) throws -> String = { try String(contentsOfFile: $0, encoding: .utf8) }
    ) throws(ReleaseConfigurationError) -> Self {
        var reader = EnvironmentReader(environment: environment)
        let privateKey = try reader.fileOrInline(path: "ASC_KEY_PATH", inline: "ASC_KEY", readFile: readFile)
        try reader.finish()
        return Self(
            target: target,
            apiKey: try AppStoreConnectKey(
                keyID: target.apiKeyID,
                issuerID: target.apiIssuerID,
                privateKeyPEM: privateKey
            )
        )
    }

    public static func distributionKey(
        from environment: [String: String],
        readFile: (String) throws -> String = { try String(contentsOfFile: $0, encoding: .utf8) }
    ) throws(ReleaseConfigurationError) -> DistributionKey {
        var reader = EnvironmentReader(environment: environment)
        let pem = try reader.fileOrInline(
            path: "ORIGIN_DISTRIBUTION_KEY_PATH",
            inline: "ORIGIN_DISTRIBUTION_KEY",
            readFile: readFile
        )
        try reader.finish()
        return try DistributionKey(pem: pem)
    }
}

private struct EnvironmentReader {
    let environment: [String: String]
    var missing: [String] = []

    /// A secret from the file named by `path`, else the value of `inline`.
    mutating func fileOrInline(
        path: String,
        inline: String,
        readFile: (String) throws -> String
    ) throws(ReleaseConfigurationError) -> String {
        if let file = environment[path], !file.isEmpty {
            do {
                return try readFile(file)
            } catch {
                throw .invalid(name: path, reason: "could not read the file")
            }
        }
        if let value = environment[inline], !value.isEmpty { return value }
        missing.append("\(path) or \(inline)")
        return ""
    }

    func finish() throws(ReleaseConfigurationError) {
        if !missing.isEmpty { throw .missing(missing) }
    }
}
