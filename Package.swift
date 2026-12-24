// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Snegir",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CSystem"),
        .executableTarget(name: "Snegir", dependencies: ["CSystem"]),
    ]
)
