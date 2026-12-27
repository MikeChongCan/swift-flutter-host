import ProjectDescription

let project = Project(
    name: "__NAME__",
    packages: [
        .local(path: "../Packages/__NAME__Core"),
        .local(path: "../Packages/__NAME__UI")
    ],
    targets: [
        .target(
            name: "__NAME__",
            destinations: .iOS,
            product: .app,
            bundleId: "__ID__",
            deploymentTargets: .iOS("18.0"),
            infoPlist: .extendingDefault(with: ["UILaunchScreen": .dictionary([:])]),
            sources: ["Sources/**"],
            dependencies: [
                .package(product: "__NAME__Core"),
                .package(product: "__NAME__UI")
            ],
            settings: .settings(base: ["SWIFT_VERSION": "6.0"])
        )
    ]
)
