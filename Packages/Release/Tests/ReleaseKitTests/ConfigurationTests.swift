import Crypto
import Foundation
import ReleaseKit
import Testing

struct ReleaseConfigurationTests {
    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "../../../..")
        .standardizedFileURL

    let target = Fixtures.target

    @Test func readsTheAPIKeyFromAFilePath() throws {
        let configuration = try ReleaseConfiguration.load(
            target: target,
            environment: ["ASC_KEY_PATH": "/secrets/AuthKey_R5W34XRLN3.p8"]
        ) { path in
            #expect(path == "/secrets/AuthKey_R5W34XRLN3.p8")
            return Fixtures.ascKeyPEM
        }
        #expect(configuration.apiKey.keyID == target.apiKeyID)
        #expect(configuration.apiKey.issuerID == target.apiIssuerID)
        #expect(configuration.teamID == target.teamID)
    }

    @Test func acceptsTheAPIKeyInlineForSecretStores() throws {
        let configuration = try ReleaseConfiguration.load(target: target, environment: ["ASC_KEY": Fixtures.ascKeyPEM])
        #expect(configuration.bundleID == target.bundleID)
    }

    @Test func namesTheMissingSecretWithoutValues() {
        #expect(throws: ReleaseConfigurationError.missing(["ASC_KEY_PATH or ASC_KEY"])) {
            try ReleaseConfiguration.load(target: target, environment: [:])
        }
    }

    @Test func reportsAnUnreadableKeyFile() {
        struct Unreadable: Error {}
        #expect(throws: ReleaseConfigurationError.invalid(name: "ASC_KEY_PATH", reason: "could not read the file")) {
            try ReleaseConfiguration.load(target: target, environment: ["ASC_KEY_PATH": "/missing"]) { _ in
                throw Unreadable()
            }
        }
    }

    @Test func rejectsANonP256APIKey() {
        #expect(
            throws: ReleaseConfigurationError.invalid(
                name: "ASC_KEY_PATH", reason: "not a PEM-encoded EC P-256 private key (.p8)")
        ) {
            try ReleaseConfiguration.load(target: target, environment: ["ASC_KEY": "-----BEGIN NOTHING-----"])
        }
    }

    @Test(arguments: ["abcde12345", "ABC", "ABCDE123456"])
    func rejectsMalformedTeamIDs(teamID: String) throws {
        let fields = [
            "teamID": teamID, "bundleID": "a.b", "bundleIDResourceID": "X", "appID": "1", "apiKeyID": "K",
            "apiIssuerID": "I",
        ]
        let json = try JSONSerialization.data(withJSONObject: fields)
        #expect(
            throws: ReleaseConfigurationError.invalid(name: "teamID", reason: "expected 10 uppercase letters or digits")
        ) {
            try ReleaseTarget.decode(json)
        }
    }

    @Test func requiresTheDistributionKeySeparately() throws {
        #expect(
            throws: ReleaseConfigurationError.missing(["ORIGIN_DISTRIBUTION_KEY_PATH or ORIGIN_DISTRIBUTION_KEY"])
        ) {
            try ReleaseConfiguration.distributionKey(from: ["ASC_KEY": Fixtures.ascKeyPEM])
        }
        let (key, _) = try Fixtures.distributionIdentity()
        _ = try ReleaseConfiguration.distributionKey(from: ["ORIGIN_DISTRIBUTION_KEY": key.pemRepresentation])
    }

    /// The committed release target names the bundle ID xtool builds. Its `appID` is either the
    /// new app's numeric Apple ID or the TODO placeholder, which `decode` (and so `doctor`) rejects.
    @Test func committedReleaseTargetMatchesXtoolYML() throws {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "release.json"))
        let committed = try JSONDecoder().decode(ReleaseTarget.self, from: data)
        let xtool = try String(contentsOf: Self.repositoryRoot.appending(path: "xtool.yml"), encoding: .utf8)
        let bundleLine = try #require(xtool.split(separator: "\n").first { $0.hasPrefix("bundleID:") })
        #expect(bundleLine.dropFirst("bundleID:".count).trimmingCharacters(in: .whitespaces) == committed.bundleID)
        #expect(committed.bundleID == "com.gkze.origin-ios")
        if committed.appID.hasPrefix("TODO") {
            #expect(throws: ReleaseConfigurationError.self) { try ReleaseTarget.decode(data) }
        } else {
            #expect(try ReleaseTarget.decode(data) == committed)
        }
    }

    @Test func rejectsThePlaceholderAppID() throws {
        let json = """
            {"teamID":"ABCDE12345","bundleID":"com.example.app","bundleIDResourceID":"X",
             "appID":"TODO_NEW_APP_STORE_CONNECT_APPLE_ID","apiKeyID":"K","apiIssuerID":"I"}
            """
        #expect {
            try ReleaseTarget.decode(Data(json.utf8))
        } throws: { error in
            guard case .invalid(let name, let reason) = error as? ReleaseConfigurationError else { return false }
            return name == "appID" && reason.contains("placeholder")
        }
    }

    /// The committed marketing version is SemVer, the form `InfoPlistStamp` requires.
    @Test func committedMarketingVersionIsSemVer() throws {
        let plist = try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist")), format: nil
            ) as? [String: Any])
        let version = try #require(plist["CFBundleShortVersionString"] as? String)
        #expect(version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil)
        #expect(plist["CFBundleDisplayName"] as? String == "Heartwood")
        #expect(plist["CFBundleName"] as? String == "Heartwood")
    }

    /// Info.plist carries actool's icon keys, and xtool.yml ships every compiled icon file to the
    /// bundle root, so the icon Info.plist names is the one the bundle contains.
    @Test func appIconWiringMatchesActoolOutput() throws {
        func icons(_ path: String) throws -> IconKeys {
            try PropertyListDecoder().decode(
                IconKeys.self, from: Data(contentsOf: Self.repositoryRoot.appending(path: path)))
        }
        let actool = try icons("Resources/Compiled/partial.plist")
        #expect(try icons("Resources/Info.plist") == actool)
        #expect(actool.iPhone.primary.name == "AppIcon")

        let xtool = try String(contentsOf: Self.repositoryRoot.appending(path: "xtool.yml"), encoding: .utf8)
        let resources = Set(
            xtool.split(separator: "\n").drop { !$0.hasPrefix("resources:") }.dropFirst()
                .prefix { $0.hasPrefix("  - ") }
                .map { String($0.dropFirst("  - ".count)) }
        )
        let compiled = try FileManager.default.contentsOfDirectory(
            atPath: Self.repositoryRoot.appending(path: "Resources/Compiled").path
        )
        let shipped = Set(compiled.filter { $0 != "partial.plist" }.map { "Resources/Compiled/\($0)" })
        #expect(resources == shipped)
        #expect(resources.contains("Resources/Compiled/Assets.car"))
    }
}

