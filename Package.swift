// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiscDeck",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DiscDeckCore", targets: ["DiscDeckCore"]),
        .executable(name: "DiscDeck", targets: ["DiscDeckApp"]),
        .executable(name: "DiscDeckRWLab", targets: ["DiscDeckRWLab"]),
        .executable(name: "DiscDeckSelfTest", targets: ["DiscDeckSelfTest"])
    ],
    targets: [
        .target(
            name: "CSCSITaskBridge",
            path: "Sources/CSCSITaskBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation"),
                .linkedFramework("IOKit")
            ]
        ),
        .target(
            name: "DiscDeckCore",
            dependencies: ["CSCSITaskBridge"],
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("DiscRecording"),
                .linkedFramework("DiskArbitration"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "DiscDeckApp",
            dependencies: ["DiscDeckCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("DiscRecording"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "DiscDeckRWLab",
            dependencies: ["DiscDeckCore"],
            path: "Tests/DiscDeckRWLab"
        ),
        .executableTarget(
            name: "DiscDeckSelfTest",
            dependencies: ["DiscDeckCore"],
            path: "Tests/DiscDeckCoreTests"
        )
    ]
)
