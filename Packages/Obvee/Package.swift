// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Obvee",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Obvee", targets: ["Obvee"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
        .package(path: "../FlowShared"),
        .package(path: "../Audio"),
    ],
    targets: [
        .target(
            name: "Obvee",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "FlowShared", package: "FlowShared"),
                .product(name: "Audio", package: "Audio"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "ObveeTests",
            dependencies: ["Obvee"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
