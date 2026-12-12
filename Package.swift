// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Branchy",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Branchy", targets: ["Branchy"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "Branchy",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "BranchyTests", dependencies: ["Branchy"]),
    ]
)
