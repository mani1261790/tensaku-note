// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "TensakuNote", platforms: [.macOS(.v14)],
    products: [.executable(name: "TensakuNote", targets: ["TensakuNote"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [.executableTarget(name: "TensakuNote", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources")]
)
