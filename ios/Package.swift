// swift-tools-version:5.7
import PackageDescription

// Host-only interoperability checks. This package is not the iPhone app target.
let package = Package(
    name: "TCLMirrorPairingChecks",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "mirror-pairing-checks", targets: ["MirrorPairingChecks"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/adam-fowler/swift-srp",
            revision: "8dca681a71b1a859c4e0ada43685414d4fc7f77c"
        )
    ],
    targets: [
        .executableTarget(
            name: "MirrorPairingChecks",
            dependencies: [.product(name: "SRP", package: "swift-srp")],
            path: ".",
            exclude: [
                "Info.plist",
                "project.yml",
                "TCLMirror.xcodeproj",
                "Sources/App.swift",
                "Sources/AndroidTVRemote.swift",
                "Sources/AudioEncoder.swift",
                "Sources/CaptureController.swift",
                "Sources/Transport.swift",
                "Sources/TVIdentity.swift",
                "Sources/TVRemoteView.swift",
                "Sources/TVWire.swift",
                "Sources/VideoEncoder.swift",
                "Tests/TVWireChecks.swift"
            ],
            sources: [
                "Sources/MirrorPairing.swift",
                "Tests/MirrorPairingChecks.swift"
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
