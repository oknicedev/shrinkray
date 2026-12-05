// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ShrinkRay",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ShrinkRay", targets: ["ShrinkRay"]),
    ],
    targets: [
        .executableTarget(name: "ShrinkRay", path: "Sources/ShrinkRay"),
    ],
    swiftLanguageModes: [.v5]
)
