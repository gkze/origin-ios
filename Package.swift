// swift-tools-version: 6.2

import PackageDescription

// The iOS app, built and packaged by xtool (see xtool.yml). Everything that
// does not need UIKit or SwiftUI lives in Packages/OriginKit, which builds and
// tests on Linux.
let package = Package(
    name: "OriginApp",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OriginApp", targets: ["OriginApp"])
    ],
    dependencies: [
        .package(path: "Packages/OriginKit"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.4.0"),
        .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: "0.65.1"),
    ],
    targets: [
        .target(
            name: "OriginApp",
            dependencies: [
                .product(name: "OriginAPI", package: "OriginKit"),
                .product(name: "OriginKit", package: "OriginKit"),
                .product(name: "OriginFeatures", package: "OriginKit"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
            ],
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("ExistentialAny"),
                .enableUpcomingFeature("InternalImportsByDefault"),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
                .treatAllWarnings(as: .error),
            ]
        )
    ]
)
