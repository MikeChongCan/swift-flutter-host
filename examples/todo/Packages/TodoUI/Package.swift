// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TodoUI",
    platforms: [.iOS(.v18)],
    products: [.library(name: "TodoUI", targets: ["TodoUI"])],
    dependencies: [.package(path: "../TodoCore")],
    targets: [.target(name: "TodoUI", dependencies: ["TodoCore"])]
)

// The development loop builds the framework from this checkout in the same graph.
if Context.environment["SWF_DEV_ANDROID"] == "1" {
    package.dependencies.append(.package(name: "SwiftUI", path: "../../../../engine"))
    package.targets[0].dependencies += [
        .product(name: "SwiftUI", package: "SwiftUI"),
        .product(name: "UserNotifications", package: "SwiftUI"),
    ]
}
