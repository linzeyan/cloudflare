// swift-tools-version: 6.0
import PackageDescription

// CloudflareKit is the UI-free data layer (networking, models, Keychain).
// It declares macOS as a platform too so the test suite can run headlessly
// via `swift test` without a full Xcode / iOS simulator.
let package = Package(
    name: "CloudflareKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v13),
    ],
    products: [
        .library(name: "CloudflareKit", targets: ["CloudflareKit"]),
    ],
    targets: [
        .target(name: "CloudflareKit"),
        .testTarget(
            name: "CloudflareKitTests",
            dependencies: ["CloudflareKit"]
        ),
    ]
)
