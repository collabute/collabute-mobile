// swift-tools-version: 6.2
import PackageDescription

/// Types the app and the widget extension both need for Flow: the Live Activity
/// attributes. Kept free of networking so the extension stays small.
let package = Package(
    name: "FlowShared",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "FlowShared", targets: ["FlowShared"]),
    ],
    targets: [
        .target(
            name: "FlowShared",
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
