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
