// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Notes",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "Notes", type: .dynamic, targets: ["Notes"])],
    dependencies: [
        .package(name: "swift-bridgegen", path: "../.."),
        .package(name: "LocalData", path: "../../../data"),
    ],
    targets: [
        .target(name: "Notes", dependencies: [
            .product(name: "SwiftBridge", package: "swift-bridgegen"),
            .product(name: "LocalData", package: "LocalData"),
        ]),
        .testTarget(name: "NotesTests", dependencies: [
            "Notes", .product(name: "LocalData", package: "LocalData"),
        ]),
    ]
)
