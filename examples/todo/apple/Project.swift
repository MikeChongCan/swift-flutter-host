import ProjectDescription

let project = Project(
    name: "Todo",
    packages: [
        .local(path: "../../../data"),
        .local(path: "../Packages/TodoCore"),
        .local(path: "../Packages/TodoUI")
    ],
    targets: [
        .target(
            name: "Todo",
            destinations: .iOS,
            product: .app,
            bundleId: "dev.swifthost.examples.todo",
            deploymentTargets: .iOS("18.0"),
            infoPlist: .extendingDefault(with: ["UILaunchScreen": .dictionary([:])]),
            sources: ["Sources/**"],
            dependencies: [
                .package(product: "LocalData"),
                .package(product: "LocalDataUI"),
                .package(product: "TodoCore"),
                .package(product: "TodoUI")
            ],
            settings: .settings(base: ["SWIFT_VERSION": "6.0"])
        )
    ]
)
