// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "__NAME__UI",
    platforms: [.iOS(.v18)],
    products: [.library(name: "__NAME__UI", targets: ["__NAME__UI"])],
    dependencies: [.package(path: "../__NAME__Core")],
    targets: [.target(name: "__NAME__UI", dependencies: ["__NAME__Core"])]
)
