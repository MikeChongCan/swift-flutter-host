import ProjectDescription

let project = Project(
    name: "FieldNotes",
    options: .options(defaultKnownRegions: ["en", "zh-Hans"], developmentRegion: "en"),
    packages: [
        .local(path: "../../../data"),
        .local(path: "../Packages/FieldNotesCore"),
        .local(path: "../Packages/FieldNotesUI")
    ],
    targets: [
        .target(
            name: "FieldNotes",
            destinations: .iOS,
            product: .app,
            bundleId: "dev.swifthost.examples.fieldnotes",
            deploymentTargets: .iOS("18.0"),
            infoPlist: .extendingDefault(with: [
                "CFBundleDisplayName": "Field Notes",
                "CFBundleLocalizations": ["en", "zh-Hans"],
                "CFBundleURLTypes": [["CFBundleURLName": "dev.swifthost.examples.fieldnotes", "CFBundleURLSchemes": ["fieldnotes"]]],
                "UILaunchScreen": .dictionary([:])
            ]),
            sources: ["Sources/**"],
            dependencies: [
                .package(product: "LocalData"),
                .package(product: "LocalDataUI"),
                .package(product: "FieldNotesCore"),
                .package(product: "FieldNotesUI")
            ],
            settings: .settings(base: ["SWIFT_VERSION": "6.0"])
        )
    ]
)
