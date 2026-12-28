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
        .package(name: "FlutterBackend", path: "../../../.."),
        .package(name: "SwiftUI", path: "../../../../engine"),
    ]
    package.targets[0].dependencies += [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "SwiftUI", package: "SwiftUI"),
    ]
    // Match tools/prebuilt. The static engine bridge references Foundation's original functions.
    package.targets[0].linkerSettings = [
        .unsafeFlags(["-Xlinker", "--defsym=__real_CFURLCreateWithFileSystemPathRelativeToBase=CFURLCreateWithFileSystemPathRelativeToBase",
                      "-Xlinker", "--defsym=__real_CFURLSession_multi_setopt_sf=CFURLSession_multi_setopt_sf"], .when(platforms: [.android])),
    ]
}
