// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "uClip",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "uClipCore", targets: ["uClipCore"]),
        .executable(name: "uClip", targets: ["uClip"]),
        .executable(name: "uClipOCR", targets: ["uClipOCR"])
    ],
    targets: [
        .target(
            name: "uClipCore",
            path: "Sources/uClipCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "uClip",
            dependencies: ["uClipCore"],
            path: "Sources/uClip",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "uClipOCR",
            path: "Sources/uClipOCR",
            linkerSettings: [
                .linkedFramework("Vision")
            ]
        ),
        .executableTarget(
            name: "uClipSelfTest",
            dependencies: ["uClipCore"],
            path: "Tests/uClipSelfTest",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
