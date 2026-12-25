// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "everything",
    products: [.library(name: "everything", type: .dynamic, targets: ["Everything"])],
    targets: [.target(name: "Everything")]
)
