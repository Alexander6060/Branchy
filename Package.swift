// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Branchy",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Branchy", targets: ["Branchy"])],
    targets: [
        .executableTarget(name: "Branchy"),
        .testTarget(name: "BranchyTests", dependencies: ["Branchy"])
    ]
)
