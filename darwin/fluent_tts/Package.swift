// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "fluent_tts",
    platforms: [
        .iOS("13.0"),
        .macOS("10.15")
    ],
    products: [
        // Flutter expects the library name to be the plugin name with "-" instead of "_".
        .library(name: "fluent-tts", targets: ["fluent_tts"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "fluent_tts",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
