// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TodoUI",
    platforms: [.iOS(.v18)],
    products: [.library(name: "TodoUI", targets: ["TodoUI"])],
    dependencies: [.package(path: "../TodoCore")],
    targets: [.target(name: "TodoUI", dependencies: ["TodoCore"])]
)
