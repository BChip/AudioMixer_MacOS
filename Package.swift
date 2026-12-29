// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioMixer",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "AudioMixer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AudioMixerTests", dependencies: ["AudioMixer"])
    ]
)
