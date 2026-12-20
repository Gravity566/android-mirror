// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AndroidMirror",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "AndroidMirror", path: "Sources/AndroidMirror")
    ]
)
