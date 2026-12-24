// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Murmel",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"])
    ],
    targets: [
        .target(name: "MurmelCore", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "murmel-bench", dependencies: ["MurmelCore"]),
        .testTarget(name: "MurmelCoreTests", dependencies: ["MurmelCore"]),
    ]
)
