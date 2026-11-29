import Crypto
import Foundation
import ReleaseKit
import Testing

struct ReleaseConfigurationTests {
    func environment(_ overrides: [String: String?] = [:]) -> [String: String] {
        var environment = [
            "ASC_KEY_ID": "KEY1234567",
            "ASC_ISSUER_ID": "issuer-uuid",
            "ASC_PRIVATE_KEY": Fixtures.ascKeyPEM,
            "APPLE_TEAM_ID": "ABCDE12345",
            "ORIGIN_BUNDLE_ID": "com.gkze.origin",
        ]
        for (name, value) in overrides { environment[name] = value }
        return environment
    }

    @Test func loadsFromTheEnvironment() throws {
        let configuration = try ReleaseConfiguration.load(from: environment())
        #expect(configuration.teamID == "ABCDE12345")
        #expect(configuration.bundleID == "com.gkze.origin")
        #expect(configuration.apiKey.keyID == "KEY1234567")
    }

    @Test func listsEveryMissingVariableWithoutValues() {
        #expect(
            throws: ReleaseConfigurationError.missing([
                "ASC_ISSUER_ID", "ASC_PRIVATE_KEY or ASC_PRIVATE_KEY_PATH", "ORIGIN_BUNDLE_ID",
            ])
        ) {
            try ReleaseConfiguration.load(
                from: environment(["ASC_ISSUER_ID": nil, "ASC_PRIVATE_KEY": nil, "ORIGIN_BUNDLE_ID": ""])
            )
        }
    }

    @Test func readsKeysFromFilePaths() throws {
        let configuration = try ReleaseConfiguration.load(
            from: environment(["ASC_PRIVATE_KEY": nil, "ASC_PRIVATE_KEY_PATH": "/secrets/AuthKey.p8"])
        ) { path in
            #expect(path == "/secrets/AuthKey.p8")
            return Fixtures.ascKeyPEM
        }
        #expect(configuration.apiKey.issuerID == "issuer-uuid")
    }

    @Test(arguments: ["abcde12345", "ABC", "ABCDE123456"])
    func rejectsMalformedTeamIDs(teamID: String) {
        #expect(
            throws: ReleaseConfigurationError.invalid(
                name: "APPLE_TEAM_ID", reason: "expected 10 uppercase letters or digits")
        ) {
            try ReleaseConfiguration.load(from: environment(["APPLE_TEAM_ID": teamID]))
        }
    }

    @Test func rejectsANonP256APIKey() {
        #expect(
            throws: ReleaseConfigurationError.invalid(
                name: "ASC_PRIVATE_KEY", reason: "not a PEM-encoded EC P-256 private key (.p8)")
        ) {
            try ReleaseConfiguration.load(from: environment(["ASC_PRIVATE_KEY": "-----BEGIN NOTHING-----"]))
        }
    }

    @Test func requiresTheDistributionKeySeparately() throws {
        #expect(throws: ReleaseConfigurationError.missing(["ORIGIN_DISTRIBUTION_KEY or ORIGIN_DISTRIBUTION_KEY_PATH"]))
        {
            try ReleaseConfiguration.distributionKey(from: environment())
        }
        let (key, _) = try Fixtures.distributionIdentity()
        _ = try ReleaseConfiguration.distributionKey(from: ["ORIGIN_DISTRIBUTION_KEY": key.pemRepresentation])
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
        let stamp = InfoPlistStamp(bundleID: "com.gkze.origin", buildNumber: "42", toolchain: toolchain)
        let stamped = try stamp.apply(to: [
            "CFBundleIdentifier": "com.gkze.origin",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "1",
        ])
        #expect(stamped["CFBundleVersion"] as? String == "42")
        #expect(stamped["DTSDKName"] as? String == "iphoneos27.1")
        #expect(stamped["DTXcode"] as? String == "2710")
        #expect(stamped["DTPlatformName"] as? String == "iphoneos")
    }

    @Test func refusesABundleIDMismatch() {
        let stamp = InfoPlistStamp(bundleID: "com.gkze.origin", buildNumber: "1", toolchain: toolchain)
        #expect(throws: ReleaseError.self) {
            try stamp.apply(to: [
                "CFBundleIdentifier": "XTL-ABC.com.gkze.origin", "CFBundleShortVersionString": "0.1.0",
            ])
        }
    }

    @Test(arguments: ["", "1.2.3.4", "build-7"])
    func refusesInvalidBuildNumbers(buildNumber: String) {
        let stamp = InfoPlistStamp(bundleID: "a.b", buildNumber: buildNumber, toolchain: toolchain)
        #expect(throws: ReleaseError.self) {
            try stamp.apply(to: ["CFBundleIdentifier": "a.b", "CFBundleShortVersionString": "1.0"])
        }
    }

    @Test func entitlementsEnableTestFlightAndDisableDebugging() throws {
        let data = try AppStoreEntitlements(teamID: "ABCDE12345", bundleID: "com.gkze.origin").xml()
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["application-identifier"] as? String == "ABCDE12345.com.gkze.origin")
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
