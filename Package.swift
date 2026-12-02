// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GeminiSpeak",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GeminiSpeakCore", targets: ["GeminiSpeakCore"]),
        .executable(name: "GeminiSpeak", targets: ["GeminiSpeak"])
    ],
    targets: [
        .target(
            name: "GeminiSpeakCore",
            path: "Sources/GeminiSpeakCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "GeminiSpeak",
            dependencies: ["GeminiSpeakCore"],
            path: "Sources/GeminiSpeak"
        ),
        .testTarget(
            name: "GeminiSpeakTests",
            dependencies: ["GeminiSpeakCore"],
            path: "Tests/GeminiSpeakTests"
        )
    ]
)
