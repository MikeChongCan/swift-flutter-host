// swift-tools-version: 6.2
import PackageDescription

let host = Target.Dependency.product(name: "HostNet", package: "hostnet")
let package = Package(
    name: "WaitingRequest",
    dependencies: [.package(path: "../../../hostnet")],
    targets: [
        .executableTarget(name: "net", dependencies: [host], path: "example"),
        .target(name: "Counts", path: "counts", linkerSettings: [
            .linkedLibrary("curl"),
            .unsafeFlags(["-Xlinker", "--wrap=dispatch_source_create", "-Xlinker", "--wrap=curl_easy_init"]),
        ]),
        .executableTarget(name: "requests", dependencies: [host, "Counts"], path: "client"),
    ]
)
