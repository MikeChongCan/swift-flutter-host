// swift-tools-version: 6.0
import PackageDescription

// A prebuilt archive brings its own LocalData (docs/prebuilt.md). Every other build compiles it from this checkout.
#if os(Windows)
let windows = true
#else
let windows = false
#endif
let crossCompiling = Context.environment["SWIFTUI_CROSS_COMPILE"] != nil
let prebuilt = (windows || crossCompiling) && Context.environment["SWF_DEV_ANDROID"] != "1"

let package = Package(
    name: "TodoUI",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "TodoUI", targets: ["TodoUI"])],
    dependencies: [.package(path: "../TodoCore")] + (prebuilt ? [] : [.package(path: "../../../../data")]),
    targets: [.target(name: "TodoUI", dependencies: ["TodoCore"] + (prebuilt ? [] : [.product(name: "LocalDataUI", package: "data")]))]
)

// The development loop builds the framework from this checkout in the same graph.
if Context.environment["SWF_DEV_ANDROID"] == "1" {
    package.dependencies.append(.package(name: "SwiftUI", path: "../../../../engine"))
    package.targets[0].dependencies += [
        .product(name: "SwiftUI", package: "SwiftUI"),
        .product(name: "UserNotifications", package: "SwiftUI"),
    ]
}
