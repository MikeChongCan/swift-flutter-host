// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Gate5",
    products: [.library(name: "gate5", type: .dynamic, targets: ["Gate5"])],
    dependencies: [.package(name: "FlutterBackend", path: "../../.."), .package(name: "SwiftUI", path: "../../../engine")],
    targets: [.target(name: "Gate5", dependencies: [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "_SwiftUICore", package: "SwiftUI"),
    ])]
)
