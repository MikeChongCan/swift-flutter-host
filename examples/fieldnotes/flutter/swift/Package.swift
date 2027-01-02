// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "fieldnotes",
    platforms: [.macOS(.v15)],
    products: [.library(name: "fieldnotes", type: .dynamic, targets: ["FieldNotesBridge"])],
    dependencies: [
        .package(path: "../../Packages/FieldNotesCore"),
        .package(path: "../../Packages/FieldNotesUI"),
    ],
    targets: [.target(name: "FieldNotesBridge", dependencies: ["FieldNotesCore", "FieldNotesUI"])]
)

// The development loop builds the framework from this checkout in the same graph.
if Context.environment["SWF_DEV_ANDROID"] == "1" {
    package.dependencies += [
        .package(name: "FlutterBackend", path: "../../../.."),
        .package(name: "SwiftUI", path: "../../../../engine"),
    ]
    package.targets[0].dependencies += [
        .product(name: "FlutterBackend", package: "FlutterBackend"),
        .product(name: "SwiftUI", package: "SwiftUI"),
    ]
    package.targets.append(.testTarget(name: "FieldNotesBridgeTests", dependencies: [
        "FieldNotesCore", "FieldNotesUI", .product(name: "FlutterBackend", package: "FlutterBackend"), .product(name: "SwiftUI", package: "SwiftUI")
    ]))
}
