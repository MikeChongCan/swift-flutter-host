// swift-tools-version: 6.0
import PackageDescription

#if os(Linux) || os(Windows)
let useEngine = true
#else
let useEngine = Context.environment["SWIFTUI_CROSS_COMPILE"] != nil
#endif

let package = Package(
    name: "LocalData",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LocalData", targets: ["LocalData"]),
        .library(name: "LocalDataUI", targets: ["LocalDataUI"]),
    ],
    dependencies: useEngine ? [.package(name: "SwiftUI", path: "../engine")] : [],
    targets: [
        .target(name: "LocalData", dependencies: useEngine ? [.product(name: "SQLite3", package: "SwiftUI")] : []),
        .target(name: "LocalDataUI", dependencies: [.target(name: "LocalData")] +
            (useEngine ? [.product(name: "_SwiftUICore", package: "SwiftUI")] : [])),
        .testTarget(name: "LocalDataTests", dependencies: ["LocalData", "LocalDataUI"]),
    ]
)
