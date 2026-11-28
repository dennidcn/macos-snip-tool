// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacSnip",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacSnipCore", targets: ["MacSnipCore"]),
        .executable(name: "MacSnip", targets: ["MacSnip"])
    ],
    targets: [
        .target(
            name: "MacSnipCore",
            path: "Sources/MacSnip",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "MacSnip",
            dependencies: ["MacSnipCore"],
            path: "Sources/MacSnipApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MacSnipTests",
            dependencies: ["MacSnipCore"],
            path: "Tests/MacSnipTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
