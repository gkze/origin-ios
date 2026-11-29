public import Foundation

/// Turns an xtool-built `.app` into a TestFlight build.
///
/// Remote signing assets are resolved before anything local changes, and
/// the app is copied into the output directory first, so a failure leaves
/// xtool's build output untouched.
public struct TestFlightRelease: Sendable {
    public struct Options: Sendable {
        public var app: URL
        public var buildNumber: String
        public var toolchain: ToolchainInfo
        public var ipa: URL
        public var upload: Bool

        public init(app: URL, buildNumber: String, toolchain: ToolchainInfo, ipa: URL, upload: Bool) {
            self.app = app
            self.buildNumber = buildNumber
            self.toolchain = toolchain
            self.ipa = ipa
            self.upload = upload
        }
    }

    public struct Outcome: Sendable, Equatable {
        public let ipa: URL
        public let shortVersion: String
        public let version: String
        public let buildUploadID: String?
    }

    private let configuration: ReleaseConfiguration
    private let distributionKey: DistributionKey
    private let provisioner: AppStoreProvisioner
    private let signer: any AppSigner
    private let uploader: BuildUploader
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void

    public init(
        configuration: ReleaseConfiguration,
        distributionKey: DistributionKey,
        provisioner: AppStoreProvisioner,
        signer: any AppSigner,
        uploader: BuildUploader,
        now: @escaping @Sendable () -> Date = { Date() },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.configuration = configuration
        self.distributionKey = distributionKey
        self.provisioner = provisioner
        self.signer = signer
        self.uploader = uploader
        self.now = now
        self.log = log
    }

    public func run(_ options: Options) async throws -> Outcome {
        let source = try AppBundle(url: options.app)
        let bundleID = configuration.bundleID

        log("Resolving signing assets for \(bundleID)…")
        let bundleResource = try await provisioner.bundleIDResource(bundleID)
        let appID = options.upload ? try await provisioner.appID(bundleID: bundleID) : nil
        let certificate = try await provisioner.distributionCertificate(for: distributionKey, now: now())
        let profile = try await provisioner.appStoreProfile(
            bundleIDResource: bundleResource, certificateID: certificate.id)

        let staged = options.ipa.deletingLastPathComponent().appending(path: source.url.lastPathComponent)
        try FileManager.default.createDirectory(
            at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: staged.path) { try FileManager.default.removeItem(at: staged) }
        try FileManager.default.copyItem(at: source.url, to: staged)
        let app = try AppBundle(url: staged)

        let versions = try app.stamp(
            InfoPlistStamp(bundleID: bundleID, buildNumber: options.buildNumber, toolchain: options.toolchain)
        )
        try app.embed(provisioningProfile: profile)
        let entitlements = try AppStoreEntitlements(teamID: configuration.teamID, bundleID: bundleID).xml()
        log("Signing \(versions.shortVersion) (\(versions.version)) with certificate \(certificate.id)…")
        try await signer.sign(app: app.url, certificate: certificate, key: distributionKey, entitlements: entitlements)
        try IPAPackager.package(app: app.url, into: options.ipa)
        log("Wrote \(options.ipa.path).")

        guard let appID else {
            return Outcome(
                ipa: options.ipa, shortVersion: versions.shortVersion, version: versions.version, buildUploadID: nil)
        }
        let uploadID = try await uploader.upload(
            ipa: options.ipa,
            appID: appID,
            shortVersion: versions.shortVersion,
            version: versions.version
        )
        try await uploader.waitForProcessing(buildUploadID: uploadID)
        return Outcome(
            ipa: options.ipa, shortVersion: versions.shortVersion, version: versions.version, buildUploadID: uploadID)
    }
}
