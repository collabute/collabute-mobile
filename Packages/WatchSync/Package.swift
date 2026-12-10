// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WatchSync",
    platforms: [.iOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "WatchSync", targets: ["WatchSync"]),
    ],
    targets: [
        .target(
            name: "WatchSync",
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "WatchSyncTests",
            dependencies: ["WatchSync"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
