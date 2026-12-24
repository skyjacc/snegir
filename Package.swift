// swift-tools-version:5.9
// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import PackageDescription

let package = Package(
    name: "Snegir",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CSystem"),
        .executableTarget(name: "Snegir", dependencies: ["CSystem"]),
    ]
)
