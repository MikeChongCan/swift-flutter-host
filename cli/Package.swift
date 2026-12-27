// swift-tools-version: 6.0
import Foundation
import PackageDescription

let nameFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("name.txt")
let name = try String(contentsOf: nameFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
let package = Package(
    name: name,
    platforms: [.macOS(.v13)],
    products: [.executable(name: name, targets: ["Swf"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0")
    ],
    targets: [
        .executableTarget(
            name: "Swf",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: ".", exclude: ["Tests"], sources: ["Sources/Swf"],
            resources: [.copy("Templates"), .copy("versions.env"), .copy("name.txt")]
        ),
        .testTarget(name: "SwfTests", dependencies: ["Swf"])
    ]
)
