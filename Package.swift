// swift-tools-version: 6.0
// SwiftEDA 的 xtool 工程清单：把仓库根的 SwiftEDA/（App 源码 + Assets）打成一个 xtool library product，
// SwiftEDACore 作为本地包依赖。Linux 上可用 `xtool dev build -c release` 直接编出 arm64-apple-ios 的 .app。
// Xcode 工程（SwiftEDA.xcodeproj）不受此文件影响，两者共用同一份源码。

import PackageDescription

let package = Package(
    name: "SwiftEDA",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "SwiftEDA",
            targets: ["SwiftEDA"]
        ),
    ],
    dependencies: [
        .package(path: "SwiftEDACore"),
    ],
    targets: [
        .target(
            name: "SwiftEDA",
            dependencies: [
                .product(name: "SwiftEDACore", package: "SwiftEDACore"),
            ],
            path: "SwiftEDA",
            resources: [
                .process("Assets.xcassets"),
            ]
        ),
    ]
)