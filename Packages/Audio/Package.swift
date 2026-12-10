// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Audio",
    platforms: [.iOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "Audio", targets: ["Audio"]),
    ],
    dependencies: [
        .package(path: "../Networking"),
        .package(path: "../DesignSystem"),
        .package(url: "https://github.com/socketio/socket.io-client-swift", .upToNextMinor(from: "16.1.1")),
        .package(url: "https://github.com/daltoniam/Starscream", exact: "4.0.8"),
    ],
    targets: [
        .target(
            name: "Audio",
            dependencies: [
                .product(name: "Networking", package: "Networking"),
                .product(name: "DesignSystem", package: "DesignSystem", condition: .when(platforms: [.iOS])),
                .product(name: "SocketIO", package: "socket.io-client-swift"),
                .product(name: "Starscream", package: "Starscream"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "AudioTests",
            dependencies: [
                "Audio",
                .product(name: "SocketIO", package: "socket.io-client-swift"),
                .product(name: "Starscream", package: "Starscream"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