/// The icon keys actool writes to `partial.plist`.
private struct IconKeys: Decodable, Equatable {
    let iPhone: BundleIcons
    let iPad: BundleIcons

    enum CodingKeys: String, CodingKey {
        case iPhone = "CFBundleIcons"
        case iPad = "CFBundleIcons~ipad"
    }
}

private struct BundleIcons: Decodable, Equatable {
    let primary: PrimaryIcon

    enum CodingKeys: String, CodingKey {
        case primary = "CFBundlePrimaryIcon"
    }
}

private struct PrimaryIcon: Decodable, Equatable {
    let files: [String]
    let name: String

    enum CodingKeys: String, CodingKey {
        case files = "CFBundleIconFiles"
        case name = "CFBundleIconName"
    }
}

struct AppStoreConnectDateTranscoderTests {
    let transcoder = AppStoreConnectDateTranscoder()

    @Test(arguments: [
        ("2027-11-30T01:13:10.000+00:00", 1_827_537_190.0),
        ("2027-11-30T01:13:10.250Z", 1_827_537_190.25),
        ("2027-11-30T01:13:10Z", 1_827_537_190.0),
        ("2027-11-30T03:13:10+02:00", 1_827_537_190.0),
    ])
    func decodesAppStoreConnectTimestamps(input: String, expected: TimeInterval) throws {
        #expect(abs(try transcoder.decode(input).timeIntervalSince1970 - expected) < 0.001)
    }

    @Test func rejectsNonTimestamps() {
        #expect(throws: (any Error).self) { try transcoder.decode("2027-11-30") }
    }
}

