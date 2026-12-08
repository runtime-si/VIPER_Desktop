// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VIPERDesktop",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "VIPERDesktop",
            path: "Sources/VIPERDesktop"
        )
    ]
)
