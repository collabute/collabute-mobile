// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Networking",
    platforms: [.iOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "Networking", targets: ["Networking"]),
    ],
    targets: [
        .target(
            name: "Networking",
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "NetworkingTests",
            dependencies: ["Networking"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
