// swift-tools-version: 6.0
import PackageDescription

// The same three cases as in FieldNotesCore: Apple's frameworks, the engine of this checkout, or a prebuilt archive.
#if os(Windows)
let windows = true
#else
let windows = false
#endif
let crossCompiling = Context.environment["SWIFTUI_CROSS_COMPILE"] != nil
let fromSource = Context.environment["SWF_DEV_ANDROID"] == "1"
let prebuilt = (windows || crossCompiling) && !fromSource
let catalog = "Resources/Localizable.xcstrings"

let package = Package(
    name: "FieldNotesUI",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "FieldNotesUI", targets: ["FieldNotesUI"])],
    dependencies: [.package(path: "../FieldNotesCore")] + (prebuilt ? [] : [.package(path: "../../../../data")]),
    targets: [
        .target(
            name: "FieldNotesUI",
            dependencies: ["FieldNotesCore"] + (prebuilt ? [] : [.product(name: "LocalDataUI", package: "data")]),
            // Xcode compiles the string catalog. The engine reads the catalog itself.
            resources: [prebuilt || fromSource ? .copy(catalog) : .process(catalog)]
        ),
        .testTarget(name: "FieldNotesUITests", dependencies: ["FieldNotesUI", "FieldNotesCore"])
    ]
)

if fromSource {
    package.dependencies.append(.package(name: "SwiftUI", path: "../../../../engine"))
    package.targets[0].dependencies += ["SwiftUI", "Charts", "PhotosUI", "UserNotifications"].map {
        .product(name: $0, package: "SwiftUI")
    }
}
