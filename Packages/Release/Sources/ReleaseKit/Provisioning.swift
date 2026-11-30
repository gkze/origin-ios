public import AppStoreConnectAPI
public import Foundation
import SwiftASN1
import X509
import _CryptoExtras

public struct DistributionCertificate: Sendable, Equatable {
    public let id: String
    public let der: Data

    public var pem: String {
        PEMDocument(type: "CERTIFICATE", derBytes: Array(der)).pemString
    }
}

/// Resolves the App Store signing assets for one bundle ID through the App Store Connect API.
///
/// Lookups are read-only except for creating a missing App Store profile, which is idempotent:
/// profiles are named after the certificate they embed, so re-runs reuse it.
public struct AppStoreProvisioner: Sendable {
    private let api: any APIProtocol

    public init(api: any APIProtocol) {
        self.api = api
    }

    /// The App Store Connect resource ID of a registered iOS bundle ID.
    public func bundleIDResource(_ identifier: String) async throws -> String {
        let response = try await api.bundleIdsGetCollection(
            query: .init(filter_lbrack_identifier_rbrack_: [identifier], limit: 200)
        ).ok.body.json
        guard let match = response.data.first(where: { $0.attributes?.identifier == identifier }) else {
            throw ReleaseError.bundleIDNotRegistered(identifier)
        }
        return match.id
    }

    /// The App Store Connect app record that builds for `bundleID` upload to.
    public func appID(bundleID: String) async throws -> String {
        let response = try await api.appsGetCollection(
            query: .init(filter_lbrack_bundleId_rbrack_: [bundleID], limit: 200)
        ).ok.body.json
        guard let app = response.data.first(where: { $0.attributes?.bundleId == bundleID }) else {
            throw ReleaseError.appRecordMissing(bundleID: bundleID)
        }
        return app.id
    }

    /// Confirms that the bundle ID and app pinned in `release.json` are the ones App Store Connect
    /// has for the bundle ID, so a release can never attach to another app.
    public func confirm(_ target: ReleaseTarget) async throws {
        let resource = try await bundleIDResource(target.bundleID)
        guard resource == target.bundleIDResourceID else {
            throw ReleaseError.targetMismatch(
                field: "bundleIDResourceID",
                configured: target.bundleIDResourceID,
                actual: resource
            )
        }
        let app = try await appID(bundleID: target.bundleID)
        guard app == target.appID else {
            throw ReleaseError.targetMismatch(field: "appID", configured: target.appID, actual: app)
        }
    }

    /// The unexpired Apple Distribution certificate whose public key is `key`'s.
    public func distributionCertificate(for key: DistributionKey, now: Date) async throws -> DistributionCertificate {
        let response = try await api.certificatesGetCollection(
            query: .init(filter_lbrack_certificateType_rbrack_: [.distribution, .iosDistribution], limit: 200)
        ).ok.body.json
        let publicKey = Certificate.PublicKey(key.privateKey.publicKey)
        for resource in response.data {
            guard let attributes = resource.attributes,
                (attributes.expirationDate ?? .distantFuture) > now,
                let content = attributes.certificateContent,
                let der = Data(base64Encoded: content),
                let certificate = try? Certificate(derEncoded: Array(der)),
                certificate.publicKey == publicKey
            else { continue }
            return DistributionCertificate(id: resource.id, der: der)
        }
        throw ReleaseError.noMatchingDistributionCertificate
    }

    public static func profileName(certificateID: String) -> String {
        "origin-ios App Store \(certificateID)"
    }

    /// An active App Store profile for the bundle ID embedding the certificate, created if none
    /// exists yet.
    ///
    /// Returns the profile bytes.
    public func appStoreProfile(bundleIDResource: String, certificateID: String) async throws -> Data {
        let name = Self.profileName(certificateID: certificateID)
        let existing = try await api.bundleIdsProfilesGetToManyRelated(
            path: .init(id: bundleIDResource),
            query: .init(limit: 200)
        ).ok.body.json
        if let profile = existing.data.first(where: { candidate in
            candidate.attributes?.name == name && candidate.attributes?.profileType == .iosAppStore
                && candidate.attributes?.profileState == .active
        }) {
            return try Self.content(of: profile.attributes?.profileContent, name: name)
        }

        let created = try await api.profilesCreateInstance(
            body: .json(
                .init(
                    data: .init(
                        _type: .profiles,
                        attributes: .init(name: name, profileType: .iosAppStore),
                        relationships: .init(
                            bundleId: .init(data: .init(_type: .bundleIds, id: bundleIDResource)),
                            certificates: .init(data: [.init(_type: .certificates, id: certificateID)])
                        )
                    )
                )
            )
        ).created.body.json
        return try Self.content(of: created.data.attributes?.profileContent, name: name)
    }

    public enum CertificateResolution: Sendable, Equatable {
        case reused(id: String)
        case created(id: String)
    }

    /// The Apple Distribution certificate for `key`.
    ///
    /// Registers one only when no unexpired certificate matches the key. Apple limits distribution
    /// certificates per team, so re-runs must not create duplicates.
    public func ensureDistributionCertificate(
        key: DistributionKey,
        now: Date,
        commonName: String
    ) async throws -> CertificateResolution {
        do {
            return .reused(id: try await distributionCertificate(for: key, now: now).id)
        } catch ReleaseError.noMatchingDistributionCertificate {
            return .created(id: try await createDistributionCertificate(key: key, commonName: commonName))
        }
    }

    /// Registers a new Apple Distribution certificate for `key` and returns
    /// its resource ID.
    public func createDistributionCertificate(key: DistributionKey, commonName: String) async throws -> String {
        let csr = try CertificateSigningRequest(
            version: .v1,
            subject: try DistinguishedName { CommonName(commonName) },
            privateKey: Certificate.PrivateKey(key.privateKey),
            attributes: CertificateSigningRequest.Attributes(),
            signatureAlgorithm: .sha256WithRSAEncryption
        )
        let response = try await api.certificatesCreateInstance(
            body: .json(
                .init(
                    data: .init(
                        _type: .certificates,
                        attributes: .init(
                            csrContent: try csr.serializeAsPEM().pemString, certificateType: .distribution)
                    )
                )
            )
        ).created.body.json
        return response.data.id
    }

    private static func content(of base64: String?, name: String) throws -> Data {
        guard let base64, let data = Data(base64Encoded: base64), !data.isEmpty else {
            throw ReleaseError.profileHasNoContent(name: name)
        }
        return data
    }
}
