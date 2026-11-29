// swift-tools-version: 6.2

import PackageDescription

/// Applied to every hand-written target.
///
/// Swift 6 language mode already enforces complete strict concurrency checking.
let strictSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "OriginKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OriginAPI", targets: ["OriginAPI"]),
        .library(name: "OriginKit", targets: ["OriginKit"]),
        .library(name: "OriginFeatures", targets: ["OriginFeatures"]),
    ],
    dependencies: [
        .package(path: "../SpecPin"),
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.14.4"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.13.4"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.8.0"),
        .package(url: "https://github.com/apple/swift-crypto", "3.0.0"..<"6.0.0"),
        .package(url: "https://github.com/jpsim/Yams", from: "6.2.2"),
    ],
    targets: [
        // Generated at build time from the hash-pinned openapi.yaml. Generated
        // code is exempt from InternalImportsByDefault because its public API
        // re-exposes OpenAPIRuntime types.
        .target(
            name: "OriginAPI",
            dependencies: [.product(name: "OpenAPIRuntime", package: "swift-openapi-runtime")],
            plugins: [
                .plugin(name: "VerifySpecPin", package: "SpecPin"),
                .plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator"),
            ]
        ),
        .target(
            name: "OriginKit",
            dependencies: [
                "OriginAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            swiftSettings: strictSettings
        ),
        .target(
            name: "OriginFeatures",
            dependencies: ["OriginKit"],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "OriginKitTests",
            dependencies: [
                "OriginKit",
                "OriginAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "Yams", package: "Yams"),
            ],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "OriginFeaturesTests",
            dependencies: [
                "OriginFeatures",
                "OriginKit",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            swiftSettings: strictSettings
        ),
    ]
)
