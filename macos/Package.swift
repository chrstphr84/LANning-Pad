// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LANningPad",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "ShortcutCore",
            path: "Sources/ShortcutCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ShortcutCoreTests",
            dependencies: ["ShortcutCore"],
            path: "Tests/ShortcutCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "LANningPad",
            dependencies: ["ShortcutCore"],
            path: "Sources/LANningPad",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("WebKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
    ]
)
