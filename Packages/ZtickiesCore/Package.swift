// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZtickiesCore",
    platforms: [.macOS("26.0")],
    products: [.library(name: "ZtickiesCore", targets: ["ZtickiesCore"])],
    targets: [
        .target(name: "ZtickiesCore"),
        .testTarget(name: "ZtickiesCoreTests", dependencies: ["ZtickiesCore"])
    ]
)
