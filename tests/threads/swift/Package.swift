// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "threads",
    products: [.library(name: "threads", type: .dynamic, targets: ["Threads"])],
    targets: [.target(name: "Threads")]
)
