// swift-tools-version: 6.2
import PackageDescription

let androidModules: [Target.Dependency] = Context.environment["SWIFTUI_CROSS_COMPILE"] == "android"
    ? [.product(name: "dnssd", package: "SwiftUI"), .product(name: "Network", package: "SwiftUI"), .product(name: "OSLog", package: "SwiftUI"), .product(name: "AVFoundation", package: "SwiftUI"), .product(name: "ImageIO", package: "SwiftUI"), .product(name: "PDFKit", package: "SwiftUI"), .product(name: "Vision", package: "SwiftUI"), .product(name: "Security", package: "SwiftUI", condition: .when(platforms: [.android]))] : []
let androidDeviceServices: [Target.Dependency] = Context.environment["SWIFTUI_CROSS_COMPILE"] == "android"
    ? [.product(name: "AudioToolbox", package: "SwiftUI"), .product(name: "LocalAuthentication", package: "SwiftUI"),
       .product(name: "BackgroundTasks", package: "SwiftUI"), .product(name: "SwiftUIPortability", package: "SwiftUI")] : []

let package = Package(
    name: "gate0",
    platforms: [.macOS(.v14)],
    products: [.library(name: "gate0", type: .dynamic, targets: ["Gate0"])],
    dependencies: [.package(name: "FlutterBackend", path: "../../.."), .package(name: "SwiftUI", path: "../../../engine"),
                   .package(name: "LocalData", path: "../../../data"), .package(path: "../../../hostnet")],
    targets: [
        .target(name: "Gate0", dependencies: androidModules + androidDeviceServices + [.product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "LocalData", package: "LocalData"), .product(name: "LocalDataUI", package: "LocalData"), .product(name: "SwiftUIAuthenticationServices", package: "SwiftUI"), .product(name: "_SwiftUICore", package: "SwiftUI"), .product(name: "SwiftUICharts", package: "SwiftUI"), .product(name: "SwiftUIUIKit", package: "SwiftUI"), .product(name: "SwiftUIPhotosUI", package: "SwiftUI"), .product(name: "SwiftUIQuickLook", package: "SwiftUI"), .product(name: "SwiftUIUserNotifications", package: "SwiftUI"),
                                        .product(name: "HostNet", package: "hostnet", condition: .when(platforms: [.windows, .android, .linux]))],
                // Files that import only Foundation see `URLSession`, as on Apple's systems.
                swiftSettings: [.unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "HostNet"], .when(platforms: [.windows, .android]))])
    ]
)
