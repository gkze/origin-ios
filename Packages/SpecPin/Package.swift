// swift-tools-version: 6.2

import PackageDescription

let strictSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "SpecPin",
    platforms: [.macOS(.v15)],
    products: [
        .plugin(name: "VerifySpecPin", targets: ["VerifySpecPin"]),
        .plugin(name: "SpecPinCommand", targets: ["SpecPinCommand"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/apple/swift-crypto", "3.0.0"..<"6.0.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.21"),
    ],
    targets: [
        .target(
            name: "SpecPinCore",
            dependencies: [.product(name: "Crypto", package: "swift-crypto")],
            swiftSettings: strictSettings
        ),
        .executableTarget(
            name: "spec-pin",
            dependencies: [
                "SpecPinCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ],
            swiftSettings: strictSettings
        ),
        .plugin(
            name: "VerifySpecPin",
            capability: .buildTool(),
            dependencies: ["spec-pin"]
        ),
        .plugin(
            name: "SpecPinCommand",
            capability: .command(
                intent: .custom(
                    verb: "spec-pin",
                    description: "Re-download and re-pin vendored API specifications"
                ),
                permissions: [
                    .writeToPackageDirectory(reason: "Rewrites the vendored spec and its lock file on update"),
                    .allowNetworkConnections(
                        scope: .all(ports: [443]),
                        reason: "Downloads the upstream spec named in the lock file on update"
                    ),
                ]
            ),
            dependencies: ["spec-pin"]
        ),
        .testTarget(
            name: "SpecPinCoreTests",
            dependencies: ["SpecPinCore"],
            swiftSettings: strictSettings
        ),
    ]
)
