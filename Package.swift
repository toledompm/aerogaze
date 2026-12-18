// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "aerogaze",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "aerogaze", path: "Sources/aerogaze")
    ]
)
