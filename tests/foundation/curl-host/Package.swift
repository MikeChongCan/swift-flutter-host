// swift-tools-version: 6.2
import PackageDescription

// Use the same link settings as an app. The probe calls the SDK spelling.
let package = Package(
    name: "CurlHostCheck",
    dependencies: [.package(path: "../../../hostnet")],
    targets: [.executableTarget(name: "curl-host-check",
        dependencies: [.product(name: "HostNet", package: "hostnet")],
        path: ".", sources: ["main.c"], linkerSettings: [.linkedLibrary("curl")])]
)
