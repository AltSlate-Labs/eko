// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "eko",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "EkoCore", targets: ["EkoCore"]),
        .executable(name: "eko", targets: ["eko"]),
        .executable(name: "EkoApp", targets: ["EkoApp"]),
        .executable(name: "eko-local-stt", targets: ["eko-local-stt"]),
    ],
    targets: [
        .target(name: "EkoCore"),
        .executableTarget(name: "eko", dependencies: ["EkoCore"]),
        .executableTarget(name: "EkoApp", dependencies: ["EkoCore"]),
        // On-device transcription helper (C, no link-time dependencies: it loads transcribe.cpp at run time).
        .executableTarget(name: "eko-local-stt"),
        .testTarget(name: "EkoCoreTests", dependencies: ["EkoCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
