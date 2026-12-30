// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ApplicationSoundControl",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "SoundControl"),
        .testTarget(name: "SoundControlTests", dependencies: ["SoundControl"])
    ]
)
