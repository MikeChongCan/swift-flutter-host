// swift-tools-version: 6.2
import PackageDescription

// An add-on: no other package here depends on it, and it is not in the prebuilt archives. See README.md.
let package = Package(
    name: "PostHog",
    platforms: [.macOS(.v14)],
    products: [.library(name: "PostHog", targets: ["PostHog"])],
    dependencies: [.package(name: "SwiftUI", path: "../../engine")],
    targets: [
        .target(name: "PostHog", dependencies: [.product(name: "_SwiftUICore", package: "SwiftUI")]),
        .testTarget(name: "PostHogTests", dependencies: ["PostHog", .product(name: "_SwiftUICore", package: "SwiftUI")]),
    ]
)
