// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "hap-converter",
    platforms: [.macOS(.v13)],
    targets: [
        // Shared by the app and the command-line tool: formats, ffmpeg arguments, process runner.
        .target(name: "HapCore", path: "Sources/HapCore"),
        .executableTarget(name: "HapConverter", dependencies: ["HapCore"], path: "Sources/HapConverter"),
        .executableTarget(name: "hapconvert", dependencies: ["HapCore"], path: "Sources/hapconvert"),
    ]
)
