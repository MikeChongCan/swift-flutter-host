// swift-tools-version: 6.2
import PackageDescription

// Everything that goes into a prebuilt archive. Built by tools/prebuilt.
let more = ["SwiftUI", "CryptoKit", "SQLite3", "os", "OSLog", "Network", "SwiftData", "Charts", "UIKit", "Photos", "PhotosUI", "QuickLook", "AuthenticationServices", "UserNotifications", "SwiftUIPortability"]

let androidModules: [Target.Dependency] = Context.environment["SWIFTUI_CROSS_COMPILE"] == "android"
    ? [
        .product(name: "PinnedHTTPS", package: "hostnet"),
        .product(name: "AVFoundation", package: "SwiftUI"),
        .product(name: "BackgroundTasks", package: "SwiftUI"),
        .product(name: "AVFAudio", package: "SwiftUI"),
        .product(name: "AudioToolbox", package: "SwiftUI"),
        .product(name: "LocalAuthentication", package: "SwiftUI"),
        .product(name: "ImageIO", package: "SwiftUI"),
        .product(name: "PDFKit", package: "SwiftUI"),
        .product(name: "Vision", package: "SwiftUI"),
        .product(name: "Security", package: "SwiftUI", condition: .when(platforms: [.android])),
    ] : []

let package = Package(
    name: "prebuilt-modules",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Host", type: .static, targets: ["Host"]),
        .library(name: "Modules", type: .static, targets: ["Modules"]),
    ],
    dependencies: [
        .package(name: "FlutterBackend", path: "../.."),
        .package(name: "SwiftUI", path: "../../engine"),
        .package(path: "../../hostnet"),
        .package(path: "../../data"),
    ],
    targets: [
        // What each app needs.
        .target(name: "Host", dependencies: [.product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "HostNet", package: "hostnet")]),
        // What an app can import besides.
        .target(name: "Modules", dependencies: androidModules + [
            "Host", .product(name: "LocalData", package: "data"), .product(name: "LocalDataUI", package: "data"),
        ] + more.map { .product(name: $0, package: "SwiftUI") }),
    ]
)

// CI also links the unmodified source Gate 0 package. Its dynamic product is a
// sibling of Host and Modules, never a dependency of either archive library.
if Context.environment["SF_GATE0"] == "1" {
    package.dependencies.append(.package(name: "SourceApp", path: "../../tests/gate0/swift"))
    package.products.append(.library(name: "SourceCheck", type: .static, targets: ["SourceCheck"]))
    package.targets.append(.target(name: "SourceCheck", dependencies: [
        .product(name: "gate0", package: "SourceApp")
    ]))
}
