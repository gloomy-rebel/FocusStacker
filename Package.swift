// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusStacker",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FocusStackKit", targets: ["FocusStackKit"]),
    ],
    targets: [
        .target(name: "FocusStackKit"),
    ]
)
