// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Meetings",
    platforms: [.iOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "MeetingsCore", targets: ["MeetingsCore"]),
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
            name: "MeetingsCore",
            dependencies: [
                .product(name: "Networking", package: "Networking"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .target(
            name: "Meetings",
            dependencies: [
                "MeetingsCore",
                .product(name: "DesignSystem", package: "DesignSystem", condition: .when(platforms: [.iOS])),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Audio", package: "Audio"),
                .product(name: "Chat", package: "Chat", condition: .when(platforms: [.iOS])),
                .product(name: "Realtime", package: "Realtime", condition: .when(platforms: [.iOS])),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "MeetingsTests",
            dependencies: [
                "Meetings",
                "MeetingsCore",
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
