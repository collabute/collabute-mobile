// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Profile",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Profile", targets: ["Profile"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Auth"),
        .package(path: "../Networking"),
    ],
    targets: [
        .target(
            name: "Profile",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Auth", package: "Auth"),
                .product(name: "Networking", package: "Networking"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "ProfileTests",
            dependencies: [
                "Profile",
                .product(name: "Auth", package: "Auth"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
