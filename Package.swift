// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIUsageWidget",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AIUsageWidget",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
