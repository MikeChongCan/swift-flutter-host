// swift-tools-version: 6.2
import PackageDescription

// The test app of gate 0 with a prebuilt archive: the tools of the archive bring the framework, so it is not named here.
let android = Context.environment["SWIFTUI_CROSS_COMPILE"] == "android"
let package = Package(
    name: "gate0",
    products: [.library(name: "gate0", type: .dynamic, targets: ["Gate0"])],
    targets: [
        // Files that import only Foundation see `URLSession`, as on Apple's systems (docs/http.md).
        .target(name: "Gate0", exclude: android ? [] : ["Localizable.xcstrings"],
                resources: android ? [.copy("Localizable.xcstrings")] : [],
                swiftSettings: [.unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "HostNet"], .when(platforms: [.windows, .android]))]),
    ]
)
