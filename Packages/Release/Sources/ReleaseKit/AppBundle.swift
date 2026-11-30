public import Foundation

/// Build facts App Store ingestion reads from `DT*` Info.plist keys.
///
/// Xcode writes these; xtool does not, so the release tool stamps them from the Darwin SDK that
/// xtool extracted from Xcode.xip.
public struct ToolchainInfo: Sendable, Equatable {
    /// e.g. `27.1`
    public let sdkVersion: String
    /// e.g. `iphoneos27.1`
    public let sdkName: String
    /// The SDK's `ProductBuildVersion`, for example `23B74`.
    public let sdkBuild: String
    /// Xcode's version as `DTXcode` encodes it, for example `2710` for 27.1.
    public let xcode: String
    /// Xcode's build number, for example `18B5065a`.
    public let xcodeBuild: String

    public init(sdkVersion: String, sdkName: String, sdkBuild: String, xcode: String, xcodeBuild: String) {
        self.sdkVersion = sdkVersion
        self.sdkName = sdkName
        self.sdkBuild = sdkBuild
        self.xcode = xcode
        self.xcodeBuild = xcodeBuild
    }

    /// Reads `SDKSettings.json` and `SystemVersion.plist` from an
    /// `iPhoneOS.sdk` directory.
    public static func load(sdk: URL, xcodeVersion: String, xcodeBuild: String) throws -> Self {
        let settingsURL = sdk.appending(path: "SDKSettings.json")
        let versionURL = sdk.appending(path: "System/Library/CoreServices/SystemVersion.plist")
        guard let settings = try? JSONDecoder().decode(SDKSettings.self, from: Data(contentsOf: settingsURL)) else {
            throw ReleaseError.toolchain("can't read \(settingsURL.path)")
        }
        guard let data = try? Data(contentsOf: versionURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let build = plist["ProductBuildVersion"] as? String
        else { throw ReleaseError.toolchain("can't read ProductBuildVersion from \(versionURL.path)") }
        return Self(
            sdkVersion: settings.version,
            sdkName: settings.canonicalName,
            sdkBuild: build,
            xcode: try dtXcode(xcodeVersion),
            xcodeBuild: xcodeBuild
        )
    }

    /// `27.1` → `2710`, `27.1.2` → `2712`, `27` → `2700`.
    public static func dtXcode(_ version: String) throws -> String {
        let parts = version.split(separator: ".").map { Int($0) }
        guard (1...3).contains(parts.count), let major = parts[0], parts.allSatisfy({ $0 != nil }) else {
            throw ReleaseError.toolchain("Xcode version '\(version)' is not like 27.1")
        }
        let minor = parts.count > 1 ? parts[1] ?? 0 : 0
        let patch = parts.count > 2 ? parts[2] ?? 0 : 0
        guard minor < 10, patch < 10 else { throw ReleaseError.toolchain("Xcode version '\(version)' is out of range") }
        return String(format: "%02d%d%d", major, minor, patch)
    }
}

/// The fields read from an SDK's `SDKSettings.json`.
private struct SDKSettings: Decodable {
    let version: String
    let canonicalName: String

    enum CodingKeys: String, CodingKey {
        case version = "Version"
        case canonicalName = "CanonicalName"
    }
}

/// The Info.plist rewrite applied before signing: verify the bundle ID,
/// set the build number, and record the toolchain.
public struct InfoPlistStamp: Sendable {
    public let bundleID: String
    public let buildNumber: String
    public let toolchain: ToolchainInfo

    public init(bundleID: String, buildNumber: String, toolchain: ToolchainInfo) {
        self.bundleID = bundleID
        self.buildNumber = buildNumber
        self.toolchain = toolchain
    }

    public func apply(to plist: [String: Any]) throws -> [String: Any] {
        guard let built = plist["CFBundleIdentifier"] as? String else {
            throw ReleaseError.appBundle("Info.plist has no CFBundleIdentifier")
        }
        guard built == bundleID else {
            throw ReleaseError.appBundle(
                "built bundle ID \(built) differs from \(bundleID) in release.json; "
                    + "make xtool.yml and release.json agree"
            )
        }
        guard buildNumber.wholeMatch(of: /[0-9]+(\.[0-9]+){0,2}/) != nil else {
            throw ReleaseError.appBundle("build number '\(buildNumber)' must be up to three dot-separated integers")
        }
        guard let marketingVersion = plist["CFBundleShortVersionString"] as? String else {
            throw ReleaseError.appBundle("Info.plist has no CFBundleShortVersionString")
        }
        // Marketing versions are SemVer MAJOR.MINOR.PATCH (README › Versioning).
        guard marketingVersion.wholeMatch(of: /(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)/) != nil else {
            throw ReleaseError.appBundle(
                "CFBundleShortVersionString '\(marketingVersion)' must be SemVer MAJOR.MINOR.PATCH, such as 0.0.1")
        }
        var stamped = plist
        stamped["CFBundleVersion"] = buildNumber
        stamped["DTPlatformName"] = "iphoneos"
        stamped["DTPlatformVersion"] = toolchain.sdkVersion
        stamped["DTPlatformBuild"] = toolchain.sdkBuild
        stamped["DTSDKName"] = toolchain.sdkName
        stamped["DTSDKBuild"] = toolchain.sdkBuild
        stamped["DTXcode"] = toolchain.xcode
        stamped["DTXcodeBuild"] = toolchain.xcodeBuild
        stamped["DTCompiler"] = "com.apple.compilers.llvm.clang.1_0"
        return stamped
    }
}

/// Entitlements for an App Store build.
///
/// Keys must be a subset of the App Store profile's; `beta-reports-active` enables TestFlight.
public struct AppStoreEntitlements: Sendable {
    public let teamID: String
    public let bundleID: String

    public init(teamID: String, bundleID: String) {
        self.teamID = teamID
        self.bundleID = bundleID
    }

    public var dictionary: [String: Any] {
        [
            "application-identifier": "\(teamID).\(bundleID)",
            "com.apple.developer.team-identifier": teamID,
            "get-task-allow": false,
            "beta-reports-active": true,
        ]
    }

    public func xml() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }
}

/// File-level operations on the built `.app`.
public struct AppBundle: Sendable {
    public let url: URL

    public init(url: URL) throws {
        guard url.pathExtension == "app",
            FileManager.default.fileExists(atPath: url.appending(path: "Info.plist").path)
        else {
            throw ReleaseError.appBundle("\(url.path) is not an .app bundle with an Info.plist")
        }
        self.url = url
    }

    private var infoURL: URL { url.appending(path: "Info.plist") }

    public func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: infoURL)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ReleaseError.appBundle("Info.plist is not a dictionary")
        }
        return plist
    }

    /// Applies `stamp`, writes Info.plist back as binary, and returns
    /// `(CFBundleShortVersionString, CFBundleVersion)`.
    public func stamp(_ stamp: InfoPlistStamp) throws -> (shortVersion: String, version: String) {
        let stamped = try stamp.apply(to: infoPlist())
        let data = try PropertyListSerialization.data(fromPropertyList: stamped, format: .binary, options: 0)
        try data.write(to: infoURL, options: .atomic)
        return (stamped["CFBundleShortVersionString"] as? String ?? "", stamp.buildNumber)
    }

    public func embed(provisioningProfile: Data) throws {
        try provisioningProfile.write(to: url.appending(path: "embedded.mobileprovision"), options: .atomic)
    }
}
