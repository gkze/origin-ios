import AppStoreConnectAPI
import ArgumentParser
import Foundation
import OpenAPIRuntime
import OpenAPIURLSession
import ReleaseKit

@main
struct OriginRelease: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "origin-release",
        abstract: "Sign an xtool-built Origin app for the App Store and upload it to TestFlight.",
        discussion: """
            Reads the team, bundle ID, App Store Connect app, and API key ID from release.json. Reads the \
            private keys from the environment: ASC_KEY_PATH (or ASC_KEY) and ORIGIN_DISTRIBUTION_KEY_PATH \
            (or ORIGIN_DISTRIBUTION_KEY).
            """,
        subcommands: [TestFlight.self, Doctor.self, CreateCertificate.self]
    )
}

enum Wiring {
    static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static func appStoreConnect(_ key: AppStoreConnectKey) throws -> any APIProtocol {
        try AppStoreConnectClient.make(key: key, transport: URLSessionTransport())
    }

    static func log(_ message: String) {
        print(message)
    }
}

/// `--config`, shared by every subcommand.
struct ConfigOptions: ParsableArguments {
    @Option(name: .customLong("config"), help: "The release target file.")
    var path = "release.json"

    func target() throws -> ReleaseTarget {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url) else {
            throw ValidationError("Couldn't read \(path); run from the repository root or pass --config.")
        }
        return try ReleaseTarget.decode(data)
    }

    func load(_ variables: [String: String]) throws -> ReleaseConfiguration {
        try ReleaseConfiguration.load(target: target(), environment: variables)
    }
}

struct TestFlight: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "testflight",
        abstract: "Stamp, sign, and package the app as an IPA, then upload it to TestFlight."
    )

    @Option(help: "The .app that `xtool dev build --configuration release` produced.")
    var app = "xtool/OriginApp.app"

    @Option(help: "CFBundleVersion for this upload; must increase for each upload of a version.")
    var buildNumber: String

    @Option(help: "Where to write the IPA.")
    var output = "dist/OriginApp.ipa"

    @Option(help: "iPhoneOS.sdk to read DT* build metadata from. Defaults to xtool's Darwin SDK.")
    var sdk: String?

    @Option(help: "Xcode version the SDK came from, e.g. 27.1. Detected from xtool's SDK when possible.")
    var xcodeVersion: String?

    @Option(help: "Xcode build number, e.g. 18B5065a. Detected from xtool's SDK when possible.")
    var xcodeBuild: String?

    @Flag(help: "Build and sign the IPA without uploading it.")
    var skipUpload = false

    @OptionGroup var config: ConfigOptions

    func run() async throws {
        let variables = Wiring.environment
        let settings = try config.load(variables)
        let distributionKey = try ReleaseConfiguration.distributionKey(from: variables)
        let toolchain = try resolveToolchain(variables: variables)
        let api = try Wiring.appStoreConnect(settings.apiKey)

        let release = TestFlightRelease(
            configuration: settings,
            distributionKey: distributionKey,
            provisioner: AppStoreProvisioner(api: api),
            signer: try RcodesignSigner.locate(environment: variables),
            uploader: BuildUploader(api: api, sender: URLSessionPartSender(), log: Wiring.log),
            log: Wiring.log
        )
        let outcome = try await release.run(
            .init(
                app: URL(fileURLWithPath: app),
                buildNumber: buildNumber,
                toolchain: toolchain,
                ipa: URL(fileURLWithPath: output),
                upload: !skipUpload
            )
        )
        if let uploadID = outcome.buildUploadID {
            print(
                "Uploaded \(outcome.shortVersion) (\(outcome.version)) as build upload \(uploadID). "
                    + "It appears in TestFlight once Apple finishes processing."
            )
        } else {
            print("Signed \(outcome.shortVersion) (\(outcome.version)) at \(outcome.ipa.path); upload skipped.")
        }
    }

    private func resolveToolchain(variables: [String: String]) throws -> ToolchainInfo {
        let located: DarwinSDKLocation? =
            sdk == nil
            ? try DarwinSDKLocation.locate(
                bundle: DarwinSDKLocation.defaultBundle(
                    environment: variables,
                    home: FileManager.default.homeDirectoryForCurrentUser
                )
            ) : nil
        let sdkURL = sdk.map { URL(fileURLWithPath: $0) } ?? located?.iPhoneOSSDK
        guard let sdkURL else { throw ValidationError("Pass --sdk.") }
        guard let version = xcodeVersion ?? located?.xcode?.version,
            let build = xcodeBuild ?? located?.xcode?.build
        else {
            throw ValidationError("Couldn't detect the Xcode version; pass --xcode-version and --xcode-build.")
        }
        return try ToolchainInfo.load(sdk: sdkURL, xcodeVersion: version, xcodeBuild: build)
    }
}

