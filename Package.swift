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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0")
    ],
    targets: [
        .target(
            name: "MacSnipCore",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ],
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
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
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
