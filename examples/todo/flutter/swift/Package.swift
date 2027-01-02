// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "todo",
    products: [.library(name: "todo", type: .dynamic, targets: ["TodoBridge"])],
    dependencies: [
        .package(path: "../../Packages/TodoCore"),
        .package(path: "../../Packages/TodoUI"),
    ],
    targets: [.target(name: "TodoBridge", dependencies: ["TodoCore", "TodoUI"])]
)

if Context.environment["SWF_DEV_ANDROID"] == "1" {
    package.dependencies += [
        .package(path: "../../../../data"),
        .package(name: "FlutterBackend", path: "../../../.."),
        .package(name: "SwiftUI", path: "../../../../engine"),
    ]
    package.targets[0].dependencies += [
        .product(name: "LocalData", package: "data"),
        .product(name: "LocalDataUI", package: "data"),
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "SwiftUI", package: "SwiftUI"),
    ]
}
