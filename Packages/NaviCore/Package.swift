// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NaviCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "NaviCore", targets: ["NaviCore"]),
        .executable(name: "navi-emitter", targets: ["navi-emitter"]),
    ],
    targets: [
        .target(name: "NaviCore", resources: [.copy("Resources/harmonic_constituents.json")]),
        .executableTarget(name: "navi-emitter", dependencies: ["NaviCore"]),
        .testTarget(name: "NaviCoreTests", dependencies: ["NaviCore"]),
    ]
)
