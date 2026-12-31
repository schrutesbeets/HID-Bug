// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "HIDBug",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "HIDBug", targets: ["HIDBug"]),
        .library(name: "HIDBugCore", targets: ["HIDBugCore"]),
        .library(name: "HIDBugProviders", targets: ["HIDBugProviders"]),
        .library(name: "HIDBugUI", targets: ["HIDBugUI"])
    ],
    targets: [
        .target(
            name: "HIDBugCore",
            path: "Sources/Core"
        ),
        .target(
            name: "HIDBugProviders",
            dependencies: ["HIDBugCore"],
            path: "Sources/Providers"
        ),
        .target(
            name: "HIDBugUI",
            dependencies: ["HIDBugCore", "HIDBugProviders"],
            path: "Sources/UI"
        ),
        .executableTarget(
            name: "HIDBug",
            dependencies: ["HIDBugCore", "HIDBugProviders", "HIDBugUI"],
            path: "Sources/App"
        ),
        .testTarget(
            name: "HIDBugTests",
            dependencies: ["HIDBugCore", "HIDBugProviders", "HIDBugUI"],
            path: "Tests/HIDBugTests"
        )
    ]
)
