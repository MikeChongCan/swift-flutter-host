// swift-tools-version: 6.0
import PackageDescription

// A prebuilt archive brings its own LocalData (docs/prebuilt.md). Every other build compiles it from this checkout.
#if os(Windows)
let windows = true
#else
let windows = false
#endif
let crossCompiling = Context.environment["SWIFTUI_CROSS_COMPILE"] != nil
let prebuilt = (windows || crossCompiling) && Context.environment["SWF_DEV_ANDROID"] != "1"

let package = Package(
    name: "FieldNotesCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "FieldNotesCore", targets: ["FieldNotesCore"])],
    dependencies: prebuilt ? [] : [.package(path: "../../../../data")],
    targets: [
        .target(name: "FieldNotesCore", dependencies: prebuilt ? [] : [.product(name: "LocalData", package: "data")]),
        .testTarget(name: "FieldNotesCoreTests", dependencies: ["FieldNotesCore"])
    ]
)
