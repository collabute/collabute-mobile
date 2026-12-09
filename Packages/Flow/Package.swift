// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Flow",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Flow", targets: ["Flow"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
        .package(path: "../FlowShared"),
        .package(path: "../Audio"),
    ],
    targets: [
        .target(
            name: "Flow",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "FlowShared", package: "FlowShared"),
                .product(name: "Audio", package: "Audio"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "FlowTests",
            dependencies: ["Flow"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
