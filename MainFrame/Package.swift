// swift-tools-version: 6.0
import PackageDescription

// Models, date logic and rules shared by the app. Kept free of UI frameworks
// so it can be reused if the app goes cross-platform.
let package = Package(
    name: "MainFrame",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "MainFrame", targets: ["MainFrame"]),
    ],
    targets: [
        .target(name: "MainFrame"),
        .testTarget(name: "MainFrameTests", dependencies: ["MainFrame"]),
    ]
)
