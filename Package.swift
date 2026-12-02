// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Memoir",
    platforms: [.macOS(.v14)],
    targets: [
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5454/whisper-b5454-xcframework.zip",
            checksum: "e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b"
        ),
        .executableTarget(
            name: "Memoir",
            dependencies: ["whisper"],
            path: "Sources/Memoir",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path",
                ])
            ]
        ),
        .testTarget(
            name: "MemoirTests",
            dependencies: ["Memoir"],
            path: "Tests/MemoirTests"
        )
    ]
)
