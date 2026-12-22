// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftEDACore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "SwiftEDACore", targets: ["SwiftEDACore"])
    ],
    targets: [
        .target(
            name: "SwiftEDACore",
            path: "Sources/SwiftEDACore"
        ),
        .testTarget(
            name: "SwiftEDACoreTests",
            dependencies: ["SwiftEDACore"],
            path: "Tests/SwiftEDACoreTests"
        )
    ]
)