// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Tasks",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Tasks", targets: ["Tasks"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
        .package(path: "../Chat"),
    ],
    targets: [
        .target(
            name: "Tasks",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Chat", package: "Chat"),
            ]
        ),
    ]
)
