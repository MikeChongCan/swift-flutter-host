// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "gate0",
    platforms: [.macOS(.v14)],
    products: [.library(name: "gate0", type: .dynamic, targets: ["Gate0"])],
    dependencies: [.package(name: "FlutterBackend", path: "../../.."), .package(name: "SwiftUI", path: "../../../engine"),
                   .package(path: "../../../hostnet")],
    targets: [
        .target(name: "Gate0", dependencies: [.product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "_SwiftUICore", package: "SwiftUI"), .product(name: "SwiftUIUIKit", package: "SwiftUI"), .product(name: "SwiftUIPhotosUI", package: "SwiftUI"), .product(name: "SwiftUIQuickLook", package: "SwiftUI"), .product(name: "SwiftUIUserNotifications", package: "SwiftUI"),
                                        .product(name: "HostNet", package: "hostnet", condition: .when(platforms: [.windows, .android]))],
                // Files that import only Foundation see `URLSession`, as on Apple's systems.
                swiftSettings: [.unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "HostNet"], .when(platforms: [.windows, .android]))])
    ]
)
