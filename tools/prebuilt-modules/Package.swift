// swift-tools-version: 6.2
import PackageDescription

// Everything that goes into a prebuilt archive: one target that needs each module an app may import. Built by tools/prebuilt.
let engine = ["SwiftUI", "CryptoKit", "SQLite3", "os", "Network", "SwiftData", "Charts", "SwiftUIPortability"]

let package = Package(
    name: "prebuilt-modules",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Modules", type: .static, targets: ["Modules"])],
    dependencies: [.package(name: "FlutterBackend", path: "../.."), .package(name: "SwiftUI", path: "../../engine"), .package(path: "../../hostnet")],
    targets: [
        .target(name: "Modules", dependencies: [.product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "HostNet", package: "hostnet")]
            + engine.map { .product(name: $0, package: "SwiftUI") }),
    ]
)
