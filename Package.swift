// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "hap-converter",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "HapConverter", path: "Sources/HapConverter")
    ]
)
