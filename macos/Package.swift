// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LANningPad",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "LANningPad",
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
