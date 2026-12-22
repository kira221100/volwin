// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VolWin",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "VolWinCore",
            targets: ["VolWinCore"]
        ),
        .executable(
            name: "VolWin",
            targets: ["VolWin"]
        )
    ],
    targets: [
        .target(
            name: "VolWinCore"
        ),
        .executableTarget(
            name: "VolWin",
            dependencies: ["VolWinCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "VolWinTests",
            dependencies: ["VolWinCore"]
        )
    ]
)
