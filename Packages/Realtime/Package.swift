// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Realtime",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Realtime", targets: ["Realtime"]),
    ],
    dependencies: [
        .package(path: "../DesignSystem"),
        .package(path: "../Networking"),
        .package(url: "https://github.com/socketio/socket.io-client-swift", .upToNextMinor(from: "16.1.1")),
        .package(url: "https://github.com/daltoniam/Starscream", exact: "4.0.8"),
    ],
    targets: [
        .target(
            name: "Realtime",
            dependencies: [
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "SocketIO", package: "socket.io-client-swift"),
                .product(name: "Starscream", package: "Starscream"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "RealtimeTests",
            dependencies: [
                "Realtime",
                .product(name: "SocketIO", package: "socket.io-client-swift"),
                .product(name: "Starscream", package: "Starscream"),
            ],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
