// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Ara",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "Ara",
            targets: ["Ara"]
        ),
    ],
    targets: [
        .target(
            name: "Ara",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "AraTests",
            dependencies: ["Ara"]
        ),
    ]
)
