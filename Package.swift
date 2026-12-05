// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MacFanCtlTools",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.0")],
    targets: [
        .target(name: "FanControlClient", path: "shared", exclude: ["Policy.swift"]),
        .executableTarget(name: "macfanctl-mcp", dependencies: [
            "FanControlClient", .product(name: "MCP", package: "swift-sdk")
        ], path: "mcp")
    ],
    swiftLanguageModes: [.v5]
)
