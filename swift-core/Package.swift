// swift-tools-version: 6.0
import PackageDescription
import Foundation

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Info.plist").path

let package = Package(
    name: "AppleIntelCore",
    platforms: [
        .macOS("26.0")  // Use string syntax because older PackageDescription versions do not know .v26.
    ],
    targets: [
        .executableTarget(
            name: "AppleIntelCore",
            path: "Sources/AppleIntelCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", infoPlist])
            ]
        ),
        .testTarget(
            name: "AppleIntelCoreTests",
            dependencies: ["AppleIntelCore"]
        )
    ]
)
