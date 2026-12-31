// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FlutterBackend",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FlutterBackend", targets: ["FlutterBackend"])],
    dependencies: [.package(name: "SwiftUI", path: "engine")],
    targets: [
        // C interface, wake-up thread, native timer, Android text channel.
        .target(
            name: "CHost",
            dependencies: [.product(name: "CAndroidMedia", package: "SwiftUI", condition: .when(platforms: [.android])), .product(name: "CSecurityAndroid", package: "SwiftUI", condition: .when(platforms: [.android]))],
            linkerSettings: [
                .linkedLibrary("log", .when(platforms: [.android])),
                // Swift's static URLSession brings curl, but does not name what curl needs. libz is part of Android.
                .linkedLibrary("ssl", .when(platforms: [.android])), .linkedLibrary("crypto", .when(platforms: [.android])),
                .linkedLibrary("z", .when(platforms: [.android])),
                .linkedLibrary("user32", .when(platforms: [.windows])), .linkedLibrary("advapi32", .when(platforms: [.windows])),
                .linkedLibrary("shell32", .when(platforms: [.windows])), .linkedLibrary("shlwapi", .when(platforms: [.windows])), .linkedLibrary("ole32", .when(platforms: [.windows])), .linkedLibrary("uuid", .when(platforms: [.windows])),
            ]),
        .target(name: "FlutterBackend", dependencies: ["CHost", .product(name: "SwiftUIBackgroundTasks", package: "SwiftUI"), .product(name: "SwiftUIUIKit", package: "SwiftUI", condition: .when(platforms: [.android])), .product(name: "_SwiftUICore", package: "SwiftUI"), .product(name: "SwiftUISymbols", package: "SwiftUI")]),
        .testTarget(name: "FlutterBackendTests", dependencies: ["FlutterBackend", .product(name: "SwiftUIBackgroundTasks", package: "SwiftUI"), .product(name: "SwiftUIAuthenticationServices", package: "SwiftUI"), "CHost", .product(name: "SwiftUIUIKit", package: "SwiftUI"), .product(name: "SwiftUIPhotosUI", package: "SwiftUI"), .product(name: "SwiftUIQuickLook", package: "SwiftUI")], path: "tests/FlutterBackendTests"),
    ]
)
