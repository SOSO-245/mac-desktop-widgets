// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ToolboxKit",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ToolboxKit", type: .static, targets: ["ToolboxKit"])],
    targets: [
        .target(name: "ToolboxKit"),
        .testTarget(name: "ToolboxKitTests", dependencies: ["ToolboxKit"])
    ]
)
