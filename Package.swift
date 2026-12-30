// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "nCore",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.7.0")
    ],
    targets: [
        .target(name: "NCoreKit", dependencies: ["SwiftSoup"]),
        .executableTarget(name: "nCoreApp", dependencies: ["NCoreKit"]),
        .testTarget(name: "nCoreAppTests", dependencies: ["nCoreApp"]),
        .testTarget(name: "NCoreKitTests", dependencies: ["NCoreKit"]),
    ]
)
