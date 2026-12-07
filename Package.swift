// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ShrinkTank",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ShrinkTank", targets: ["ShrinkTank"]),
    ],
    targets: [
        .executableTarget(name: "ShrinkTank", path: "Sources/ShrinkTank"),
    ],
    swiftLanguageModes: [.v5]
)
