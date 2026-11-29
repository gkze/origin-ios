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
            Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY[_PATH], APPLE_TEAM_ID, ORIGIN_BUNDLE_ID, and \
            ORIGIN_DISTRIBUTION_KEY[_PATH] from the environment.
            """,
        subcommands: [TestFlight.self, Doctor.self, CreateCertificate.self]
    )
}

enum Wiring {
    static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static func appStoreConnect(_ key: AppStoreConnectKey) throws -> any APIProtocol {
        Client(
            serverURL: try Servers.Server1.url(),
            transport: URLSessionTransport(),
            middlewares: [AppStoreConnectErrorMiddleware(), AppStoreConnectAuthMiddleware(key: key)]
        )
    }

    static func log(_ message: String) {
        print(message)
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

    func run() async throws {
        let variables = Wiring.environment
        let settings = try ReleaseConfiguration.load(from: variables)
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

    func run() async throws {
        let variables = Wiring.environment
        let settings = try ReleaseConfiguration.load(from: variables)
        print("✓ Environment: team \(settings.teamID), bundle \(settings.bundleID)")
        let provisioner = AppStoreProvisioner(api: try Wiring.appStoreConnect(settings.apiKey))
        _ = try await provisioner.bundleIDResource(settings.bundleID)
        print("✓ Bundle ID is registered")
        _ = try await provisioner.appID(bundleID: settings.bundleID)
        print("✓ App Store Connect app record exists")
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
        abstract: "Create an Apple Distribution certificate and write its new private key to a file.",
        discussion: """
            Run once. Store the key file's contents as ORIGIN_DISTRIBUTION_KEY in your secret store, then delete \
            the file. Apple allows a small number of distribution certificates per team.
            """
    )

    @Option(help: "Where to write the new RSA private key (created with mode 0600; must not exist).")
    var keyOutput: String

    func run() async throws {
        let settings = try ReleaseConfiguration.load(from: Wiring.environment)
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

        let provisioner = AppStoreProvisioner(api: try Wiring.appStoreConnect(settings.apiKey))
        let id = try await provisioner.createDistributionCertificate(key: key, commonName: "origin-ios distribution")
        print("Created Apple Distribution certificate \(id). Its private key is in \(keyOutput).")
    }
}
