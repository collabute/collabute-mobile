// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Meetings",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Meetings", targets: ["Meetings"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
        .package(path: "../Audio"),
        .package(path: "../Chat"),
        .package(path: "../Realtime"),
    ],
    targets: [
        .target(
            name: "Meetings",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Audio", package: "Audio"),
                .product(name: "Chat", package: "Chat"),
                .product(name: "Realtime", package: "Realtime"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "MeetingsTests",
            dependencies: [
                "Meetings",
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
