// swift-tools-version: 6.2
import PackageDescription

// In the archive check the toolset supplies the modules.
let source = Context.environment["SF_HELLO_SOURCE"] == "1"
let package = Package(
    name: "hello",
    products: [.library(name: "hello", type: .dynamic, targets: ["Hello"])],
    dependencies: source ? [
        .package(name: "FlutterBackend", path: "../.."),
        .package(name: "SwiftUI", path: "../../engine"),
    ] : [],
    targets: [.target(name: "Hello", dependencies: source ? [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "_SwiftUICore", package: "SwiftUI"),
    ] : [])]
)
