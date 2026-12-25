// swift-tools-version: 6.2
import PackageDescription

// Rust in the app's one Swift library: the crate is a static library, its header and Swift file are made by tools/android-rust.
let library = "\(Context.packageDirectory)/lib/android-arm64"

let package = Package(
    name: "rustgate",
    platforms: [.macOS(.v14)],
    products: [.library(name: "rustgate", type: .dynamic, targets: ["RustGate"])],
    dependencies: [.package(name: "FlutterBackend", path: "../../.."), .package(name: "SwiftUI", path: "../../../engine")],
    targets: [
        .target(name: "CProbeCore", linkerSettings: [.unsafeFlags(["-L", library]), .linkedLibrary("probe_core")]),
        .target(name: "ProbeCore", dependencies: ["CProbeCore"]),
        // `import SQLite3` in Swift code: only the header. The code is the SQLite inside the Rust library, so there is one in the process.
        // Its module map names it SQLite3; the target cannot have that name, because the engine has one with it.
        .target(name: "CRustSQLite", dependencies: ["CProbeCore"]),
        .target(name: "RustGate", dependencies: ["ProbeCore", "CRustSQLite", .product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "_SwiftUICore", package: "SwiftUI")]),
    ]
)
