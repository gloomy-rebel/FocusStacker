// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusStacker",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FocusStackKit", targets: ["FocusStackKit"]),
        .executable(name: "focusstack", targets: ["focusstack"]),
    ],
    targets: [
        .target(name: "FocusStackKit"),
        .executableTarget(name: "focusstack", dependencies: ["FocusStackKit"]),
        .testTarget(name: "FocusStackKitTests", dependencies: ["FocusStackKit"]),
    ]
)
