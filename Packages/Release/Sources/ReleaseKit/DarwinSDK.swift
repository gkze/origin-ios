public import Foundation

/// Finds the iPhoneOS SDK and Xcode version inside the Darwin Swift SDK
/// bundle that `xtool setup` builds from Xcode.xip.
public struct DarwinSDKLocation: Sendable, Equatable {
    public struct Xcode: Sendable, Equatable {
        /// `CFBundleShortVersionString`, for example `27.1`.
        public let version: String
        /// `ProductBuildVersion`, for example `18B5065a`.
        public let build: String
    }

    public let iPhoneOSSDK: URL
    /// From Xcode's `version.plist`, when the bundle retained it.
    public let xcode: Xcode?

    /// `$XDG_CONFIG_HOME/swiftpm/swift-sdks/darwin.artifactbundle`, else
    /// `~/.swiftpm/swift-sdks/darwin.artifactbundle`, matching xtool.
    public static func defaultBundle(environment: [String: String], home: URL) -> URL {
        let swiftPM =
            environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0).appending(path: "swiftpm") }
            ?? home.appending(path: ".swiftpm")
        return swiftPM.appending(path: "swift-sdks/darwin.artifactbundle")
    }

    public static func locate(bundle: URL) throws -> Self {
        let developerDirectories = [
            bundle.appending(path: "Xcode.app/Contents/Developer"),
            bundle.appending(path: "Developer"),
        ]
        for developer in developerDirectories {
            let sdks = developer.appending(path: "Platforms/iPhoneOS.platform/Developer/SDKs")
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: sdks.path) else { continue }
            let candidates = names.filter { $0.hasPrefix("iPhoneOS") && $0.hasSuffix(".sdk") }.sorted()
            guard let name = candidates.first(where: { $0 == "iPhoneOS.sdk" }) ?? candidates.last else { continue }
            return Self(
                iPhoneOSSDK: sdks.appending(path: name), xcode: xcodeVersion(in: developer.deletingLastPathComponent()))
        }
        throw ReleaseError.toolchain(
            "no iPhoneOS SDK under \(bundle.path); run `xtool setup` with Xcode.xip, or pass --sdk"
        )
    }

    private static func xcodeVersion(in contents: URL) -> Xcode? {
        guard let data = try? Data(contentsOf: contents.appending(path: "version.plist")),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = plist["CFBundleShortVersionString"] as? String,
            let build = plist["ProductBuildVersion"] as? String
        else { return nil }
        return Xcode(version: version, build: build)
    }
}
