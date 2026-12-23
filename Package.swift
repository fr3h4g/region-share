// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RegionShare",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CVirtualDisplay", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .executableTarget(name: "RegionShare", dependencies: ["CVirtualDisplay"]),
    ]
)
