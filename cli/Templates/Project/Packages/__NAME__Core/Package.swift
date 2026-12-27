// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "__NAME__Core",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "__NAME__Core", targets: ["__NAME__Core"])],
    targets: [
        .target(name: "__NAME__Core"),
        .testTarget(name: "__NAME__CoreTests", dependencies: ["__NAME__Core"])
    ]
)
