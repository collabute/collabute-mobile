// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Auth",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Auth", targets: ["Auth"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
    ],
    targets: [
        .target(
            name: "Auth",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
            ]
        ),
        .testTarget(name: "AuthTests", dependencies: ["Auth"]),
    ]
)
