// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Yomiko",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Yomiko"),
        .testTarget(name: "YomikoTests", dependencies: ["Yomiko"]),
    ]
)
