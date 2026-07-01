// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClipIRApp",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "ClipIRApp",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/ClipIRApp",
            exclude: ["Info.plist"],
            resources: [
                .process("Resources/Assets.xcassets"),
                .process("Resources/mascot.png"),
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/version.txt"),
            ]
        ),
        .testTarget(
            name: "ClipIRAppTests",
            dependencies: ["ClipIRApp"],
            path: "Tests/ClipIRAppTests"
        ),
    ]
)
