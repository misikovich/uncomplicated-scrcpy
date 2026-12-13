// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "UncomplicatedScrcpy",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "UncomplicatedScrcpy",
            path: "Sources/UncomplicatedScrcpy"
        )
    ]
)
