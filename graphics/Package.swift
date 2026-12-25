// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TouchStatePrototype",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "TouchState", targets: ["TouchState"])],
    targets: [
        .target(name: "CTouchState", path: "Sources/CTouchState", publicHeadersPath: "include"),
        .target(name: "TouchState", dependencies: ["CTouchState"]),
        .testTarget(name: "TouchStateTests", dependencies: ["TouchState"])
    ]
)