struct Doctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check configuration and App Store Connect setup without changing anything."
    )

    @OptionGroup var config: ConfigOptions

    func run() async throws {
        let variables = Wiring.environment
        let settings = try config.load(variables)
        let target = settings.target
        print("✓ \(config.path): team \(target.teamID), bundle \(target.bundleID), app \(target.appID)")
        let provisioner = AppStoreProvisioner(api: try Wiring.appStoreConnect(settings.apiKey))
        try await provisioner.confirm(target)
        print("✓ App Store Connect has bundle ID \(target.bundleIDResourceID) and app \(target.appID)")
        let key = try ReleaseConfiguration.distributionKey(from: variables)
        let certificate = try await provisioner.distributionCertificate(for: key, now: Date())
        print("✓ Distribution certificate \(certificate.id) matches ORIGIN_DISTRIBUTION_KEY")
        _ = try RcodesignSigner.locate(environment: variables)
        print("✓ rcodesign is on PATH")
    }
}

struct CreateCertificate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "create-certificate",
        abstract: "Ensure an Apple Distribution certificate exists for the distribution key.",
        discussion: """
            With ORIGIN_DISTRIBUTION_KEY_PATH (or ORIGIN_DISTRIBUTION_KEY) set, reuses the unexpired \
            certificate whose public key matches it, and registers one for that key only if none matches. \
            Without it, generates a new key, writes it to --key-output, and registers a certificate; keep \
            that file in your secret store. Apple allows a small number of distribution certificates per team.
            """
    )

    @Option(help: "Where to write a newly generated RSA key (mode 0600; must not exist). Only without a key.")
    var keyOutput: String?

    @OptionGroup var config: ConfigOptions

    func run() async throws {
        let variables = Wiring.environment
        let settings = try config.load(variables)
        let provisioner = AppStoreProvisioner(api: try Wiring.appStoreConnect(settings.apiKey))
        let hasKey = [variables["ORIGIN_DISTRIBUTION_KEY_PATH"], variables["ORIGIN_DISTRIBUTION_KEY"]]
            .contains { !($0 ?? "").isEmpty }

        if hasKey {
            guard keyOutput == nil else {
                throw ValidationError("A distribution key is already configured; don't pass --key-output.")
            }
            let key = try ReleaseConfiguration.distributionKey(from: variables)
            switch try await provisioner.ensureDistributionCertificate(key: key, now: Date(), commonName: Self.name) {
            case .reused(let id):
                print("Apple Distribution certificate \(id) already matches the distribution key; nothing created.")
            case .created(let id):
                print("Created Apple Distribution certificate \(id) for the configured distribution key.")
            }
            return
        }

        guard let keyOutput else {
            throw ValidationError(
                "Set ORIGIN_DISTRIBUTION_KEY_PATH to reuse a key, or pass --key-output for a new one.")
        }
        let keyURL = URL(fileURLWithPath: keyOutput)
        guard !FileManager.default.fileExists(atPath: keyURL.path) else {
            throw ValidationError("\(keyOutput) already exists; refusing to overwrite a key.")
        }
        let key = try DistributionKey.generate()
        guard
            FileManager.default.createFile(
                atPath: keyURL.path,
                contents: Data(key.pemRepresentation.utf8),
                attributes: [.posixPermissions: 0o600]
            )
        else { throw ValidationError("Couldn't write \(keyOutput).") }
        let id = try await provisioner.createDistributionCertificate(key: key, commonName: Self.name)
        print("Created Apple Distribution certificate \(id). Its private key is in \(keyOutput).")
    }

    private static let name = "origin-ios distribution"
}