struct AppStoreConnectTokenTests {
    func decode(_ segment: Substring) throws -> [String: Any] {
        var base64 = segment.replacing("-", with: "+").replacing("_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        let data = try #require(Data(base64Encoded: String(base64)))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func mintsAVerifiableES256Token() throws {
        let privateKey = P256.Signing.PrivateKey()
        let key = try AppStoreConnectKey(
            keyID: "KEY1234567", issuerID: "issuer", privateKeyPEM: privateKey.pemRepresentation)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let segments = try key.token(issuedAt: now, lifetime: 3600).split(separator: ".")

        #expect(segments.count == 3)
        let header = try decode(segments[0])
        let claims = try decode(segments[1])
        #expect(header["alg"] as? String == "ES256")
        #expect(header["kid"] as? String == "KEY1234567")
        #expect(claims["iss"] as? String == "issuer")
        #expect(claims["aud"] as? String == "appstoreconnect-v1")
        #expect(claims["iat"] as? Int == 1_800_000_000)
        #expect(claims["exp"] as? Int == 1_800_000_000 + 20 * 60)

        var signatureBase64 = segments[2].replacing("-", with: "+").replacing("_", with: "/")
        signatureBase64 += String(repeating: "=", count: (4 - signatureBase64.count % 4) % 4)
        let signature = try P256.Signing.ECDSASignature(
            rawRepresentation: try #require(Data(base64Encoded: String(signatureBase64))))
        #expect(privateKey.publicKey.isValidSignature(signature, for: Data("\(segments[0]).\(segments[1])".utf8)))
    }
}

struct BundlePreparationTests {
    let toolchain = ToolchainInfo(
        sdkVersion: "27.1", sdkName: "iphoneos27.1", sdkBuild: "23B74", xcode: "2710", xcodeBuild: "18B5065a")

    @Test(arguments: [("27.1", "2710"), ("27.1.2", "2712"), ("27", "2700"), ("9.4", "0940")])
    func encodesDTXcode(version: String, expected: String) throws {
        #expect(try ToolchainInfo.dtXcode(version) == expected)
    }

    @Test func rejectsUnparseableXcodeVersions() {
        #expect(throws: ReleaseError.self) { try ToolchainInfo.dtXcode("twenty-seven") }
    }

    @Test func stampsBuildNumberAndToolchain() throws {
        let stamp = InfoPlistStamp(bundleID: "com.gkze.origin-ios", buildNumber: "42", toolchain: toolchain)
        let stamped = try stamp.apply(to: [
            "CFBundleIdentifier": "com.gkze.origin-ios",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "1",
        ])
        #expect(stamped["CFBundleVersion"] as? String == "42")
        #expect(stamped["DTSDKName"] as? String == "iphoneos27.1")
        #expect(stamped["DTXcode"] as? String == "2710")
        #expect(stamped["DTPlatformName"] as? String == "iphoneos")
    }

    @Test func refusesABundleIDMismatch() {
        let stamp = InfoPlistStamp(bundleID: "com.gkze.origin-ios", buildNumber: "1", toolchain: toolchain)
        #expect(throws: ReleaseError.self) {
            try stamp.apply(to: [
                "CFBundleIdentifier": "XTL-ABC.com.gkze.origin-ios", "CFBundleShortVersionString": "0.1.0",
            ])
        }
    }

    @Test(arguments: ["1.0", "1", "v0.0.1", "0.0.1-beta", "01.0.0"])
    func refusesNonSemVerMarketingVersions(version: String) {
        let stamp = InfoPlistStamp(bundleID: "a.b", buildNumber: "1", toolchain: toolchain)
        #expect(throws: ReleaseError.self) {
            try stamp.apply(to: ["CFBundleIdentifier": "a.b", "CFBundleShortVersionString": version])
        }
    }

    @Test(arguments: ["", "1.2.3.4", "build-7"])
    func refusesInvalidBuildNumbers(buildNumber: String) {
        let stamp = InfoPlistStamp(bundleID: "a.b", buildNumber: buildNumber, toolchain: toolchain)
        #expect(throws: ReleaseError.self) {
            try stamp.apply(to: ["CFBundleIdentifier": "a.b", "CFBundleShortVersionString": "0.1.0"])
        }
    }

    @Test func entitlementsEnableTestFlightAndDisableDebugging() throws {
        let data = try AppStoreEntitlements(teamID: "ABCDE12345", bundleID: "com.gkze.origin-ios").xml()
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["application-identifier"] as? String == "ABCDE12345.com.gkze.origin-ios")
        #expect(plist["com.apple.developer.team-identifier"] as? String == "ABCDE12345")
        #expect(plist["get-task-allow"] as? Bool == false)
        #expect(plist["beta-reports-active"] as? Bool == true)
    }

    @Test func locatesTheSDKAndXcodeVersionInXtoolsBundle() throws {
        let bundle = FileManager.default.temporaryDirectory.appending(
            path: "darwin-\(UUID().uuidString).artifactbundle")
        defer { try? FileManager.default.removeItem(at: bundle) }
        let contents = bundle.appending(path: "Xcode.app/Contents")
        let sdk = contents.appending(path: "Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.1.sdk")
        try FileManager.default.createDirectory(
            at: sdk.appending(path: "System/Library/CoreServices"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "27.1", "ProductBuildVersion": "18B5065a"],
            format: .xml,
            options: 0
        ).write(to: contents.appending(path: "version.plist"))
        try Data(#"{"Version":"27.1","CanonicalName":"iphoneos27.1"}"#.utf8).write(
            to: sdk.appending(path: "SDKSettings.json"))
        try PropertyListSerialization.data(fromPropertyList: ["ProductBuildVersion": "23B74"], format: .xml, options: 0)
            .write(to: sdk.appending(path: "System/Library/CoreServices/SystemVersion.plist"))

        let location = try DarwinSDKLocation.locate(bundle: bundle)
        let xcode = try #require(location.xcode)
        let info = try ToolchainInfo.load(
            sdk: location.iPhoneOSSDK, xcodeVersion: xcode.version, xcodeBuild: xcode.build)

        #expect(location.iPhoneOSSDK.lastPathComponent == "iPhoneOS27.1.sdk")
        #expect(info == toolchain)
    }
}
