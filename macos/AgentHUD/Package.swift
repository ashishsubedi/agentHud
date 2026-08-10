// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentHUD",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AgentHUD", path: "Sources"),
        .testTarget(name: "AgentHUDTests", dependencies: ["AgentHUD"], path: "Tests/AgentHUDTests", resources: [.copy("Fixtures")])
    ]
)