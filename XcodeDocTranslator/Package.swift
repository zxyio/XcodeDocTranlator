// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "XcodeDocTranslator",
    platforms: [
        .macOS("15.0")
    ],
    products: [
        .executable(
            name: "XcodeDocTranslator",
            targets: ["XcodeDocTranslator"]
        ),
        .library(
            name: "XcodeDocTranslatorCore",
            targets: ["XcodeDocTranslatorCore"]
        )
    ],
    targets: [
        .target(
            name: "XcodeDocTranslatorCore"
        ),
        .executableTarget(
            name: "XcodeDocTranslator",
            dependencies: ["XcodeDocTranslatorCore"]
        ),
        .testTarget(
            name: "XcodeDocTranslatorCoreTests",
            dependencies: ["XcodeDocTranslatorCore"]
        )
    ]
)
