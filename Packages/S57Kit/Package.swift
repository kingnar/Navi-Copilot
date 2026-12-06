// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "S57Kit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "S57Kit", targets: ["S57Kit"]),
    ],
    targets: [
        .target(name: "S57Kit"),
        .testTarget(name: "S57KitTests", dependencies: ["S57Kit"]),
    ]
)
