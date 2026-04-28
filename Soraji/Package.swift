// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Soraji",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Soraji",
            path: "Sources"
        )
    ]
)
