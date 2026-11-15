// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Memoir",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Memoir", path: "Sources/Memoir")
    ]
)
