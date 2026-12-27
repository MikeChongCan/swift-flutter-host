// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "app_bridge",
    products: [.library(name: "app_bridge", type: .dynamic, targets: ["__NAME__Bridge"])],
    dependencies: [
        .package(path: "../../Packages/__NAME__Core"),
        .package(path: "../../Packages/__NAME__UI"),
    ],
    targets: [.target(name: "__NAME__Bridge", dependencies: ["__NAME__Core", "__NAME__UI"])]
)
