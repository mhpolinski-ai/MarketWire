// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MarketWireCore",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "MarketWireCore", targets: ["MarketWireCore"])],
    targets: [
        .target(name: "MarketWireCore"),
        .testTarget(name: "MarketWireCoreTests", dependencies: ["MarketWireCore"])
    ]
)
