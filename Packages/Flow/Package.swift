// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Flow",
    platforms: [.iOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "FlowCore", targets: ["FlowCore"]),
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
            name: "FlowCore",
            dependencies: [
                .product(name: "Networking", package: "Networking"),
                .product(name: "Audio", package: "Audio"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .target(
            name: "Flow",
            dependencies: [
                "FlowCore",
                .product(name: "DesignSystem", package: "DesignSystem", condition: .when(platforms: [.iOS])),
                .product(name: "Networking", package: "Networking"),
                .product(name: "FlowShared", package: "FlowShared", condition: .when(platforms: [.iOS])),
                .product(name: "Audio", package: "Audio"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "FlowTests",
            dependencies: ["Flow", "FlowCore"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
