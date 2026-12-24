// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "gate0",
    platforms: [.macOS(.v14)],
    products: [.library(name: "gate0", type: .dynamic, targets: ["Gate0"])],
    dependencies: [.package(name: "FlutterBackend", path: "../../.."), .package(name: "SwiftUI", path: "../../../engine")],
    targets: [
        .target(name: "Gate0", dependencies: [.product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "_SwiftUICore", package: "SwiftUI")])
    ]
)
