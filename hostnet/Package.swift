// swift-tools-version: 6.2
import PackageDescription

// `URLSession` for platforms where Foundation's own cannot be used. App files keep `import Foundation`;
// the build makes this module visible to them with `-Xfrontend -import-module -Xfrontend HostNet`.
let seesHostNet: [SwiftSetting] = [.unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "HostNet"])]

// Rust's own library needs these from Windows. TLS is SChannel.
let windowsLibraries = ["host_http", "ws2_32", "userenv", "ntdll", "bcrypt", "ncrypt", "crypt32", "secur32", "advapi32", "kernel32", "synchronization", "iphlpapi", "winhttp"]

let package = Package(
    name: "HostNet",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HostNet", targets: ["HostNet"]),
        .library(name: "ServerTrust", targets: ["ServerTrust"]),
        .library(name: "PinnedHTTPS", targets: ["PinnedHTTPS"]),
    ],
    targets: [
        .target(name: "ServerTrust"),
        .target(name: "CPinnedHTTPS", linkerSettings: ["curl", "ssl", "crypto"].map { .linkedLibrary($0, .when(platforms: [.android, .linux])) }),
        .target(name: "PinnedHTTPS", dependencies: ["CPinnedHTTPS", "ServerTrust"]),
        .target(name: "CHostNet", linkerSettings: windowsLibraries.map { .linkedLibrary($0, .when(platforms: [.windows])) } + [
            .linkedLibrary("ssl", .when(platforms: [.linux])),
            .linkedLibrary("crypto", .when(platforms: [.android, .linux])),
        ]),
        .target(name: "HostNet", dependencies: ["CHostNet"]),
        .executableTarget(name: "hostnet-check", dependencies: ["HostNet"], swiftSettings: seesHostNet),
    ]
)

#if os(Linux)
package.targets.append(.executableTarget(name: "pin-check", dependencies: ["PinnedHTTPS"], path: "tests/pin-check"))
#endif
