// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Trail",
    platforms: [.macOS(.v14)],
    products: [.library(name: "swift_screen", type: .dynamic, targets: ["Trail"])],
    targets: [.target(name: "Trail"), .testTarget(name: "TrailTests", dependencies: ["Trail"])]
)

// The archive supplies both modules through its toolset. Source builds and
// host-side tests use the checkout directly.
if Context.environment["SWF_PREBUILT"] != "1" {
    package.dependencies = [
        .package(name: "FlutterBackend", path: "../../.."),
        .package(name: "SwiftUI", path: "../../../engine"),
    ]
    package.targets[0].dependencies = [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "SwiftUI", package: "SwiftUI"),
    ]
}
