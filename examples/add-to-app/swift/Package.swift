// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Trail",
    products: [.library(name: "swift_screen", type: .dynamic, targets: ["Trail"])],
    dependencies: [
        .package(name: "FlutterBackend", path: "../../.."),
        .package(name: "SwiftUI", path: "../../../engine"),
    ],
    targets: [.target(name: "Trail", dependencies: [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "SwiftUI", package: "SwiftUI"),
    ]), .testTarget(name: "TrailTests", dependencies: ["Trail"])]
)
