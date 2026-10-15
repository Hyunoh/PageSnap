// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PageSnap",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "PageSnap", targets: ["PageSnap"])
    ],
    targets: [
        .target(name: "PageSnapCore"),
        .executableTarget(
            name: "PageSnap",
            dependencies: ["PageSnapCore"]
        ),
        .testTarget(
            name: "PageSnapCoreTests",
            dependencies: ["PageSnapCore"]
        )
    ],
    swiftLanguageModes: [.v5]
)
