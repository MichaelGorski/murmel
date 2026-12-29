// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Murmel",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"])
    ],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13707/llama-b13707-xcframework.zip",
            checksum: "bef7bcceac57e08e68ec670c76d4d95107d7dfa3acfdae53d1dbc8242aceecfd"),
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
            checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"),
        // Built by scripts/build-tinyasr.sh.
        .binaryTarget(name: "TinyASR", path: "Vendor/TinyASR.xcframework"),
        .target(name: "MurmelCore", dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), "llama", "TinyASR", "WhisperBridge"]),
        .target(name: "WhisperBridge", dependencies: ["whisper"]),
        .executableTarget(name: "Murmel", dependencies: ["MurmelCore"]),
        .executableTarget(name: "murmel-bench", dependencies: ["MurmelCore"]),
        .testTarget(name: "MurmelCoreTests", dependencies: ["MurmelCore"]),
        .testTarget(name: "MurmelTests", dependencies: ["Murmel"]),
    ]
)
