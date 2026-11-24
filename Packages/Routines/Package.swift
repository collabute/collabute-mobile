// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Routines",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Routines", targets: ["Routines"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
    ],
    targets: [
        .target(
            name: "Routines",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "RoutinesTests",
            dependencies: ["Routines"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
